import Foundation
#if canImport(os)
import os
#endif

/// Manifest & App Group storage layout for the pre-quantized `int8` Core ML Cohere Transcribe 2.0 Nano bundle
/// converted by Whisper Notes (`WhisperNotesHQ/cohere-transcribe-2-nano-coreml`, Apache 2.0).
/// Only the host app (`SussurroIOS` / macOS app) downloads, unpacks, and compiles `.mlpackage` -> `.mlmodelc`.
/// Extensions (`SussurroKeyboard`) load only pre-compiled `.mlmodelc` bundles guarded by `.complete`.
public enum CohereCoreMLModelStore {
    public struct Release: Equatable, Sendable {
        public let id: String
        public let asset: String
        public let bytes: Int64
        public let sha256: String
        public let downloadURL: URL?

        public init(
            id: String,
            asset: String,
            bytes: Int64,
            sha256: String,
            downloadURL: URL? = nil
        ) {
            self.id = id
            self.asset = asset
            self.bytes = bytes
            self.sha256 = sha256
            self.downloadURL = downloadURL
        }

        private var tag: String { String(sha256.prefix(16)).lowercased() }

        public var compiledEncoderName: String { "CohereEncoder.\(tag).mlmodelc" }
        public var compiledCrossKVName: String { "NanoCrossKV.\(tag).mlmodelc" }
        public var compiledDecoderName: String { "NanoDecoderStep.\(tag).mlmodelc" }
        public var compiledBoundaryName: String { "NanoBoundary.\(tag).mlmodelc" }
    }

    public struct Installed: Equatable, Sendable {
        public let directory: URL
        public let encoder: URL
        public let crossKV: URL
        public let decoder: URL
        public let boundary: URL?
        public let ctcWeights: URL?
        public let config: URL
        public let ctcVocab: URL?
        public let melFilters: URL
        public let tokenizer: URL
        public let license: URL?
        public let notice: URL?
        public let marker: String?

        public var hasTimingAssets: Bool {
            boundary != nil && ctcWeights != nil && ctcVocab != nil
        }

        public init(
            directory: URL,
            encoder: URL,
            crossKV: URL,
            decoder: URL,
            boundary: URL? = nil,
            ctcWeights: URL? = nil,
            config: URL,
            ctcVocab: URL? = nil,
            melFilters: URL,
            tokenizer: URL,
            license: URL? = nil,
            notice: URL? = nil,
            marker: String? = nil
        ) {
            self.directory = directory
            self.encoder = encoder
            self.crossKV = crossKV
            self.decoder = decoder
            self.boundary = boundary
            self.ctcWeights = ctcWeights
            self.config = config
            self.ctcVocab = ctcVocab
            self.melFilters = melFilters
            self.tokenizer = tokenizer
            self.license = license
            self.notice = notice
            self.marker = marker
        }
    }

    public static let appGroupIdentifier = "group.dev.mneves.sussurro"
    public static let folderName = "cohere-nano-coreml-v2"
    public static let legacyFolderNames = ["cohere-nano-v1"]

    public static let encoderPackageName = "CohereEncoder.mlpackage"
    public static let crossKVPackageName = "NanoCrossKV.mlpackage"
    public static let decoderPackageName = "NanoDecoderStep.mlpackage"
    public static let boundaryPackageName = "NanoBoundary.mlpackage"

    public static let ctcWeightsName = "NanoCTC.bf16"
    public static let configName = "cohere_v2.json"
    public static let ctcVocabName = "ctc_vocab.json"
    public static let melFiltersName = "mel_filters.bin"
    public static let tokenizerName = "tokenizer.json"

    public static let licenseName = "LICENSE"
    public static let noticeName = "NOTICE"
    public static let modelManifestName = "MODEL.json"
    public static let readmeName = "README.md"
    public static let checksumsName = "SHA256SUMS"
    public static let completeMarker = ".complete"

    /// Compiled largest-first to minimize peak staging disk footprint during installation.
    public static let requiredPackageNames = [
        encoderPackageName,
        decoderPackageName,
        crossKVPackageName,
        boundaryPackageName,
    ]

    public static let coreRequiredFiles = [
        configName,
        melFiltersName,
        tokenizerName,
    ]

    public static let requiredFiles = [
        ctcWeightsName,
        configName,
        ctcVocabName,
        melFiltersName,
        tokenizerName,
    ]

    public static let optionalFiles = [
        licenseName,
        noticeName,
        modelManifestName,
        readmeName,
        checksumsName,
    ]

    public static let archiveEntries = requiredPackageNames + requiredFiles + optionalFiles

    public static let archiveOptionalPrefixes = [
        "cohere-transcribe-2-nano-coreml/model/",
        "cohere-transcribe-2-nano-coreml/",
        "model/",
    ]

    public static let archiveIgnoredEntries: Set<String> = ["verify.py"]

    public static let hfRevision = "212777cb7025541cf20a715c95cfd022e6ad11d1"
    public static let defaultDownloadURL = URL(
        string: "https://huggingface.co/whispernotes/cohere-transcribe-2-nano-coreml/resolve/212777cb7025541cf20a715c95cfd022e6ad11d1/cohere-transcribe-2-nano-coreml.zip"
    )!

    /// Default release descriptor pinned to WhisperNotesHQ/cohere-transcribe-2-nano-coreml.
    public static let defaultRelease = Release(
        id: "whispernotes-cohere-transcribe-2-nano-coreml-v2",
        asset: "cohere-transcribe-2-nano-coreml.zip",
        bytes: 518_807_947,
        sha256: "978146f4df1c52f6ea76775f37abbeb07a6067a3c899604d73b495ec64ad60cd",
        downloadURL: defaultDownloadURL
    )

    /// Minimum physical device RAM (7 GB, covering 8 GB+ iPhones/iPads) for in-keyboard ANE Cohere loading.
    public static let minimumKeyboardPhysicalMemoryBytes: UInt64 = 7_000_000_000
    public static let minimumAppAvailableMemoryBytes: UInt64 = 550_000_000

    public static var overrideDirectory: URL? {
        if let env = ProcessInfo.processInfo.environment["SUSSURRO_COHERE_COREML_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        return nil
    }

    public static var isUsingOverrideDirectory: Bool {
        overrideDirectory != nil
    }

    public static func defaultModelsRoot(appGroupID: String = appGroupIdentifier) -> URL {
        #if os(iOS)
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return container.appendingPathComponent("Models", isDirectory: true)
        }
        #endif
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("Sussurro/Models", isDirectory: true)
    }

    public static func defaultDirectory(appGroupID: String = appGroupIdentifier) -> URL {
        overrideDirectory ?? defaultModelsRoot(appGroupID: appGroupID).appendingPathComponent(folderName, isDirectory: true)
    }

    public static func prepareRoot(_ root: URL) throws {
        var folder = root
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    public static func isKeyboardEligible(
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> Bool {
        physicalMemory >= minimumKeyboardPhysicalMemoryBytes
    }

    public static func hasRoomToLoadInApp(availableMemory: UInt64 = currentAvailableMemory()) -> Bool {
        availableMemory >= minimumAppAvailableMemoryBytes
    }

    public static func currentAvailableMemory() -> UInt64 {
        #if os(iOS)
        return UInt64(os_proc_available_memory())
        #else
        return ProcessInfo.processInfo.physicalMemory
        #endif
    }

    public static func installed(
        in directory: URL = defaultDirectory(),
        release: Release? = nil,
        requiresMarker: Bool = overrideDirectory == nil
    ) -> Installed? {
        let fm = FileManager.default
        let resolvedMarker: String?
        let resolvedTag: String?
        if requiresMarker {
            guard let rawMarker = try? String(
                contentsOf: directory.appendingPathComponent(completeMarker),
                encoding: .utf8
            ) else {
                return nil
            }
            let marker = rawMarker.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard isValidSHA256Hex(marker) else {
                return nil
            }
            if let release, marker != release.sha256.lowercased() {
                return nil
            }
            resolvedMarker = marker
            resolvedTag = String(marker.prefix(16))
        } else if let release {
            resolvedMarker = nil
            resolvedTag = String(release.sha256.prefix(16)).lowercased()
        } else if let rawMarker = try? String(
            contentsOf: directory.appendingPathComponent(completeMarker),
            encoding: .utf8
        ) {
            let marker = rawMarker.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            resolvedMarker = isValidSHA256Hex(marker) ? marker : nil
            resolvedTag = resolvedMarker.map { String($0.prefix(16)) }
        } else {
            resolvedMarker = nil
            resolvedTag = nil
        }

        let allowFallback = !requiresMarker
        func compiledURL(_ baseName: String) -> URL? {
            let pinnedName = resolvedTag.map { "\(baseName).\($0).mlmodelc" } ?? "\(baseName).mlmodelc"
            return resolveCompiled(
                pinned: pinnedName,
                fallback: "\(baseName).mlmodelc",
                in: directory,
                allowFallback: allowFallback,
                fm: fm
            )
        }

        guard let encoder = compiledURL("CohereEncoder"),
              let crossKV = compiledURL("NanoCrossKV"),
              let decoder = compiledURL("NanoDecoderStep") else {
            return nil
        }
        for name in coreRequiredFiles {
            guard isRegularFile(directory.appendingPathComponent(name), fm) else {
                return nil
            }
        }
        let boundaryURL = compiledURL("NanoBoundary")
        let ctcWeightsURL = directory.appendingPathComponent(ctcWeightsName)
        let ctcVocabURL = directory.appendingPathComponent(ctcVocabName)
        let licenseURL = directory.appendingPathComponent(licenseName)
        let noticeURL = directory.appendingPathComponent(noticeName)
        return Installed(
            directory: directory,
            encoder: encoder,
            crossKV: crossKV,
            decoder: decoder,
            boundary: boundaryURL,
            ctcWeights: isRegularFile(ctcWeightsURL, fm) ? ctcWeightsURL : nil,
            config: directory.appendingPathComponent(configName),
            ctcVocab: isRegularFile(ctcVocabURL, fm) ? ctcVocabURL : nil,
            melFilters: directory.appendingPathComponent(melFiltersName),
            tokenizer: directory.appendingPathComponent(tokenizerName),
            license: isRegularFile(licenseURL, fm) ? licenseURL : nil,
            notice: isRegularFile(noticeURL, fm) ? noticeURL : nil,
            marker: resolvedMarker
        )
    }

    public static func inspectModelFolder(
        in directory: URL = defaultDirectory(),
        requiresMarker: Bool = overrideDirectory == nil
    ) -> ModelFolderStatus {
        let fm = FileManager.default
        let installedBundle = installed(in: directory, requiresMarker: requiresMarker)
        let isInstalled = installedBundle != nil
        var missing: [String] = []
        if !isInstalled {
            for pkg in requiredPackageNames {
                let base = pkg.replacingOccurrences(of: ".mlpackage", with: "")
                let hasCompiled = (try? fm.contentsOfDirectory(atPath: directory.path))?.contains {
                    $0.hasPrefix(base) && $0.hasSuffix(".mlmodelc")
                } ?? false
                if !hasCompiled {
                    missing.append("\(base).mlmodelc")
                }
            }
            for file in requiredFiles where !isRegularFile(directory.appendingPathComponent(file), fm) {
                missing.append(file)
            }
        }
        return ModelFolderStatus(
            folderURL: directory,
            hasRequiredWeights: isInstalled,
            hasNeuralEngineEncoder: true,
            missingFiles: missing,
            hasWordTimestamps: installedBundle?.hasTimingAssets ?? true,
            bundleKind: .coreMLNano,
            hasPreQuantizedDecoder: true
        )
    }

    public static func removeInstalled(in root: URL = defaultModelsRoot()) {
        let fm = FileManager.default
        // Never remove `SUSSURRO_COHERE_COREML_DIR` overrides: only app-managed folders under `root`.
        for name in [folderName] + legacyFolderNames {
            try? fm.removeItem(at: root.appendingPathComponent(name, isDirectory: true))
        }
    }

    private static func isValidSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 48...57, 97...102: true
            default: false
            }
        }
    }

    private static func resolveCompiled(
        pinned: String,
        fallback: String,
        in directory: URL,
        allowFallback: Bool,
        fm: FileManager
    ) -> URL? {
        let pinnedURL = directory.appendingPathComponent(pinned, isDirectory: true)
        if isDirectory(pinnedURL, fm) {
            return pinnedURL
        }
        if allowFallback {
            let fallbackURL = directory.appendingPathComponent(fallback, isDirectory: true)
            if isDirectory(fallbackURL, fm) {
                return fallbackURL
            }
        }
        return nil
    }

    private static func isDirectory(_ url: URL, _ fm: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func isRegularFile(_ url: URL, _ fm: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
    }
}
