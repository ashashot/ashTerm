import Foundation

public struct RemoteAudio {
    public static let maxBytes = 700 * 1024
    private let directory: URL

    public init(directory: URL = URL.applicationSupportDirectory.appending(path: "ashTerm/remote-audio")) {
        self.directory = directory
    }

    public enum Failure: Error {
        case invalidEncoding, tooLarge, unsupported
    }

    public func save(_ base64: String) throws -> URL {
        guard let data = Data(base64Encoded: base64), !data.isEmpty else { throw Failure.invalidEncoding }
        guard data.count <= Self.maxBytes else { throw Failure.tooLarge }
        guard data.count >= 16, data[4..<12].elementsEqual("ftypM4A ".utf8) else {
            throw Failure.unsupported
        }
        let manager = FileManager.default
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: permissions)
        try manager.setAttributes(permissions, ofItemAtPath: directory.path)
        let url = directory.appending(path: UUID().uuidString + ".m4a")
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    public func removeExpired(now: Date = Date()) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return }
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        for file in files where file.pathExtension == "m4a" && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
            if let date = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               now.timeIntervalSince(date) > 7 * 86400 {
                try manager.removeItem(at: file)
            }
        }
    }

    public static func quotedPath(_ url: URL) -> String {
        "'" + url.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
