import CoreML
import CryptoKit
import Foundation
import zlib

/// Safe streaming zip archive reader & Core ML host-app installer (`SussurroIOS` / macOS only).
/// Never invoked from keyboard extensions. Verifies exact file size, streaming SHA-256, entry
/// containment, CRC-32, compiles `.mlpackage` -> `.mlmodelc` on device, and writes `.complete` last.
public enum CohereCoreMLInstaller {
    public struct Limits: Equatable, Sendable {
        public let entries: Int
        public let bytes: UInt64

        public init(entries: Int, bytes: UInt64) {
            self.entries = entries
            self.bytes = bytes
        }
    }

    public enum InstallError: Error, Equatable, LocalizedError, Sendable {
        case missingDownloadURL
        case badStatus(Int)
        case sizeMismatch(got: Int64, expected: Int64)
        case checksumMismatch
        case invalidBundle(String)
        case compileFailed(String)

        public var errorDescription: String? {
            switch self {
            case .missingDownloadURL:
                "No Core ML model URL configured."
            case let .badStatus(status):
                "Model download failed with HTTP \(status)."
            case let .sizeMismatch(got, expected):
                "Downloaded \(got) bytes, expected \(expected)."
            case .checksumMismatch:
                "Downloaded model SHA-256 checksum mismatch."
            case let .invalidBundle(reason):
                "Invalid Core ML bundle: \(reason)."
            case let .compileFailed(message):
                "Could not compile Core ML model: \(message)."
            }
        }
    }

    public static let archiveLimits = Limits(entries: 64, bytes: 600 << 20)

    public static func partialURL(for release: CohereCoreMLModelStore.Release, in root: URL) -> URL {
        root.appendingPathComponent("\(release.asset).partial", isDirectory: false)
    }

    private static func stagingURL(in root: URL) -> URL {
        root.appendingPathComponent(".\(CohereCoreMLModelStore.folderName).unpacking", isDirectory: true)
    }

    @discardableResult
    public static func install(
        release: CohereCoreMLModelStore.Release = CohereCoreMLModelStore.defaultRelease,
        root: URL = CohereCoreMLModelStore.defaultModelsRoot(),
        fetch: (URL) async throws -> Void,
        compile: @Sendable (URL) async throws -> URL = { try await MLModel.compileModel(at: $0) },
        preparing: () -> Void = {}
    ) async throws -> URL {
        let fm = FileManager.default
        try CohereCoreMLModelStore.prepareRoot(root)
        let target = root.appendingPathComponent(CohereCoreMLModelStore.folderName, isDirectory: true)
        if CohereCoreMLModelStore.installed(in: target, release: release, requiresMarker: true) != nil {
            return target
        }

        let partial = partialURL(for: release, in: root)
        if let size = fileSize(of: partial), size > release.bytes {
            try? fm.removeItem(at: partial)
        }
        try await fetch(partial)
        try Task.checkCancellation()

        do {
            try verify(file: partial, expectedBytes: release.bytes, expectedSHA256: release.sha256)
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
        preparing()

        let staging = stagingURL(in: root)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try unpackZip(
                archive: partial,
                destination: staging,
                roots: CohereCoreMLModelStore.archiveEntries,
                limits: archiveLimits
            )
            let encPkg = staging.appendingPathComponent(CohereCoreMLModelStore.encoderPackageName, isDirectory: true)
            let decPkg = staging.appendingPathComponent(CohereCoreMLModelStore.decoderPackageName, isDirectory: true)
            guard isDirectory(encPkg, fm),
                  isDirectory(decPkg, fm),
                  CohereCoreMLModelStore.requiredFiles.allSatisfy({
                      fm.fileExists(atPath: staging.appendingPathComponent($0).path)
                  }) else {
                throw InstallError.invalidBundle("missing expected packages or sidecars")
            }
            try Task.checkCancellation()

            try await compileAndReplace(package: encPkg, outputName: release.compiledEncoderName, in: staging, compile: compile)
            try await compileAndReplace(package: decPkg, outputName: release.compiledDecoderName, in: staging, compile: compile)

            try fm.removeItem(at: partial)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: staging, to: target)

            let marker = target.appendingPathComponent(CohereCoreMLModelStore.completeMarker, isDirectory: false)
            try Data(release.sha256.utf8).write(to: marker, options: .atomic)
            return target
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    public static func verify(file: URL, expectedBytes: Int64, expectedSHA256: String) throws {
        guard let actualBytes = fileSize(of: file) else {
            throw InstallError.sizeMismatch(got: 0, expected: expectedBytes)
        }
        guard actualBytes == expectedBytes else {
            throw InstallError.sizeMismatch(got: actualBytes, expected: expectedBytes)
        }
        let digest = try sha256(file: file)
        guard digest.lowercased() == expectedSHA256.lowercased() else {
            throw InstallError.checksumMismatch
        }
    }

    public static func sha256(file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func compileAndReplace(
        package: URL,
        outputName: String,
        in directory: URL,
        compile: @Sendable (URL) async throws -> URL
    ) async throws {
        let fm = FileManager.default
        let compiledTemp: URL
        do {
            compiledTemp = try await compile(package)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw InstallError.compileFailed(error.localizedDescription)
        }
        let dest = directory.appendingPathComponent(outputName, isDirectory: true)
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: compiledTemp, to: dest)
        try? fm.removeItem(at: package)
    }

    // MARK: - Strict Bounded ZIP Reader (no shell-out, iOS-safe)

    private struct ZipEntry {
        let relativePath: String
        let isDirectory: Bool
        let method: UInt16
        let crc: UInt32
        let compressed: UInt64
        let size: UInt64
        let localHeaderOffset: UInt64
        let rawName: Data
    }

    public static func unpackZip(
        archive: URL,
        destination: URL,
        roots: [String],
        limits: Limits = archiveLimits
    ) throws {
        let handle = try FileHandle(forReadingFrom: archive)
        defer { try? handle.close() }
        let entries = try readEntries(from: handle, roots: roots, limits: limits)
        let fm = FileManager.default
        for entry in entries {
            let target = destination.appendingPathComponent(entry.relativePath, isDirectory: entry.isDirectory)
            if entry.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writeEntry(from: handle, entry: entry, to: target)
        }
    }

    static func pathUnder(_ name: String, root: String) -> String? {
        if name.hasPrefix("/") || name.contains("\\") || name.contains("\0") || name.contains(":") {
            return nil
        }
        let stripped = name.hasSuffix("/") ? String(name.dropLast()) : name
        let parts = stripped.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let first = parts.first, first == root else { return nil }
        var clean = [root]
        for part in parts.dropFirst() {
            if part.isEmpty || part == "." || part == ".." {
                return nil
            }
            clean.append(part)
        }
        return clean.joined(separator: "/")
    }

    private static func readEntries(from handle: FileHandle, roots: [String], limits: Limits) throws -> [ZipEntry] {
        let endLength = 22
        let longestComment = Int(UInt16.max)
        let length = try handle.seekToEnd()
        let tailLength = min(length, UInt64(endLength + longestComment))
        try handle.seek(toOffset: length - tailLength)
        let tail = try readExact(from: handle, count: Int(tailLength))
        guard tail.count >= endLength else { throw InstallError.invalidBundle("missing zip EOCD") }

        var eocdOffset: Int?
        for at in stride(from: tail.count - endLength, through: 0, by: -1) {
            if u32(tail, at) == 0x0605_4b50 {
                eocdOffset = at
                break
            }
        }
        guard let endAt = eocdOffset else { throw InstallError.invalidBundle("missing zip directory") }
        let diskNumber = u16(tail, endAt + 4)
        let cdDisk = u16(tail, endAt + 6)
        let diskEntries = u16(tail, endAt + 8)
        let totalEntries = u16(tail, endAt + 10)
        let directoryLength = u32(tail, endAt + 12)
        let directoryStart = u32(tail, endAt + 16)
        guard diskNumber == 0, cdDisk == 0, diskEntries == totalEntries else {
            throw InstallError.invalidBundle("multi-disk zip unsupported")
        }
        guard totalEntries != UInt16.max, directoryLength != UInt32.max, directoryStart != UInt32.max else {
            throw InstallError.invalidBundle("zip64 unsupported")
        }
        let count = Int(totalEntries)
        guard count <= limits.entries else {
            throw InstallError.invalidBundle("entry count \(count) exceeds limit \(limits.entries)")
        }
        guard UInt64(directoryStart) + UInt64(directoryLength) <= length else {
            throw InstallError.invalidBundle("truncated central directory")
        }

        try handle.seek(toOffset: UInt64(directoryStart))
        let directory = try readExact(from: handle, count: Int(directoryLength))
        var entries: [ZipEntry] = []
        entries.reserveCapacity(count)
        var at = 0
        var totalBytes: UInt64 = 0

        for _ in 0..<count {
            guard at + 46 <= directory.count, u32(directory, at) == 0x0201_4b50 else {
                throw InstallError.invalidBundle("corrupt central directory header")
            }
            let nameLen = Int(u16(directory, at + 28))
            let extraLen = Int(u16(directory, at + 30))
            let commentLen = Int(u16(directory, at + 32))
            let afterName = at + 46 + nameLen
            let next = afterName + extraLen + commentLen
            guard next <= directory.count else { throw InstallError.invalidBundle("truncated entry header") }

            let rawName = directory.subdata(in: (at + 46)..<afterName)
            guard let text = String(data: rawName, encoding: .utf8),
                  let relativePath = roots.lazy.compactMap({ pathUnder(text, root: $0) }).first else {
                throw InstallError.invalidBundle("disallowed archive path")
            }
            let isDir = text.hasSuffix("/")
            let madeBy = u16(directory, at + 4)
            let flags = u16(directory, at + 8)
            let method = u16(directory, at + 10)
            let crc = u32(directory, at + 16)
            let compressed = UInt64(u32(directory, at + 20))
            let size = UInt64(u32(directory, at + 24))
            let mode = u32(directory, at + 38) >> 16
            let kind = mode & 0o170_000
            let plain = (madeBy >> 8) != 3 || kind == 0 || kind == (isDir ? 0o040_000 : 0o100_000)
            guard plain, (flags & 1) == 0, method == 0 || method == 8, !isDir || size == 0 else {
                throw InstallError.invalidBundle("unsupported entry flags, link, or compression")
            }
            let (nextTotal, overflow) = totalBytes.addingReportingOverflow(size)
            guard !overflow, nextTotal <= limits.bytes else {
                throw InstallError.invalidBundle("uncompressed size exceeds limit")
            }
            totalBytes = nextTotal

            entries.append(ZipEntry(
                relativePath: relativePath,
                isDirectory: isDir,
                method: method,
                crc: crc,
                compressed: compressed,
                size: size,
                localHeaderOffset: UInt64(u32(directory, at + 42)),
                rawName: rawName
            ))
            at = next
        }
        return entries
    }

    private static func writeEntry(from archive: FileHandle, entry: ZipEntry, to destination: URL) throws {
        try archive.seek(toOffset: entry.localHeaderOffset)
        let header = try readExact(from: archive, count: 30)
        guard u32(header, 0) == 0x0403_4b50 else {
            throw InstallError.invalidBundle("corrupt local header")
        }
        let localNameLen = Int(u16(header, 26))
        let localExtraLen = UInt64(u16(header, 28))
        let localName = try readExact(from: archive, count: localNameLen)
        guard localName == entry.rawName else {
            throw InstallError.invalidBundle("local/central name mismatch")
        }
        try archive.seek(toOffset: entry.localHeaderOffset + UInt64(30 + localNameLen) + localExtraLen)

        let fd = open(destination.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard fd >= 0 else { throw InstallError.invalidBundle("cannot open output file") }
        let out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? out.close() }

        let (written, crc): (UInt64, UInt32) = if entry.method == 0 {
            try copyStored(from: archive, compressed: entry.compressed, expected: entry.size, into: out)
        } else {
            try inflateDeflate(from: archive, compressed: entry.compressed, expected: entry.size, into: out)
        }
        guard written == entry.size, crc == entry.crc else {
            throw InstallError.invalidBundle("CRC or size mismatch")
        }
        try out.synchronize()
    }

    private static func copyStored(from archive: FileHandle, compressed: UInt64, expected: UInt64, into out: FileHandle) throws -> (UInt64, UInt32) {
        var remaining = compressed
        var written: UInt64 = 0
        var crc = UInt32(zlib.crc32(0, nil, 0))
        while remaining > 0 {
            let ask = Int(min(64 * 1024, remaining))
            guard let chunk = try archive.read(upToCount: ask), !chunk.isEmpty else {
                throw InstallError.invalidBundle("unexpected EOF")
            }
            remaining -= UInt64(chunk.count)
            written += UInt64(chunk.count)
            guard written <= expected else { throw InstallError.invalidBundle("entry overflow") }
            crc = updateCRC32(crc, data: chunk)
            try out.write(contentsOf: chunk)
        }
        return (written, crc)
    }

    private static func inflateDeflate(from archive: FileHandle, compressed: UInt64, expected: UInt64, into out: FileHandle) throws -> (UInt64, UInt32) {
        guard compressed > 0 else { throw InstallError.invalidBundle("empty deflate stream") }
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw InstallError.invalidBundle("zlib init failed")
        }
        defer { inflateEnd(&stream) }

        var remaining = compressed
        var written: UInt64 = 0
        var crc = UInt32(zlib.crc32(0, nil, 0))
        let chunkSize = 64 * 1024
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)
        var reachedEnd = false

        while remaining > 0 && !reachedEnd {
            let ask = Int(min(UInt64(chunkSize), remaining))
            guard let input = try archive.read(upToCount: ask), !input.isEmpty else {
                throw InstallError.invalidBundle("unexpected EOF in deflate stream")
            }
            remaining -= UInt64(input.count)
            try input.withUnsafeBytes { rawIn in
                guard let baseIn = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: baseIn)
                stream.avail_in = uInt(rawIn.count)
                while stream.avail_in > 0 && !reachedEnd {
                    var status: Int32 = Z_OK
                    var produced = 0
                    outBuffer.withUnsafeMutableBufferPointer { outPtr in
                        stream.next_out = outPtr.baseAddress
                        stream.avail_out = uInt(chunkSize)
                        status = inflate(&stream, Z_NO_FLUSH)
                        produced = chunkSize - Int(stream.avail_out)
                    }
                    if produced > 0 {
                        written += UInt64(produced)
                        guard written <= expected else { throw InstallError.invalidBundle("deflate overflow") }
                        let data = Data(outBuffer[0..<produced])
                        crc = updateCRC32(crc, data: data)
                        try out.write(contentsOf: data)
                    }
                    if status == Z_STREAM_END { reachedEnd = true; break }
                    if status != Z_OK { throw InstallError.invalidBundle("deflate stream error \(status)") }
                    while produced == chunkSize && !reachedEnd {
                        produced = 0
                        outBuffer.withUnsafeMutableBufferPointer { outPtr in
                            stream.next_out = outPtr.baseAddress
                            stream.avail_out = uInt(chunkSize)
                            status = inflate(&stream, Z_NO_FLUSH)
                            produced = chunkSize - Int(stream.avail_out)
                        }
                        if produced > 0 {
                            written += UInt64(produced)
                            guard written <= expected else { throw InstallError.invalidBundle("deflate overflow") }
                            let data = Data(outBuffer[0..<produced])
                            crc = updateCRC32(crc, data: data)
                            try out.write(contentsOf: data)
                        }
                        if status == Z_STREAM_END { reachedEnd = true; break }
                        if status != Z_OK && status != Z_BUF_ERROR { throw InstallError.invalidBundle("deflate drain error") }
                    }
                }
            }
        }
        guard reachedEnd else { throw InstallError.invalidBundle("incomplete deflate stream") }
        return (written, crc)
    }

    private static func updateCRC32(_ initial: UInt32, data: Data) -> UInt32 {
        data.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: Bytef.self).baseAddress, !raw.isEmpty else { return initial }
            return UInt32(zlib.crc32(uLong(initial), ptr, uInt(raw.count)))
        }
    }

    private static func readExact(from handle: FileHandle, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        guard let data = try handle.read(upToCount: count), data.count == count else {
            throw InstallError.invalidBundle("unexpected EOF")
        }
        return data
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    private static func fileSize(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize else {
            return nil
        }
        return Int64(size)
    }

    private static func isDirectory(_ url: URL, _ fm: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
