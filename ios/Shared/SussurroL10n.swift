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
            "Português (Brasil)"
        case .enUS:
            "English (US)"
        }
    }
}

/// Complete typed pt-BR / en-US copy catalog following Hex calm UX & App Review 5.1.1(iv).
public enum L10n {
    public static let privacyPolicyURL = URL(string: "https://github.com/mneves75/sussurro/blob/main/SECURITY.md")!

    // MARK: - General / Navigation
    public static func appName() -> String { "Sussurro" }
    public static func privacyPolicyTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Política de Privacidade" : "Privacy Policy"
    }
    public static func onDeviceNoThirdPartyAISummary(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "O reconhecimento de fala roda localmente por padrão. Se você parear um Mac opcional, o áudio pode ser processado no seu Mac pareado. O Sussurro não envia dados a serviços de IA de terceiros."
            : "Speech recognition runs locally by default. If you pair an optional Mac, audio can be processed on your paired Mac. Sussurro does not use third-party cloud AI services."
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
        return l.resolvedIsPortuguese ? "Mic ativo · \(formatted)" : "Warm · \(formatted)"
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
    public static func importAudio(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "Importar Áudio" : "Import Audio" }
    public static func latestTranscript(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Última Transcrição" : "Latest Transcript"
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
            ? "Mac Companion pareado (\(macName))"
            : "Mac Companion paired (\(macName))"
    }
    public static func appleSpeechFallbackSubtitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Apple Speech iOS 26 (fallback do sistema)"
            : "Apple Speech iOS 26 (system fallback)"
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
        "\(styleName(style, l)) · \(lang == .pt ? "PT-BR" : lang.shortBadge)"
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
                ? "Automático (Mac → Kirinki EN / GPU / ANE → Apple Speech)"
                : "Auto (Mac -> Kirinki EN / GPU / ANE -> Apple Speech)"
        case .companionOnly:
            l.resolvedIsPortuguese ? "Somente Mac Companion" : "Mac Companion Only"
        case .localOnly:
            l.resolvedIsPortuguese ? "Somente local no aparelho" : "Local On-Device Only"
        }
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
            ? "Assinatura, isolamento de voz e teste local de GPU/ANE"
            : "Signature, voice isolation & local GPU/ANE test"
    }
    public static func interfaceLanguageLabel(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Idioma do app" : "App Language"
    }
    public static func runSetupAgain(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Refazer configuração inicial" : "Run setup again"
    }
    public static func acknowledgements(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Reconhecimentos" : "Acknowledgements"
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
            l.resolvedIsPortuguese ? "Frases completas, pontuação e limpeza de hesitações." : "Full sentences, punctuation, and filler cleanup."
        case .casual:
            l.resolvedIsPortuguese ? "Tom de mensagem, sem ponto final em frases curtas." : "Texting tone, drops trailing period on short lines."
        case .notes:
            l.resolvedIsPortuguese ? "Transforma falas e itens em tópicos com marcadores." : "Formats spoken items into concise bullet points."
        case .verbatim:
            l.resolvedIsPortuguese ? "Exatamente como o modelo de fala reconheceu." : "Exactly as output by the speech model."
        }
    }

    public static func presentationName(_ mode: KeyboardPresentationMode, _ l: AppUILanguage) -> String {
        switch mode {
        case .full: l.resolvedIsPortuguese ? "Teclado completo" : "Full Keyboard"
        case .dictationBar: l.resolvedIsPortuguese ? "Barra de Ditado" : "Dictation Bar"
        }
    }

    public static func autoStartName(_ auto: KeyboardAutoStart, _ l: AppUILanguage) -> String {
        switch auto {
        case .never: l.resolvedIsPortuguese ? "Nunca" : "Never"
        case .onSwitch: l.resolvedIsPortuguese ? "Ao alternar teclado" : "On keyboard switch"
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
        case .navy: l.resolvedIsPortuguese ? "Azul Marinho" : "Navy"
        case .forest: l.resolvedIsPortuguese ? "Verde Floresta" : "Forest"
        case .ember: l.resolvedIsPortuguese ? "Âmbar" : "Ember"
        case .burgundy: l.resolvedIsPortuguese ? "Bordô" : "Burgundy"
        }
    }

    public static func warmLabel(_ dur: WarmSessionDuration, _ l: AppUILanguage) -> String {
        switch dur {
        case .off: l.resolvedIsPortuguese ? "Desativado" : "Off"
        case .fiveMinutes: "5m"
        case .fifteenMinutes: "15m"
        case .oneHour: "1h"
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
        l.resolvedIsPortuguese ? "Permissões Essenciais" : "Essential Permissions"
    }
    public static func micAccessTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Microfone (para ditar)" : "Microphone Access (for dictation)"
    }
    public static func keyboardAddedTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Teclado Sussurro adicionado" : "Sussurro Keyboard added"
    }
    public static func fullAccessTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Acesso Completo do Teclado" : "Keyboard Full Access"
    }
    public static func fullAccessHint(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Ative em Ajustes > Geral > Teclado > Teclados > Sussurro > Permitir Acesso Completo para ditar direto em qualquer app."
            : "Enable in Settings > General > Keyboard > Keyboards > Sussurro > Allow Full Access for inline dictation in any app."
    }
    public static func modelReadyTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Modelo de fala Offline" : "Offline Speech Model"
    }
    public static func testKeyboardFieldPrompt(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Digite ou deslize aqui"
            : "Type or swipe here"
    }
    public static func testKeyboardReadyPrompt(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Toque aqui para testar o teclado 🌐 Sussurro"
            : "Tap here to test the 🌐 Sussurro keyboard"
    }
    public static func yourTurnTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Sua vez de testar" : "Your Turn"
    }
    public static func yourTurnSubtitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Dite uma frase com o teclado Sussurro ou digite 3 palavras abaixo."
            : "Dictate a sentence using Sussurro Keyboard or type 3 words below."
    }
    public static func setupCompleteTitle(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Sussurro está pronto" : "Sussurro is ready"
    }
    public static func fullAccessNotConfirmed(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Ainda não confirmado — abra o teclado Sussurro no campo abaixo"
            : "Not confirmed yet — switch to Sussurro in the field below"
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
        l.resolvedIsPortuguese ? "Dicionário Pessoal" : "Personal Vocabulary"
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
        l.resolvedIsPortuguese ? "Substituições de Texto" : "Text Replacements"
    }

    // MARK: - Keyboard Extension Strings
    public static func kbdSpace(_ l: AppUILanguage) -> String { l.resolvedIsPortuguese ? "espaço" : "space" }
    public static func kbdReturn(_ l: AppUILanguage, typeCode: Int) -> String {
        // Matches UIReturnKeyType rawValue: 1=go, 4=next, 6=search, 7=send, 9=done
        switch typeCode {
        case 1: l.resolvedIsPortuguese ? "ir" : "go"
        case 4: l.resolvedIsPortuguese ? "próximo" : "next"
        case 6: l.resolvedIsPortuguese ? "buscar" : "search"
        case 7: l.resolvedIsPortuguese ? "enviar" : "send"
        case 9: l.resolvedIsPortuguese ? "ok" : "done"
        default: l.resolvedIsPortuguese ? "retorno" : "return"
        }
    }
    public static func kbdFullAccessBanner(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Ative Acesso Completo em Ajustes > Sussurro > Teclados"
            : "Allow Full Access in Settings > Sussurro > Keyboards"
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
        l.resolvedIsPortuguese ? "Pouca RAM — Abrir Sussurro" : "Low RAM — Open Sussurro"
    }
}
