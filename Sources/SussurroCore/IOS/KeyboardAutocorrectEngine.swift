import Foundation

/// Represents one slot in the 3-slot predictive bar (inspired by Hex / Apple iOS 26/27).
public struct KeyboardSuggestion: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Left slot ("typed") allowing one tap to keep verbatim and learn the word.
        case keepLiteral
        /// Center slot: best replacement or completion; `autoReplace == true` triggers on Space.
        case primary(autoReplace: Bool)
        /// Right slot: runner-up completion or guess.
        case secondary
        /// Next-word prediction offered after Space; explicit tap only.
        case nextWord
        /// Revert chip shown immediately after tapping Backspace on an autocorrected word.
        case revert
    }

    public let displayText: String
    public let replacement: String
    public let kind: Kind

    public init(displayText: String, replacement: String, kind: Kind) {
        self.displayText = displayText
        self.replacement = replacement
        self.kind = kind
    }

    public var willAutoReplace: Bool {
        if case let .primary(autoReplace) = kind {
            return autoReplace
        }
        return false
    }
}

/// Abstract spell/completion provider so UIKit `UITextChecker` and fast deterministic unit-test doubles share one engine.
public protocol KeyboardSpellChecking: Sendable {
    func isWordValid(_ word: String, language: String) -> Bool
    func guesses(forWord word: String, language: String) -> [String]
    func completions(forPartialWord partial: String, language: String) -> [String]
}

public struct LastAutocorrection: Equatable, Sendable {
    public let originalWord: String
    public let correctedWord: String
    public let trailingText: String

    public init(originalWord: String, correctedWord: String, trailingText: String) {
        self.originalWord = originalWord
        self.correctedWord = correctedWord
        self.trailingText = trailingText
    }
}

/// Bilingual (`pt-BR` + `en-US`) on-device suggestions, autocomplete, custom dictionary expansion,
/// and cautious Space autocorrect engine with one-Backspace undo.
public struct KeyboardAutocorrectEngine: Sendable {
    public static let ptBRLocale = "pt_BR"
    public static let enUSLocale = "en_US"

    private static let portugueseDiacritics: [String: String] = [
        "nao": "não",
        "ola": "olá",
        "alguem": "alguém",
        "ninguem": "ninguém",
        "mae": "mãe",
        "tres": "três",
        "familia": "família",
        "historia": "história",
        "agua": "água",
        "musica": "música",
        "razao": "razão",
        "arvore": "árvore",
        "onibus": "ônibus",
        "opcao": "opção",
        "opcoes": "opções",
        "sugestao": "sugestão",
        "sugestoes": "sugestões",
        "dicionario": "dicionário",
        "portugues": "português",
        "ingles": "inglês",
        "correcao": "correção",
        "correcoes": "correções",
        "automatico": "automático",
        "automatica": "automática",
        "acao": "ação",
        "acoes": "ações",
        "obrigacao": "obrigação",
        "conexao": "conexão",
        "endereco": "endereço",
        "notificacao": "notificação",
        "notificacoes": "notificações",
        "audio": "áudio",
        "voce": "você",
        "voces": "vocês",
        "tambem": "também",
        "entao": "então",
        "ja": "já",
        "so": "só",
        "ate": "até",
        "eh": "é",
        "faca": "faça",
        "esta": "está",
        "estao": "estão",
        "sao": "são",
        "sera": "será",
        "serao": "serão",
        "horario": "horário",
        "codigo": "código",
        "configuracao": "configuração",
        "transcricao": "transcrição",
        "aplicacao": "aplicação",
        "atencao": "atenção",
        "solucao": "solução",
        "versao": "versão",
        "reuniao": "reunião",
        "decisao": "decisão",
        "opiniao": "opinião",
        "informacao": "informação",
        "disponivel": "disponível",
        "possivel": "possível",
        "impossivel": "impossível",
        "facil": "fácil",
        "dificil": "difícil",
        "rapido": "rápido",
        "publico": "público",
        "proximo": "próximo",
        "ultimo": "último",
        "unico": "único",
        "sabado": "sábado",
        "terca": "terça",
        "amanha": "amanhã",
        "irmao": "irmão",
        "irmaos": "irmãos",
        "irmoes": "irmãos",
        "coracao": "coração",
        "comecar": "começar",
        "preco": "preço",
        "servico": "serviço",
        "almoco": "almoço",
        "abraco": "abraço",
        "otimo": "ótimo",
        "numero": "número",
        "autenticacao": "autenticação",
        "atualizacao": "atualização",
        "atualizacoes": "atualizações",
        "configuracoes": "configurações",
        "orcamento": "orçamento",
        "orcamentos": "orçamentos",
        "emprestimo": "empréstimo",
        "apresentacao": "apresentação",
        "comunicacao": "comunicação",
        "informacoes": "informações",
        "reunioes": "reuniões",
        "transcricoes": "transcrições",
        "relatorio": "relatório",
        "relatorios": "relatórios",
        "pais": "país",
        "nos": "nós",
        "cafe": "café",
        "paulo": "Paulo",
        "marcus": "Marcus",
    ]

    // Preserve common ambiguous forms even when the system dictionaries are unavailable.
    private static let ambiguousForms: Set<String> = [
        "faca", "esta", "publico", "so", "ate", "sao", "sera", "audio", "pais", "nos", "cafe",
        "cant", "wont", "ill", "lets", "id", "its", "well", "were", "wed", "shed", "hell", "shell",
    ]
    private static let portugueseCompletions = portugueseDiacritics.sorted { $0.key < $1.key }

    // Too short for the endpoint index, or the swap changes an endpoint.
    private static let commonSwaps = [
        "teh": "the", "adn": "and", "taht": "that", "thier": "their", "waht": "what", "wiht": "with",
        "thnaks": "thanks", "tahnks": "thanks", "tahts": "that's", "hte": "the", "woudl": "would",
    ]

    private static let englishContractions: [String: String] = [
        "im": "I'm",
        "ive": "I've",
        "id": "I'd",
        "ill": "I'll",
        "dont": "don't",
        "cant": "can't",
        "wont": "won't",
        "didnt": "didn't",
        "doesnt": "doesn't",
        "isnt": "isn't",
        "arent": "aren't",
        "wasnt": "wasn't",
        "werent": "weren't",
        "havent": "haven't",
        "hasnt": "hasn't",
        "hadnt": "hadn't",
        "wouldnt": "wouldn't",
        "couldnt": "couldn't",
        "shouldnt": "shouldn't",
        "thats": "that's",
        "theres": "there's",
        "theyre": "they're",
        "youre": "you're",
        "youve": "you've",
        "youll": "you'll",
        "hes": "he's",
        "shes": "she's",
        "weve": "we've",
        "well": "we'll",
        "were": "we're",
        "wed": "we'd",
        "shed": "she'd",
        "hell": "he'll",
        "shell": "she'll",
        "its": "it's",
        "theyll": "they'll",
        "theyve": "they've",
        "theyd": "they'd",
        "youd": "you'd",
        "wouldve": "would've",
        "shouldve": "should've",
        "couldve": "could've",
        "mightve": "might've",
        "mustve": "must've",
        "whats": "what's",
        "whos": "who's",
        "wheres": "where's",
        "hows": "how's",
        "lets": "let's",
    ]

    private static let commonNextWordsPT: [String] = ["que", "para", "com", "não", "está"]
    private static let commonNextWordsEN: [String] = ["the", "to", "for", "and", "with"]

    /// Normalized QWERTY unit coordinates `(x, y)` used to score physical key-slip distance.
    private static let qwertyPositions: [Character: (Double, Double)] = {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        let rowOffsets = [0.0, 0.35, 0.85]
        var map: [Character: (Double, Double)] = [:]
        for (rowIdx, row) in rows.enumerated() {
            for (colIdx, ch) in row.enumerated() {
                map[ch] = (Double(colIdx) + rowOffsets[rowIdx], Double(rowIdx))
            }
        }
        return map
    }()

    public var isAutocorrectEnabled: Bool

    public init(isAutocorrectEnabled: Bool = true) {
        self.isAutocorrectEnabled = isAutocorrectEnabled
    }

    public func currentWordPrefix(in contextBefore: String?) -> String {
        guard let contextBefore, !contextBefore.isEmpty else { return "" }
        var start = contextBefore.endIndex
        while start > contextBefore.startIndex {
            let previous = contextBefore.index(before: start)
            let ch = contextBefore[previous]
            guard ch.isLetter || ch.isNumber || ch == "'" || ch == "’" || ch == "-" else { break }
            start = previous
        }
        return String(contextBefore[start...])
    }

    /// Evaluates 3 strip suggestions for the word currently being typed before the cursor,
    /// uniting Custom Dictionary (`ReplacementRule` + `personalVocabulary` + `UILexicon`),
    /// learned words, and simultaneous bilingual `pt-BR` / `en-US` spellchecking.
    public mutating func suggestions(
        contextBefore: String?,
        primaryLanguage: SupportedLanguage,
        checker: any KeyboardSpellChecking,
        learnedWords: [String],
        personalVocabulary: [String],
        replacementRules: [ReplacementRule],
        lexiconTerms: [String],
        pendingRevert: LastAutocorrection? = nil,
        bundledCorrection: ((String) -> String?)? = nil,
        bundledCompletions: ((String, SupportedLanguage) -> [String])? = nil
    ) -> [KeyboardSuggestion] {
        let token = currentWordPrefix(in: contextBefore)
        if token.isEmpty {
            if let pendingRevert {
                return [
                    KeyboardSuggestion(
                        displayText: "“\(pendingRevert.originalWord)”",
                        replacement: pendingRevert.originalWord,
                        kind: .revert
                    )
                ]
            }
            return nextWordSuggestions(context: contextBefore, primaryLanguage: primaryLanguage)
        }

        let lower = token.lowercased()
        let context = contextBefore ?? ""
        let isURLOrCode = ProtectedSpanScanner.protectsEnd(of: context)
        // 1. Explicit Custom Dictionary / ReplacementRule expansion (exact match -> autoReplace on Space)
        if !isURLOrCode,
           let exactRule = replacementRules.first(where: { $0.isEnabled && $0.find.lowercased() == lower && $0.replace != token }) {
            return [
                KeyboardSuggestion(displayText: "“\(token)”", replacement: token, kind: .keepLiteral),
                KeyboardSuggestion(displayText: exactRule.replace, replacement: exactRule.replace, kind: .primary(autoReplace: isAutocorrectEnabled)),
                KeyboardSuggestion(displayText: exactRule.find, replacement: exactRule.find, kind: .secondary),
            ]
        }

        let source = Vocabulary.Source(learned: learnedWords, personal: personalVocabulary,
                                       rules: replacementRules, lexicon: lexiconTerms)
        if vocabulary.source != source { vocabulary = Vocabulary(source) }
        let customPrefixMatches = vocabulary.matches(token, excluding: lower)

        if isURLOrCode || vocabulary.protected.contains(lower) || token.contains("’") {
            return completionSlots(token, matches: customPrefixMatches)
        }

        // These common accents can be valid words in either dictionary.
        if (lower == "saude" || lower == "voce" || lower == "amanha"), !hasInnerCapitalizationOrAcronym(token),
           let replacement = lower == "saude" ? "saúde" : Self.portugueseDiacritics[lower] {
            let words = context.dropLast(token.count).suffix(32).lowercased().split(whereSeparator: \.isWhitespace)
            let previous = words.last
            let automatic: Bool
            if lower == "saude" {
                // “a” can be a pronoun in “Espero que a saude”.
                let pronoun = previous == "a" && words.dropLast().last == "que"
                let noun = previous == nil || ["a", "de", "da", "à", "minha", "sua", "nossa", "boa", "mais"].contains(previous ?? "")
                automatic = noun && !pronoun
            } else {
                automatic = lower != "voce" || (previous != "sotto" && previous != "mezza")
            }
            return correctionSlots(token, replacement: applyCaseShape(replacement, matching: token),
                                   automatic: automatic, alternative: customPrefixMatches.first)
        }

        // A strong local cue can disambiguate two valid spellings. Skip the two
        // dictionary probes when context alone decides whether a tap is required.
        let cue = contextualLocale(for: lower, token: token, in: context)
        if cue != nil || Self.ambiguousForms.contains(lower),
           let replacement = deterministicCorrection(for: token) {
            let locale = cue ?? (Self.englishContractions[lower] == nil ? Self.ptBRLocale : Self.enUSLocale)
            let alternative = customPrefixMatches.first { $0.lowercased() != replacement.lowercased() }
                ?? checker.completions(forPartialWord: token, language: locale)
                .first { $0.lowercased() != lower && $0.lowercased() != replacement.lowercased() }
            return correctionSlots(token, replacement: replacement, automatic: cue != nil, alternative: alternative)
        }

        // Guard against system dictionaries that accept every garbage string (e.g. broken simulator locale)
        let primaryCode = localeCode(for: primaryLanguage)
        let partnerCode = partnerLocaleCode(for: primaryLanguage)
        let primaryHealthy = !checker.isWordValid("qzxjvkq", language: primaryCode)
        let partnerHealthy = partnerCode.map { !checker.isWordValid("qzxjvkq", language: $0) } ?? false

        // An accent or contraction may be worth suggesting even when the literal is valid.
        let validInPrimary = primaryHealthy && checker.isWordValid(token, language: primaryCode)
        let validInPartner = partnerHealthy && (partnerCode.map { checker.isWordValid(token, language: $0) } ?? false)
        let validWord = validInPrimary || validInPartner
        let completions = collectCompletions(
            prefix: token, customMatches: customPrefixMatches, primaryCode: primaryCode, partnerCode: partnerCode,
            checker: checker, primaryHealthy: primaryHealthy, partnerHealthy: partnerHealthy,
            bundled: { bundledCompletions?(lower, primaryLanguage) ?? [] }
        )

        // 2. Deterministic PT diacritics & EN contractions (works even with Caps Lock like NAO -> NÃO)
        if let deterministic = deterministicCorrection(for: token) {
            let secondary = completions.first(where: { $0.lowercased() != deterministic.lowercased() })
            return correctionSlots(token, replacement: deterministic, automatic: !validWord, alternative: secondary)
        }

        // 3. Preserve valid words and acronyms.
        if validWord || hasInnerCapitalizationOrAcronym(token) || token.count < 2 {
            return completionSlots(token, matches: completions)
        }

        // 4. Rank spellchecker guesses from both active locales using QWERTY proximity + edit distance
        var rawGuesses: [String] = []
        if primaryHealthy {
            rawGuesses.append(contentsOf: checker.guesses(forWord: token, language: primaryCode))
        }
        if let partnerCode, partnerHealthy {
            rawGuesses.append(contentsOf: checker.guesses(forWord: token, language: partnerCode))
        }
        if let local = Self.commonSwaps[lower] ?? bundledCorrection?(lower) {
            rawGuesses.append(local)
        }
        let rankedGuesses = rankCandidates(
            deduplicatedPreservingOrder(rawGuesses).filter { $0.lowercased() != lower },
            forTyped: token
        )

        if let bestGuess = rankedGuesses.first {
            let matchedCaseGuess = applyCaseShape(bestGuess, matching: token)
            let autoReplace = isAutocorrectEnabled
                && token.count >= 3
                && isCloseKeyboardTypo(typed: token, candidate: matchedCaseGuess)
            var slots: [KeyboardSuggestion] = [
                KeyboardSuggestion(displayText: "“\(token)”", replacement: token, kind: .keepLiteral),
                KeyboardSuggestion(displayText: matchedCaseGuess, replacement: matchedCaseGuess, kind: .primary(autoReplace: autoReplace)),
            ]
            let alternatives = customPrefixMatches + rankedGuesses.dropFirst() + completions
            if let runnerUp = alternatives.first(where: { $0.lowercased() != bestGuess.lowercased() }) {
                slots.append(KeyboardSuggestion(displayText: runnerUp, replacement: runnerUp, kind: .secondary))
            }
            return slots
        }

        return completionSlots(token, matches: completions)
    }

    public func nextWordInsertion(_ word: String, contextBefore: String?) -> String {
        let needsSpace = contextBefore?.last.map { ".,;:!?…".contains($0) } ?? false
        return (needsSpace ? " " : "") + word + " "
    }

    private func nextWordSuggestions(context: String?, primaryLanguage: SupportedLanguage) -> [KeyboardSuggestion] {
        let last = context?.last == " " ? context?.suffix(32).split(whereSeparator: \.isWhitespace).last?.lowercased() : nil
        // A clear phrase takes precedence over the configured fallback language.
        let pool: [String] = switch last {
        case "good": ["morning", "afternoon", "evening"]
        case "thank": ["you", "them", "everyone"]
        case "bom": ["dia", "trabalho", "fim"]
        case "boa": ["tarde", "noite", "sorte"]
        case "muito": ["obrigado", "obrigada", "bem"]
        case "tudo": ["bem", "certo", "bom"]
        case "até": ["amanhã", "logo", "mais"]
        case "por": ["favor", "isso", "aqui"]
        case "eu": ["vou", "quero", "preciso"]
        case "você": ["pode", "está", "quer"]
        case "see": ["you", "the", "if"]
        case "please": ["send", "let", "confirm"]
        case "happy": ["birthday", "holidays", "anniversary"]
        case "thanks": ["for", "again", "so"]
        case "have": ["a", "you", "been"]
        case "obrigado", "obrigada": ["por", "pela", "pelo"]
        case "feliz": ["aniversário", "ano", "natal"]
        case "como": ["você", "está", "foi"]
        case "vamos": ["fazer", "marcar", "conversar"]
        default: primaryLanguage == .en ? Self.commonNextWordsEN : Self.commonNextWordsPT
        }
        return pool.prefix(3).map {
            KeyboardSuggestion(displayText: $0, replacement: $0, kind: .nextWord)
        }
    }

    private func collectCompletions(
        prefix: String,
        customMatches: [String],
        primaryCode: String,
        partnerCode: String?,
        checker: any KeyboardSpellChecking,
        primaryHealthy: Bool,
        partnerHealthy: Bool,
        bundled: () -> [String]
    ) -> [String] {
        var candidates = customMatches
        if primaryHealthy {
            candidates.append(contentsOf: checker.completions(forPartialWord: prefix, language: primaryCode))
        }
        if let partnerCode, partnerHealthy {
            candidates.append(contentsOf: checker.completions(forPartialWord: prefix, language: partnerCode))
        }
        let lower = prefix.lowercased()
        let matches = deduplicatedPreservingOrder(candidates).filter { $0.lowercased() != lower }
        guard matches.count < 2, lower.count >= 2 else { return matches }

        let accents = Self.portugueseCompletions.compactMap { $0.key.hasPrefix(lower) ? $0.value : nil }
        let local = (bundled() + accents).map { applyCaseShape($0, matching: prefix) }
        return deduplicatedPreservingOrder(matches + local).filter { $0.lowercased() != lower }
    }

    private func completionSlots(_ token: String, matches: [String]) -> [KeyboardSuggestion] {
        var slots = [KeyboardSuggestion(displayText: "“\(token)”", replacement: token, kind: .keepLiteral)]
        for (index, word) in matches.prefix(2).enumerated() {
            slots.append(KeyboardSuggestion(displayText: word, replacement: word,
                                            kind: index == 0 ? .primary(autoReplace: false) : .secondary))
        }
        return slots
    }

    private func correctionSlots(_ token: String, replacement: String, automatic: Bool,
                                 alternative: String?) -> [KeyboardSuggestion] {
        var slots = [
            KeyboardSuggestion(displayText: "“\(token)”", replacement: token, kind: .keepLiteral),
            KeyboardSuggestion(displayText: replacement, replacement: replacement,
                               kind: .primary(autoReplace: isAutocorrectEnabled && automatic)),
        ]
        if let alternative {
            slots.append(KeyboardSuggestion(displayText: alternative, replacement: alternative, kind: .secondary))
        }
        return slots
    }

    // Only inspect whole preceding words, within the same line. A comma is
    // allowed after an introductory phrase, never between subject and verb.
    private func contextualLocale(for word: String, token: String, in context: String) -> String? {
        switch word {
        case "faca", "esta", "estao", "sao", "sera", "serao", "cant", "wont", "pais", "cafe": break
        default: return nil
        }
        guard token.dropFirst().allSatisfy(\.isLowercase) else { return nil }
        var prefix = context.dropLast(token.count)
        func consumeSpaces() -> Bool {
            let end = prefix.endIndex
            while let c = prefix.last, c.isWhitespace && !c.isNewline { prefix.removeLast() }
            return end != prefix.endIndex
        }
        func precedingWord() -> String? {
            let end = prefix.endIndex
            for _ in 0..<12 {
                guard prefix.last?.isLetter == true else { break }
                prefix.removeLast()
            }
            if let c = prefix.last, !c.isWhitespace && !".!?,:;(".contains(c) { return nil }
            return context[prefix.endIndex..<end].lowercased()
        }
        guard consumeSpaces() else { return nil }
        let comma = prefix.last == ","
        if comma {
            guard word == "faca" else { return nil }
            prefix.removeLast()
        }
        guard let previous = precedingWord() else { return nil }
        switch word {
        case "faca":
            if previous == "favor", consumeSpaces(), precedingWord() == "por" { return Self.ptBRLocale }
            if ["agora", "depois", "então", "entao"].contains(previous) { return Self.ptBRLocale }
            guard !comma else { return nil }
            if ["não", "nao", "nunca", "talvez", "você"].contains(previous) { return Self.ptBRLocale }
            // “Que faca” alone can introduce a noun. Look one word further for a verb cue.
            if ["eu", "ele", "ela", "voce"].contains(previous), consumeSpaces(),
               precedingWord() == "que" { return Self.ptBRLocale }
            // Keep “Você quer que faca?” literal when there is no subject after “que”.
            if previous == "que", consumeSpaces(), let verb = precedingWord(),
               ["quero", "espero", "preciso", "peço", "peco"].contains(verb) { return Self.ptBRLocale }
        case "esta", "sera":
            if previous == "como" {
                // “Como está?” but “quero uma como esta”.
                _ = consumeSpaces()
                if let last = prefix.last, !last.isNewline && !".!?".contains(last) { return nil }
                return Self.ptBRLocale
            }
            if ["ele", "ela", "você", "voce", "isso", "quem", "onde"].contains(previous) { return Self.ptBRLocale }
        case "sao", "estao", "serao":
            if ["eles", "elas", "vocês", "voces", "quais"].contains(previous) { return Self.ptBRLocale }
        case "pais":
            if ["meu", "nosso", "neste", "nesse", "deste", "desse", "do", "no"].contains(previous) { return Self.ptBRLocale }
        case "cafe":
            if ["um", "meu", "tomar", "quero", "de", "do"].contains(previous) { return Self.ptBRLocale }
        case "cant", "wont":
            if ["i", "you", "he", "she", "it", "we", "they"].contains(previous) { return Self.enUSLocale }
        default: break
        }
        return nil
    }

    private func deterministicCorrection(for token: String) -> String? {
        let lower = token.lowercased()
        if let pt = Self.portugueseDiacritics[lower] {
            return applyCaseShape(pt, matching: token)
        }
        if !hasInnerCapitalizationOrAcronym(token), let en = Self.englishContractions[lower] {
            if lower == "im" && token == "im" { return "I'm" }
            return applyCaseShape(en, matching: token)
        }
        return nil
    }

    // Array equality takes the shared-storage fast path between vocabulary changes.
    // Never cache a document, a typed prefix or a spell checker's answer here.
    private struct Vocabulary: Sendable {
        struct Source: Equatable, Sendable {
            let learned, personal: [String]
            let rules: [ReplacementRule]
            let lexicon: [String]
        }

        let source: Source
        let protected: Set<String>
        private var byInitial: [Unicode.Scalar: [String]] = [:]

        init(_ source: Source) {
            self.source = source
            let words = source.personal + source.learned + source.lexicon
            protected = Set(words.map { $0.lowercased() })
            var seen = Set<String>()
            for item in source.rules.filter(\.isEnabled).map(\.replace) + words {
                let word = item.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let initial = Self.initial(word), seen.insert(word.lowercased()).inserted else { continue }
                byInitial[initial, default: []].append(word)
            }
        }

        private static func initial(_ word: String) -> Unicode.Scalar? {
            word.first.map(String.init)?.folding(options: [.caseInsensitive, .diacriticInsensitive],
                                                 locale: nil).unicodeScalars.first
        }

        func matches(_ token: String, excluding lower: String) -> [String] {
            guard let initial = Self.initial(token), let words = byInitial[initial] else { return [] }
            var matches: [String] = []
            for word in words where word.range(of: token, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
                && word.lowercased() != lower {
                matches.append(word)
                if matches.count == 2 { break }
            }
            return matches
        }
    }

    private var vocabulary = Vocabulary(.init(learned: [], personal: [], rules: [], lexicon: []))

    private func hasInnerCapitalizationOrAcronym(_ token: String) -> Bool {
        guard token.count >= 2 else { return false }
        return token.dropFirst().contains(where: \.isUppercase)
    }

    private func localeCode(for language: SupportedLanguage) -> String {
        switch language {
        case .en: Self.enUSLocale
        case .pt, .auto: Self.ptBRLocale
        default: Self.ptBRLocale
        }
    }

    private func partnerLocaleCode(for language: SupportedLanguage) -> String? {
        switch language {
        case .en: Self.ptBRLocale
        default: Self.enUSLocale
        }
    }

    private func rankCandidates(_ candidates: [String], forTyped typed: String) -> [String] {
        let lowerTyped = typed.lowercased()
        guard candidates.count > 1 else { return candidates }
        return candidates.map { (word: $0, cost: typoCost(from: lowerTyped, to: $0.lowercased())) }
            .sorted { $0.cost < $1.cost }
            .map(\.word)
    }

    private func isCloseKeyboardTypo(typed: String, candidate: String) -> Bool {
        let lowerA = typed.lowercased()
        let lowerB = candidate.lowercased()
        guard lowerA.first == lowerB.first || abs(lowerA.count - lowerB.count) <= 1 else {
            return false
        }
        return typoCost(from: lowerA, to: lowerB) <= 2.35
    }

    /// Weighted Damerau/Levenshtein distance where physical QWERTY neighbor substitutions cost < 0.75 instead of 1.0.
    private func typoCost(from source: String, to target: String) -> Double {
        let a = Array(source)
        let b = Array(target)
        let n = a.count
        let m = b.count
        if n == 0 { return Double(m) }
        if m == 0 { return Double(n) }

        // An accidental double tap (or skipped duplicate) is likelier than a neighboring
        // substitution, e.g. “writting” → “writing” rather than “writhing”.
        if abs(n - m) == 1 {
            let (short, long) = n < m ? (a, b) : (b, a)
            let i = short.indices.first { short[$0] != long[$0] } ?? short.count
            if i > 0, long[i - 1] == long[i], short[i...] == long[(i + 1)...] { return 0.4 }
        }

        var dp = Array(repeating: Array(repeating: 0.0, count: m + 1), count: n + 1)
        for i in 0...n { dp[i][0] = Double(i) }
        for j in 0...m { dp[0][j] = Double(j) }

        for i in 1...n {
            for j in 1...m {
                let subCost: Double
                if a[i - 1] == b[j - 1] {
                    subCost = 0.0
                } else {
                    subCost = substitutionCost(a[i - 1], b[j - 1])
                }
                var best = min(
                    dp[i - 1][j] + 1.0,
                    dp[i][j - 1] + 1.0,
                    dp[i - 1][j - 1] + subCost
                )
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    // A transposition preserves both letters, unlike a neighboring key substitution.
                    best = min(best, dp[i - 2][j - 2] + 0.5)
                }
                dp[i][j] = best
            }
        }
        return dp[n][m]
    }

    private func substitutionCost(_ c1: Character, _ c2: Character) -> Double {
        if String(c1).folding(options: .diacriticInsensitive, locale: nil) == String(c2).folding(options: .diacriticInsensitive, locale: nil) {
            return 0.15
        }
        guard let p1 = Self.qwertyPositions[c1], let p2 = Self.qwertyPositions[c2] else {
            return 1.0
        }
        let dx = p1.0 - p2.0
        let dy = p1.1 - p2.1
        let dist = (dx * dx + dy * dy).squareRoot()
        if dist <= 1.25 { return 0.55 }
        if dist <= 2.1 { return 0.8 }
        return 1.0
    }

    private func applyCaseShape(_ replacement: String, matching source: String) -> String {
        guard !source.isEmpty else { return replacement }
        if source.count > 1, source.allSatisfy(\.isUppercase) {
            return replacement.uppercased()
        }
        if let first = source.first, first.isUppercase, let rFirst = replacement.first {
            return String(rFirst).uppercased() + replacement.dropFirst()
        }
        return replacement
    }

    private func deduplicatedPreservingOrder(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}
