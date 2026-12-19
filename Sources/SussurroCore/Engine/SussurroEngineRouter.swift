import Foundation

/// Routes macOS/host `TranscriptionEngine` calls across `CohereMetalActor`, `CohereCoreMLActor`,
/// and English-only `KirinkiCoreMLActor`, enforcing `EngineRoutingMachine` invariants.
public actor SussurroEngineRouter: TranscriptionEngine {
    private let metal: CohereMetalActor
    private let coreML: CohereCoreMLActor
    private let kirinki: KirinkiCoreMLActor
    private var kirinkiDirectoryURL: URL
    private let requireKirinkiMarker: Bool
    private var activeVariant: ModelVariant
    private var preferKirinkiForEnglish: Bool = true
    private var routing = EngineRoutingMachine()
    private var switchGeneration: UInt64 = 0
    private var inferWaiters: [CheckedContinuation<Void, Never>] = []

    public init(
        variant: ModelVariant = .nano,
        metalFolderURL: URL? = nil,
        coreMLDirectoryURL: URL = CohereCoreMLModelStore.defaultDirectory(),
        requireCoreMLMarker: Bool = CohereCoreMLModelStore.overrideDirectory == nil,
        kirinkiDirectoryURL: URL = KirinkiCoreMLModelStore.defaultDirectory(),
        requireKirinkiMarker: Bool = KirinkiCoreMLModelStore.overrideDirectory == nil,
        preferKirinkiForEnglish: Bool = true
    ) {
        let resolvedMetalFolder = metalFolderURL ?? CohereMetalActor.defaultModelFolder(
            for: (variant == .nanoCoreML || variant == .kirinki110M) ? .nano : variant
        )
        self.metal = CohereMetalActor(folderURL: resolvedMetalFolder)
        self.coreML = CohereCoreMLActor(
            modelDirectoryURL: coreMLDirectoryURL,
            requireMarker: requireCoreMLMarker
        )
        self.kirinki = KirinkiCoreMLActor(
            modelDirectoryURL: kirinkiDirectoryURL,
            requireMarker: requireKirinkiMarker
        )
        self.kirinkiDirectoryURL = kirinkiDirectoryURL
        self.requireKirinkiMarker = requireKirinkiMarker
        self.activeVariant = variant
        self.preferKirinkiForEnglish = preferKirinkiForEnglish
        _ = self.routing.apply(.switchVariant(Self.machineVariant(variant)))
        _ = self.routing.apply(.setPreferKirinkiForEN(preferKirinkiForEnglish))
        _ = self.routing.apply(.setKirinkiInstalled(KirinkiCoreMLModelStore.installed(in: kirinkiDirectoryURL, requiresMarker: requireKirinkiMarker) != nil))
    }

    private static func machineVariant(_ variant: ModelVariant) -> EngineRoutingMachine.Variant {
        switch variant {
        case .nanoCoreML: .cohereCoreML
        case .kirinki110M: .kirinki
        case .nano, .nanoQ8, .nanoCompact, .full215B: .cohereMetal
        }
    }

    private static func inferLang(_ language: SupportedLanguage) -> EngineRoutingMachine.InferLang {
        language == .en ? .en : .other
    }

    private var activeEngine: any TranscriptionEngine {
        switch activeVariant {
        case .nanoCoreML: coreML
        case .kirinki110M: kirinki
        case .nano, .nanoQ8, .nanoCompact, .full215B: metal
        }
    }

    private func waitForIdleInference() async {
        while routing.inferBackend != .none {
            await withCheckedContinuation { continuation in
                inferWaiters.append(continuation)
            }
        }
    }

    private func wakeNextInferWaiter() {
        guard routing.inferBackend == .none, !inferWaiters.isEmpty else { return }
        let next = inferWaiters.removeFirst()
        next.resume()
    }

    private func engineFor(language: SupportedLanguage) -> (backend: EngineRoutingMachine.Backend, engine: any TranscriptionEngine) {
        if routing.removing != .kirinki {
            let installed = KirinkiCoreMLModelStore.installed(
                in: kirinkiDirectoryURL,
                requiresMarker: requireKirinkiMarker
            ) != nil
            _ = routing.apply(.setKirinkiInstalled(installed))
        }
        let backend = routing.resolvedBackend(for: language)
        switch backend {
        case .kirinki: return (.kirinki, kirinki)
        case .coreML: return (.coreML, coreML)
        case .metal, .none: return (.metal, metal)
        }
    }

    public func resolvedBackend(for language: SupportedLanguage) -> EngineRoutingMachine.Backend {
        if routing.removing != .kirinki {
            let installed = KirinkiCoreMLModelStore.installed(
                in: kirinkiDirectoryURL,
                requiresMarker: requireKirinkiMarker
            ) != nil
            _ = routing.apply(.setKirinkiInstalled(installed))
        }
        return routing.resolvedBackend(for: language)
    }

    public func beginModelRemoval(_ variant: ModelVariant) async -> Bool {
        let target: EngineRoutingMachine.Removing
        switch variant {
        case .nanoCoreML: target = .coreML
        case .kirinki110M: target = .kirinki
        case .nano, .nanoQ8, .nanoCompact, .full215B: return true
        }
        guard routing.apply(.beginRemoval(target)) else {
            return false
        }
        switch target {
        case .coreML: await coreML.unload()
        case .kirinki: await kirinki.unload()
        case .none: break
        }
        return true
    }

    public func endModelRemoval() async {
        _ = routing.apply(.endRemoval)
        if routing.removing != .kirinki {
            let installed = KirinkiCoreMLModelStore.installed(
                in: kirinkiDirectoryURL,
                requiresMarker: requireKirinkiMarker
            ) != nil
            _ = routing.apply(.setKirinkiInstalled(installed))
        }
        wakeNextInferWaiter()
    }

    public static func defaultModelFolder(for variant: ModelVariant) -> URL {
        switch variant {
        case .nanoCoreML:
            CohereCoreMLModelStore.defaultDirectory()
        case .kirinki110M:
            KirinkiCoreMLModelStore.defaultDirectory()
        case .nano, .nanoQ8, .nanoCompact, .full215B:
            CohereMetalActor.defaultModelFolder(for: variant)
        }
    }

    public static func inspectModelFolder(for variant: ModelVariant) -> ModelFolderStatus {
        switch variant {
        case .nanoCoreML:
            CohereCoreMLModelStore.inspectModelFolder()
        case .kirinki110M:
            KirinkiCoreMLModelStore.inspectModelFolder()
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

    public func setPreferKirinkiForEnglish(_ enabled: Bool) async {
        preferKirinkiForEnglish = enabled
        _ = routing.apply(.setPreferKirinkiForEN(enabled))
    }

    public func setModelVariant(_ variant: ModelVariant) async {
        await waitForIdleInference()
        guard variant != activeVariant else {
            wakeNextInferWaiter()
            return
        }
        let previousEngine = activeEngine
        let prevBackend = Self.machineVariant(activeVariant)
        let nextBackend = Self.machineVariant(variant)
        guard routing.apply(.switchVariant(nextBackend)) else {
            wakeNextInferWaiter()
            return
        }
        switchGeneration &+= 1
        activeVariant = variant
        if prevBackend != nextBackend {
            await previousEngine.unload()
        }
        wakeNextInferWaiter()
    }

    public func configure(variant: ModelVariant, folderURL: URL) async {
        await waitForIdleInference()
        let previousEngine = activeEngine
        let prevBackend = Self.machineVariant(activeVariant)
        let nextBackend = Self.machineVariant(variant)
        guard routing.apply(.beginConfigure(nextBackend)) else {
            wakeNextInferWaiter()
            return
        }
        switchGeneration &+= 1
        let gen = switchGeneration
        let configGen = routing.pendingConfigGen
        activeVariant = variant
        if prevBackend != nextBackend {
            await previousEngine.unload()
        }
        guard gen == switchGeneration else {
            _ = routing.apply(.dropStaleConfigure(gen: configGen))
            wakeNextInferWaiter()
            return
        }
        _ = routing.apply(.commitConfigure(gen: configGen))
        if activeVariant == .kirinki110M {
            kirinkiDirectoryURL = folderURL
            if routing.removing != .kirinki {
                _ = routing.apply(.setKirinkiInstalled(
                    KirinkiCoreMLModelStore.installed(in: kirinkiDirectoryURL, requiresMarker: requireKirinkiMarker) != nil
                ))
            }
        }
        await activeEngine.setModelFolder(folderURL)
        wakeNextInferWaiter()
    }

    public func setModelFolder(_ folderURL: URL) async {
        switchGeneration &+= 1
        if activeVariant == .kirinki110M {
            kirinkiDirectoryURL = folderURL
            _ = routing.apply(.setKirinkiInstalled(
                KirinkiCoreMLModelStore.installed(in: kirinkiDirectoryURL, requiresMarker: requireKirinkiMarker) != nil
            ))
        }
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
        await kirinki.unload()
        _ = routing.apply(.unloadAll)
    }

    public func align(samples: [Float], text: String, language: SupportedLanguage) async throws -> [TimedWord] {
        // Cohere handles forced alignment (Kirinki uses TDT frame boundaries directly).
        let target: any TranscriptionEngine = activeVariant == .nanoCoreML ? coreML : metal
        return try await target.align(samples: samples, text: text, language: language)
    }

    public func transcribe(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        await waitForIdleInference()
        if Task.isCancelled {
            wakeNextInferWaiter()
            throw CancellationError()
        }
        let (_, target) = engineFor(language: language)
        guard routing.apply(.beginInfer(lang: Self.inferLang(language))) else {
            wakeNextInferWaiter()
            throw KirinkiCoreMLError.invalidModelOutput("engine backend under removal")
        }
        defer {
            _ = routing.apply(.endInfer)
            wakeNextInferWaiter()
        }
        return try await target.transcribe(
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
        await waitForIdleInference()
        if Task.isCancelled {
            wakeNextInferWaiter()
            throw CancellationError()
        }
        let (_, target) = engineFor(language: language)
        guard routing.apply(.beginInfer(lang: Self.inferLang(language))) else {
            wakeNextInferWaiter()
            throw KirinkiCoreMLError.invalidModelOutput("engine backend under removal")
        }
        defer {
            _ = routing.apply(.endInfer)
            wakeNextInferWaiter()
        }
        return try await target.transcribeFile(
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
        await waitForIdleInference()
        if Task.isCancelled {
            wakeNextInferWaiter()
            throw CancellationError()
        }
        let (_, target) = engineFor(language: language)
        guard routing.apply(.beginInfer(lang: Self.inferLang(language))) else {
            wakeNextInferWaiter()
            throw KirinkiCoreMLError.invalidModelOutput("engine backend under removal")
        }
        defer {
            _ = routing.apply(.endInfer)
            wakeNextInferWaiter()
        }
        return try await target.transcribeStreaming(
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
