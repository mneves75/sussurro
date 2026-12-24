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

/// Abstract spell checker so UIKit `UITextChecker` and fast deterministic unit-test doubles share one engine.
public protocol KeyboardSpellChecking: Sendable {
    func isWordValid(_ word: String, language: String) -> Bool
    func guesses(forWord word: String, language: String) -> [String]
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
    /// No dictionary has this word. A missing one accepts it, because it accepts everything.
    public static let healthProbeWord = "qzxjvkq"

    /// Accents that people leave out and words that they write together.
    private static let portugueseCorrections: [String: String] = [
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
        "pais": "país",
        "nos": "nós",
        "avo": "avó",
        "cafe": "café",
        "paulo": "Paulo",
        "marcus": "Marcus",
        "concerteza": "com certeza",
        "comcerteza": "com certeza",
        "denovo": "de novo",
        "derrepente": "de repente",
        "derepente": "de repente",
        "devolta": "de volta",
        "porfavor": "por favor",
        "porisso": "por isso",
        "apartir": "a partir",
        "oque": "o que",
        "agente": "a gente",
        "encima": "em cima",
        "afim": "a fim",
    ]

    // Preserve common ambiguous forms even when the system dictionaries are unavailable.
    private static let ambiguousForms: Set<String> = [
        "faca", "esta", "publico", "so", "ate", "sao", "sera", "audio", "pais", "nos", "avo", "cafe", "eh", "agente", "encima", "afim",
        "cant", "wont", "ill", "lets", "id", "its", "well", "were", "wed", "shed", "hell", "shell",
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

    /// From this rank on, a name is hardly likelier than a slip in a common word.
    private static let rareName: Float = 14
    private static let commonNextWordsPT: [String] = ["que", "para", "com", "não", "está"]
    private static let commonNextWordsEN: [String] = ["the", "to", "for", "and", "with"]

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

    /// The three slots of the strip for the word before the cursor.
    ///
    /// Replacement rules come first, then the user's own words: `personalVocabulary`, `learnedWords` and
    /// `lexiconTerms`, the contacts and shortcuts from `UILexicon`. The bundled `lexicon` ranks all other
    /// completions and corrections, and iOS (`checker`) judges them. Its guesses are the last resort.
    public mutating func suggestions(
        contextBefore: String?,
        primaryLanguage: SupportedLanguage,
        checker: any KeyboardSpellChecking,
        learnedWords: [String],
        personalVocabulary: [String],
        replacementRules: [ReplacementRule],
        lexiconTerms: [String],
        pendingRevert: LastAutocorrection? = nil,
        lexicon: KeyboardLexicon? = nil
    ) -> [KeyboardSuggestion] {
        // Limit the synchronous work per key. Preserve an uncertain path or code span across a cut.
        let before = contextBefore ?? ""
        let tail = before.suffix(256)
        if tail.startIndex != before.startIndex,
           !tail.contains(where: \.isWhitespace) || before[..<tail.startIndex].utf8.contains(UInt8(ascii: "`")) { return [] }
        let context = String(tail)
        let token = currentWordPrefix(in: context)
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
        let lexicon = lexicon?.isReady == true ? lexicon : nil
        if lexicon?.allowsSuggestion(token) == false { return completionSlots(token, matches: []) }
        let isURLOrCode = ProtectedSpanScanner.protectsEnd(of: context)
        // 1. Explicit Custom Dictionary / ReplacementRule expansion (exact match -> autoReplace on Space)
        if !isURLOrCode,
           let exactRule = replacementRules.first(where: { $0.isEnabled && $0.find.lowercased() == lower && $0.replace != token }) {
            guard lexicon?.allowsSuggestion(exactRule.replace) == true else { return completionSlots(token, matches: []) }
            return [
                KeyboardSuggestion(displayText: "“\(token)”", replacement: token, kind: .keepLiteral),
                KeyboardSuggestion(displayText: exactRule.replace, replacement: exactRule.replace, kind: .primary(autoReplace: isAutocorrectEnabled)),
                KeyboardSuggestion(displayText: exactRule.find, replacement: exactRule.find, kind: .secondary),
            ]
        }

        let source = Vocabulary.Source(learned: learnedWords, personal: personalVocabulary,
                                       rules: replacementRules, contacts: lexiconTerms)
        if vocabulary.source != source { vocabulary = Vocabulary(source) }
        let customPrefixMatches = lexicon.map { vocabulary.matches(token, excluding: lower).filter($0.allowsSuggestion) } ?? []

        // No listed word is this long, and iOS needs many milliseconds to guess at a pasted key.
        if isURLOrCode || token.count > 24 || vocabulary.protects(lower, endOf: before) || token.contains("’") {
            return completionSlots(token, matches: customPrefixMatches)
        }

        // These common accents can be valid words in either dictionary.
        if (lower == "saude" || lower == "voce" || lower == "amanha"), !hasInnerCapitalizationOrAcronym(token),
           let replacement = lower == "saude" ? "saúde" : Self.portugueseCorrections[lower] {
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

        let dictionaries = Dictionaries(checker, lexicon: lexicon, primary: primaryLanguage)
        let ranking = lexicon?.ranking(after: context.dropLast(token.count), primary: primaryLanguage)
        func completions(besides shown: String? = nil) -> [String] {
            collectCompletions(for: token, besides: shown, customMatches: customPrefixMatches,
                               ranked: ranking?.completions(for: token) ?? [])
        }

        // A strong local cue can disambiguate two valid spellings. “Do” and “no” are English words too.
        let isEnglish = ranking.map { $0.first == .en && $0.isClear } ?? false
        let cue = contextualLocale(for: lower, token: token, in: context).flatMap { isEnglish && $0 == Self.ptBRLocale ? nil : $0 }
        if cue != nil || Self.ambiguousForms.contains(lower),
           let replacement = deterministicCorrection(for: token) {
            return correctionSlots(token, replacement: replacement, automatic: cue != nil,
                                   alternative: completions(besides: replacement).first)
        }

        // 2. Deterministic PT diacritics & EN contractions (works even with Caps Lock like NAO -> NÃO).
        // An accent or contraction may be worth suggesting even when the literal is valid.
        let (listed, isListed) = lexicon?.spelling(of: token) ?? (nil, false)
        let spelling = listed.map { applyCaseShape($0.word, matching: token) }
        // iOS takes longer to answer than the lists, so it comes last.
        let validWord = isListed || spelling == token || isLaughter(lower) || dictionaries.accept(token)
        if let deterministic = deterministicCorrection(for: token) {
            // iOS takes “im” and “thats” for words. English needs the apostrophe, but in Portuguese “whats” is WhatsApp.
            let isContraction = deterministic.contains("'")
            let isWord = validWord || (isContraction && lexicon?.lists(token, in: .pt) == true)
            return correctionSlots(token, replacement: deterministic, automatic: !isWord || (isContraction && ranking?.first == .en),
                                   alternative: completions(besides: deterministic).first)
        }

        // 3. Names and brands may lack only their capitals. Preserve other valid words and acronyms.
        let isAcronym = hasInnerCapitalizationOrAcronym(token)
        if !isAcronym, let listed, let spelling, spelling != token {
            // “They march” is as good as “in March”, and “contrato.pdf” is a file.
            let isPronoun = token == "i" && ranking?.first == .en
            let isOnlyName = listed.isReviewed || (token.count > 2 && !validWord && !dictionaries.list(token))
            guard isPronoun || (isOnlyName && context.dropLast(token.count).last != ".") else {
                return completionSlots(token, matches: completions())
            }
            // “Acim” is a surname, but more people miss the last letter of “acima”. Step 4 weighs both.
            if isPronoun || listed.isReviewed || (ranking?.rank(of: token) ?? 0) < Self.rareName {
                return correctionSlots(token, replacement: spelling, automatic: true, alternative: completions(besides: spelling).first)
            }
        }
        // During initial load or memory recovery an iOS guess can overwrite a listed word.
        guard let ranking else { return completionSlots(token, matches: []) }
        if validWord || isAcronym || token.count < 2 || dictionaries.list(token) {
            return completionSlots(token, matches: completions())
        }

        // 4. Find the likeliest slip.
        let fixes = corrections(for: token, ranking: ranking, dictionaries: dictionaries)
        guard let best = fixes.first, best.word != token else { return completionSlots(token, matches: completions()) }
        // Space adds a missing last letter only if one listed word clearly fits. “Mensage” is “mensagem”, but “filh” can
        // be “filho” or “filha”. Longer endings always need a tap.
        let lead = fixes.dropFirst().first.map { $0.score - best.score } ?? 1
        let isCertain = (best.missingEnding == 0 && !best.isDoubtful) || (best.missingEnding < 2 && best.isListed && lead >= 0.4)
        // A longer word leaves less doubt. Names and slang nobody listed would otherwise turn into rare words.
        let limit = token.count == 3 ? 1.5 : 1.2 + 0.15 * Double(token.count)
        guard isAutocorrectEnabled, isCertain, token.count >= 3, best.score <= limit else {
            return completionSlots(token, matches: deduplicatedPreservingOrder(completions() + fixes.map(\.word)))
        }
        // The middle slot shows what Space will insert. An unfinished word needs the other one.
        return correctionSlots(token, replacement: best.word, automatic: true,
                               alternative: completions(besides: best.word).first ?? fixes.dropFirst().first?.word)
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

    /// Up to two words for the strip: the user's own vocabulary, then the ranked words.
    private func collectCompletions(for token: String, besides shown: String?, customMatches: [String],
                                    ranked: [KeyboardLexicon.Candidate]) -> [String] {
        var hidden = Set([shown?.lowercased() ?? ""])
        var matches = customMatches.filter { hidden.insert($0.lowercased()).inserted }
        for candidate in ranked where matches.count < 2 {
            // “Usa” is a word, so “USA” only competes for a slot with “usar”.
            let word = applyCaseShape(candidate.word, matching: token)
            if word != token, hidden.insert(word.lowercased()).inserted { matches.append(word) }
        }
        return matches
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
            if ["i", "you", "he", "she", "it", "we", "they", "this", "that", "there", "who", "which", "what"].contains(previous) {
                return Self.enUSLocale
            }
        default: break
        }
        return nil
    }

    private func deterministicCorrection(for token: String) -> String? {
        let lower = token.lowercased()
        if let pt = Self.portugueseCorrections[lower] {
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
            let contacts: [String]
        }

        let source: Source
        private let protected: Set<String>
        private let writtenPhrases: [String]
        private let longestPhrase: Int
        private let contacts: Set<String>
        private var byInitial: [Unicode.Scalar: [String]] = [:]

        init(_ source: Source) {
            self.source = source
            let written = source.rules.filter(\.isEnabled).map(\.replace)
            let words = written + source.personal + source.learned + source.contacts
            protected = Set(words.map { $0.lowercased() })
            writtenPhrases = written.filter { !$0.allSatisfy(\.isLetter) }.map { $0.lowercased() }
            longestPhrase = writtenPhrases.map(\.count).max() ?? 0
            contacts = Set(source.contacts).subtracting(source.personal + source.learned)
            var seen = Set<String>()
            for item in words {
                let word = item.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let initial = Self.initial(word), seen.insert(word.lowercased()).inserted else { continue }
                byInitial[initial, default: []].append(word)
            }
        }

        private static func initial(_ word: String) -> Unicode.Scalar? {
            word.first.map(String.init)?.folding(options: [.caseInsensitive, .diacriticInsensitive],
                                                 locale: nil).unicodeScalars.first
        }

        /// Whether the word before the cursor is the user's own, or ends a phrase that a rule wrote.
        func protects(_ lower: String, endOf context: String) -> Bool {
            if protected.contains(lower) { return true }
            guard !writtenPhrases.isEmpty else { return false }
            let text = context.suffix(longestPhrase + 1).lowercased()
            return writtenPhrases.contains { text.hasSuffix($0) && text.dropLast($0.count).last?.isLetter != true }
        }

        func matches(_ token: String, excluding lower: String) -> [String] {
            guard let initial = Self.initial(token), let words = byInitial[initial] else { return [] }
            var matches: [String] = []
            // A contact starts with almost any letter, so names wait for the third one and leave a slot free.
            var skipsContacts = token.count < 3
            for word in words where word.range(of: token, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
                && word.lowercased() != lower && !(skipsContacts && contacts.contains(word)) {
                matches.append(word)
                if matches.count == 2 { break }
                skipsContacts = skipsContacts || contacts.contains(word)
            }
            return matches
        }
    }

    private var vocabulary = Vocabulary(.init(learned: [], personal: [], rules: [], contacts: []))

    private func hasInnerCapitalizationOrAcronym(_ token: String) -> Bool {
        guard token.count >= 2 else { return false }
        return token.dropFirst().contains(where: \.isUppercase)
    }

    /// Both system dictionaries. One that iOS lacks accepts every string, so the bundled list takes its place.
    private struct Dictionaries {
        private let checker: any KeyboardSpellChecking
        private let lexicon: KeyboardLexicon?
        private var codes: [String] = []
        private var missing: [SupportedLanguage] = []

        init(_ checker: any KeyboardSpellChecking, lexicon: KeyboardLexicon?, primary: SupportedLanguage) {
            self.checker = checker
            self.lexicon = lexicon
            for language in KeyboardLexicon.languages(first: primary) {
                let code = Self.code(language)
                if checker.isWordValid(healthProbeWord, language: code) { missing.append(language) } else { codes.append(code) }
            }
        }

        private static func code(_ language: SupportedLanguage) -> String { language == .en ? enUSLocale : ptBRLocale }

        /// Whether iOS knows the word.
        func accept(_ word: String) -> Bool {
            codes.contains { checker.isWordValid(word, language: $0) }
        }

        /// Whether iOS knows the word in Portuguese.
        func acceptInPortuguese(_ word: String) -> Bool {
            codes.contains(ptBRLocale) && checker.isWordValid(word, language: ptBRLocale)
        }

        /// Whether a list that replaces a missing dictionary has the word.
        func list(_ word: String) -> Bool {
            missing.contains { lexicon?.lists(word, in: $0) == true }
        }

        func guesses(for word: String) -> [String] {
            codes.flatMap { checker.guesses(forWord: word, language: $0) }
        }

        /// The word as a name, when iOS accepts it that way.
        func capitalized(_ word: String) -> String? {
            let name = word.prefix(1).uppercased() + word.dropFirst()
            return name != word && accept(name) ? name : nil
        }
    }

    private func isLaughter(_ lower: String) -> Bool {
        lower.count > 3 && Set(lower).count < 3
    }

    private struct Correction {
        let word: String
        /// Typing distance plus rarity. The lowest wins.
        let score: Double
        /// How many letters the word adds, when it only continues what was typed.
        let missingEnding: Int
        let isListed: Bool
        /// Whether it changes a letter instead of adding accents and capitals.
        let isSlip: Bool
        /// Whether it changes the letters of a rare name or splits a word. “Novadigital” is a brand.
        let isDoubtful: Bool
    }

    /// The words the user may have meant, likeliest first.
    private func corrections(for token: String, ranking: KeyboardLexicon.Ranking, dictionaries: Dictionaries) -> [Correction] {
        func candidates(_ words: [String]) -> [KeyboardLexicon.Candidate] {
            words.filter(ranking.allowsSuggestion).map { word in
                KeyboardLexicon.Candidate(word: word, isOffered: true, rank: ranking.rank(of: word))
            }
        }
        let near = rank(ranking.neighbors(of: token), areListed: true, for: token)
        // The lists miss rarer words. “Mostrarao” lacks an accent, so it is “mostrarão” rather than a slip for “mostraram”.
        if near.first?.isSlip != false, let accented = TypingDistance.accentedForms(of: token).lazy
            .map({ applyCaseShape($0, matching: token) }).first(where: dictionaries.acceptInPortuguese) {
            let accented = rank(candidates([accented]), areListed: false, for: token)
            return (accented + near).sorted { $0.score < $1.score }
        }
        guard near.isEmpty else { return near }
        // iOS takes several milliseconds to guess, but it also knows names and longer slips.
        let name = token.count > 3 ? dictionaries.capitalized(token) : nil
        return rank(candidates([name].compactMap { $0 } + dictionaries.guesses(for: token)), areListed: false, for: token)
    }

    private func rank(_ candidates: [KeyboardLexicon.Candidate], areListed: Bool, for token: String) -> [Correction] {
        guard let typed = TypingDistance.keys(token) else { return [] }
        var scored = candidates.compactMap { candidate in
            TypingDistance.keys(candidate.word).map { keys in
                let cost = TypingDistance.cost(typed, keys)
                let score = cost + 0.1 * Double(candidate.rank)
                let isRareName = cost == 0 && candidate.isOffered && candidate.rank >= Self.rareName
                // People skip accents on purpose but hit a wrong key by accident. “Doi” is “dói”, although “foi” is far more common.
                let isDeliberate = cost < TypingDistance.smallestSlip && !isRareName
                return (candidate: candidate, cost: cost, score: score, order: isDeliberate ? score - 0.35 : score,
                        missingEnding: TypingDistance.missingEnding(of: typed, in: keys), isRareName: isRareName)
            }
        }
        // Whatever iOS thinks of “lara”, it is no slip for “para”. At most it lacks a capital or an accent.
        if scored.contains(where: { $0.cost == 0 && !$0.isRareName }) {
            scored.removeAll { $0.cost >= TypingDistance.smallestSlip }
        }
        let isRareName = scored.contains(where: \.isRareName)
        var ranked: [Correction] = []
        for (candidate, cost, score, _, missingEnding, _) in scored.sorted(by: { $0.order < $1.order }) where ranked.count < 2 {
            // A word that nobody vouches for is still what the user typed.
            guard let word = candidate.isOffered ? candidate.word : cost == 0 ? token : nil,
                  !ranked.contains(where: { $0.word.lowercased() == word.lowercased() }) else { continue }
            let isSlip = cost >= TypingDistance.smallestSlip
            ranked.append(Correction(word: applyCaseShape(word, matching: token), score: score, missingEnding: missingEnding,
                                     isListed: areListed, isSlip: isSlip,
                                     isDoubtful: isSlip && (isRareName || word.contains { $0 == " " || $0 == "-" })))
        }
        return ranked
    }

    private func applyCaseShape(_ replacement: String, matching source: String) -> String {
        guard !source.isEmpty else { return replacement }
        if source.count > 1, source.allSatisfy(\.isUppercase) {
            return replacement.uppercased()
        }
        // Keep “iPhone” and “WhatsApp” as they are at the start of a sentence.
        if source.first?.isUppercase == true, !replacement.dropFirst().contains(where: \.isUppercase) {
            return replacement.prefix(1).uppercased() + replacement.dropFirst()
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
