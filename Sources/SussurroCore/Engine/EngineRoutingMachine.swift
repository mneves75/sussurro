import Foundation

/// Explicit state machine governing `SussurroEngineRouter` backend selection, English-only
/// Kirinki routing, removal exclusion, and generation-guarded configuration commits.
/// Aligned 1:1 with `Specs/EngineRouting.tla`.
public struct EngineRoutingMachine: Equatable, Sendable {
    public enum Variant: String, Codable, Equatable, Sendable {
        case cohereMetal
        case cohereCoreML
        case kirinki
    }

    public enum Backend: String, Codable, Equatable, Sendable {
        case none
        case metal
        case coreML
        case kirinki
    }

    public enum InferLang: String, Codable, Equatable, Sendable {
        case none
        case en
        case other
    }

    public enum Removing: String, Codable, Equatable, Sendable {
        case none
        case coreML
        case kirinki
    }

    public struct TraceObservation: Encodable, Equatable, Sendable {
        public let activeVariant: String
        public let loadedBackend: String
        public let inferBackend: String
        public let inferLang: String
        public let removing: String
        public let kirinkiInstalled: Bool
        public let preferKirinkiForEN: Bool
        public let switchGen: Int
        public let pendingConfigGen: Int
    }

    public struct TraceStep: Encodable, Equatable, Sendable {
        public let action: String?
        public let state: TraceObservation
    }

    public enum Event: Equatable, Sendable {
        case switchVariant(Variant)
        case beginConfigure(Variant)
        case commitConfigure(gen: Int)
        case dropStaleConfigure(gen: Int)
        case setKirinkiInstalled(Bool)
        case setPreferKirinkiForEN(Bool)
        case beginInfer(lang: InferLang)
        case endInfer
        case beginRemoval(Removing)
        case endRemoval
        case unloadAll
    }

    public private(set) var activeVariant: Variant
    public private(set) var loadedBackend: Backend
    public private(set) var inferBackend: Backend
    public private(set) var inferLang: InferLang
    public private(set) var removing: Removing
    public private(set) var kirinkiInstalled: Bool
    public private(set) var preferKirinkiForEN: Bool
    public private(set) var switchGen: Int
    public private(set) var pendingConfigGen: Int
    public private(set) var trace: [TraceStep] = []

    public init(
        activeVariant: Variant = .cohereMetal,
        loadedBackend: Backend = .none,
        inferBackend: Backend = .none,
        inferLang: InferLang = .none,
        removing: Removing = .none,
        kirinkiInstalled: Bool = false,
        preferKirinkiForEN: Bool = true,
        switchGen: Int = 0,
        pendingConfigGen: Int = 0,
        recordTrace: Bool = false
    ) {
        self.activeVariant = activeVariant
        self.loadedBackend = loadedBackend
        self.inferBackend = inferBackend
        self.inferLang = inferLang
        self.removing = removing
        self.kirinkiInstalled = kirinkiInstalled
        self.preferKirinkiForEN = preferKirinkiForEN
        self.switchGen = switchGen
        self.pendingConfigGen = pendingConfigGen
        if recordTrace {
            trace.append(TraceStep(action: nil, state: observation))
        }
    }

    public var observation: TraceObservation {
        TraceObservation(
            activeVariant: activeVariant.rawValue,
            loadedBackend: loadedBackend.rawValue,
            inferBackend: inferBackend.rawValue,
            inferLang: inferLang.rawValue,
            removing: removing.rawValue,
            kirinkiInstalled: kirinkiInstalled,
            preferKirinkiForEN: preferKirinkiForEN,
            switchGen: switchGen,
            pendingConfigGen: pendingConfigGen
        )
    }

    public var holdsAllInvariants: Bool {
        let kirinkiOnlyEN = (inferBackend != .kirinki) || (inferLang == .en && kirinkiInstalled)
        let noInferDuringCoreMLRemoval = (removing != .coreML) || (inferBackend != .coreML)
        let noInferDuringKirinkiRemoval = (removing != .kirinki) || (inferBackend != .kirinki)
        let idleMatches = (inferBackend == .none) == (inferLang == .none)
        let pendingValid = pendingConfigGen == 0 || (1...3).contains(pendingConfigGen)
        return kirinkiOnlyEN && noInferDuringCoreMLRemoval && noInferDuringKirinkiRemoval && idleMatches && pendingValid
    }

    /// Resolves the target backend for a given language without mutating state.
    public func resolvedBackend(for language: SupportedLanguage) -> Backend {
        let isEN = language == .en
        if isEN && kirinkiInstalled && removing != .kirinki && (activeVariant == .kirinki || preferKirinkiForEN) {
            return .kirinki
        }
        if activeVariant == .cohereCoreML && removing != .coreML {
            return .coreML
        }
        return .metal
    }

    public func resolvedBackend(for inferLang: InferLang) -> Backend {
        if inferLang == .en && kirinkiInstalled && removing != .kirinki && (activeVariant == .kirinki || preferKirinkiForEN) {
            return .kirinki
        }
        if activeVariant == .cohereCoreML && removing != .coreML {
            return .coreML
        }
        return .metal
    }

    @discardableResult
    public mutating func apply(_ event: Event, recordTrace: Bool = false) -> Bool {
        let actionName: String
        switch event {
        case let .switchVariant(variant):
            guard inferBackend == .none else { return false }
            let raw = switchGen < 3 ? switchGen + 1 : 1
            let nextGen = (raw == pendingConfigGen) ? (raw < 3 ? raw + 1 : 1) : raw
            switchGen = nextGen
            let switchingBackend = variant != activeVariant
            activeVariant = variant
            if switchingBackend { loadedBackend = .none }
            actionName = "SwitchVariant"
        case let .beginConfigure(variant):
            guard inferBackend == .none, pendingConfigGen == 0 else { return false }
            let nextGen = switchGen < 3 ? switchGen + 1 : 1
            switchGen = nextGen
            pendingConfigGen = nextGen
            let switchingBackend = variant != activeVariant
            activeVariant = variant
            if switchingBackend { loadedBackend = .none }
            actionName = "BeginConfigure"
        case let .commitConfigure(gen):
            guard pendingConfigGen != 0, gen == pendingConfigGen, gen == switchGen else { return false }
            pendingConfigGen = 0
            actionName = "CommitConfigure"
        case let .dropStaleConfigure(gen):
            guard pendingConfigGen != 0, gen == pendingConfigGen, gen != switchGen else { return false }
            pendingConfigGen = 0
            actionName = "DropStaleConfigure"
        case let .setKirinkiInstalled(value):
            guard inferBackend != .kirinki || value else { return false }
            kirinkiInstalled = value
            if !value && loadedBackend == .kirinki { loadedBackend = .none }
            actionName = "SetKirinkiInstalled"
        case let .setPreferKirinkiForEN(value):
            preferKirinkiForEN = value
            actionName = "SetPreferKirinkiForEN"
        case let .beginInfer(lang):
            guard inferBackend == .none, lang != .none else { return false }
            let target = resolvedBackend(for: lang)
            if (target == .coreML && removing == .coreML) || (target == .kirinki && removing == .kirinki) {
                return false
            }
            inferBackend = target
            inferLang = lang
            loadedBackend = target
            actionName = "BeginInfer"
        case .endInfer:
            guard inferBackend != .none else { return false }
            inferBackend = .none
            inferLang = .none
            actionName = "EndInfer"
        case let .beginRemoval(target):
            guard removing == .none, target != .none else { return false }
            if (target == .coreML && inferBackend == .coreML) || (target == .kirinki && inferBackend == .kirinki) {
                return false
            }
            removing = target
            if (target == .coreML && loadedBackend == .coreML) || (target == .kirinki && loadedBackend == .kirinki) {
                loadedBackend = .none
            }
            if target == .kirinki { kirinkiInstalled = false }
            actionName = "BeginRemoval"
        case .endRemoval:
            guard removing != .none else { return false }
            removing = .none
            actionName = "EndRemoval"
        case .unloadAll:
            guard inferBackend == .none else { return false }
            loadedBackend = .none
            actionName = "UnloadAll"
        }
        if recordTrace {
            trace.append(TraceStep(action: actionName, state: observation))
        }
        return true
    }
}
