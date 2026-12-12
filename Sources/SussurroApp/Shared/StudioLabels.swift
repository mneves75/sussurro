import Foundation
import SussurroCore

extension EngineStatus {
    var studioLabel: String {
        switch self {
        case .unloaded: "Em espera"
        case .loading: "Preparando modelo…"
        case .ready: "Pronto · " + label
        case .missingModel: "Modelo ausente"
        case let .failed(message): "Erro · " + message
        }
    }
}

extension SupportedLanguage {
    var studioLabel: String {
        switch self {
        case .auto: "Automático"
        case .pt: "PT-BR"
        case .en: "EN"
        default: Locale(identifier: "pt_BR").localizedString(forLanguageCode: rawValue)?.capitalized ?? shortBadge
        }
    }
}

extension PolishMode {
    var studioLabel: String {
        switch self {
        case .off: "Desativada"
        case .fixPunctuationAndTerms: "Pontuação e termos"
        case .concise: "Texto conciso"
        case .email: "E-mail ou mensagem"
        case .codeComment: "Nota técnica"
        }
    }
}
