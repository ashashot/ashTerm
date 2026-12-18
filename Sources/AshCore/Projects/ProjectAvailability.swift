import Foundation

/// Why project metadata could not be written.
public enum ProjectAvailabilityError: LocalizedError, Equatable {
    /// The project folder is gone: deleted, renamed, or on a volume that is not mounted.
    case missingRoot(String)
    /// The folder would land under `/Volumes/<name>` while that volume is not mounted, that is
    /// on the startup disk instead of the external one.
    case volumeNotMounted(String)
    /// A metadata folder was asked for outside the project it belongs to.
    case outsideProject(String)

    public var errorDescription: String? {
        switch self {
        case .missingRoot(let path): "The project folder \(path) is not available. Is its disk connected?"
        case .volumeNotMounted(let volume): "The volume \(volume) is not mounted. Connect it and try again."
        case .outsideProject(let path): "\(path) is outside its project folder."
        }
    }
}

/// Keeps ashTerm from recreating a project that is not there. `createDirectory` with
/// intermediate directories would otherwise rebuild `/Volumes/SSD/app/.ashterm` on the startup
/// disk while the SSD is unplugged, and the SSD would then mount as "SSD 1".
public enum ProjectAvailability {
    /// Throws unless `project` is an existing directory on a mounted volume. A `/Volumes/<name>`
    /// left behind as a plain folder on the startup disk does not count as the volume.
    public static func requireRoot(_ project: String) throws {
        try requireMountedVolume(for: project)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: project, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ProjectAvailabilityError.missingRoot(project)
        }
    }

    /// Creates a metadata folder inside an existing project, never the project itself. Levels
    /// below the project are made one at a time without intermediate directories, so a project
    /// that disappears meanwhile (a disk unplugged mid-way) fails instead of being rebuilt, and a
    /// level another process has just created is accepted.
    public static func createMetadataDirectory(_ url: URL, project: String) throws {
        try requireRoot(project)
        let root = URL(fileURLWithPath: project).standardizedFileURL.pathComponents
        let target = url.standardizedFileURL.pathComponents
        guard target.count > root.count, Array(target.prefix(root.count)) == root else {
            throw ProjectAvailabilityError.outsideProject(url.path)
        }
        var level = URL(fileURLWithPath: project).standardizedFileURL
        for component in target.dropFirst(root.count) {
            level.appendPathComponent(component, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: level, withIntermediateDirectories: false)
            } catch CocoaError.fileWriteFileExists {
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: level.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: level.path]) }
            } catch CocoaError.fileNoSuchFile {
                // The project went away between the check and this level.
                throw ProjectAvailabilityError.missingRoot(project)
            }
        }
    }

    /// The `/Volumes/<name>` a path lives on, or `nil` for the startup disk.
    public static func volumeRoot(of path: String) -> String? {
        let components = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard components.count >= 3, components[0] == "/", components[1] == "Volumes" else { return nil }
        return "/Volumes/" + components[2]
    }

    /// Throws when `path` is under `/Volumes/<name>` and that volume is not mounted, so creating
    /// it would write to the startup disk. Paths elsewhere are left alone.
    public static func requireMountedVolume(for path: String) throws {
        guard let volume = volumeRoot(of: path) else { return }
        let values = try? URL(fileURLWithPath: volume).resourceValues(forKeys: [.isVolumeKey])
        guard values?.isVolume == true else { throw ProjectAvailabilityError.volumeNotMounted(volume) }
    }
}
