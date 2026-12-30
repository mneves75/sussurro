import CryptoKit
import Foundation
import Synchronization
import zlib

/// Shared strict, bounded archive installer utilities used by both `CohereCoreMLInstaller`
/// and `KirinkiCoreMLInstaller` (no shell-out, iOS extension-safe, atomic staging swap).
public enum VerifiedArchiveInstaller {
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
        case operationInProgress
        case badStatus(Int)
        case sizeMismatch(got: Int64, expected: Int64)
        case checksumMismatch
        case invalidBundle(String)
        case compileFailed(String)

        public func localizedDescription(portuguese: Bool) -> String {
            switch self {
            case .missingDownloadURL:
                portuguese ? "Nenhuma URL de modelo Core ML configurada." : "No Core ML model URL configured."
            case .operationInProgress:
                portuguese
                    ? "Já existe uma instalação ou remoção do modelo Core ML em andamento."
                    : "A Core ML model install or removal is already in progress."
            case let .badStatus(status):
                portuguese ? "Falha ao baixar o modelo (HTTP \(status))." : "Model download failed with HTTP \(status)."
            case let .sizeMismatch(got, expected):
                portuguese
                    ? "Tamanho inesperado no download: \(got) bytes (esperado \(expected))."
                    : "Downloaded \(got) bytes, expected \(expected)."
            case .checksumMismatch:
                portuguese
                    ? "Falha na verificação SHA-256 do modelo baixado."
                    : "Downloaded model SHA-256 checksum mismatch."
            case let .invalidBundle(reason):
                portuguese ? "Pacote Core ML inválido: \(reason)." : "Invalid Core ML bundle: \(reason)."
            case let .compileFailed(message):
                portuguese
                    ? "Não foi possível compilar o modelo Core ML: \(message)."
                    : "Could not compile Core ML model: \(message)."
            }
        }

        public var errorDescription: String? {
            let isPT = Locale.preferredLanguages.first?.lowercased().hasPrefix("pt") == true
            return localizedDescription(portuguese: isPT)
        }
    }

    public enum ArchivePathResolution: Equatable, Sendable {
        case extract(String)
        case skip
    }

    private struct ZipEntry {
        let relativePath: String?
        let isDirectory: Bool
        let method: UInt16
        let crc: UInt32
        let compressed: UInt64
        let size: UInt64
        let localHeaderOffset: UInt64
        let rawName: Data
    }

    private actor OperationLock {
        private var activeRoots: Set<String> = []
        private var lifecycles: [String: ModelInstallLifecycleMachine] = [:]

        func acquire(rootKey: String, begin: ModelInstallLifecycleMachine.Event) throws {
            guard activeRoots.insert(rootKey).inserted else {
                throw InstallError.operationInProgress
            }
            var machine = lifecycles[rootKey] ?? ModelInstallLifecycleMachine()
            if !machine.apply(begin) {
                activeRoots.remove(rootKey)
                throw InstallError.operationInProgress
            }
            lifecycles[rootKey] = machine
        }

        func transition(rootKey: String, _ event: ModelInstallLifecycleMachine.Event) {
            guard var machine = lifecycles[rootKey] else { return }
            machine.apply(event)
            lifecycles[rootKey] = machine
        }

        func release(rootKey: String) {
            if var machine = lifecycles[rootKey] {
                _ = machine.apply(.finish)
                lifecycles[rootKey] = machine
            }
            activeRoots.remove(rootKey)
        }

        func isActive(rootKey: String) -> Bool {
            activeRoots.contains(rootKey)
        }
    }

    private static let operationLock = OperationLock()

    public static func isOperationInProgress(key: String) async -> Bool {
        await operationLock.isActive(rootKey: key)
    }

    public static func transitionLifecycle(key: String, _ event: ModelInstallLifecycleMachine.Event) async {
        await operationLock.transition(rootKey: key, event)
    }

    public static func withOperationLock<T: Sendable>(
        key: String,
        begin: ModelInstallLifecycleMachine.Event = .beginDownload(op: 1),
        _ body: @Sendable () async throws -> T
    ) async throws -> T {
        try await operationLock.acquire(rootKey: key, begin: begin)
        do {
            let result = try await body()
            await operationLock.release(rootKey: key)
            return result
        } catch {
            await operationLock.release(rootKey: key)
            throw error
        }
    }

    private final class BoundedHTTPSDownloadDelegate: NSObject, URLSessionDownloadDelegate, Sendable {
        struct State: Sendable {
            var rejectedRedirect = false
            var sizeMismatchGot: Int64?
        }

        let expectedBytes: Int64
        let state = Mutex(State())

        init(expectedBytes: Int64) {
            self.expectedBytes = expectedBytes
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            guard request.url?.scheme?.lowercased() == "https",
                  request.url?.host?.isEmpty == false else {
                state.withLock { $0.rejectedRedirect = true }
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            if totalBytesExpectedToWrite > 0 && totalBytesExpectedToWrite != expectedBytes {
                state.withLock { $0.sizeMismatchGot = totalBytesExpectedToWrite }
                downloadTask.cancel()
                return
            }
            if totalBytesWritten > expectedBytes {
                state.withLock { $0.sizeMismatchGot = totalBytesWritten }
                downloadTask.cancel()
            }
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {}
    }

    public static func downloadVerifiedArchive(
        from remoteURL: URL,
        expectedBytes: Int64,
        to partial: URL
    ) async throws {
        guard remoteURL.scheme?.lowercased() == "https", remoteURL.host?.isEmpty == false else {
            throw InstallError.invalidBundle("download URL must use HTTPS")
        }
        let delegate = BoundedHTTPSDownloadDelegate(expectedBytes: expectedBytes)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var headRequest = URLRequest(url: remoteURL)
        headRequest.httpMethod = "HEAD"
        if let (_, headResponse) = try? await session.data(for: headRequest),
           let headHTTP = headResponse as? HTTPURLResponse {
            if delegate.state.withLock({ $0.rejectedRedirect }) {
                throw InstallError.invalidBundle("download redirected to non-HTTPS URL")
            }
            if (200...299).contains(headHTTP.statusCode),
               headHTTP.expectedContentLength > 0,
               headHTTP.expectedContentLength != expectedBytes {
                throw InstallError.sizeMismatch(got: headHTTP.expectedContentLength, expected: expectedBytes)
            }
        }
        if delegate.state.withLock({ $0.rejectedRedirect }) {
            throw InstallError.invalidBundle("download redirected to non-HTTPS URL")
        }

        let tempURL: URL
        let response: URLResponse
        do {
            (tempURL, response) = try await session.download(from: remoteURL, delegate: delegate)
        } catch {
            let snapshot = delegate.state.withLock { $0 }
            if snapshot.rejectedRedirect {
                throw InstallError.invalidBundle("download redirected to non-HTTPS URL")
            }
            if let got = snapshot.sizeMismatchGot {
                throw InstallError.sizeMismatch(got: got, expected: expectedBytes)
            }
            throw error
        }
        defer { try? FileManager.default.removeItem(at: tempURL) }
        if delegate.state.withLock({ $0.rejectedRedirect }) {
            throw InstallError.invalidBundle("download redirected to non-HTTPS URL")
        }
        if let got = delegate.state.withLock({ $0.sizeMismatchGot }) {
            throw InstallError.sizeMismatch(got: got, expected: expectedBytes)
        }
        if response.url?.scheme?.lowercased() != "https" {
            throw InstallError.invalidBundle("download resolved to non-HTTPS URL")
        }
        if let http = response as? HTTPURLResponse {
            if !(200...299).contains(http.statusCode) {
                throw InstallError.badStatus(http.statusCode)
            }
            if http.expectedContentLength > 0, http.expectedContentLength != expectedBytes {
                throw InstallError.sizeMismatch(got: http.expectedContentLength, expected: expectedBytes)
            }
        }
        if let downloadedSize = fileSize(of: tempURL), downloadedSize != expectedBytes {
            throw InstallError.sizeMismatch(got: downloadedSize, expected: expectedBytes)
        }
        let fm = FileManager.default
        try? fm.removeItem(at: partial)
        try fm.moveItem(at: tempURL, to: partial)
    }

    public static func replaceDirectoryAtomically(
        staging: URL,
        target: URL,
        backupName: String
    ) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(
                target,
                withItemAt: staging,
                backupItemName: backupName,
                options: []
            )
        } else {
            try fm.moveItem(at: staging, to: target)
        }
    }

    public static func copyAndHash(
        from source: URL,
        to destination: URL,
        maxBytes: Int64
    ) throws -> (bytes: Int64, sha256: String) {
        if let sourceSize = fileSize(of: source), sourceSize > maxBytes {
            throw InstallError.invalidBundle("archive size exceeds limit")
        }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }

        let fd = open(destination.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard fd >= 0 else {
            throw InstallError.invalidBundle("cannot create local archive staging copy")
        }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? output.close() }

        var hasher = SHA256()
        var totalBytes: Int64 = 0
        while let chunk = try readChunk(from: input, upTo: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            let chunkBytes = Int64(chunk.count)
            guard chunkBytes <= maxBytes - totalBytes else {
                throw InstallError.invalidBundle("archive size exceeds limit")
            }
            hasher.update(data: chunk)
            try output.write(contentsOf: chunk)
            totalBytes += chunkBytes
        }
        try output.synchronize()
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (totalBytes, digest)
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
        while let chunk = try readChunk(from: handle, upTo: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// `FileHandle` autoreleases what it reads. Without a pool here, a read loop keeps the whole file in memory.
    private static func readChunk(from handle: FileHandle, upTo count: Int) throws -> Data? {
        try autoreleasepool { try handle.read(upToCount: count) }
    }

    public static func isDirectory(_ url: URL, _ fm: FileManager = .default) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    public static func fileSize(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize else {
            return nil
        }
        return Int64(size)
    }

    public static func unpackZip(
        archive: URL,
        destination: URL,
        roots: [String],
        optionalPrefixes: [String],
        ignoredEntries: Set<String> = [],
        limits: Limits
    ) throws {
        let handle = try FileHandle(forReadingFrom: archive)
        defer { try? handle.close() }
        let entries = try readEntries(
            from: handle,
            roots: roots,
            optionalPrefixes: optionalPrefixes,
            ignoredEntries: ignoredEntries,
            limits: limits
        )
        let fm = FileManager.default
        for entry in entries {
            guard let relativePath = entry.relativePath else { continue }
            let target = destination.appendingPathComponent(relativePath, isDirectory: entry.isDirectory)
            if entry.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writeEntry(from: handle, entry: entry, to: target)
        }
    }

    public static func resolveArchivePath(
        _ rawName: String,
        isDirectory: Bool,
        roots: [String],
        optionalPrefixes: [String],
        ignoredEntries: Set<String> = []
    ) -> ArchivePathResolution? {
        if rawName.isEmpty || rawName.hasPrefix("/") || rawName.contains("\\") || rawName.contains("\0") || rawName.contains(":") {
            return nil
        }
        let rawTrimmed = isDirectory && rawName.hasSuffix("/") ? String(rawName.dropLast()) : rawName
        let rawParts = rawTrimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard !rawParts.isEmpty else { return nil }
        for part in rawParts {
            if part.isEmpty || part == "." || part == ".." {
                return nil
            }
        }

        let orderedPrefixes = optionalPrefixes.sorted { $0.count > $1.count }
        for prefix in orderedPrefixes {
            let bare = prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix
            if rawTrimmed == bare {
                return isDirectory ? .skip : nil
            }
        }

        var stripped = rawName
        for prefix in orderedPrefixes {
            let normalizedPrefix = prefix.hasSuffix("/") ? prefix : "\(prefix)/"
            if rawName.hasPrefix(normalizedPrefix) {
                stripped = String(rawName.dropFirst(normalizedPrefix.count))
                break
            }
        }

        let strippedTrimmed = isDirectory && stripped.hasSuffix("/") ? String(stripped.dropLast()) : stripped
        if !isDirectory && ignoredEntries.contains(strippedTrimmed) {
            return .skip
        }

        guard let clean = roots.lazy.compactMap({ pathUnder(stripped, root: $0) }).first else {
            return nil
        }
        return .extract(clean)
    }

    public static func pathUnder(_ name: String, root: String) -> String? {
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

    private static func readEntries(
        from handle: FileHandle,
        roots: [String],
        optionalPrefixes: [String],
        ignoredEntries: Set<String>,
        limits: Limits
    ) throws -> [ZipEntry] {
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
            guard let text = String(data: rawName, encoding: .utf8) else {
                throw InstallError.invalidBundle("disallowed archive path")
            }
            let isDir = text.hasSuffix("/")
            guard let resolution = resolveArchivePath(
                text,
                isDirectory: isDir,
                roots: roots,
                optionalPrefixes: optionalPrefixes,
                ignoredEntries: ignoredEntries
            ) else {
                throw InstallError.invalidBundle("disallowed archive path")
            }
            let relativePath: String? = switch resolution {
            case let .extract(path): path
            case .skip: nil
            }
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
            guard let chunk = try readChunk(from: archive, upTo: ask), !chunk.isEmpty else {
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
            guard let input = try readChunk(from: archive, upTo: ask), !input.isEmpty else {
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
}
