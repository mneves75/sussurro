import Foundation

/// Safe streaming ZIP installer for pre-compiled Kirinki-110M + Kirinki-Edit-14M Core ML bundles.
/// Because all four `.mlmodelc` bundles inside `kirinki-110m-coreml.zip` are already compiled,
/// installation skips `MLModel.compileModel` completely (zero compile latency).
public enum KirinkiCoreMLInstaller {
    public typealias Limits = VerifiedArchiveInstaller.Limits
    public typealias InstallError = VerifiedArchiveInstaller.InstallError

    public enum InstallStage: Equatable, Sendable {
        case downloading
        case verifying
        case unpacking

        public func localizedDescription(portuguese: Bool) -> String {
            switch self {
            case .downloading:
                portuguese ? "Baixando Kirinki-110M (~74 MB)…" : "Downloading Kirinki-110M (~74 MB)…"
            case .verifying:
                portuguese ? "Verificando SHA-256…" : "Verifying SHA-256…"
            case .unpacking:
                portuguese ? "Descompactando Kirinki-110M…" : "Unpacking Kirinki-110M…"
            }
        }
    }

    public static let archiveLimits = Limits(entries: 64, bytes: 120 << 20)

    private static func lockKey(in root: URL) -> String {
        "\(root.standardizedFileURL.path)#\(KirinkiCoreMLModelStore.folderName)"
    }

    public static func isOperationInProgress(
        in root: URL = KirinkiCoreMLModelStore.defaultModelsRoot()
    ) async -> Bool {
        await VerifiedArchiveInstaller.isOperationInProgress(key: lockKey(in: root))
    }

    /// Whether an interrupted download still takes up space.
    public static func hasKeptDownload(in root: URL = KirinkiCoreMLModelStore.defaultModelsRoot()) -> Bool {
        !VerifiedArchiveInstaller.keptDownloads(folder: KirinkiCoreMLModelStore.folderName, in: root).isEmpty
    }

    /// Never touches an installed model: another copy of the app may just have finished installing one.
    @concurrent
    public static func discardKeptDownload(in root: URL = KirinkiCoreMLModelStore.defaultModelsRoot()) async throws {
        try await VerifiedArchiveInstaller.withOperationLock(key: lockKey(in: root), begin: .beginRemoval(op: 2)) {
            for file in VerifiedArchiveInstaller.keptDownloads(folder: KirinkiCoreMLModelStore.folderName, in: root) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    @concurrent
    public static func removeInstalled(
        in root: URL = KirinkiCoreMLModelStore.defaultModelsRoot()
    ) async throws {
        try await VerifiedArchiveInstaller.withOperationLock(key: lockKey(in: root), begin: .beginRemoval(op: 2)) {
            VerifiedArchiveInstaller.removeKeptDownloads(folder: KirinkiCoreMLModelStore.folderName, in: root)
            KirinkiCoreMLModelStore.removeInstalled(in: root)
        }
    }

    @concurrent
    @discardableResult
    public static func downloadAndInstall(
        release: KirinkiCoreMLModelStore.Release = KirinkiCoreMLModelStore.defaultRelease,
        from url: URL? = nil,
        root: URL = KirinkiCoreMLModelStore.defaultModelsRoot(),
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
            onStage: onStage
        )
    }

    @concurrent
    @discardableResult
    public static func installLocalArchive(
        at fileURL: URL,
        release: KirinkiCoreMLModelStore.Release = KirinkiCoreMLModelStore.defaultRelease,
        root: URL = KirinkiCoreMLModelStore.defaultModelsRoot(),
        onStage: (@Sendable (InstallStage) -> Void)? = nil
    ) async throws -> URL {
        let key = lockKey(in: root)
        return try await VerifiedArchiveInstaller.withOperationLock(key: key, begin: .beginLocalVerify(op: 2)) {
            let fm = FileManager.default
            try CohereCoreMLModelStore.prepareRoot(root)
            let opID = UUID().uuidString
            let partial = root.appendingPathComponent(".\(release.asset).\(opID).partial", isDirectory: false)
            let staging = root.appendingPathComponent(".\(KirinkiCoreMLModelStore.folderName).\(opID).unpacking", isDirectory: true)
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

            let target = root.appendingPathComponent(KirinkiCoreMLModelStore.folderName, isDirectory: true)
            if KirinkiCoreMLModelStore.installed(in: target, release: release, requiresMarker: true) != nil {
                VerifiedArchiveInstaller.removeKeptDownloads(folder: KirinkiCoreMLModelStore.folderName, in: root)
                return target
            }
            let installed = try await unpackAndPublish(
                key: key,
                release: release,
                partial: partial,
                staging: staging,
                target: target,
                opID: opID,
                onStage: onStage
            )
            VerifiedArchiveInstaller.removeKeptDownloads(folder: KirinkiCoreMLModelStore.folderName, in: root)
            return installed
        }
    }

    @concurrent
    @discardableResult
    public static func install(
        release: KirinkiCoreMLModelStore.Release = KirinkiCoreMLModelStore.defaultRelease,
        root: URL = KirinkiCoreMLModelStore.defaultModelsRoot(),
        fetch: @escaping @Sendable (URL) async throws -> Void,
        onStage: (@Sendable (InstallStage) -> Void)? = nil
    ) async throws -> URL {
        let key = lockKey(in: root)
        return try await VerifiedArchiveInstaller.withOperationLock(key: key, begin: .beginDownload(op: 2)) {
            let fm = FileManager.default
            try CohereCoreMLModelStore.prepareRoot(root)
            let opID = UUID().uuidString
            let target = root.appendingPathComponent(KirinkiCoreMLModelStore.folderName, isDirectory: true)
            if KirinkiCoreMLModelStore.installed(in: target, release: release, requiresMarker: true) != nil {
                VerifiedArchiveInstaller.removeKeptDownloads(folder: KirinkiCoreMLModelStore.folderName, in: root)
                return target
            }

            let partial = VerifiedArchiveInstaller.keptDownloadURL(
                folder: KirinkiCoreMLModelStore.folderName, sha256: release.sha256, in: root
            )
            VerifiedArchiveInstaller.removeKeptDownloads(
                folder: KirinkiCoreMLModelStore.folderName, in: root, except: partial
            )
            let staging = root.appendingPathComponent(".\(KirinkiCoreMLModelStore.folderName).\(opID).unpacking", isDirectory: true)
            defer { try? fm.removeItem(at: staging) }

            // A failed fetch decides itself whether its bytes are worth keeping for the next attempt.
            try await fetch(partial)
            defer { try? fm.removeItem(at: partial) }
            try Task.checkCancellation()

            await VerifiedArchiveInstaller.transitionLifecycle(key: key, .startVerify)
            onStage?(.verifying)
            try VerifiedArchiveInstaller.verify(file: partial, expectedBytes: release.bytes, expectedSHA256: release.sha256)

            return try await unpackAndPublish(
                key: key,
                release: release,
                partial: partial,
                staging: staging,
                target: target,
                opID: opID,
                onStage: onStage
            )
        }
    }

    private static func unpackAndPublish(
        key: String,
        release: KirinkiCoreMLModelStore.Release,
        partial: URL,
        staging: URL,
        target: URL,
        opID: String,
        onStage: (@Sendable (InstallStage) -> Void)?
    ) async throws -> URL {
        let fm = FileManager.default
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        await VerifiedArchiveInstaller.transitionLifecycle(key: key, .markVerifiedAndUnpack)
        onStage?(.unpacking)
        try VerifiedArchiveInstaller.unpackZip(
            archive: partial,
            destination: staging,
            roots: KirinkiCoreMLModelStore.archiveEntries,
            optionalPrefixes: KirinkiCoreMLModelStore.archiveOptionalPrefixes,
            limits: archiveLimits
        )

        guard KirinkiCoreMLModelStore.installed(in: staging, requiresMarker: false) != nil else {
            throw InstallError.invalidBundle("missing expected Kirinki .mlmodelc bundles or vocab")
        }

        await VerifiedArchiveInstaller.transitionLifecycle(key: key, .startPublish)
        let marker = staging.appendingPathComponent(KirinkiCoreMLModelStore.completeMarker, isDirectory: false)
        try Data(release.sha256.lowercased().utf8).write(to: marker, options: .atomic)
        await VerifiedArchiveInstaller.transitionLifecycle(key: key, .writeMarker)

        guard KirinkiCoreMLModelStore.installed(in: staging, release: release, requiresMarker: true) != nil else {
            throw InstallError.invalidBundle("staged Kirinki bundle failed validation")
        }

        try Task.checkCancellation()
        try? fm.removeItem(at: partial)
        try VerifiedArchiveInstaller.replaceDirectoryAtomically(
            staging: staging,
            target: target,
            backupName: ".\(KirinkiCoreMLModelStore.folderName).\(opID).backup"
        )
        return target
    }
}
