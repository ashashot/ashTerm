import Foundation
import Testing
@testable import AshCore

@Suite struct ExternalProjectTests {
    private func folder(_ path: String, in base: String) throws -> String {
        let url = URL(fileURLWithPath: base).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return ExternalProject.resolve(url.path)
    }

    private func tempFolder() throws -> String {
        try folder(UUID().uuidString, in: FileManager.default.temporaryDirectory.path)
    }

    private func markAsProject(_ path: String) throws {
        try Data().write(to: URL(fileURLWithPath: path).appendingPathComponent("CLAUDE.md"))
    }

    private func scan(_ root: String) -> [ProjectNode] {
        ProjectScanner.scan(root: URL(fileURLWithPath: root))
    }

    private func paths(_ nodes: [ProjectNode]) -> [String] {
        nodes.flatMap(\.projectTree).map { ExternalProject.resolve($0.path) }
    }

    @Test func takesExactlyTheChosenFolder() throws {
        let base = try tempFolder()
        defer { try? FileManager.default.removeItem(atPath: base) }
        let chosen = try folder("chosen", in: base)
        try markAsProject(folder("chosen/inner", in: base))
        try markAsProject(folder("neighbour", in: base))

        let merged = ProjectScanner.merge([], external: [ExternalProject(folder: chosen)])

        #expect(paths(merged.nodes) == [chosen])
        #expect(merged.nodes.first?.markers == [])
        #expect(merged.unavailable.isEmpty)
    }

    @Test func listsAFolderOnceAcrossScanGroupsSymlinksAndRepeats() throws {
        let base = try tempFolder()
        defer { try? FileManager.default.removeItem(atPath: base) }
        let root = try folder("root", in: base)
        let grouped = try folder("root/client/app", in: base)
        let other = try folder("root/client/site", in: base)
        try markAsProject(grouped)
        try markAsProject(other)
        let link = base + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: grouped)

        let external = [ExternalProject(folder: grouped), ExternalProject(folder: link)]
        let merged = ProjectScanner.merge(scan(root), external: external)

        #expect(merged.nodes.map(\.kind) == [.group])
        #expect(paths(merged.nodes).sorted() == [grouped, other])
    }

    @Test func aChosenGroupBecomesAProjectAndKeepsItsProjects() throws {
        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let inner = try folder("client/app", in: root)
        try markAsProject(inner)
        try markAsProject(folder("client/site", in: root))
        let group = ExternalProject.resolve(root + "/client")

        let merged = ProjectScanner.merge(scan(root), external: [ExternalProject(folder: group)])

        #expect(merged.nodes.allSatisfy { $0.kind != .group })
        #expect(paths(merged.nodes).count == 3)
        #expect(Set(paths(merged.nodes)).isSuperset(of: [group, inner]))
    }

    @Test func unavailableFoldersStayOutUntilTheyReturn() throws {
        let base = try tempFolder()
        defer { try? FileManager.default.removeItem(atPath: base) }
        let path = try folder("drive/project", in: base)
        try markAsProject(path)
        let project = ExternalProject(folder: path)
        let moved = base + "/unplugged"

        try FileManager.default.moveItem(atPath: base + "/drive", toPath: moved)
        let offline = ProjectScanner.merge([], external: [project])
        #expect(offline.nodes.isEmpty)
        #expect(offline.unavailable == [path])
        #expect(!FileManager.default.fileExists(atPath: path))

        try FileManager.default.moveItem(atPath: moved, toPath: base + "/drive")
        let back = ProjectScanner.merge([], external: [project])
        #expect(paths(back.nodes) == [path])
        #expect(back.nodes.first?.markers.contains(.claudeMD) == true)
        #expect(back.unavailable.isEmpty)
    }

    @Test func anUnavailableFolderIsRemovedFromTheScanToo() throws {
        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let path = try folder("client/app", in: root)
        try markAsProject(path)
        let nodes = scan(root)
        let project = ExternalProject(folder: path)
        try FileManager.default.removeItem(atPath: path)

        let merged = ProjectScanner.merge(nodes, external: [project])

        #expect(merged.nodes.isEmpty)
        #expect(merged.unavailable == [path])
    }

    @Test func containsTheFolderAndWhatIsInsideOnly() {
        let project = ExternalProject(path: "/Volumes/Disk/app", volumeUUID: nil)
        #expect(project.contains("/Volumes/Disk/app"))
        #expect(project.contains("/Volumes/Disk/app/sub"))
        #expect(!project.contains("/Volumes/Disk/application"))
        #expect(!project.contains("/Volumes/Disk"))
    }

    @Test func anotherVolumeUnderTheSameNameIsNotTheProject() throws {
        // The startup disk is reachable through /Volumes, which gives a mounted path to check.
        let volumes = try FileManager.default.contentsOfDirectory(atPath: "/Volumes")
        let startup = try #require(volumes.first {
            (try? FileManager.default.destinationOfSymbolicLink(atPath: "/Volumes/" + $0)) == "/"
        })
        let path = "/Volumes/\(startup)/Applications"
        let real = try URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString

        #expect(ExternalProject(path: path, volumeUUID: real).isAvailable)
        #expect(!ExternalProject(path: path, volumeUUID: UUID().uuidString).isAvailable)
        // Outside /Volumes the UUID is not compared.
        #expect(ExternalProject(path: "/Applications", volumeUUID: UUID().uuidString).isAvailable)
    }

    @Test func aMissingVolumeOrUnreadableFolderIsUnavailable() throws {
        let gone = ExternalProject(path: "/Volumes/\(UUID().uuidString)/app", volumeUUID: nil)
        #expect(!gone.isAvailable)

        let path = try tempFolder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            try? FileManager.default.removeItem(atPath: path)
        }
        let project = ExternalProject(folder: path)
        #expect(project.isAvailable)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        #expect(!project.isAvailable)
    }

    @Test func nothingAddedLeavesTheScanAsItIs() throws {
        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try markAsProject(folder("app", in: root))
        let nodes = scan(root)

        #expect(ProjectScanner.merge(nodes, external: []).nodes == nodes)
    }

    @Test func survivesEncodingAndRestoring() throws {
        let path = try tempFolder()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let stored = [ExternalProject(folder: path), ExternalProject(path: "/Volumes/Disk/app", volumeUUID: nil)]

        let data = try JSONEncoder().encode(stored)
        let restored = try JSONDecoder().decode([ExternalProject].self, from: data)

        #expect(restored == stored)
        #expect(restored.first?.isAvailable == true)
    }
}
