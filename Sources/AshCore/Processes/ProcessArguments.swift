/// Arguments and environment of a process, decoded from a `KERN_PROCARGS2` buffer.
public struct ProcessArguments: Sendable, Equatable {
    public let arguments: [String]
    public let environment: [String: String]

    /// Buffer layout: `int32 argc`, exec path, NUL padding, `argc` NUL-terminated arguments,
    /// then NUL-terminated `KEY=VALUE` environment strings ending with an empty string.
    static func parse(_ bytes: UnsafeRawBufferPointer) -> ProcessArguments? {
        guard bytes.count >= MemoryLayout<Int32>.size else { return nil }
        let argc = Int(bytes.loadUnaligned(as: Int32.self))
        var index = MemoryLayout<Int32>.size

        // Skip the exec path and the padding after it.
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }

        func nextString() -> String? {
            guard index < bytes.count else { return nil }
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            let value = String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<index]), as: UTF8.self)
            index += 1
            return value
        }

        var arguments: [String] = []
        for _ in 0..<max(argc, 0) {
            guard let argument = nextString() else { break }
            arguments.append(argument)
        }

        var environment: [String: String] = [:]
        while let entry = nextString(), !entry.isEmpty {
            guard let separator = entry.firstIndex(of: "=") else { continue }
            environment[String(entry[..<separator])] = String(entry[entry.index(after: separator)...])
        }
        return ProcessArguments(arguments: arguments, environment: environment)
    }
}
