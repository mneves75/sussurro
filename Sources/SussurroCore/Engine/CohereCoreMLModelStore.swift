import Foundation
#if canImport(os)
import os
#endif

/// Manifest & App Group storage layout for the pre-quantized `int8` Core ML Cohere Transcribe 2.0 Nano bundle.
/// Only the host app (`SussurroIOS` / macOS CLI) downloads, unpacks, and compiles `.mlpackage` -> `.mlmodelc`.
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

        public var compiledEncoderName: String { "CohereNanoEncoder.\(sha256.prefix(16)).mlmodelc" }
        public var compiledDecoderName: String { "CohereNanoDecoder.\(sha256.prefix(16)).mlmodelc" }
    }

    public struct Installed: Equatable, Sendable {
        public let directory: URL
        public let encoder: URL
        public let decoder: URL
        public let embedTokens: URL
        public let embedScales: URL
        public let ropeCos: URL
        public let ropeSin: URL
        public let melFilters: URL
        public let tokenizer: URL
        public let metadata: URL
        public let licenses: URL

        public init(
            directory: URL,
            encoder: URL,
            decoder: URL,
            embedTokens: URL,
            embedScales: URL,
            ropeCos: URL,
            ropeSin: URL,
            melFilters: URL,
            tokenizer: URL,
            metadata: URL,
            licenses: URL
        ) {
            self.directory = directory
            self.encoder = encoder
            self.decoder = decoder
            self.embedTokens = embedTokens
            self.embedScales = embedScales
            self.ropeCos = ropeCos
            self.ropeSin = ropeSin
            self.melFilters = melFilters
            self.tokenizer = tokenizer
            self.metadata = metadata
            self.licenses = licenses
        }
    }

    public static let appGroupIdentifier = "group.dev.mneves.sussurro"
    public static let folderName = "cohere-nano-v1"
    public static let encoderPackageName = "CohereNanoEncoder.mlpackage"
    public static let decoderPackageName = "CohereNanoDecoder.mlpackage"
    public static let embedTokensName = "embed_tokens_16384x1024_i8.bin"
    public static let embedScalesName = "embed_scales_16384_f16.bin"
    public static let ropeCosName = "dec_rope_cos_256x128_f16.bin"
    public static let ropeSinName = "dec_rope_sin_256x128_f16.bin"
    public static let melFiltersName = "mel_filters_128x257_f32.bin"
    public static let tokenizerName = "tokenizer.json"
    public static let metadataName = "metadata.json"
    public static let licensesName = "LICENSES.md"
    public static let completeMarker = ".complete"

    public static let sidecarFiles = [
        embedTokensName,
        embedScalesName,
        ropeCosName,
        ropeSinName,
        melFiltersName,
    ]

    public static let requiredFiles = sidecarFiles + [
        tokenizerName,
        metadataName,
        licensesName,
    ]

    public static let archiveEntries = [
        encoderPackageName,
        decoderPackageName,
    ] + requiredFiles

    /// Default release descriptor; override `downloadURL` via `SUSSURRO_COHERE_COREML_URL` or user settings.
    public static let defaultRelease = Release(
        id: "cohere-nano-coreml-v1",
        asset: "CohereTranscribe2Nano-v1-int8.zip",
        bytes: 417_967_250,
        sha256: "4bfe3d3d008bb4637cd9124ebf4f4c1548b7bc7c7a83ed23cf5c557ac170ca76",
        downloadURL: nil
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
        release: Release = defaultRelease,
        requiresMarker: Bool = overrideDirectory == nil
    ) -> Installed? {
        let fm = FileManager.default
        if requiresMarker {
            guard let marker = try? String(
                contentsOf: directory.appendingPathComponent(completeMarker),
                encoding: .utf8
            ), marker.trimmingCharacters(in: .whitespacesAndNewlines) == release.sha256 else {
                return nil
            }
        }
        guard let encoder = resolveCompiled(
            pinned: release.compiledEncoderName,
            fallback: "CohereNanoEncoder.mlmodelc",
            in: directory,
            allowFallback: !requiresMarker,
            fm: fm
        ),
        let decoder = resolveCompiled(
            pinned: release.compiledDecoderName,
            fallback: "CohereNanoDecoder.mlmodelc",
            in: directory,
            allowFallback: !requiresMarker,
            fm: fm
        ) else {
            return nil
        }
        for name in requiredFiles {
            guard isRegularFile(directory.appendingPathComponent(name), fm) else {
                return nil
            }
        }
        return Installed(
            directory: directory,
            encoder: encoder,
            decoder: decoder,
            embedTokens: directory.appendingPathComponent(embedTokensName),
            embedScales: directory.appendingPathComponent(embedScalesName),
            ropeCos: directory.appendingPathComponent(ropeCosName),
            ropeSin: directory.appendingPathComponent(ropeSinName),
            melFilters: directory.appendingPathComponent(melFiltersName),
            tokenizer: directory.appendingPathComponent(tokenizerName),
            metadata: directory.appendingPathComponent(metadataName),
            licenses: directory.appendingPathComponent(licensesName)
        )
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
