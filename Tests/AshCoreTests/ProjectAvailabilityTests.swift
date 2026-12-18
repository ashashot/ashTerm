import Foundation
import Testing
@testable import AshCore

/// Metadata is never written where the project folder is missing, e.g. on an unplugged disk.
@Suite struct ProjectAvailabilityTests {
    /// A project path whose root does not exist, inside a temporary folder that does.
    private func missingProject() -> (parent: URL, project: String) {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-availability-\(UUID().uuidString)")
        return (parent, parent.appendingPathComponent("app").path)
    }

    @Test func existingProjectAcceptsMetadata() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-availability-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try RoomStore.save(project: root.path, room: Roster())
        try ProjectState(stage: .development).save(project: root.path)
        #expect(RoomStore.load(project: root.path) != nil)
        #expect(ProjectState.load(project: root.path).stage == .development)
    }

    @Test func missingProjectIsNotRecreated() {
        let (parent, project) = missingProject()
        defer { try? FileManager.default.removeItem(at: parent) }

        #expect(throws: ProjectAvailabilityError.missingRoot(project)) {
            try RoomStore.save(project: project, room: Roster())
        }
        #expect(throws: ProjectAvailabilityError.missingRoot(project)) {
            try ProjectState().save(project: project)
        }
        #expect(throws: ProjectAvailabilityError.missingRoot(project)) {
            try RoomStore.postMessage(project: project, rawSender: "user", to: "lead", text: "hello")
        }
        #expect(!FileManager.default.fileExists(atPath: parent.path))
    }

    @Test func aFileIsNotAProjectRoot() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-availability-\(UUID().uuidString)")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(throws: ProjectAvailabilityError.missingRoot(file.path)) {
            try ProjectAvailability.requireRoot(file.path)
        }
    }

    @Test func volumeRootIsFoundOnlyUnderVolumes() {
        #expect(ProjectAvailability.volumeRoot(of: "/Volumes/SSD/Projects/app") == "/Volumes/SSD")
        #expect(ProjectAvailability.volumeRoot(of: "/Volumes/SSD") == "/Volumes/SSD")
        #expect(ProjectAvailability.volumeRoot(of: "/Volumes/../Users/me/app") == nil)
        #expect(ProjectAvailability.volumeRoot(of: "/Users/me/Sites/app") == nil)
        #expect(ProjectAvailability.volumeRoot(of: "/Volumes") == nil)
    }

    @Test func unmountedVolumeIsRefusedAndLocalPathsPass() throws {
        let volume = "/Volumes/ashterm-missing-\(UUID().uuidString)"
        #expect(throws: ProjectAvailabilityError.volumeNotMounted(volume)) {
            try ProjectAvailability.requireMountedVolume(for: volume + "/Projects/app")
        }
        #expect(!FileManager.default.fileExists(atPath: volume))
        // The startup disk is always there, even when the folder itself is new.
        try ProjectAvailability.requireMountedVolume(for: NSTemporaryDirectory() + "not-yet/created")
    }

    @Test func nestedLevelsAreCreatedOneByOneAndExistingOnesAccepted() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-availability-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent(".ashterm/inbox")
        try ProjectAvailability.createMetadataDirectory(inbox, project: root.path)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: inbox.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        // As if another process had just made it: no error.
        try ProjectAvailability.createMetadataDirectory(inbox, project: root.path)
    }

    @Test func aFileInTheWayIsNotTakenForAFolder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-availability-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent(".ashterm"))
        #expect(throws: (any Error).self) {
            try ProjectAvailability.createMetadataDirectory(root.appendingPathComponent(".ashterm/inbox"), project: root.path)
        }
    }

    @Test func metadataOutsideTheProjectIsRefused() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-availability-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.deletingLastPathComponent().appendingPathComponent("elsewhere-\(UUID().uuidString)")
        #expect(throws: ProjectAvailabilityError.outsideProject(outside.path)) {
            try ProjectAvailability.createMetadataDirectory(outside, project: root.path)
        }
        #expect(throws: ProjectAvailabilityError.outsideProject(root.path)) {
            try ProjectAvailability.createMetadataDirectory(root, project: root.path)
        }
        #expect(!FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func aProjectOnAnUnmountedVolumeIsRefusedBeforeAnyWrite() {
        let volume = "/Volumes/ashterm-missing-\(UUID().uuidString)"
        #expect(throws: ProjectAvailabilityError.volumeNotMounted(volume)) {
            try RoomStore.save(project: volume + "/app", room: Roster())
        }
        #expect(!FileManager.default.fileExists(atPath: volume))
    }
}
