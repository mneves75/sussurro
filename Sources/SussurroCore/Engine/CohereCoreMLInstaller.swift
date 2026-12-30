import CoreML
import Foundation

/// Safe streaming zip archive installer for Whisper Notes Cohere Core ML v2 (`SussurroIOS` / macOS only).
/// Delegates archive verification, extraction, locking, and atomic swaps to `VerifiedArchiveInstaller`.
public enum CohereCoreMLInstaller {
    public typealias Limits = VerifiedArchiveInstaller.Limits
    public typealias InstallError = VerifiedArchiveInstaller.InstallError
    public typealias ArchivePathResolution = VerifiedArchiveInstaller.ArchivePathResolution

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

    public static let archiveLimits = Limits(entries: 128, bytes: 600 << 20)

    private static func lockKey(in root: URL) -> String {
        "\(root.standardizedFileURL.path)#\(CohereCoreMLModelStore.folderName)"
    }

    public static func isOperationInProgress(
        in root: URL = CohereCoreMLModelStore.defaultModelsRoot()
    ) async -> Bool {
        await VerifiedArchiveInstaller.isOperationInProgress(key: lockKey(in: root))
    }

    /// Whether an interrupted download still takes up space.
    public static func hasKeptDownload(in root: URL = CohereCoreMLModelStore.defaultModelsRoot()) -> Bool {
        !VerifiedArchiveInstaller.keptDownloads(folder: CohereCoreMLModelStore.folderName, in: root).isEmpty
    }

    /// Never touches an installed model: another copy of the app may just have finished installing one.
    @concurrent
    public static func discardKeptDownload(in root: URL = CohereCoreMLModelStore.defaultModelsRoot()) async throws {
        try await VerifiedArchiveInstaller.withOperationLock(key: lockKey(in: root), begin: .beginRemoval(op: 1)) {
            for file in VerifiedArchiveInstaller.keptDownloads(folder: CohereCoreMLModelStore.folderName, in: root) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    @concurrent
    public static func removeInstalled(
        in root: URL = CohereCoreMLModelStore.defaultModelsRoot()
    ) async throws {
        try await VerifiedArchiveInstaller.withOperationLock(key: lockKey(in: root), begin: .beginRemoval(op: 1)) {
            VerifiedArchiveInstaller.removeKeptDownloads(folder: CohereCoreMLModelStore.folderName, in: root)
            CohereCoreMLModelStore.removeInstalled(in: root)
        }
    }

    public static func partialURL(for release: CohereCoreMLModelStore.Release, in root: URL) -> URL {
        root.appendingPathComponent("\(release.asset).partial", isDirectory: false)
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
                try await VerifiedArchiveInstaller.downloadVerifiedArchive(
                    from: remoteURL,
                    expectedBytes: release.bytes,
                    to: partial
                )
            },
            compile: compile,
            onStage: onStage
        )
    }

    @concurrent
    @discardableResult
    public static func installLocalArchive(
        at fileURL: URL,
        release: CohereCoreMLModelStore.Release = CohereCoreMLModelStore.defaultRelease,
        root: URL = CohereCoreMLModelStore.defaultModelsRoot(),
        compile: @escaping @Sendable (URL) async throws -> URL = { try await MLModel.compileModel(at: $0) },
        onStage: (@Sendable (InstallStage) -> Void)? = nil
    ) async throws -> URL {
        let key = lockKey(in: root)
        return try await VerifiedArchiveInstaller.withOperationLock(key: key, begin: .beginLocalVerify(op: 1)) {
            let fm = FileManager.default
            try CohereCoreMLModelStore.prepareRoot(root)
            let opID = UUID().uuidString
            let partial = root.appendingPathComponent(".\(release.asset).\(opID).partial", isDirectory: false)
            let staging = stagingURL(in: root, opID: opID)
            defer {
                try? fm.removeItem(at: partial)
                try? fm.removeItem(at: staging)
            }

            onStage?(.verifying)
            let (bytes, digest) = try VerifiedArchiveInstaller.copyAndHash(
                from: fileURL,
                to: partial,
                maxBytes: min(Int64(archiveLimits.bytes), release.bytes)
            )
            try Task.checkCancellation()
            guard bytes == release.bytes else {
                throw InstallError.sizeMismatch(got: bytes, expected: release.bytes)
            }
            guard digest.lowercased() == release.sha256.lowercased() else {
                throw InstallError.checksumMismatch
            }

            let target = root.appendingPathComponent(CohereCoreMLModelStore.folderName, isDirectory: true)
            if CohereCoreMLModelStore.installed(in: target, release: release, requiresMarker: true) != nil {
                VerifiedArchiveInstaller.removeKeptDownloads(folder: CohereCoreMLModelStore.folderName, in: root)
                return target
            }

            let installed = try await unpackCompileAndPublish(
                key: key,
                release: release,
                partial: partial,
                staging: staging,
                target: target,
                root: root,
                compile: compile,
                publish: { stagingDir, targetDir in
                    try VerifiedArchiveInstaller.replaceDirectoryAtomically(
                        staging: stagingDir,
                        target: targetDir,
                        backupName: ".\(CohereCoreMLModelStore.folderName).\(opID).backup"
                    )
                },
                onStage: onStage
            )
            VerifiedArchiveInstaller.removeKeptDownloads(folder: CohereCoreMLModelStore.folderName, in: root)
            return installed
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
                try VerifiedArchiveInstaller.replaceDirectoryAtomically(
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
        let key = lockKey(in: root)
        return try await VerifiedArchiveInstaller.withOperationLock(key: key, begin: .beginDownload(op: 1)) {
            let fm = FileManager.default
            try CohereCoreMLModelStore.prepareRoot(root)
            let target = root.appendingPathComponent(CohereCoreMLModelStore.folderName, isDirectory: true)
            if CohereCoreMLModelStore.installed(in: target, release: release, requiresMarker: true) != nil {
                VerifiedArchiveInstaller.removeKeptDownloads(folder: CohereCoreMLModelStore.folderName, in: root)
                return target
            }

            let partial = VerifiedArchiveInstaller.keptDownloadURL(
                folder: CohereCoreMLModelStore.folderName, sha256: release.sha256, in: root
            )
            VerifiedArchiveInstaller.removeKeptDownloads(
                folder: CohereCoreMLModelStore.folderName, in: root, except: partial
            )
            let staging = stagingURL(in: root, opID: opID)
            defer { try? fm.removeItem(at: staging) }

            // A failed fetch decides itself whether its bytes are worth keeping for the next attempt.
            try await fetch(partial)
            defer { try? fm.removeItem(at: partial) }
            try Task.checkCancellation()

            await VerifiedArchiveInstaller.transitionLifecycle(key: key, .startVerify)
            onStage?(.verifying)
            try verify(file: partial, expectedBytes: release.bytes, expectedSHA256: release.sha256)
            preparing()

            return try await unpackCompileAndPublish(
                key: key,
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

    private static func unpackCompileAndPublish(
        key: String,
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

        await VerifiedArchiveInstaller.transitionLifecycle(key: key, .markVerifiedAndUnpack)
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
        guard packages.allSatisfy({ VerifiedArchiveInstaller.isDirectory(staging.appendingPathComponent($0.packageName, isDirectory: true), fm) }),
              CohereCoreMLModelStore.requiredFiles.allSatisfy({
                  fm.fileExists(atPath: staging.appendingPathComponent($0).path)
              }) else {
            throw InstallError.invalidBundle("missing expected packages or sidecars")
        }

        await VerifiedArchiveInstaller.transitionLifecycle(key: key, .startCompile)
        for (index, item) in packages.enumerated() {
            try Task.checkCancellation()
            onStage?(.compiling(name: item.label, index: index + 1, total: packages.count))
            let pkgURL = staging.appendingPathComponent(item.packageName, isDirectory: true)
            let compiledTemp: URL
            do {
                compiledTemp = try await compile(pkgURL)
            } catch let error as CancellationError {
                throw error
            } catch {
                throw InstallError.compileFailed(error.localizedDescription)
            }
            let dest = staging.appendingPathComponent(item.compiledName, isDirectory: true)
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: compiledTemp, to: dest)
            try? fm.removeItem(at: pkgURL)
        }

        await VerifiedArchiveInstaller.transitionLifecycle(key: key, .startPublish)
        let marker = staging.appendingPathComponent(CohereCoreMLModelStore.completeMarker, isDirectory: false)
        try Data(release.sha256.lowercased().utf8).write(to: marker, options: .atomic)
        await VerifiedArchiveInstaller.transitionLifecycle(key: key, .writeMarker)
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

    internal static func copyAndHash(
        from source: URL,
        to destination: URL,
        maxBytes: Int64 = Int64(archiveLimits.bytes)
    ) throws -> (bytes: Int64, sha256: String) {
        try VerifiedArchiveInstaller.copyAndHash(from: source, to: destination, maxBytes: maxBytes)
    }

    public static func verify(file: URL, expectedBytes: Int64, expectedSHA256: String) throws {
        try VerifiedArchiveInstaller.verify(file: file, expectedBytes: expectedBytes, expectedSHA256: expectedSHA256)
    }

    public static func sha256(file: URL) throws -> String {
        try VerifiedArchiveInstaller.sha256(file: file)
    }

    public static func unpackZip(
        archive: URL,
        destination: URL,
        roots: [String],
        optionalPrefixes: [String] = CohereCoreMLModelStore.archiveOptionalPrefixes,
        ignoredEntries: Set<String> = CohereCoreMLModelStore.archiveIgnoredEntries,
        limits: Limits = archiveLimits
    ) throws {
        try VerifiedArchiveInstaller.unpackZip(
            archive: archive,
            destination: destination,
            roots: roots,
            optionalPrefixes: optionalPrefixes,
            ignoredEntries: ignoredEntries,
            limits: limits
        )
    }

    static func resolveArchivePath(
        _ rawName: String,
        isDirectory: Bool,
        roots: [String],
        optionalPrefixes: [String] = CohereCoreMLModelStore.archiveOptionalPrefixes,
        ignoredEntries: Set<String> = CohereCoreMLModelStore.archiveIgnoredEntries
    ) -> ArchivePathResolution? {
        VerifiedArchiveInstaller.resolveArchivePath(
            rawName,
            isDirectory: isDirectory,
            roots: roots,
            optionalPrefixes: optionalPrefixes,
            ignoredEntries: ignoredEntries
        )
    }

    static func pathUnder(_ name: String, root: String) -> String? {
        VerifiedArchiveInstaller.pathUnder(name, root: root)
    }
}
