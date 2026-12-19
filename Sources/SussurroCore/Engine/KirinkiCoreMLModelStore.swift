import Foundation
#if canImport(os)
import os
#endif

/// Manifest and storage layout for the pre-compiled Feanor Labs Kirinki-110M + Kirinki-Edit-14M
/// English-only Core ML bundle (~74.15 MB ZIP / ~79.87 MB unpacked).
///
/// Licenses:
/// - `Kirinki-110M` (`Preprocessor.mlmodelc`, `Decoder.mlmodelc`, `JointDecision.mlmodelc`,
///   `parakeet_vocab.json`): CC BY 4.0 (derived from `nvidia/parakeet-tdt_ctc-110m`).
/// - `Kirinki-Edit-14M` (`KirinkiEdit.mlmodelc`, `kirinki_edit_vocab.txt`, `kirinki_edit_config.json`):
///   Apache 2.0 (derived from `google/electra-small-discriminator`).
public enum KirinkiCoreMLModelStore {
    public struct Release: Equatable, Sendable {
        public let id: String
        public let asset: String
        public let bytes: Int64
        public let sha256: String
        public let downloadURL: URL?

        public init(id: String, asset: String, bytes: Int64, sha256: String, downloadURL: URL? = nil) {
            self.id = id
            self.asset = asset
            self.bytes = bytes
            self.sha256 = sha256
            self.downloadURL = downloadURL
        }
    }

    public struct Installed: Equatable, Sendable {
        public let directory: URL
        public let preprocessor: URL
        public let decoder: URL
        public let joint: URL
        public let parakeetVocab: URL
        public let editModel: URL?
        public let editVocab: URL?
        public let editConfig: URL?
        public let manifest: URL?
        public let marker: String?

        public var hasEditModel: Bool {
            editModel != nil && editVocab != nil
        }

        public init(
            directory: URL,
            preprocessor: URL,
            decoder: URL,
            joint: URL,
            parakeetVocab: URL,
            editModel: URL? = nil,
            editVocab: URL? = nil,
            editConfig: URL? = nil,
            manifest: URL? = nil,
            marker: String? = nil
        ) {
            self.directory = directory
            self.preprocessor = preprocessor
            self.decoder = decoder
            self.joint = joint
            self.parakeetVocab = parakeetVocab
            self.editModel = editModel
            self.editVocab = editVocab
            self.editConfig = editConfig
            self.manifest = manifest
            self.marker = marker
        }
    }

    public static let folderName = "kirinki-110m-coreml"
    public static let preprocessorName = "Preprocessor.mlmodelc"
    public static let decoderName = "Decoder.mlmodelc"
    public static let jointName = "JointDecision.mlmodelc"
    public static let parakeetVocabName = "parakeet_vocab.json"
    public static let editModelName = "KirinkiEdit.mlmodelc"
    public static let editVocabName = "kirinki_edit_vocab.txt"
    public static let editConfigName = "kirinki_edit_config.json"
    public static let manifestName = "manifest.json"
    public static let completeMarker = ".complete"

    public static let requiredBundles = [preprocessorName, decoderName, jointName]
    public static let requiredFiles = [parakeetVocabName]
    public static let optionalBundles = [editModelName]
    public static let optionalFiles = [editVocabName, editConfigName, manifestName]
    public static let archiveEntries = requiredBundles + optionalBundles + requiredFiles + optionalFiles
    public static let archiveOptionalPrefixes = ["coreml/", "kirinki-110m-coreml/coreml/", "kirinki-110m-coreml/"]

    public static let hfRevision = "88389c943868e346a8588d456ee0163779a4be43"
    public static let defaultDownloadURL = URL(
        string: "https://huggingface.co/FeanorLabs/Kirinki-110M/resolve/88389c943868e346a8588d456ee0163779a4be43/kirinki-110m-coreml.zip"
    )!

    public static let defaultRelease = Release(
        id: "feanorlabs-kirinki-110m-coreml-v1",
        asset: "kirinki-110m-coreml.zip",
        bytes: 77_756_697,
        sha256: "4e2fbc0dd3acbc2b71c68f467099b5b3ab5d5f74ab2acbb04663eacf9e818ea1",
        downloadURL: defaultDownloadURL
    )

    /// 4 GB+ iPhones (including 4–6 GB devices) can run Kirinki inside the keyboard extension (~27.3 MB peak `phys_footprint`).
    public static let minimumKeyboardPhysicalMemoryBytes: UInt64 = 3_500_000_000
    public static let minimumAppAvailableMemoryBytes: UInt64 = 120_000_000

    public static var overrideDirectory: URL? {
        if let env = ProcessInfo.processInfo.environment["SUSSURRO_KIRINKI_COREML_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        return nil
    }

    public static var isUsingOverrideDirectory: Bool {
        overrideDirectory != nil
    }

    public static func defaultModelsRoot(appGroupID: String = CohereCoreMLModelStore.appGroupIdentifier) -> URL {
        CohereCoreMLModelStore.defaultModelsRoot(appGroupID: appGroupID)
    }

    public static func defaultDirectory(appGroupID: String = CohereCoreMLModelStore.appGroupIdentifier) -> URL {
        overrideDirectory ?? defaultModelsRoot(appGroupID: appGroupID).appendingPathComponent(folderName, isDirectory: true)
    }

    public static func isKeyboardEligible(
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> Bool {
        physicalMemory >= minimumKeyboardPhysicalMemoryBytes
    }

    public static func hasRoomToLoadInApp(availableMemory: UInt64 = CohereCoreMLModelStore.currentAvailableMemory()) -> Bool {
        availableMemory >= minimumAppAvailableMemoryBytes
    }

    public static func installed(
        in directory: URL = defaultDirectory(),
        release: Release? = nil,
        requiresMarker: Bool = overrideDirectory == nil
    ) -> Installed? {
        let fm = FileManager.default
        let resolvedMarker: String?
        if requiresMarker {
            guard let raw = try? String(
                contentsOf: directory.appendingPathComponent(completeMarker),
                encoding: .utf8
            ) else {
                return nil
            }
            let marker = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard isValidSHA256Hex(marker) else { return nil }
            if let release, marker != release.sha256.lowercased() {
                return nil
            }
            resolvedMarker = marker
        } else {
            resolvedMarker = try? String(
                contentsOf: directory.appendingPathComponent(completeMarker),
                encoding: .utf8
            ).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }

        let preprocessor = directory.appendingPathComponent(preprocessorName, isDirectory: true)
        let decoder = directory.appendingPathComponent(decoderName, isDirectory: true)
        let joint = directory.appendingPathComponent(jointName, isDirectory: true)
        let vocab = directory.appendingPathComponent(parakeetVocabName, isDirectory: false)
        guard VerifiedArchiveInstaller.isDirectory(preprocessor, fm),
              VerifiedArchiveInstaller.isDirectory(decoder, fm),
              VerifiedArchiveInstaller.isDirectory(joint, fm),
              fm.fileExists(atPath: vocab.path) else {
            return nil
        }

        let editModelURL = directory.appendingPathComponent(editModelName, isDirectory: true)
        let editVocabURL = directory.appendingPathComponent(editVocabName, isDirectory: false)
        let editConfigURL = directory.appendingPathComponent(editConfigName, isDirectory: false)
        let manifestURL = directory.appendingPathComponent(manifestName, isDirectory: false)

        return Installed(
            directory: directory,
            preprocessor: preprocessor,
            decoder: decoder,
            joint: joint,
            parakeetVocab: vocab,
            editModel: VerifiedArchiveInstaller.isDirectory(editModelURL, fm) ? editModelURL : nil,
            editVocab: fm.fileExists(atPath: editVocabURL.path) ? editVocabURL : nil,
            editConfig: fm.fileExists(atPath: editConfigURL.path) ? editConfigURL : nil,
            manifest: fm.fileExists(atPath: manifestURL.path) ? manifestURL : nil,
            marker: resolvedMarker
        )
    }

    public static func inspectModelFolder(
        _ directory: URL = defaultDirectory(),
        requiresMarker: Bool = overrideDirectory == nil
    ) -> ModelFolderStatus {
        guard let installed = installed(in: directory, requiresMarker: requiresMarker) else {
            let missing = requiredBundles + requiredFiles
            return ModelFolderStatus(
                folderURL: directory,
                hasRequiredWeights: false,
                hasNeuralEngineEncoder: false,
                missingFiles: missing,
                hasWordTimestamps: false,
                bundleKind: .kirinki110M,
                hasPreQuantizedDecoder: true
            )
        }
        return ModelFolderStatus(
            folderURL: installed.directory,
            hasRequiredWeights: true,
            hasNeuralEngineEncoder: true,
            missingFiles: [],
            hasWordTimestamps: true,
            bundleKind: .kirinki110M,
            hasPreQuantizedDecoder: true
        )
    }

    public static func removeInstalled(in root: URL = defaultModelsRoot()) {
        guard overrideDirectory == nil else { return }
        let fm = FileManager.default
        let target = root.appendingPathComponent(folderName, isDirectory: true)
        try? fm.removeItem(at: target)
    }

    private static func isValidSHA256Hex(_ value: String) -> Bool {
        value.count == 64 && value.utf8.allSatisfy { b in
            (b >= 48 && b <= 57) || (b >= 97 && b <= 102)
        }
    }
}
