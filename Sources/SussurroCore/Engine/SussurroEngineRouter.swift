import Foundation

/// Routes macOS/host `TranscriptionEngine` calls between `CohereMetalActor` and `CohereCoreMLActor`
/// according to the active `ModelVariant`.
public actor SussurroEngineRouter: TranscriptionEngine {
    private let metal: CohereMetalActor
    private let coreML: CohereCoreMLActor
    private var activeVariant: ModelVariant
    private var switchGeneration: UInt64 = 0

    public init(
        variant: ModelVariant = .nano,
        metalFolderURL: URL? = nil,
        coreMLDirectoryURL: URL = CohereCoreMLModelStore.defaultDirectory(),
        requireCoreMLMarker: Bool = CohereCoreMLModelStore.overrideDirectory == nil
    ) {
        let resolvedMetalFolder = metalFolderURL ?? CohereMetalActor.defaultModelFolder(
            for: variant == .nanoCoreML ? .nano : variant
        )
        self.metal = CohereMetalActor(folderURL: resolvedMetalFolder)
        self.coreML = CohereCoreMLActor(
            modelDirectoryURL: coreMLDirectoryURL,
            requireMarker: requireCoreMLMarker
        )
        self.activeVariant = variant
    }

    private var activeEngine: any TranscriptionEngine {
        activeVariant == .nanoCoreML ? coreML : metal
    }

    public static func defaultModelFolder(for variant: ModelVariant) -> URL {
        switch variant {
        case .nanoCoreML:
            CohereCoreMLModelStore.defaultDirectory()
        case .nano, .nanoQ8, .nanoCompact, .full215B:
            CohereMetalActor.defaultModelFolder(for: variant)
        }
    }

    public static func inspectModelFolder(for variant: ModelVariant) -> ModelFolderStatus {
        switch variant {
        case .nanoCoreML:
            CohereCoreMLModelStore.inspectModelFolder()
        case .nano, .nanoQ8, .nanoCompact, .full215B:
            CohereMetalActor.inspectModelFolder(CohereMetalActor.defaultModelFolder(for: variant))
        }
    }

    public func currentVariant() -> ModelVariant {
        activeVariant
    }

    public func status() async -> EngineStatus {
        await activeEngine.status()
    }

    public func setModelVariant(_ variant: ModelVariant) async {
        switchGeneration &+= 1
        guard variant != activeVariant else { return }
        let previousEngine = activeEngine
        let switchingBackend = (variant == .nanoCoreML) != (activeVariant == .nanoCoreML)
        // Commit target variant before suspending on unload so concurrent switches never revert it.
        activeVariant = variant
        if switchingBackend {
            await previousEngine.unload()
        }
    }

    public func configure(variant: ModelVariant, folderURL: URL) async {
        switchGeneration &+= 1
        let gen = switchGeneration
        let previousEngine = activeEngine
        let switchingBackend = (variant == .nanoCoreML) != (activeVariant == .nanoCoreML)
        activeVariant = variant
        if switchingBackend {
            await previousEngine.unload()
        }
        guard gen == switchGeneration else { return }
        await activeEngine.setModelFolder(folderURL)
    }

    public func setModelFolder(_ folderURL: URL) async {
        switchGeneration &+= 1
        await activeEngine.setModelFolder(folderURL)
    }

    public func setBeamSearchEnabled(_ enabled: Bool) async {
        await metal.setBeamSearchEnabled(enabled)
    }

    public func loadedEngineInfo() async -> LoadedEngineInfo? {
        await activeEngine.loadedEngineInfo()
    }

    public func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {
        try await activeEngine.warmUp(quantization: quantization, encoder: encoder)
    }

    public func keepWarm() async {
        await activeEngine.keepWarm()
    }

    public func unload() async {
        await metal.unload()
        await coreML.unload()
    }

    public func align(samples: [Float], text: String, language: SupportedLanguage) async throws -> [TimedWord] {
        try await activeEngine.align(samples: samples, text: text, language: language)
    }

    public func transcribe(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        try await activeEngine.transcribe(
            samples: samples,
            language: language,
            mode: mode,
            timestamps: timestamps,
            quantization: quantization,
            encoder: encoder
        )
    }

    public func transcribeFile(
        url: URL,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        try await activeEngine.transcribeFile(
            url: url,
            language: language,
            mode: mode,
            timestamps: timestamps,
            quantization: quantization,
            encoder: encoder
        )
    }

    public func transcribeStreaming(
        samples: [Float],
        sourceName: String,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference,
        onProgress: @escaping @Sendable (TranscriptionProgress) -> Void
    ) async throws -> TranscriptionResult {
        try await activeEngine.transcribeStreaming(
            samples: samples,
            sourceName: sourceName,
            language: language,
            mode: mode,
            timestamps: timestamps,
            quantization: quantization,
            encoder: encoder,
            onProgress: onProgress
        )
    }
}
