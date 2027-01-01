import Foundation
import SussurroCore

/// UI localization choice shared across SussurroIOS, SussurroKeyboard, SussurroWidgets, and SussurroShare.
public enum AppUILanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case system = "system"
    case ptBR = "pt-BR"
    case enUS = "en-US"

    public var id: String { rawValue }

    public var resolvedIsPortuguese: Bool {
        switch self {
        case .ptBR:
            return true
        case .enUS:
            return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("pt")
        }
    }

    public var effectiveLocale: Locale {
        resolvedIsPortuguese ? Locale(identifier: "pt_BR") : Locale(identifier: "en_US")
    }

    public func displayName(in current: AppUILanguage) -> String {
        switch self {
        case .system:
            current.resolvedIsPortuguese ? "Sistema" : "System"
        case .ptBR:
            current.resolvedIsPortuguese ? "Português (Brasil)" : "Portuguese (Brazil)"
        case .enUS:
            current.resolvedIsPortuguese ? "Inglês (EUA)" : "English (US)"
        }
    }
}

/// Complete typed pt-BR / en-US copy catalog following Hex calm UX & App Review 5.1.1(iv).
public enum L10n {
    public static let privacyPolicyURL = URL(string: "https://github.com/mneves75/sussurro/blob/main/SECURITY.md")!

    // MARK: - General / Navigation
    public static func appName() -> String { "Sussurro" }
    public static func privacyPolicyTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Política de privacidade" : "Privacy Policy"
    }
    public static func onDeviceNoThirdPartyAISummary(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Por padrão, o Sussurro transcreve o áudio neste aparelho. Se você parear um Mac, o áudio pode ser enviado a ele para transcrição. Nenhum dado é enviado a serviços de IA de terceiros."
            : "By default, Sussurro transcribes audio on this device. If you pair a Mac, audio can be sent to it for transcription. No data is sent to third-party AI services."
    }
    public static func done(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Pronto" : "Done" }
    public static func close(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Fechar" : "Close" }
    public static func cancel(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Cancelar" : "Cancel" }
    public static func save(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Salvar" : "Save" }
    public static func skip(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Pular" : "Skip" }
    /// Always "Continue" / "Continuar" (never "Allow" / "Permitir", per App Review 5.1.1(iv)).
    public static func continueCTA(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Continuar" : "Continue" }
    public static func openSettings(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Abrir Ajustes" : "Open Settings" }
    public static func iosSettings(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Ajustes do iOS" : "iOS Settings" }
    public static func copy(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Copiar" : "Copy" }
    public static func copied(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Copiado" : "Copied" }
    public static func share(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Compartilhar" : "Share" }
    public static func back(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Voltar" : "Back" }

    // MARK: - Home Header & Status Pills
    public static func readyPill(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Pronto" : "Ready" }
    public static func finishSetupPill(_ l: AppUILanguage, remaining: Int) -> String {
        l.resolvedIsPortuguese
            ? "Concluir ajustes · \(remaining)"
            : "Finish setup · \(remaining)"
    }
    public static func recordingPill(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Gravando" : "Recording" }
    public static func transcribingPill(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Transcrevendo" : "Transcribing" }
    public static func warmPill(_ l: AppUILanguage, remainingSeconds: Int) -> String {
        let mins = remainingSeconds / 60
        let secs = remainingSeconds % 60
        let formatted = String(format: "%d:%02d", mins, secs)
        return l.resolvedIsPortuguese ? "Microfone ativo · \(formatted)" : "Mic active · \(formatted)"
    }

    // MARK: - Hero Dictate Card & Controls
    public static func dictateCTA(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Ditar" : "Dictate" }
    public static func stopCTA(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Parar" : "Stop" }
    public static func startingStatus(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Iniciando…" : "Starting…" }
    public static func listeningStatus(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Ouvindo…" : "Listening…" }
    public static func recordingForKeyboardStatus(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Gravando para o teclado…" : "Recording for keyboard…"
    }
    public static func hostBusy(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Sussurro ocupado. Tente novamente." : "Sussurro is busy. Try again."
    }
    public static func swipeBackCue(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Deslize na barra inferior para voltar ao app anterior"
            : "Swipe the home bar to return to your previous app"
    }
    public static func importAudio(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Importar áudio" : "Import Audio" }
    public static func latestTranscript(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Última transcrição" : "Latest Transcript"
    }
    public static func noSpeechCaptured(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Nenhuma fala capturada" : "No speech captured"
    }
    public static func doneLatency(_ l: AppUILanguage, ms: Double) -> String {
        let val = String(format: "%.0f ms", ms)
        return l.resolvedIsPortuguese ? "Pronto · \(val)" : "Done · \(val)"
    }

    // MARK: - Model Card & Sections on Home
    public static func speechModelTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Modelo de fala" : "Speech Model"
    }
    public static func bundledModelSubtitle(_ l: AppUILanguage, sizeMB: Int?) -> String {
        if let sizeMB {
            return l.resolvedIsPortuguese
                ? "Cohere Nano local · \(sizeMB) MB · 14 idiomas · offline"
                : "On-device Cohere Nano · \(sizeMB) MB · 14 languages · offline"
        }
        return l.resolvedIsPortuguese
            ? "Cohere Nano local · offline no aparelho"
            : "On-device Cohere Nano · offline"
    }
    public static func coreMLSubtitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Cohere Core ML local no Neural Engine (offline)"
            : "On-device Cohere Core ML on Neural Engine (offline)"
    }
    public static func companionSubtitle(_ l: AppUILanguage, macName: String) -> String {
        l.resolvedIsPortuguese
            ? "Mac pareado (\(macName))"
            : "Paired Mac (\(macName))"
    }
    public static func appleSpeechFallbackSubtitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Reconhecimento de fala do iOS"
            : "iOS speech recognition"
    }

    public static func historyTitle(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Histórico" : "History" }
    public static func historySubtitle(_ l: AppUILanguage, count: Int) -> String {
        switch count {
        case 0: l.resolvedIsPortuguese ? "Nenhuma transcrição ainda" : "No transcripts yet"
        case 1: l.resolvedIsPortuguese ? "1 transcrição" : "1 transcript"
        default: l.resolvedIsPortuguese ? "\(count) transcrições" : "\(count) transcripts"
        }
    }
    public static func dictationTitle(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Ditado" : "Dictation" }
    public static func dictationSubtitle(_ l: AppUILanguage, style: DictationStyle, lang: SupportedLanguage) -> String {
        "\(styleName(style, l)) · \(languageName(lang, l))"
    }
    public static func keyboardTitle(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Teclado" : "Keyboard" }
    public static func keyboardSubtitle(_ l: AppUILanguage, mode: KeyboardPresentationMode, theme: KeyboardColorTheme) -> String {
        "\(presentationName(mode, l)) · \(themeName(theme, l))"
    }
    public static func privacySyncTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Privacidade e sincronização" : "Privacy & Sync"
    }
    public static func privacySyncSubtitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "No aparelho · sem IA na nuvem · Mac opcional"
            : "On-device · no cloud AI · optional Mac"
    }
    public static func companionPreferenceName(_ pref: CompanionEnginePreference, _ l: AppUILanguage) -> String {
        switch pref {
        case .auto:
            l.resolvedIsPortuguese
                ? "Automático"
                : "Automatic"
        case .companionOnly:
            l.resolvedIsPortuguese ? "Somente no Mac" : "Mac only"
        case .localOnly:
            l.resolvedIsPortuguese ? "Só neste aparelho" : "Local On-Device Only"
        }
    }
    public static func invalidPairingCode(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Código inválido. Cole o JSON completo do Mac." : "Invalid code. Paste the full JSON from your Mac."
    }
    public static func companionPairConfirmTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Permitir envio para o seu Mac?" : "Allow sending audio to your Mac?"
    }
    public static func companionPairConfirmAction(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Permitir e Confirmar" : "Allow & Confirm"
    }
    public static func companionPairConfirmMessage(
        _ l: AppUILanguage,
        host: String,
        tailscaleHost: String?
    ) -> String {
        let endpoint = if let tailscaleHost, !tailscaleHost.isEmpty, tailscaleHost != host {
            "\(host) / \(tailscaleHost)"
        } else {
            host
        }
        if l.resolvedIsPortuguese {
            return "Ao confirmar, o Sussurro compartilha o nome deste aparelho no pareamento e pode enviar áudio de ditados, pré-visualizações ao vivo, gravações recuperadas do teclado e arquivos importados ou compartilhados (com idioma e modo) para o Mac em \(endpoint). A conexão é criptografada e só aceita o certificado desse Mac. Nenhum dado vai para serviços de IA de terceiros."
        }
        return "Once confirmed, Sussurro shares this device name when pairing and can send dictation audio, live dictation previews, recovered keyboard recordings, and imported or shared audio files (with language and mode) to your Mac at \(endpoint). The connection is encrypted and accepts only that Mac's certificate. No data is sent to third-party AI services."
    }
    public static func message(for error: Error, _ l: AppUILanguage) -> String {
        let pt = l.resolvedIsPortuguese
        switch error {
        case let error as VerifiedArchiveInstaller.InstallError:
            switch error {
            case .invalidBundle:
                return pt ? "O arquivo não contém um modelo Core ML válido." : "The file doesn’t contain a valid Core ML model."
            case .compileFailed:
                return pt ? "Não foi possível compilar o modelo neste aparelho." : "Couldn’t compile the model on this device."
            default:
                return error.localizedDescription(portuguese: pt)
            }
        case let error as CompanionClientError:
            if case let .httpError(code, _) = error {
                return pt ? "O Mac retornou o erro HTTP \(code)." : "The Mac returned HTTP error \(code)."
            }
            return error.localizedDescription(portuguese: pt)
        case AudioDecodeError.fileTooLarge, AudioDecodeError.audioTooLong:
            return "\(fileOverLimit(l)). \(fileLimits(l))"
        case AudioDecodeError.emptyAudio, CohereActorError.emptyAudio, AppleSpeechError.emptyAudio:
            return noSpeechCaptured(l)
        case is AudioDecodeError, AppleSpeechError.converterFailed:
            return pt ? "Não foi possível ler o áudio. Tente outro arquivo." : "Couldn’t read the audio. Try another file."
        case AppleSpeechError.localeUnsupported:
            return pt ? "O reconhecimento de fala do iOS não aceita este idioma." : "iOS speech recognition doesn’t support this language."
        case AppleSpeechError.modelNotInstalled:
            return pt
                ? "O reconhecimento de fala local não está disponível neste idioma. Abra o Sussurro para recuperar a gravação."
                : "On-device speech recognition is unavailable for this language. Open Sussurro to recover the recording."
        case AudioCaptureError.alreadyRecording:
            return pt ? "Já há uma gravação em andamento." : "A recording is already in progress."
        case AudioCaptureError.notRecording:
            return pt ? "Não há gravação em andamento." : "No recording is in progress."
        case AudioCaptureError.retirementInProgress:
            return pt ? "Aguarde o fim da gravação anterior e tente novamente." : "Wait for the previous recording to finish and try again."
        case AudioCaptureError.pinnedDeviceUnavailable:
            return pt ? "O microfone foi desconectado. Reconecte-o e tente novamente." : "The microphone disconnected. Reconnect it and try again."
        case AudioCaptureError.invalidInputFormat, AudioCaptureError.converterInitFailed:
            return pt ? "Não foi possível preparar o áudio do microfone. Tente gravar de novo." : "Couldn’t prepare microphone audio. Try recording again."
        case KirinkiCoreMLError.unsupportedLanguage:
            return pt ? "O Kirinki só transcreve em inglês. Use o Cohere para outros idiomas." : "Kirinki only transcribes English. Use Cohere for other languages."
        case CohereCoreMLRuntimeError.insufficientMemory:
            return kbdLowMemory(l)
        case CohereActorError.missingModel, CohereCoreMLRuntimeError.modelNotInstalled, KirinkiCoreMLError.missingModel:
            return pt ? "Modelo não encontrado. Confira os modelos de fala." : "Model not found. Check your speech models."
        case is CohereActorError, is CohereCoreMLRuntimeError, is KirinkiCoreMLError, is UnsupportedAlignmentError:
            return pt ? "Não foi possível transcrever este áudio." : "Couldn’t transcribe this audio."
        case let error as URLError:
            return pt ? "Falha de conexão (\(error.errorCode)). Tente novamente." : "Connection failed (\(error.errorCode)). Try again."
        default:
            return error.localizedDescription
        }
    }

    public static func fileOverLimit(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Arquivo grande ou longo demais" : "File too large or too long"
    }
    public static func fileLimits(_ l: AppUILanguage) -> String {
        let megabytes = AudioFileDecoder.defaultMaxInputFileBytes / (1_024 * 1_024)
        let hours = AudioFileDecoder.defaultMaxDecodedSamples / (16_000 * 3_600)
        return l.resolvedIsPortuguese ? "O limite é \(megabytes) MB ou \(hours) horas." : "The limit is \(megabytes) MB or \(hours) hours."
    }
    public static func labsDiagnosticsTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Laboratório e diagnósticos" : "Labs & Diagnostics"
    }
    public static func labsDiagnosticsSubtitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Assinatura, isolamento de voz e desempenho"
            : "Signature, voice isolation, and performance"
    }
    public static func interfaceLanguageLabel(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Idioma do app" : "App Language"
    }
    public static func runSetupAgain(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Refazer configuração inicial" : "Run setup again"
    }
    public static func acknowledgements(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Créditos" : "Acknowledgements"
    }

    // MARK: - Dictation choices
    // Engine names are also used in model instructions. Only translate them at the UI boundary.
    public static func languageName(_ language: SupportedLanguage, _ l: AppUILanguage) -> String {
        let pt = l.resolvedIsPortuguese
        switch language {
        case .pt: return pt ? "Português (Brasil)" : "Portuguese (Brazil)"
        case .en: return pt ? "Inglês" : "English"
        case .auto: return pt ? "Detectar idioma" : "Auto-detect"
        case .es: return pt ? "Espanhol" : "Spanish"
        case .fr: return pt ? "Francês" : "French"
        case .de: return pt ? "Alemão" : "German"
        case .it: return pt ? "Italiano" : "Italian"
        case .nl: return pt ? "Holandês" : "Dutch"
        case .pl: return pt ? "Polonês" : "Polish"
        case .el: return pt ? "Grego" : "Greek"
        case .ar: return pt ? "Árabe" : "Arabic"
        case .ja: return pt ? "Japonês" : "Japanese"
        case .ko: return pt ? "Coreano" : "Korean"
        case .vi: return pt ? "Vietnamita" : "Vietnamese"
        case .zh: return pt ? "Chinês (mandarim)" : "Chinese (Mandarin)"
        }
    }

    public static func transcriptModeName(_ mode: TranscriptMode, _ l: AppUILanguage) -> String {
        switch mode {
        case .clean: l.resolvedIsPortuguese ? "Limpa" : "Clean"
        case .verbatim: l.resolvedIsPortuguese ? "Literal" : "Verbatim"
        }
    }

    public static func polishModeName(_ mode: PolishMode, _ l: AppUILanguage) -> String {
        switch mode {
        case .off: l.resolvedIsPortuguese ? "Desativada" : "Off"
        case .fixPunctuationAndTerms: l.resolvedIsPortuguese ? "Pontuação e termos" : "Punctuation and terms"
        case .concise: l.resolvedIsPortuguese ? "Texto conciso" : "Concise text"
        case .email: l.resolvedIsPortuguese ? "E-mail ou mensagem" : "Email or message"
        case .codeComment: l.resolvedIsPortuguese ? "Nota técnica" : "Technical note"
        }
    }

    public static func modelName(_ kind: ModelBundleKind, _ l: AppUILanguage) -> String {
        switch kind {
        case .compact3Bit: l.resolvedIsPortuguese ? "Compacto de 3 bits" : "Compact 3-bit"
        case .full215B: l.resolvedIsPortuguese ? "Completo de 2,15 bilhões" : "2.15B Full"
        default: kind.displayLabel
        }
    }

    public static func loadProtection(failures: Int, _ l: AppUILanguage) -> String {
        switch failures {
        case 0: l.resolvedIsPortuguese ? "Sem interrupções" : "No interruptions"
        case 1: l.resolvedIsPortuguese ? "1 interrupção" : "1 interruption"
        default: l.resolvedIsPortuguese ? "Modelo pausado após \(failures) interrupções" : "Model paused after \(failures) interruptions"
        }
    }

    public static func intelligenceStatus(_ status: FoundationModelsAvailability, _ l: AppUILanguage) -> String {
        let pt = l.resolvedIsPortuguese
        switch status {
        case .available: return pt ? "Disponível" : "Available"
        case .deviceNotEligible: return pt ? "Aparelho incompatível" : "Unsupported device"
        case .appleIntelligenceNotEnabled: return pt ? "Ative a Apple Intelligence nos Ajustes." : "Turn on Apple Intelligence in Settings."
        case .modelNotReady: return pt ? "Modelo ainda não está pronto" : "Model not ready yet"
        case .unavailable: return pt ? "Indisponível" : "Unavailable"
        }
    }

    public static func exportFormatName(_ format: SubtitleExportFormat, _ l: AppUILanguage) -> String {
        switch format {
        case .txt: l.resolvedIsPortuguese ? "Texto simples" : "Plain text"
        case .srt: l.resolvedIsPortuguese ? "Legendas SubRip" : "SubRip subtitles"
        case .vtt: l.resolvedIsPortuguese ? "Legendas WebVTT" : "WebVTT subtitles"
        case .json: l.resolvedIsPortuguese ? "Tempos por palavra em JSON" : "Word timestamps in JSON"
        }
    }

    public static func historySource(_ source: String, _ l: AppUILanguage) -> String {
        // Older recordings store the source label in the language used at capture time.
        switch source {
        case "iOS Mic": l.resolvedIsPortuguese ? "Microfone" : "Microphone"
        case "WAL Recovery": l.resolvedIsPortuguese ? "Áudio recuperado" : "Recovered audio"
        case "Teclado", "Keyboard": keyboardTitle(l)
        default: source
        }
    }

    // MARK: - Style, Presentation, Theme, Haptics Names
    public static func styleName(_ style: DictationStyle, _ l: AppUILanguage) -> String {
        switch style {
        case .polished: l.resolvedIsPortuguese ? "Revisado" : "Polished"
        case .casual: "Casual"
        case .notes: l.resolvedIsPortuguese ? "Notas" : "Notes"
        case .verbatim: l.resolvedIsPortuguese ? "Literal" : "Verbatim"
        }
    }

    public static func styleDescription(_ style: DictationStyle, _ l: AppUILanguage) -> String {
        switch style {
        case .polished:
            l.resolvedIsPortuguese ? "O estilo revisado remove hesitações e pontua as frases." : "Polished removes filler words and adds punctuation."
        case .casual:
            l.resolvedIsPortuguese ? "O estilo casual dispensa o ponto final nas mensagens de uma linha." : "Casual drops the final period in single-line messages."
        case .notes:
            l.resolvedIsPortuguese ? "O estilo notas organiza o texto em tópicos." : "Notes organizes spoken items into bullet points."
        case .verbatim:
            l.resolvedIsPortuguese ? "O estilo literal não formata listas nem converte pontuação falada." : "Verbatim skips list formatting and spoken punctuation."
        }
    }

    public static func presentationName(_ mode: KeyboardPresentationMode, _ l: AppUILanguage) -> String {
        switch mode {
        case .full: l.resolvedIsPortuguese ? "Teclado completo" : "Full Keyboard"
        case .dictationBar: l.resolvedIsPortuguese ? "Barra de ditado" : "Dictation Bar"
        }
    }

    public static func autoStartName(_ auto: KeyboardAutoStart, _ l: AppUILanguage) -> String {
        switch auto {
        case .never: l.resolvedIsPortuguese ? "Nunca" : "Never"
        case .onSwitch: l.resolvedIsPortuguese ? "Ao mudar de teclado" : "On keyboard switch"
        case .always: l.resolvedIsPortuguese ? "Sempre" : "Always"
        }
    }

    public static func hapticName(_ strength: KeyboardHapticStrength, _ l: AppUILanguage) -> String {
        switch strength {
        case .off: l.resolvedIsPortuguese ? "Desativado" : "Off"
        case .light: l.resolvedIsPortuguese ? "Leve" : "Light"
        case .medium: l.resolvedIsPortuguese ? "Médio" : "Medium"
        case .strong: l.resolvedIsPortuguese ? "Forte" : "Strong"
        }
    }

    public static func themeName(_ theme: KeyboardColorTheme, _ l: AppUILanguage) -> String {
        switch theme {
        case .automatic: l.resolvedIsPortuguese ? "Automático" : "Automatic"
        case .black: l.resolvedIsPortuguese ? "Preto" : "Black"
        case .white: l.resolvedIsPortuguese ? "Branco" : "White"
        case .navy: l.resolvedIsPortuguese ? "Azul-marinho" : "Navy"
        case .forest: l.resolvedIsPortuguese ? "Verde-floresta" : "Forest"
        case .ember: l.resolvedIsPortuguese ? "Âmbar" : "Ember"
        case .burgundy: l.resolvedIsPortuguese ? "Bordô" : "Burgundy"
        }
    }

    public static func warmLabel(_ dur: WarmSessionDuration, _ l: AppUILanguage) -> String {
        switch dur {
        case .off: l.resolvedIsPortuguese ? "Desativado" : "Off"
        case .fiveMinutes: "5 min"
        case .fifteenMinutes: "15 min"
        case .oneHour: "1 h"
        }
    }

    // MARK: - Onboarding & Setup Sheet
    public static func welcomeTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Sua voz. Seu texto." : "Your voice. Your text."
    }
    public static func welcomeBody(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Dite uma nota ou uma mensagem no iPhone ou iPad. Com o modelo local, você pode transcrever até sem internet."
            : "Dictate a note or message on iPhone or iPad. With the on-device model, you can transcribe even when you’re offline."
    }
    public static func stepPermissionsTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Permissões" : "Permissions"
    }
    public static func micAccessTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Microfone para ditado" : "Microphone for dictation"
    }
    public static func keyboardSetupTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Teclado Sussurro" : "Sussurro Keyboard"
    }
    public static func fullAccessTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Permitir Acesso Total" : "Allow Full Access"
    }
    public static func fullAccessHint(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Para ditar pelo teclado, abra Ajustes > Geral > Teclado > Teclados > Sussurro e ative “\(fullAccessTitle(l))”."
            : "To dictate from the keyboard, go to Settings > General > Keyboard > Keyboards > Sussurro and turn on “\(fullAccessTitle(l))”."
    }
    public static func modelReadyTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Modelo de fala offline" : "Offline Speech Model"
    }
    public static func testKeyboardFieldPrompt(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Digite ou deslize aqui"
            : "Type or swipe here"
    }
    public static func testKeyboardReadyPrompt(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Teste o teclado Sussurro aqui"
            : "Try the Sussurro keyboard here"
    }
    public static func yourTurnTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Sua vez de testar" : "Your Turn"
    }
    public static func yourTurnSubtitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Use o teclado Sussurro para ditar uma frase ou digitar três palavras."
            : "Use the Sussurro keyboard to dictate a sentence or type three words."
    }
    public static func setupCompleteTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Sussurro está pronto" : "Sussurro is ready"
    }
    public static func fullAccessNotConfirmed(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Para confirmar o acesso, abra o teclado Sussurro no campo de teste."
            : "Switch to Sussurro in the practice field to confirm access."
    }

    // MARK: - Live Dictation Pill
    public static func liveDictationA11yLabel(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Ditado ao vivo" : "Live dictation"
    }
    public static func liveRefiningA11yValue(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Refinando com Apple Intelligence" : "Refining with Apple Intelligence"
    }

    // MARK: - Personal Vocabulary & Learned Words
    public static func personalVocabularyTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Dicionário pessoal" : "Personal Vocabulary"
    }
    public static func personalVocabularyPlaceholder(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Nome, sigla ou termo técnico" : "Name, acronym or technical term"
    }
    public static func personalVocabularyAdd(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Adicionar" : "Add"
    }
    public static func personalVocabularyFooter(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Ajuda o reconhecimento a grafar nomes, siglas e termos técnicos exatamente como você escreve."
            : "Helps recognition spell names, acronyms and technical terms exactly the way you write them."
    }
    public static func removeVocabularyWord(_ l: AppUILanguage, word: String) -> String {
        l.resolvedIsPortuguese ? "Remover \(word)" : "Remove \(word)"
    }
    public static func learningTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Aprendizado" : "Learning"
    }
    public static func learnedWordsTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Palavras aprendidas" : "Learned words"
    }
    public static func learnedWordsCountA11y(_ l: AppUILanguage, count: Int, pending: Int = 0) -> String {
        if l.resolvedIsPortuguese {
            let learned = count == 1 ? "1 palavra aprendida" : "\(count) palavras aprendidas"
            guard pending > 0 else { return learned }
            let pendingLabel = pending == 1 ? "1 pendente" : "\(pending) pendentes"
            return "\(learned) e \(pendingLabel)"
        }
        let learned = count == 1 ? "1 learned word" : "\(count) learned words"
        guard pending > 0 else { return learned }
        return "\(learned) and \(pending) pending"
    }
    public static func clearLearnedWords(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Apagar aprendizado" : "Erase learning"
    }
    public static func clearLearnedWordsConfirmTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Apagar aprendizado?" : "Erase learning?"
    }
    public static func clearLearnedWordsConfirmMessage(_ l: AppUILanguage, count: Int, pending: Int,
                                                       rejections: Int, calibration: Bool) -> String {
        let pt = l.resolvedIsPortuguese
        var items: [String] = []
        if count + pending > 0 { items.append(learnedWordsCountA11y(l, count: count, pending: pending)) }
        if rejections > 0 {
            items.append(pt ? "Correções recusadas (\(rejections))" : "Rejected corrections (\(rejections))")
        }
        if calibration { items.append(pt ? "Calibração de toques" : "Touch calibration") }
        items.append(pt ? "Registros temporários ou expirados" : "Temporary or expired records")
        let list = items.joined(separator: "\n")
        return pt
            ? "O teclado vai apagar estes dados locais.\n\n\(list)\n\nO vocabulário pessoal e as substituições serão mantidos. Esta ação não pode ser desfeita."
            : "The keyboard will erase these local records.\n\n\(list)\n\nPersonal vocabulary and replacements will be kept. This can’t be undone."
    }
    public static func textReplacementsTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Substituições de texto" : "Text Replacements"
    }

    // MARK: - Keyboard Extension Strings
    public static func kbdSpace(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "espaço" : "space" }
    public static func kbdReturn(_ l: AppUILanguage, typeCode: Int) -> String {
        // UIReturnKeyType raw values, including action keys used in web forms.
        switch typeCode {
        case 1: l.resolvedIsPortuguese ? "ir" : "go"
        case 2, 6, 8: l.resolvedIsPortuguese ? "buscar" : "search"
        case 3: l.resolvedIsPortuguese ? "entrar" : "join"
        case 4: l.resolvedIsPortuguese ? "próximo" : "next"
        case 5: l.resolvedIsPortuguese ? "rota" : "route"
        case 7: l.resolvedIsPortuguese ? "enviar" : "send"
        case 9: l.resolvedIsPortuguese ? "ok" : "done"
        case 10: l.resolvedIsPortuguese ? "emergência" : "emergency"
        case 11: l.resolvedIsPortuguese ? "continuar" : "continue"
        default: l.resolvedIsPortuguese ? "retorno" : "return"
        }
    }
    public static func kbdFullAccessBanner(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Ative o Acesso Total em Ajustes > Apps > Sussurro > Teclados"
            : "Allow Full Access in Settings > Apps > Sussurro > Keyboards"
    }
    public static func kbdOpenApp(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Abrir Sussurro" : "Open Sussurro"
    }
    public static func kbdOfflineReady(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "QWERTY offline · Toque em Ditar para configurar voz" : "Offline QWERTY · Tap Dictate to enable voice"
    }
    public static func kbdUndoDictation(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Desfazer ditado" : "Undo dictation"
    }
    public static func kbdPaste(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Colar" : "Paste"
    }
    public static func kbdLowMemory(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Pouca memória. Abra o Sussurro." : "Low memory. Open Sussurro."
    }
}
