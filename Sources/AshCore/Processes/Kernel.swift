import Darwin
import Foundation
import Synchronization

/// Thin wrappers over sysctl and libproc. Every function returns `nil` / empty instead of
/// throwing when the process is gone or not inspectable — both are routine for a monitor.
enum Kernel {
    // MARK: Process table

    /// All processes from the kernel table (`KERN_PROC_ALL`). Works without privileges.
    static func allProcesses() -> [kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        let stride = MemoryLayout<kinfo_proc>.stride
        for _ in 0..<5 {
            var size = 0
            guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else { return [] }
            // The table can grow between the two calls; leave some slack.
            size += size / 8
            var buffer = [kinfo_proc](repeating: kinfo_proc(), count: size / stride)
            let result = buffer.withUnsafeMutableBytes { raw in
                sysctl(&mib, u_int(mib.count), raw.baseAddress, &size, nil, 0)
            }
            if result == 0 {
                return Array(buffer.prefix(size / stride))
            }
            if errno != ENOMEM { return [] }
        }
        return []
    }

    /// One process from the kernel table, or `nil` if it no longer exists.
    static func process(pid: Int32) -> kinfo_proc? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0,
              info.kp_proc.p_pid == pid
        else { return nil }
        return info
    }

    static func record(from info: kinfo_proc) -> ProcessRecord {
        let start = info.kp_proc.p_un.__p_starttime
        let leader = getsid(info.kp_proc.p_pid)
        return ProcessRecord(
            pid: info.kp_proc.p_pid,
            ppid: info.kp_eproc.e_ppid,
            pgid: info.kp_eproc.e_pgid,
            uid: info.kp_eproc.e_ucred.cr_uid,
            name: String(cTuple: info.kp_proc.p_comm),
            tty: ttyName(info.kp_eproc.e_tdev),
            sessionLeader: leader > 0 ? leader : nil,
            startTime: Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
        )
    }

    /// `devname` walks `/dev` with `lstat` on every miss of its tiny internal cache, which made
    /// it the most expensive part of a snapshot. Device numbers of ttys are stable, so cache them.
    private static let ttyNames = Mutex<[dev_t: String?]>([:])

    private static func ttyName(_ device: dev_t) -> String? {
        guard device != -1 else { return nil }
        if let cached = ttyNames.withLock({ $0[device] }) { return cached }
        var name: String?
        if let raw = devname(device, S_IFCHR) {
            let value = String(cString: raw)
            name = value == "??" ? nil : value
        }
        ttyNames.withLock { $0[device] = name }
        return name
    }

    // MARK: Resources

    private static let nanosecondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom)
    }()

    static func usage(pid: Int32) -> ResourceUsage? {
        var task = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size else { return nil }

        var rusage = rusage_info_v4()
        let footprint: UInt64 = withUnsafeMutablePointer(to: &rusage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) == 0
            }
        } ? rusage.ri_phys_footprint : task.pti_resident_size

        let ticks = Double(task.pti_total_user + task.pti_total_system)
        return ResourceUsage(
            cpuTimeNanoseconds: UInt64(ticks * nanosecondsPerTick),
            residentBytes: task.pti_resident_size,
            footprintBytes: footprint,
            threadCount: task.pti_threadnum
        )
    }

    // MARK: Paths

    static func executablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func workingDirectory(pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = String(cTuple: info.pvi_cdir.vip_path)
        return path.isEmpty ? nil : path
    }

    // MARK: Arguments and environment

    static let argumentsMax: Int = {
        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctl(&mib, 2, &value, &size, nil, 0) == 0 else { return 1 << 20 }
        return Int(value)
    }()

    /// `buffer` is reused across calls: it must hold `argumentsMax` bytes (about 1 MB),
    /// and allocating that per process made snapshots take seconds.
    static func argumentsAndEnvironment(pid: Int32, buffer: inout [UInt8]) -> ProcessArguments? {
        if buffer.count < argumentsMax {
            buffer = [UInt8](repeating: 0, count: argumentsMax)
        }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return buffer.withUnsafeBytes { ProcessArguments.parse(UnsafeRawBufferPointer(rebasing: $0.prefix(size))) }
    }

    // MARK: Ports

    static func listeningPorts(pid: Int32) -> [ListeningPort] {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride)
        let filled = descriptors.withUnsafeMutableBytes { raw in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, raw.baseAddress, Int32(raw.count))
        }
        guard filled > 0 else { return [] }

        var ports = Set<ListeningPort>()
        for descriptor in descriptors.prefix(Int(filled) / stride)
        where descriptor.proc_fdtype == PROX_FDTYPE_SOCKET {
            var socket = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &socket, size) == size,
                  socket.psi.soi_kind == SOCKINFO_TCP
            else { continue }
            let tcp = socket.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
            ports.insert(ListeningPort(port: port, family: socket.psi.soi_family == AF_INET6 ? .ipv6 : .ipv4))
        }
        return ports.sorted()
    }
}

extension String {
    /// Decodes a fixed-size, NUL-terminated C char array imported into Swift as a tuple.
    init<T>(cTuple: T) {
        self = withUnsafeBytes(of: cTuple) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
