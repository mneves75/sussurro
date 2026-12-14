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

    public enum InstallStage: Equatable, Sendable {
        case downloading
        case verifying
        case unpacking
        case compiling(name: String, index: Int, total: Int)

        public func localizedDescription(portuguese: Bool) -> String {
            switch self {
            case .downloading:
                portuguese ? "Baixando pacote Core ML (~519 MB)…" : "Downloading Core ML (~519 MB)…"
            case .verifying:
                portuguese ? "Verificando SHA-256…" : "Verifying SHA-256…"
            case .unpacking:
                portuguese ? "Descompactando modelos Core ML…" : "Unpacking Core ML packages…"
            case let .compiling(name, index, total):
                portuguese ? "Compilando \(name) (\(index)/\(total))…" : "Compiling \(name) (\(index)/\(total))…"
            }
        }
    }

    private actor OperationLock {
        private var activeRoots: Set<String> = []

        func acquire(rootKey: String) throws {
            guard activeRoots.insert(rootKey).inserted else {
                throw InstallError.operationInProgress
            }
        }

        func release(rootKey: String) {
            activeRoots.remove(rootKey)
        }

        func isActive(rootKey: String) -> Bool {
            activeRoots.contains(rootKey)
        }
    }

    private static let operationLock = OperationLock()
    public static let archiveLimits = Limits(entries: 128, bytes: 600 << 20)

    public static func isOperationInProgress(
        in root: URL = CohereCoreMLModelStore.defaultModelsRoot()
    ) async -> Bool {
        await operationLock.isActive(rootKey: root.standardizedFileURL.path)
    }

    @concurrent
    public static func removeInstalled(
        in root: URL = CohereCoreMLModelStore.defaultModelsRoot()
    ) async throws {
        try await withOperationLock(root: root) {
            CohereCoreMLModelStore.removeInstalled(in: root)
        }
    }

    public static func partialURL(for release: CohereCoreMLModelStore.Release, in root: URL) -> URL {
        root.appendingPathComponent("\(release.asset).partial", isDirectory: false)
    }

    private static func partialURL(
        for release: CohereCoreMLModelStore.Release,
        in root: URL,
        opID: String
    ) -> URL {
        root.appendingPathComponent(".\(release.asset).\(opID).partial", isDirectory: false)
    }

    private static func stagingURL(in root: URL, opID: String) -> URL {
        root.appendingPathComponent(".\(CohereCoreMLModelStore.folderName).\(opID).unpacking", isDirectory: true)
    }

    @concurrent
    @discardableResult
    public static func downloadAndInstall(
        release: CohereCoreMLModelStore.Release = CohereCoreMLModelStore.defaultRelease,
        from url: URL? = nil,
        root: URL = CohereCoreMLModelStore.defaultModelsRoot(),
        compile: @escaping @Sendable (URL) async throws -> URL = { try await MLModel.compileModel(at: $0) },
        onStage: (@Sendable (InstallStage) -> Void)? = nil
    ) async throws -> URL {
        guard let remoteURL = url ?? release.downloadURL else {
            throw InstallError.missingDownloadURL
        }
        return try await install(
            release: release,
            root: root,
            fetch: { partial in
                onStage?(.downloading)
                var headRequest = URLRequest(url: remoteURL)
                headRequest.httpMethod = "HEAD"
                if let (_, headResponse) = try? await URLSession.shared.data(for: headRequest),
                   let headHTTP = headResponse as? HTTPURLResponse,
                   (200...299).contains(headHTTP.statusCode),
                   headHTTP.expectedContentLength > 0,
                   headHTTP.expectedContentLength != release.bytes {
                    throw InstallError.sizeMismatch(got: headHTTP.expectedContentLength, expected: release.bytes)
                }
                let (tempURL, response) = try await URLSession.shared.download(from: remoteURL)
                defer { try? FileManager.default.removeItem(at: tempURL) }
                if let http = response as? HTTPURLResponse {
                    if !(200...299).contains(http.statusCode) {
                        throw InstallError.badStatus(http.statusCode)
                    }
                    if http.expectedContentLength > 0, http.expectedContentLength != release.bytes {
                        throw InstallError.sizeMismatch(got: http.expectedContentLength, expected: release.bytes)
                    }
                }
                if let downloadedSize = fileSize(of: tempURL), downloadedSize != release.bytes {
                    throw InstallError.sizeMismatch(got: downloadedSize, expected: release.bytes)
                }
                let fm = FileManager.default
                try? fm.removeItem(at: partial)
                try fm.moveItem(at: tempURL, to: partial)
            },
            compile: compile,
            onStage: onStage
        )
    }

    @concurrent
    @discardableResult
    public static func installLocalArchive(
        at fileURL: URL,
        root: URL = CohereCoreMLModelStore.defaultModelsRoot(),
        compile: @escaping @Sendable (URL) async throws -> URL = { try await MLModel.compileModel(at: $0) },
        onStage: (@Sendable (InstallStage) -> Void)? = nil
    ) async throws -> URL {
        try await withOperationLock(root: root) {
            let fm = FileManager.default
            try CohereCoreMLModelStore.prepareRoot(root)
            let opID = UUID().uuidString
            let assetName = fileURL.lastPathComponent
            let partial = root.appendingPathComponent(".\(assetName).\(opID).partial", isDirectory: false)
            let staging = stagingURL(in: root, opID: opID)
            defer {
                try? fm.removeItem(at: partial)
                try? fm.removeItem(at: staging)
            }

            onStage?(.verifying)
            let (bytes, digest) = try copyAndHash(from: fileURL, to: partial)
            try Task.checkCancellation()

            let release = CohereCoreMLModelStore.Release(
                id: "local",
                asset: assetName,
                bytes: bytes,
                sha256: digest
            )
            let target = root.appendingPathComponent(CohereCoreMLModelStore.folderName, isDirectory: true)
            if CohereCoreMLModelStore.installed(in: target, release: release, requiresMarker: true) != nil {
                return target
            }

            return try await unpackCompileAndPublish(
                release: release,
                partial: partial,
                staging: staging,
                target: target,
                root: root,
                compile: compile,
                publish: { stagingDir, targetDir in
                    try replaceDirectoryAtomically(
                        staging: stagingDir,
                        target: targetDir,
                        backupName: ".\(CohereCoreMLModelStore.folderName).\(opID).backup"
                    )
                },
                onStage: onStage
            )
        }
    }

    @concurrent
    @discardableResult
    public static func install(
        release: CohereCoreMLModelStore.Release = CohereCoreMLModelStore.defaultRelease,
        root: URL = CohereCoreMLModelStore.defaultModelsRoot(),
        fetch: @escaping @Sendable (URL) async throws -> Void,
        compile: @escaping @Sendable (URL) async throws -> URL = { try await MLModel.compileModel(at: $0) },
        preparing: @escaping @Sendable () -> Void = {},
        onStage: (@Sendable (InstallStage) -> Void)? = nil
    ) async throws -> URL {
        let opID = UUID().uuidString
        return try await install(
            release: release,
            root: root,
            opID: opID,
            fetch: fetch,
            compile: compile,
            preparing: preparing,
            publish: { staging, target in
                try replaceDirectoryAtomically(
                    staging: staging,
                    target: target,
                    backupName: ".\(CohereCoreMLModelStore.folderName).\(opID).backup"
                )
            },
            onStage: onStage
        )
    }

    @concurrent
    @discardableResult
    static func install(
        release: CohereCoreMLModelStore.Release = CohereCoreMLModelStore.defaultRelease,
        root: URL = CohereCoreMLModelStore.defaultModelsRoot(),
        opID: String = UUID().uuidString,
        fetch: @escaping @Sendable (URL) async throws -> Void,
        compile: @escaping @Sendable (URL) async throws -> URL = { try await MLModel.compileModel(at: $0) },
        preparing: @escaping @Sendable () -> Void = {},
        publish: @escaping @Sendable (URL, URL) throws -> Void,
        onStage: (@Sendable (InstallStage) -> Void)? = nil
    ) async throws -> URL {
        try await withOperationLock(root: root) {
            let fm = FileManager.default
            try CohereCoreMLModelStore.prepareRoot(root)
            let target = root.appendingPathComponent(CohereCoreMLModelStore.folderName, isDirectory: true)
            if CohereCoreMLModelStore.installed(in: target, release: release, requiresMarker: true) != nil {
                return target
            }

            let partial = partialURL(for: release, in: root, opID: opID)
            let staging = stagingURL(in: root, opID: opID)
            defer {
                try? fm.removeItem(at: partial)
                try? fm.removeItem(at: staging)
            }

            try await fetch(partial)
            try Task.checkCancellation()

            onStage?(.verifying)
            try verify(file: partial, expectedBytes: release.bytes, expectedSHA256: release.sha256)
            preparing()

            return try await unpackCompileAndPublish(
                release: release,
                partial: partial,
                staging: staging,
                target: target,
                root: root,
                compile: compile,
                publish: publish,
                onStage: onStage
            )
        }
    }

    private static func withOperationLock<T: Sendable>(
        root: URL,
        _ body: @Sendable () async throws -> T
    ) async throws -> T {
        let rootKey = root.standardizedFileURL.path
        try await operationLock.acquire(rootKey: rootKey)
        do {
            let result = try await body()
            await operationLock.release(rootKey: rootKey)
            return result
        } catch {
            await operationLock.release(rootKey: rootKey)
            throw error
        }
    }

    private static func unpackCompileAndPublish(
        release: CohereCoreMLModelStore.Release,
        partial: URL,
        staging: URL,
        target: URL,
        root: URL,
        compile: @Sendable (URL) async throws -> URL,
        publish: @Sendable (URL, URL) throws -> Void,
        onStage: (@Sendable (InstallStage) -> Void)?
    ) async throws -> URL {
        let fm = FileManager.default
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        onStage?(.unpacking)
        try unpackZip(
            archive: partial,
            destination: staging,
            roots: CohereCoreMLModelStore.archiveEntries,
            optionalPrefixes: CohereCoreMLModelStore.archiveOptionalPrefixes,
            ignoredEntries: CohereCoreMLModelStore.archiveIgnoredEntries,
            limits: archiveLimits
        )
        let packages: [(packageName: String, compiledName: String, label: String)] = [
            (CohereCoreMLModelStore.encoderPackageName, release.compiledEncoderName, "CohereEncoder"),
            (CohereCoreMLModelStore.decoderPackageName, release.compiledDecoderName, "NanoDecoderStep"),
            (CohereCoreMLModelStore.crossKVPackageName, release.compiledCrossKVName, "NanoCrossKV"),
            (CohereCoreMLModelStore.boundaryPackageName, release.compiledBoundaryName, "NanoBoundary"),
        ]
        guard packages.allSatisfy({ isDirectory(staging.appendingPathComponent($0.packageName, isDirectory: true), fm) }),
              CohereCoreMLModelStore.requiredFiles.allSatisfy({
                  fm.fileExists(atPath: staging.appendingPathComponent($0).path)
              }) else {
            throw InstallError.invalidBundle("missing expected packages or sidecars")
        }

        for (index, item) in packages.enumerated() {
            try Task.checkCancellation()
            onStage?(.compiling(name: item.label, index: index + 1, total: packages.count))
            let pkgURL = staging.appendingPathComponent(item.packageName, isDirectory: true)
            try await compileAndReplace(package: pkgURL, outputName: item.compiledName, in: staging, compile: compile)
        }

        let marker = staging.appendingPathComponent(CohereCoreMLModelStore.completeMarker, isDirectory: false)
        try Data(release.sha256.lowercased().utf8).write(to: marker, options: .atomic)
        guard let staged = CohereCoreMLModelStore.installed(in: staging, release: release, requiresMarker: true),
              staged.hasTimingAssets else {
            throw InstallError.invalidBundle("compiled staging bundle failed validation")
        }

        try Task.checkCancellation()
        try? fm.removeItem(at: partial)
        try publish(staging, target)

        for legacy in CohereCoreMLModelStore.legacyFolderNames {
            try? fm.removeItem(at: root.appendingPathComponent(legacy, isDirectory: true))
        }
        return target
    }

    private static func replaceDirectoryAtomically(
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

    internal static func copyAndHash(
        from source: URL,
        to destination: URL,
        maxBytes: Int64 = Int64(archiveLimits.bytes)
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
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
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

    enum ArchivePathResolution: Equatable {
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

    public static func unpackZip(
        archive: URL,
        destination: URL,
        roots: [String],
        optionalPrefixes: [String] = CohereCoreMLModelStore.archiveOptionalPrefixes,
        ignoredEntries: Set<String> = CohereCoreMLModelStore.archiveIgnoredEntries,
        limits: Limits = archiveLimits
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

    static func resolveArchivePath(
        _ rawName: String,
        isDirectory: Bool,
        roots: [String],
        optionalPrefixes: [String] = CohereCoreMLModelStore.archiveOptionalPrefixes,
        ignoredEntries: Set<String> = CohereCoreMLModelStore.archiveIgnoredEntries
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
