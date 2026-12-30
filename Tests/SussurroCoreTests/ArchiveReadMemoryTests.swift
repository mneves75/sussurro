import Darwin
import Foundation
@testable import SussurroCore
import Testing

struct ArchiveReadMemoryTests {
    /// The model archives are up to about 519 MB, and an iPhone checks one while its engine may be loaded.
    @Test func readingAnArchiveDoesNotKeepItInMemory() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-memory-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = folder.appendingPathComponent("archive.zip")
        #expect(FileManager.default.createFile(atPath: archive.path, contents: nil))
        let handle = try FileHandle(forWritingTo: archive)
        try handle.truncate(atOffset: 64 << 20)
        try handle.close()

        // The task's own pool is drained only after these lines, so whatever the reads left behind is still counted.
        let start = try Self.footprint()
        let digest = try VerifiedArchiveInstaller.sha256(file: archive)
        let hashed = try Self.footprint()
        let copy = try VerifiedArchiveInstaller.copyAndHash(
            from: archive, to: folder.appendingPathComponent("copy.zip"), maxBytes: 64 << 20
        )
        let copied = try Self.footprint()

        #expect(copy.sha256 == digest)
        #expect(copy.bytes == 64 << 20)
        #expect(hashed - start < 16 << 20)
        #expect(copied - hashed < 16 << 20)
    }

    private static func footprint() throws -> Int64 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        try #require(status == 0)
        return Int64(info.ri_phys_footprint)
    }
}
