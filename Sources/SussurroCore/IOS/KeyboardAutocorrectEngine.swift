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
    /// Completions of a partial word, likeliest first. Defaults to none so lightweight test doubles only implement guesses.
    func completions(forPartialWord word: String, language: String) -> [String]
    /// True during mid-word keystroke passes where multi-probe system spelling checks should be deferred until pause or boundary.
    var defersDeepSystemProbes: Bool { get }
    /// Signals to a deferring wrapper (such as `QuickSpelling`) that a deferred check was skipped and should run on pause or Space.
    func noteDeferredLookup()
}

extension KeyboardSpellChecking {
    public func completions(forPartialWord word: String, language: String) -> [String] { [] }
    public var defersDeepSystemProbes: Bool { false }
    public func noteDeferredLookup() {}
}

/// One `(typed, correction)` pair the user rejected on Space. Negative learning blocks
/// automatic replacement of that pair while still allowing it as a tappable suggestion.
public struct RejectedCorrectionPair: Hashable, Sendable {
    public let typed: String
    public let correction: String

    public init(typed: String, correction: String) {
        self.typed = typed.lowercased()
        self.correction = correction.lowercased()
    }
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
        "video": "vídeo",
        "videos": "vídeos",
        "camera": "câmera",
        "sofa": "sofá",
        "cade": "cadê",
        "la": "lá",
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
        "ca": "cá",
        "pe": "pé",
        "fe": "fé",
        "da": "dá",
        "mes": "mês",
        "cameras": "câmeras",
        "area": "área",
        "areas": "áreas",
        "serie": "série",
        "series": "séries",
        "alem": "além",
        "porem": "porém",
        "atraves": "através",
        "apos": "após",
        "alias": "aliás",
        "atras": "atrás",
        "parabens": "parabéns",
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
        "alemdisso": "além disso",
        "naosei": "não sei",
        "tudobem": "tudo bem",
        "bomdia": "bom dia",
        "boatarde": "boa tarde",
        "boanoite": "boa noite",
        "ateamanha": "até amanhã",
        "atelogo": "até logo",
        "semduvida": "sem dúvida",
        "semproblema": "sem problema",
    ]

    // Preserve common ambiguous forms even when the system dictionaries are unavailable.
    private static let ambiguousForms: Set<String> = [
        "faca", "esta", "publico", "so", "ate", "sao", "sera", "audio", "pais", "nos", "avo", "cafe", "eh",
        "agente", "encima", "afim", "oque", "la", "ca", "pe", "fe", "da", "sofa",
        "video", "videos", "camera", "cameras", "area", "areas", "serie", "series",
        "cant", "wont", "ill", "lets", "id", "its", "well", "were", "wed", "shed", "hell", "shell",
    ]

    /// Words valid in English without accents that always take their accent in clear Portuguese prose.
    private static let clearPortugueseAccents: Set<String> = [
        "so", "ate", "audio", "eh", "cafe", "sera", "sofa",
        "video", "videos", "camera", "cameras", "area", "areas",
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

    /// Cumulative replay trials. None participates in the automatic edit decision.
    public enum CompletionMode: String, CaseIterable, Sendable {
        case baseline, reorder, retrieve, split
    }
    public var completionMode: CompletionMode = .baseline
    public var isAutocorrectEnabled: Bool

    public init(isAutocorrectEnabled: Bool = true) {
        self.isAutocorrectEnabled = isAutocorrectEnabled
    }

    public func currentWordPrefix(in contextBefore: String?) -> String {
        guard let contextBefore, !contextBefore.isEmpty else { return "" }
        // Byte fast path for ASCII trailing token (letters, digits, apostrophe, hyphen). Non-ASCII uses exact Character rules.
        let u = contextBefore.utf8
        var pos = u.endIndex
        var allAscii = true
        while pos > u.startIndex {
            let prev = u.index(before: pos)
            let b = u[prev]
            if b >= 0x80 { allAscii = false; break }
            let ok = (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57) || b == 39 || b == 45
            guard ok else { break }
            pos = prev
        }
        if allAscii {
            return String(decoding: u[pos...], as: UTF8.self)
        }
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
        lexicon: KeyboardLexicon? = nil,
        touchTrace: TouchTrace? = nil,
        rejectedCorrections: Set<RejectedCorrectionPair> = []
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

        let plainToken = KeyboardSmartPunctuation.plain(token)
        let lower = Self.fastLower(plainToken)
        let rejectedTargets: [String] = rejectedCorrections.isEmpty ? [] : rejectedCorrections.compactMap {
            KeyboardSmartPunctuation.plain($0.typed) == lower ? KeyboardSmartPunctuation.plain($0.correction) : nil
        }
        let lexicon = lexicon?.isReady == true ? lexicon : nil
        if lexicon?.allowsSuggestion(plainToken) == false { return completionSlots(token, matches: []) }

        let source = Vocabulary.Source(learned: learnedWords, personal: personalVocabulary,
                                       rules: replacementRules, contacts: lexiconTerms)
        if vocabulary.source != source { vocabulary = Vocabulary(source) }
        let isURLOrCode = ProtectedSpanScanner.protectsEnd(of: context)
        // 1. Explicit Custom Dictionary / ReplacementRule expansion (O(1) lookup -> autoReplace on Space)
        if !isURLOrCode,
           let exactRule = vocabulary.exactRule(for: lower),
           exactRule.replace != token, KeyboardSmartPunctuation.plain(exactRule.replace) != plainToken {
            guard lexicon?.allowsSuggestion(exactRule.replace) == true else { return completionSlots(token, matches: []) }
            return [
                KeyboardSuggestion(displayText: "“\(token)”", replacement: token, kind: .keepLiteral),
                KeyboardSuggestion(displayText: exactRule.replace, replacement: exactRule.replace, kind: .primary(autoReplace: isAutocorrectEnabled)),
                KeyboardSuggestion(displayText: exactRule.find, replacement: exactRule.find, kind: .secondary),
            ]
        }

        let customPrefixMatches = lexicon.map { lex in
            vocabulary.matches(plainToken, excluding: lower).filter { entry in
                entry.isExplicit ? lex.allowsSuggestion(entry.word) : lex.allowsSystemSuggestion(entry.word, in: primaryLanguage)
            }.map(\.word)
        } ?? []

        // No listed word is this long, and iOS needs many milliseconds to guess at a pasted key.
        if isURLOrCode || token.count > 24 || vocabulary.protects(lower, endOf: before) {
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
                                   automatic: automatic, alternative: customPrefixMatches.first, rejectedTargets: rejectedTargets)
        }

        let dictionaries = Dictionaries(checker, lexicon: lexicon, primary: primaryLanguage)
        let ranking = lexicon?.ranking(after: context.dropLast(token.count), primary: primaryLanguage)
        var cachedSystemCompletions: [String]?
        func systemCompletions() -> [String] {
            if let cachedSystemCompletions { return cachedSystemCompletions }
            var out: [String] = []
            var seen: Set<String> = [lower]
            for language in KeyboardLexicon.languages(first: primaryLanguage) {
                let code = language == .en ? Self.enUSLocale : Self.ptBRLocale
                for raw in checker.completions(forPartialWord: plainToken, language: code) {
                    let item = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    // iOS suggestions never bypass the bundled vulgar or unoffered-word (`?`) filter.
                    guard item.count > token.count, item.count <= token.count + 8,
                          item.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }),
                          lexicon?.allowsSystemSuggestion(item, in: language) == true else { continue }
                    let shaped = applyCaseShape(item, matching: token)
                    if seen.insert(KeyboardSmartPunctuation.plain(shaped).lowercased()).inserted { out.append(shaped) }
                    if out.count >= 8 { break }
                }
            }
            cachedSystemCompletions = out
            return out
        }
        var cachedRankedCompletions: [KeyboardLexicon.Candidate]?
        func rankedCompletions() -> [KeyboardLexicon.Candidate] {
            if let hit = cachedRankedCompletions { return hit }
            let value = ranking?.completions(for: plainToken) ?? []
            cachedRankedCompletions = value
            return value
        }
        func completions(besides shown: String? = nil, allowSplit: Bool = false) -> [String] {
            let matches = collectCompletions(for: token, besides: shown, customMatches: customPrefixMatches,
                                             ranked: rankedCompletions(), system: systemCompletions)
            guard shown == nil, completionMode != .baseline, customPrefixMatches.isEmpty,
                  rejectedTargets.isEmpty, pendingRevert == nil, let ranking else { return matches }
            return contextualCompletions(matches, token: token, context: context, ranking: ranking,
                                         ranked: rankedCompletions(), allowSplit: allowSplit)
        }

        // A strong local cue (or unambiguous Portuguese sentence context for EN-only ASCII spellings)
        // disambiguates two valid spellings. “Do” and “no” are English words too.
        let isEnglish = ranking.map { $0.first == .en && $0.isClear } ?? false
        let isClearPortuguese = ranking.map { $0.first == .pt && $0.isClear } ?? false
        let prefersPT = ranking.map { $0.first == .pt } ?? (primaryLanguage != .en)
        let cueResult = contextualCorrection(for: lower, token: plainToken, in: context, prefersPT: prefersPT, isEnglish: isEnglish)
        let clearPTAccent = isClearPortuguese && Self.clearPortugueseAccents.contains(lower) && !hasInnerCapitalizationOrAcronym(plainToken)
        if let cueResult {
            let replacement = applyCaseShape(cueResult.replacement, matching: token)
            return correctionSlots(token, replacement: replacement, automatic: true,
                                   alternative: completions(besides: replacement).first, rejectedTargets: rejectedTargets)
        }
        if clearPTAccent, let replacement = deterministicCorrection(for: plainToken) {
            let shaped = applyCaseShape(replacement, matching: token)
            return correctionSlots(token, replacement: shaped, automatic: true,
                                   alternative: completions(besides: shaped).first, rejectedTargets: rejectedTargets)
        }
        if Self.ambiguousForms.contains(lower), let replacement = deterministicCorrection(for: plainToken) {
            let shaped = applyCaseShape(replacement, matching: token)
            return correctionSlots(token, replacement: shaped, automatic: false,
                                   alternative: completions(besides: shaped).first, rejectedTargets: rejectedTargets)
        }

        // 2. Deterministic PT diacritics & EN contractions (works even with Caps Lock like NAO -> NÃO).
        // An accent or contraction may be worth suggesting even when the literal is valid.
        let (listed, isListed) = lexicon?.spelling(of: plainToken) ?? (nil, false)
        let spelling = listed.map { applyCaseShape($0.word, matching: token) }
        // iOS takes longer to answer than the lists, so it comes last.
        let validWord = isListed || spelling == token || isLaughter(lower) || dictionaries.accept(plainToken)
            || isPortugueseElision(plainToken, lexicon: lexicon, dictionaries: dictionaries)
        if let deterministic = deterministicCorrection(for: plainToken) {
            let shaped = applyCaseShape(deterministic, matching: token)
            // iOS takes “im” and “thats” for words. English needs the apostrophe, but in Portuguese “whats” is WhatsApp.
            let isContraction = deterministic.contains("'")
            let keepEnglishLiteral = !prefersPT && (lower == "mes" || lower == "apos")
            let isWord = validWord || keepEnglishLiteral || (isContraction && lexicon?.lists(plainToken, in: .pt) == true)
            let ptCollisionRestore = !isContraction && !Self.ambiguousForms.contains(lower)
                && ranking?.first == .pt
                && lexicon?.portugueseExactExists(plainToken) != true
                && (!dictionaries.acceptInPortuguese(plainToken) || lower == "cade")
            return correctionSlots(token, replacement: shaped,
                                   automatic: !isWord || (isContraction && ranking?.first == .en) || ptCollisionRestore,
                                   alternative: completions(besides: shaped).first, rejectedTargets: rejectedTargets)
        }

        let isAcronym = hasInnerCapitalizationOrAcronym(plainToken)
        // 2b. Portuguese-only accented words whose bare spelling exists in English (e.g. irmã, chão, mão, João, francês, área).
        // Runs before Step 3 so English surnames (Chao, Mao, Joao, Frances) never short-circuit or overwrite them.
        // Never overrides a bare word accepted by iOS Portuguese (e.g. verb "mascara" vs noun "máscara").
        if !isAcronym, let lexicon, let ranking, ranking.first == .pt,
           !Self.ambiguousForms.contains(lower), !["ta", "to"].contains(lower),
           let restore = lexicon.portugueseAccentRestore(for: plainToken),
           !dictionaries.acceptInPortuguese(plainToken),
           restore.match.rank <= 12.8, restore.match.rank <= restore.englishRank + 1.5 {
            let shortClearPT = ["ne", "va", "ve", "fe", "po"].contains(lower)
            let autoRestore = (ranking.isClear && (token.count >= 3 || shortClearPT))
                || (token.count >= 3 && restore.match.rank + 3.0 <= restore.englishRank)
            if autoRestore {
                let replacement = applyCaseShape(restore.match.word, matching: token)
                return correctionSlots(token, replacement: replacement, automatic: true,
                                       alternative: completions(besides: replacement).first, rejectedTargets: rejectedTargets)
            }
        }

        // 3. Names and brands may lack only their capitals. Preserve other valid words and acronyms.
        if !isAcronym, let listed, let spelling, spelling != token {
            // “They march” is as good as “in March”, and “contrato.pdf” is a file.
            let isPronoun = plainToken == "i" && ranking?.first == .en
            let isOnlyName = listed.isReviewed || (token.count > 2 && !validWord && !dictionaries.list(plainToken))
            guard isPronoun || (isOnlyName && context.dropLast(token.count).last != ".") else {
                return completionSlots(token, matches: completions())
            }
            // “Acim” is a surname, but more people miss the last letter of “acima”. Step 4 weighs both.
            if isPronoun || listed.isReviewed || (ranking?.rank(of: plainToken) ?? 0) < Self.rareName {
                return correctionSlots(token, replacement: spelling, automatic: true, alternative: completions(besides: spelling).first,
                                       rejectedTargets: rejectedTargets)
            }
        }
        // During initial load or memory recovery an iOS guess can overwrite a listed word.
        guard let ranking else { return completionSlots(token, matches: []) }
        if validWord || isAcronym || token.count < 2 || dictionaries.list(plainToken) {
            return completionSlots(token, matches: completions())
        }

        // Finger positions can resolve adjacent keys, but they don't explain a skipped,
        // repeated or transposed letter. Rank those edits even when all taps were centered.
        let fixes = corrections(for: token, plainToken: plainToken, ranking: ranking, dictionaries: dictionaries, checker: checker)
        if fixes.first?.word == token {
            return completionSlots(token, matches: completions())
        }
        let trace = touchTrace.flatMap { $0.points(for: token) == nil ? nil : $0 }
        let limit = token.count == 3 ? 1.5 : 1.2 + 0.15 * Double(token.count)
        if let best = fixes.first, !best.isDoubtful, token.count >= 3, best.score <= limit,
           isAccentOnlyFix(best.word, token: token),
           (trace == nil || best.rank < 13.0) {
            return correctionSlots(token, replacement: best.word, automatic: true,
                                   alternative: completions(besides: best.word).first, rejectedTargets: rejectedTargets)
        }
        // Skip spatial beam during mid-word typing when ordinary prefix completions exist,
        // unless a rare accent candidate would otherwise preempt spatial decoding (e.g. fuca -> fica vs fuça).
        let hasRareAccentCandidate = fixes.first.map {
            !$0.isDoubtful && token.count >= 3 && $0.score <= limit
                && isAccentOnlyFix($0.word, token: token) && $0.rank >= 13.0
        } ?? false
        let runSpatial = trace != nil && (!checker.defersDeepSystemProbes || rankedCompletions().isEmpty || hasRareAccentCandidate)
        if trace != nil && !runSpatial { checker.noteDeferredLookup() }
        let touch = runSpatial ? touchDecision(for: token, trace: trace, lexicon: lexicon, ranking: ranking) : nil
        if let touch, touch.automatic, isAutocorrectEnabled, !rejectedTargets.contains(touch.replacement.lowercased()) {
            return correctionSlots(token, replacement: touch.replacement, automatic: true,
                                   alternative: touch.alternatives.first ?? completions(besides: touch.replacement).first,
                                   rejectedTargets: rejectedTargets)
        }
        if let best = fixes.first, !best.isDoubtful, token.count >= 3, best.score <= limit,
           isAccentOnlyFix(best.word, token: token) {
            return correctionSlots(token, replacement: best.word, automatic: true,
                                   alternative: completions(besides: best.word).first, rejectedTargets: rejectedTargets)
        }
        let touchWords = touch.map { [$0.replacement] + $0.alternatives } ?? []
        guard let best = fixes.first, best.word != token else {
            return completionSlots(token, matches: deduplicatedPreservingOrder(completions(allowSplit: touchWords.isEmpty && fixes.isEmpty) + touchWords))
        }
        let lead = fixes.dropFirst().first.map { $0.score - best.score } ?? 1
        // A longer ending always needs a tap. Even one last letter must win clearly.
        let certain = (best.missingEnding == 0 && !best.isDoubtful) || (best.missingEnding < 2 && best.isListed && lead >= 0.4)
        // A frequent completion takes priority over a competing edit.
        let unfinished = trace != nil && best.missingEnding == 0 && rankedCompletions().contains {
            $0.isOffered && $0.word.count == token.count + 1 && $0.rank < 12
        }
        guard isAutocorrectEnabled, certain, !unfinished, token.count >= 3, best.score <= limit,
              trace == nil || best.isConfidentTypedEdit(of: token, lead: lead, dictionaries: dictionaries, ranking: ranking) else {
            var matches = completions()
            if trace != nil, best.isSlip, best.score <= limit, !best.isDoubtful {
                matches.insert(best.word, at: min(1, matches.count))
            }
            return completionSlots(token, matches: deduplicatedPreservingOrder(matches + touchWords + fixes.map(\.word)))
        }
        // The middle slot shows what Space will insert. An unfinished word needs the other one.
        return correctionSlots(token, replacement: best.word, automatic: true,
                               alternative: completions(besides: best.word).first ?? fixes.dropFirst().first?.word,
                               rejectedTargets: rejectedTargets)
    }

    public func nextWordInsertion(_ word: String, contextBefore: String?) -> String {
        let needsSpace = contextBefore?.last.map { ".,;:!?…".contains($0) } ?? false
        return (needsSpace ? " " : "") + word + " "
    }

    private static let nextWordBigramTable: [String: [String]] = [
        // Portuguese conversational high-frequency bigrams
        "bom": ["dia", "trabalho", "fim"],
        "boa": ["tarde", "noite", "sorte"],
        "muito": ["obrigado", "obrigada", "bem"],
        "tudo": ["bem", "certo", "bom"],
        "até": ["amanhã", "logo", "mais"],
        "por": ["favor", "isso", "aqui"],
        "eu": ["vou", "quero", "preciso"],
        "você": ["pode", "está", "quer"],
        "vocês": ["podem", "estão", "vão"],
        "obrigado": ["por", "pela", "pelo"],
        "obrigada": ["por", "pela", "pelo"],
        "feliz": ["aniversário", "ano", "natal"],
        "como": ["você", "está", "foi"],
        "vamos": ["fazer", "marcar", "conversar"],
        "não": ["sei", "posso", "tem"],
        "estou": ["indo", "aqui", "bem"],
        "tô": ["indo", "aqui", "bem"],
        "está": ["tudo", "bom", "certo"],
        "tá": ["tudo", "bom", "certo"],
        "estava": ["pensando", "vendo", "falando"],
        "vou": ["ver", "fazer", "mandar"],
        "vai": ["ser", "dar", "ficar"],
        "pode": ["ser", "deixar", "mandar"],
        "posso": ["fazer", "ver", "ajudar"],
        "quero": ["ver", "fazer", "saber"],
        "preciso": ["de", "fazer", "ver"],
        "tenho": ["que", "uma", "um"],
        "tem": ["como", "que", "um"],
        "tinha": ["que", "um", "uma"],
        "foi": ["ótimo", "bom", "muito"],
        "será": ["que", "bom", "melhor"],
        "que": ["você", "bom", "hora"],
        "com": ["certeza", "você", "isso"],
        "para": ["você", "fazer", "mim"],
        "pra": ["você", "mim", "fazer"],
        "de": ["novo", "acordo", "boa"],
        "em": ["breve", "casa", "seguida"],
        "a": ["gente", "partir", "hora"],
        "o": ["que", "pessoal", "link"],
        "um": ["pouco", "abraço", "minuto"],
        "uma": ["boa", "hora", "vez"],
        "meu": ["amigo", "amor", "Deus"],
        "minha": ["mãe", "casa", "vida"],
        "seu": ["nome", "número", "email"],
        "sua": ["casa", "vez", "opinião"],
        "nosso": ["time", "grupo", "encontro"],
        "nossa": ["reunião", "conversa", "casa"],
        "aqui": ["em", "no", "perto"],
        "hoje": ["à", "de", "não"],
        "amanhã": ["de", "cedo", "à"],
        "agora": ["mesmo", "não", "estou"],
        "depois": ["de", "eu", "te"],
        "antes": ["de", "do", "da"],
        "sempre": ["que", "bom", "assim"],
        "nunca": ["mais", "vi", "foi"],
        "onde": ["você", "está", "fica"],
        "quando": ["você", "puder", "chegar"],
        "qual": ["é", "o", "a"],
        "quem": ["vai", "está", "é"],
        "porque": ["eu", "não", "está"],
        "então": ["vamos", "tá", "pode"],
        "também": ["quero", "estou", "acho"],
        "ainda": ["não", "está", "tem"],
        "já": ["estou", "vou", "foi"],
        "só": ["um", "que", "para"],
        "mais": ["tarde", "um", "uma"],
        "menos": ["mal", "um", "de"],
        "melhor": ["assim", "ainda", "fazer"],
        "oi": ["tudo", "como", "bom"],
        "olá": ["tudo", "como", "bom"],
        "desculpa": ["a", "pela", "não"],
        "parabéns": ["pelo", "pela", "muitas"],
        "claro": ["que", "pode", "sem"],
        "acho": ["que", "bom", "melhor"],
        "sei": ["que", "lá", "como"],
        "fica": ["tranquilo", "bem", "com"],
        "me": ["avisa", "manda", "fala"],
        "te": ["aviso", "mando", "ligo"],
        "se": ["você", "puder", "quiser"],
        "mas": ["eu", "não", "acho"],
        "isso": ["mesmo", "aí", "é"],
        "esse": ["aqui", "mês", "ano"],
        "essa": ["semana", "hora", "vez"],
        "tchau": ["até", "um", "beijo"],
        "valeu": ["demais", "mesmo", "muito"],
        "beleza": ["então", "combinado", "valeu"],
        "combinado": ["então", "até", "perfeito"],
        "perfeito": ["então", "obrigado", "muito"],
        "ótimo": ["então", "muito", "combinado"],
        // English conversational high-frequency bigrams
        "good": ["morning", "afternoon", "evening"],
        "thank": ["you", "them", "everyone"],
        "see": ["you", "the", "if"],
        "please": ["send", "let", "confirm"],
        "happy": ["birthday", "holidays", "anniversary"],
        "thanks": ["for", "again", "so"],
        "have": ["a", "you", "been"],
        "i": ["am", "will", "think"],
        "i'm": ["not", "going", "here"],
        "i'll": ["be", "send", "check"],
        "i've": ["been", "got", "seen"],
        "you": ["can", "are", "have"],
        "you're": ["welcome", "right", "not"],
        "we": ["can", "are", "should"],
        "we're": ["going", "not", "all"],
        "they": ["are", "have", "will"],
        "it": ["is", "was", "would"],
        "it's": ["a", "not", "been"],
        "that's": ["a", "great", "right"],
        "let": ["me", "us", "them"],
        "let's": ["go", "do", "meet"],
        "can": ["you", "we", "I"],
        "could": ["you", "be", "we"],
        "would": ["be", "you", "like"],
        "should": ["be", "we", "have"],
        "will": ["be", "do", "send"],
        "don't": ["know", "think", "worry"],
        "can't": ["wait", "believe", "make"],
        "won't": ["be", "have", "work"],
        "didn't": ["know", "see", "get"],
        "going": ["to", "home", "out"],
        "want": ["to", "a", "some"],
        "need": ["to", "a", "some"],
        "looking": ["forward", "for", "at"],
        "sounds": ["good", "great", "like"],
        "no": ["problem", "worries", "way"],
        "of": ["course", "the", "all"],
        "on": ["the", "my", "it"],
        "in": ["the", "a", "touch"],
        "at": ["the", "work", "home"],
        "for": ["the", "you", "a"],
        "with": ["you", "the", "me"],
        "from": ["the", "home", "here"],
        "how": ["are", "about", "much"],
        "what": ["do", "is", "about"],
        "where": ["are", "is", "did"],
        "when": ["you", "will", "is"],
        "just": ["a", "wanted", "got"],
        "not": ["sure", "yet", "a"],
        "very": ["good", "much", "nice"],
        "so": ["much", "good", "far"],
        "really": ["good", "appreciate", "like"],
        "sorry": ["for", "about", "I"],
        "hey": ["there", "how", "man"],
        "hi": ["there", "everyone", "how"],
        "hello": ["everyone", "there", "how"],
        "hope": ["you", "this", "it"],
        "make": ["sure", "it", "a"],
        "get": ["it", "back", "the"],
        "take": ["care", "a", "the"],
        "right": ["now", "here", "away"],
        "as": ["soon", "well", "much"],
    ]

    private func nextWordSuggestions(context: String?, primaryLanguage: SupportedLanguage) -> [KeyboardSuggestion] {
        let last = context?.last == " " ? context?.suffix(32).split(whereSeparator: \.isWhitespace).last?.lowercased() : nil
        // A clear phrase takes precedence over the configured fallback language.
        let pool = last.flatMap { Self.nextWordBigramTable[$0] }
            ?? (primaryLanguage == .en ? Self.commonNextWordsEN : Self.commonNextWordsPT)
        return pool.prefix(3).map {
            KeyboardSuggestion(displayText: $0, replacement: $0, kind: .nextWord)
        }
    }

    private struct TouchDecision {
        let replacement: String
        let automatic: Bool
        let alternatives: [String]
    }

    private func touchDecision(for token: String, trace: TouchTrace?, lexicon: KeyboardLexicon?, ranking: KeyboardLexicon.Ranking,
                               parameters: TouchBeamParameters = .default) -> TouchDecision? {
        guard let trace, let lexicon, trace.points.count >= 3 else { return nil }
        // Run the spatial search only when at least one finger landed outside the
        // central half of its key. Interior taps offer no evidence for another key.
        let nearEdge = zip(trace.letters, trace.points).contains { letter, tap in
            guard let center = trace.centers[letter] else { return false }
            return abs(tap.x - center.x) > 0.25 || abs(tap.y - center.y) > 0.25
        }
        guard nearEdge else { return nil }
        let (literalSpatial, matches) = lexicon.touchBeamCandidates(taps: trace.points, token: token, ranking: ranking,
                                                                   centers: trace.centers, parameters: parameters)
        guard !matches.isEmpty else { return nil }
        var seen: Set<String> = []
        var scored: [(word: String, match: TouchBeamMatch, score: Double)] = []
        for m in matches {
            let word = applyCaseShape(m.word, matching: token)
            guard seen.insert(word.lowercased()).inserted else { continue }
            let score = m.spatialCost + parameters.lmWeight * TouchBeamDecoder.priorNats(m.rank)
            scored.append((word, m, score))
        }
        scored.sort { $0.score < $1.score }
        guard let best = scored.first else { return nil }
        let literalScore = literalSpatial + parameters.lmWeight * parameters.unknownLiteralLM
        let foldedBest = best.word.folding(options: .diacriticInsensitive, locale: nil).lowercased()
        let accentOnly = foldedBest == token.folding(options: .diacriticInsensitive, locale: nil).lowercased()
        let margin = accentOnly ? min(parameters.autoMargin, 1.5) : parameters.autoMargin
        let sameLength = best.word.count == token.count
        let automatic = sameLength
            && (accentOnly || best.match.changedPeakCost <= parameters.maxChangedTapCost)
            && best.match.spatialCost / Double(max(1, token.count)) <= parameters.maxMeanTapCost
            && (literalScore - best.score) >= margin
        let alternatives = scored.dropFirst().prefix(3).map(\.word)
        return TouchDecision(replacement: best.word, automatic: automatic, alternatives: alternatives)
    }

    /// Up to two words for the strip: the user's own vocabulary, then the ranked words, then system completions.
    private func collectCompletions(for token: String, besides shown: String?, customMatches: [String],
                                    ranked: [KeyboardLexicon.Candidate],
                                    system: () -> [String] = { [] }) -> [String] {
        var seen: [String] = [shown?.lowercased() ?? ""]
        seen.reserveCapacity(6)
        var matches: [String] = []
        let limit = shown == nil ? 2 : 1
        matches.reserveCapacity(limit)
        for item in customMatches where matches.count < limit {
            let key = item.lowercased()
            if !seen.contains(key) { seen.append(key); matches.append(item) }
        }
        for candidate in ranked where matches.count < limit {
            // “Usa” is a word, so “USA” only competes for a slot with “usar”.
            let word = applyCaseShape(candidate.word, matching: token)
            let key = word.lowercased()
            if word != token, !seen.contains(key) { seen.append(key); matches.append(word) }
        }
        if matches.count < limit {
            for word in system() where matches.count < limit {
                let key = word.lowercased()
                if word != token, !seen.contains(key) { seen.append(key); matches.append(word) }
            }
        }
        return matches
    }

    /// Evaluate this only after deciding against a correction. Keep all existing alternatives
    /// when the text has a non-word boundary, special casing, or a protected previous word.
    private func contextualCompletions(_ matches: [String], token: String, context: String,
                                       ranking: KeyboardLexicon.Ranking, ranked: [KeyboardLexicon.Candidate],
                                       allowSplit: Bool) -> [String] {
        let before = context.dropLast(token.count)
        guard token.count >= 2, token.allSatisfy(\.isLetter), !hasInnerCapitalizationOrAcronym(token),
              before.isEmpty || before.last == " ", let pairs = CompletionPairs.shared else { return matches }
        let lower = token.lowercased()
        if completionMode == .split, allowSplit, matches.isEmpty, let pair = pairs.split(lower, ranking: ranking),
           !vocabulary.protects(pair.left, endOf: pair.left), !vocabulary.protects(pair.right, endOf: pair.right) {
            return [applyCaseShape(pair.left, matching: token) + " " + pair.right]
        }
        let preceding = before.dropLast()
        guard let last = preceding.split(whereSeparator: \.isWhitespace).last, preceding.last?.isLetter == true,
              last.allSatisfy(\.isLetter), !hasInnerCapitalizationOrAcronym(String(last)),
              let pair = pairs.completion(after: last.lowercased(), prefix: lower, ranking: ranking),
              !vocabulary.protects(pair.left, endOf: String(preceding)),
              !vocabulary.protects(pair.right, endOf: pair.right) else { return matches }

        // Do not displace a name, a spelling variant, a system guess or an accent-only fix.
        guard matches.count == 2, matches.allSatisfy({ word in
            let key = word.lowercased()
            return key != lower && key.hasPrefix(lower) && ranked.contains { $0.isOffered && $0.word == key }
        }) else { return matches }
        if matches[0].lowercased() == pair.right { return matches }
        if matches[1].lowercased() == pair.right { return [matches[1], matches[0]] }
        guard completionMode != .reorder, ranking.offersOrdinary(pair.right, in: pair.language),
              ranking.completions(for: token, limit: 32).contains(where: { $0.isOffered && $0.word == pair.right })
        else { return matches }
        return [applyCaseShape(pair.right, matching: token), matches[0]]
    }

    /// Synthetic replay only. The target is never provided to suggestions or retained by the engine.
    public func completionStages(contextBefore: String, primaryLanguage: SupportedLanguage,
                                 lexicon: KeyboardLexicon, target: String)
        -> (lookup: Bool, shaped: Bool, eligible: Bool, expanded: Bool) {
        let context = String(contextBefore.suffix(256))
        let token = currentWordPrefix(in: context)
        let plainToken = KeyboardSmartPunctuation.plain(token)
        let ranking = lexicon.ranking(after: context.dropLast(token.count), primary: primaryLanguage)
        let raw = ranking.rawCompletions(for: plainToken)
        let lookup = raw.contains { $0.lowercased() == target.lowercased() }
        let shaped = raw.contains { applyCaseShape($0, matching: token) == target }
        guard lexicon.isReady, lexicon.allowsSuggestion(plainToken), !ProtectedSpanScanner.protectsEnd(of: context),
              token.count <= 24, token != target,
              !vocabulary.protects(plainToken.lowercased(), endOf: contextBefore) else {
            return (lookup, shaped, false, false)
        }
        func containsTarget(limit: Int) -> Bool {
            ranking.completions(for: plainToken, limit: limit).contains {
                $0.isOffered && applyCaseShape($0.word, matching: token) == target
            }
        }
        return (lookup, shaped, containsTarget(limit: 8), containsTarget(limit: 32))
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
                                 alternative: String?, rejectedTargets: [String] = []) -> [KeyboardSuggestion] {
        let plainReplacement = KeyboardSmartPunctuation.plain(replacement).lowercased()
        var slots = [
            KeyboardSuggestion(displayText: "“\(token)”", replacement: token, kind: .keepLiteral),
            KeyboardSuggestion(displayText: replacement, replacement: replacement,
                               kind: .primary(autoReplace: isAutocorrectEnabled && automatic
                                   && !rejectedTargets.contains(plainReplacement))),
        ]
        if let alternative {
            slots.append(KeyboardSuggestion(displayText: alternative, replacement: alternative, kind: .secondary))
        }
        return slots
    }

    // Only inspect whole preceding words, within the same line. A comma is
    // allowed after an introductory phrase, never between subject and verb.
    private func contextualCorrection(for word: String, token: String, in context: String,
                                      prefersPT: Bool, isEnglish: Bool) -> (locale: String, replacement: String)? {
        switch word {
        case "faca", "esta", "estao", "sao", "sera", "serao", "cant", "wont", "pais", "cafe",
             "so", "ate", "audio", "avo", "eh", "publico", "la", "da", "nos", "pe", "fe", "ca",
             "sofa", "video", "videos", "camera", "cameras", "area", "areas", "serie", "series": break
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
            for _ in 0..<14 {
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
        if word == "cant" || word == "wont" {
            if ["i", "you", "he", "she", "it", "we", "they", "this", "that", "there", "who", "which", "what"].contains(previous) {
                return (Self.enUSLocale, word == "cant" ? "can't" : "won't")
            }
            return nil
        }
        guard !isEnglish else { return nil }
        switch word {
        case "faca":
            if previous == "favor", consumeSpaces(), precedingWord() == "por" { return (Self.ptBRLocale, "faça") }
            if ["agora", "depois", "então", "entao"].contains(previous) { return (Self.ptBRLocale, "faça") }
            guard !comma else { return nil }
            if ["não", "nao", "nunca", "talvez", "você"].contains(previous) { return (Self.ptBRLocale, "faça") }
            // “Que faca” alone can introduce a noun. Look one word further for a verb cue.
            if ["eu", "ele", "ela", "voce"].contains(previous), consumeSpaces(),
               precedingWord() == "que" { return (Self.ptBRLocale, "faça") }
            // Keep “Você quer que faca?” literal when there is no subject after “que”.
            if previous == "que", consumeSpaces(), let verb = precedingWord(),
               ["quero", "espero", "preciso", "peço", "peco"].contains(verb) { return (Self.ptBRLocale, "faça") }
        case "esta", "sera":
            if previous == "como" {
                // “Como está?” but “quero uma como esta”.
                _ = consumeSpaces()
                if let last = prefix.last, !last.isNewline && !".!?".contains(last) { return nil }
                return (Self.ptBRLocale, word == "esta" ? "está" : "será")
            }
            let common: Set<String> = [
                "ele", "ela", "você", "voce", "isso", "quem", "onde", "tudo", "nada",
                "ninguém", "ninguem", "alguém", "alguem", "não", "nao", "já", "ja",
                "ainda", "aqui", "agora", "hoje", "sempre", "nunca",
                "também", "tambem", "lá", "la", "aí", "ai",
            ]
            if common.contains(previous) || (word == "sera" && ["que", "se", "qual", "quando", "quanto", "talvez"].contains(previous)) {
                return (Self.ptBRLocale, word == "esta" ? "está" : "será")
            }
        case "sao", "estao", "serao":
            let pluralCues: Set<String> = [
                "eles", "elas", "vocês", "voces", "quais", "esses", "essas", "estes", "estas",
                "aqueles", "aquelas", "todos", "todas", "não", "nao", "já", "ja", "aqui", "lá", "la",
                "também", "tambem", "ainda", "sempre", "nunca", "só", "so", "quantos", "quantas", "onde",
            ]
            if pluralCues.contains(previous) {
                let target = word == "sao" ? "são" : (word == "estao" ? "estão" : "serão")
                return (Self.ptBRLocale, target)
            }
        case "pais":
            if ["meu", "nosso", "neste", "nesse", "deste", "desse", "do", "no", "o", "um",
                "este", "esse", "aquele", "pelo", "todo", "cada", "outro"].contains(previous) {
                return (Self.ptBRLocale, "país")
            }
        case "cafe":
            if ["um", "meu", "tomar", "quero", "de", "o", "esse", "este",
                "aquele", "com", "sem", "mais", "bom", "outro", "da", "pelo"].contains(previous)
                || (prefersPT && ["no", "do"].contains(previous)) {
                return (Self.ptBRLocale, "café")
            }
        case "so":
            let cues: Set<String> = [
                "eu", "você", "voce", "ele", "ela", "não", "nao", "mas", "é", "está", "esta",
                "foi", "vai", "vou", "tem", "tinha", "quero", "preciso", "falta", "faltam", "fica", "ficou",
                "aqui", "agora", "hoje", "amanhã", "amanha", "depois", "por", "para", "pra", "tô", "to", "tá", "ta",
                "estou", "estava", "tenho", "deixa", "espera", "calma", "olha", "veja", "fala", "manda",
            ]
            if cues.contains(previous) || (prefersPT && previous == "era") { return (Self.ptBRLocale, "só") }
        case "ate":
            let cues: Set<String> = [
                "vou", "vai", "ir", "fui", "foi", "fica", "ficou", "fiquei", "espera", "espero", "esperar",
                "trabalha", "trabalho", "estuda", "chega", "chego", "volta", "volto", "daqui", "de", "desde",
                "mesmo", "nem", "tudo", "aqui", "agora", "hoje", "ontem", "amanhã", "amanha", "tá", "ta", "está", "esta",
            ]
            if cues.contains(previous) { return (Self.ptBRLocale, "até") }
        case "audio":
            let cues: Set<String> = [
                "um", "o", "esse", "este", "meu", "seu", "nosso", "outro", "manda", "mandar",
                "mandei", "envia", "enviar", "enviei", "grava", "gravar", "gravei", "ouve", "ouvir", "ouvi",
                "escuta", "escutar", "sem", "com", "de", "pelo",
            ]
            if cues.contains(previous), prefersPT || previous != "de" { return (Self.ptBRLocale, "áudio") }
        case "video", "videos":
            let cues: Set<String> = [
                "o", "os", "um", "uns", "meu", "meus", "seu", "nosso", "esse", "esses", "este", "estes",
                "outro", "outros", "manda", "mandar", "mandei", "envia", "enviar", "enviei", "grava", "gravar", "gravei",
                "assiste", "assisti", "assistir", "ver", "vi", "vendo", "de", "da", "sem", "com", "pelo",
            ]
            if (cues.contains(previous) && (prefersPT || previous != "de"))
                || (prefersPT && ["no", "do"].contains(previous)) {
                return (Self.ptBRLocale, word == "video" ? "vídeo" : "vídeos")
            }
        case "sofa":
            if ["o", "um", "meu", "seu", "nosso", "esse", "este", "nesse", "desse", "outro", "novo",
                "de", "com", "sem"].contains(previous)
                || (prefersPT && ["no", "do"].contains(previous)) {
                return (Self.ptBRLocale, "sofá")
            }
        case "camera", "cameras", "area", "areas", "serie", "series":
            let cues: Set<String> = [
                "uma", "essa", "esta", "essas", "minha", "sua", "nossa", "outra", "nova", "da", "na", "pela", "nessa", "dessa",
            ]
            let article = word.hasSuffix("s") ? "as" : "a"
            if cues.contains(previous) || (prefersPT && previous == article) {
                if let target = Self.portugueseCorrections[word] { return (Self.ptBRLocale, target) }
            }
        case "avo":
            if ["minha", "sua", "nossa", "da", "na", "pela", "uma"].contains(previous) { return (Self.ptBRLocale, "avó") }
            if ["meu", "seu", "nosso", "do", "no", "pelo", "um"].contains(previous) { return (Self.ptBRLocale, "avô") }
        case "eh":
            let cues: Set<String> = [
                "isso", "isto", "ele", "ela", "você", "voce", "não", "nao", "que", "tudo", "qual", "como", "onde",
                "aqui", "hoje", "quem", "já", "ja", "só", "so", "também", "tambem", "mas", "então", "entao",
                "porque", "pq", "agora", "esse", "essa", "este", "esta", "aquele", "aquela", "meu", "minha",
            ]
            if cues.contains(previous) { return (Self.ptBRLocale, "é") }
        case "publico":
            let cues: Set<String> = [
                "o", "do", "no", "ao", "um", "em", "setor", "transporte", "serviço", "servico", "concurso",
                "ministério", "ministerio", "poder", "ensino", "interesse", "dinheiro", "espaço", "espaco",
                "órgão", "orgao", "evento", "hospital", "uso", "acesso", "debate", "servidor", "edital",
            ]
            if cues.contains(previous) { return (Self.ptBRLocale, "público") }
        case "la":
            let cues: Set<String> = [
                "até", "ate", "vou", "vai", "ir", "fui", "foi", "fica", "ficou", "fiquei", "passa", "passar", "passei",
                "chega", "chegar", "cheguei", "chegou", "volta", "voltar", "voltei", "olha", "olhar", "mora", "morar",
                "trabalha", "trabalhar", "tô", "to", "tá", "ta", "estou", "está", "esta", "estava", "estão", "estao",
                "pra", "para", "por", "de", "da", "daqui", "aqui", "ali", "vem", "vir", "sei", "manda", "deixa",
            ]
            if cues.contains(previous), prefersPT || previous != "de" { return (Self.ptBRLocale, "lá") }
        case "da":
            // “Tira isso da mesa” and “e não da loja” need the preposition.
            guard previous == "não" || previous == "nao" else { return nil }
            _ = consumeSpaces()
            if prefix.last.map({ $0.isNewline || ".!?".contains($0) }) ?? true {
                return (Self.ptBRLocale, "dá")
            }
        case "nos":
            if ["entre", "contra", "sobre"].contains(previous) { return (Self.ptBRLocale, "nós") }
        case "pe":
            if ["a", "ao", "em", "de", "do", "no", "meu", "seu", "nosso"].contains(previous), prefersPT { return (Self.ptBRLocale, "pé") }
        case "fe":
            if ["com", "sem", "ter", "tenho", "tem", "muita", "minha", "sua", "na", "da", "pela"].contains(previous), prefersPT {
                return (Self.ptBRLocale, "fé")
            }
        case "ca":
            if ["pra", "para", "vem", "por", "de", "até", "ate"].contains(previous), prefersPT { return (Self.ptBRLocale, "cá") }
        default: break
        }
        return nil
    }

    static func fastLower(_ text: String) -> String {
        var allAscii = true, hasUpperAscii = false
        for b in text.utf8 {
            if b >= 0x80 { allAscii = false; break }
            if b >= 65 && b <= 90 { hasUpperAscii = true }
        }
        if allAscii && !hasUpperAscii { return text }
        return text.lowercased()
    }

    private func deterministicCorrection(for token: String) -> String? {
        let lower = Self.fastLower(token)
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
        private let exactRulesByFind: [String: ReplacementRule]
        struct Entry {
            let word: String
            let lower: String
            let folded: String
            let isContact: Bool
            let isExplicit: Bool
        }
        private var byInitial: [Unicode.Scalar: [Entry]] = [:]

        init(_ source: Source) {
            self.source = source
            var ruleMap: [String: ReplacementRule] = [:]
            var written: [String] = []
            for rule in source.rules where rule.isEnabled {
                written.append(rule.replace)
                let key = KeyboardSmartPunctuation.plain(rule.find).lowercased()
                if ruleMap[key] == nil { ruleMap[key] = rule }
            }
            self.exactRulesByFind = ruleMap
            let explicitWords = written + source.personal
            let explicitSet = Set(explicitWords.map { KeyboardSmartPunctuation.plain($0.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased() })
            let words = explicitWords + source.learned + source.contacts
            protected = Set(words.map { KeyboardSmartPunctuation.plain($0).lowercased() })
            writtenPhrases = written.filter { !$0.allSatisfy(\.isLetter) }.map { KeyboardSmartPunctuation.plain($0).lowercased() }
            longestPhrase = writtenPhrases.map(\.count).max() ?? 0
            contacts = Set(source.contacts).subtracting(source.personal + source.learned)
            var seen = Set<String>()
            for item in words {
                let word = item.trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = KeyboardSmartPunctuation.plain(word).lowercased()
                guard let initial = Self.initial(word), seen.insert(lower).inserted else { continue }
                let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                byInitial[initial, default: []].append(Entry(word: word, lower: lower, folded: folded,
                                                            isContact: contacts.contains(word),
                                                            isExplicit: explicitSet.contains(lower)))
            }
        }

        private static func initial(_ word: String) -> Unicode.Scalar? {
            if let b = word.utf8.first {
                if b >= 65 && b <= 90 { return Unicode.Scalar(b + 32) }
                if b >= 97 && b <= 122 { return Unicode.Scalar(b) }
            }
            return word.first.map(String.init)?.folding(options: [.caseInsensitive, .diacriticInsensitive],
                                                        locale: nil).unicodeScalars.first
        }

        func exactRule(for lower: String) -> ReplacementRule? {
            exactRulesByFind[lower]
        }

        /// Whether the word before the cursor is the user's own, or ends a phrase that a rule wrote.
        func protects(_ lower: String, endOf context: String) -> Bool {
            if protected.contains(lower) { return true }
            guard !writtenPhrases.isEmpty else { return false }
            let text = KeyboardSmartPunctuation.plain(String(context.suffix(longestPhrase + 1))).lowercased()
            return writtenPhrases.contains { text.hasSuffix($0) && text.dropLast($0.count).last?.isLetter != true }
        }

        func matches(_ token: String, excluding lower: String) -> [Entry] {
            guard let initial = Self.initial(token), let entries = byInitial[initial] else { return [] }
            let asciiToken = token.utf8.allSatisfy { $0 < 0x80 }
            let needle = asciiToken ? token.lowercased()
                : token.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            var matches: [Entry] = []
            // A contact starts with almost any letter, so names wait for the third one and leave a slot free.
            var skipsContacts = token.count < 3
            for entry in entries where entry.folded.hasPrefix(needle)
                && entry.lower != lower && !(skipsContacts && entry.isContact) {
                matches.append(entry)
                if matches.count == 2 { break }
                skipsContacts = skipsContacts || entry.isContact
            }
            return matches
        }
    }

    private var vocabulary = Vocabulary(.init(learned: [], personal: [], rules: [], contacts: []))

    private func hasInnerCapitalizationOrAcronym(_ token: String) -> Bool {
        guard token.count >= 2 else { return false }
        let u = token.utf8
        if u.allSatisfy({ $0 < 0x80 }) {
            var first = true
            for b in u {
                if first { first = false; continue }
                if b >= 65 && b <= 90 { return true }
            }
            return false
        }
        return token.dropFirst().contains(where: \.isUppercase)
    }

    /// Both system dictionaries. One that iOS lacks accepts every string, so the bundled list takes its place.

    private struct Dictionaries {
        private let checker: any KeyboardSpellChecking
        private let lexicon: KeyboardLexicon?
        private var codeA = ""
        private var codeB = ""
        private var langA: SupportedLanguage?
        private var langB: SupportedLanguage?
        private(set) var hasPortuguese = false
        private var missingA: SupportedLanguage?
        private var missingB: SupportedLanguage?

        init(_ checker: any KeyboardSpellChecking, lexicon: KeyboardLexicon?, primary: SupportedLanguage) {
            self.checker = checker
            self.lexicon = lexicon
            for language in KeyboardLexicon.languages(first: primary) {
                let code = Self.code(language)
                if checker.isWordValid(healthProbeWord, language: code) {
                    if missingA == nil { missingA = language } else { missingB = language }
                } else {
                    if language == .pt { hasPortuguese = true }
                    if codeA.isEmpty { codeA = code; langA = language } else { codeB = code; langB = language }
                }
            }
        }

        private static func code(_ language: SupportedLanguage) -> String { language == .en ? enUSLocale : ptBRLocale }

        /// Whether iOS knows the word.
        func accept(_ word: String) -> Bool {
            if !codeA.isEmpty, checker.isWordValid(word, language: codeA) { return true }
            if !codeB.isEmpty, checker.isWordValid(word, language: codeB) { return true }
            return false
        }

        /// Whether iOS knows the word in Portuguese.
        func acceptInPortuguese(_ word: String) -> Bool {
            guard hasPortuguese else { return false }
            return checker.isWordValid(word, language: ptBRLocale)
        }

        /// Whether a list that replaces a missing dictionary has the word.
        func list(_ word: String) -> Bool {
            if let a = missingA, lexicon?.lists(word, in: a) == true { return true }
            if let b = missingB, lexicon?.lists(word, in: b) == true { return true }
            return false
        }

        func guesses(for word: String) -> [String] {
            var out: [String] = []
            if !codeA.isEmpty, let langA {
                out.append(contentsOf: checker.guesses(forWord: word, language: codeA).filter {
                    lexicon?.allowsSystemSuggestion($0, in: langA) ?? true
                })
            }
            if !codeB.isEmpty, let langB {
                out.append(contentsOf: checker.guesses(forWord: word, language: codeB).filter {
                    lexicon?.allowsSystemSuggestion($0, in: langB) ?? true
                })
            }
            return out
        }

        /// The word as a name, when iOS accepts it that way.
        func capitalized(_ word: String) -> String? {
            let name = word.prefix(1).uppercased() + word.dropFirst()
            return name != word && accept(name) ? name : nil
        }
    }

    private func isPortugueseElision(_ plainToken: String, lexicon: KeyboardLexicon?, dictionaries: Dictionaries) -> Bool {
        guard plainToken.count >= 3 else { return false }
        let lower = Self.fastLower(plainToken)
        guard lower.hasPrefix("d'") else { return false }
        let rest = String(plainToken.dropFirst(2))
        return lexicon?.lists(rest, in: .pt) == true || dictionaries.acceptInPortuguese(rest)
    }

    private func isLaughter(_ lower: String) -> Bool {
        guard lower.count > 3 else { return false }
        var first: Character?
        var second: Character?
        for ch in lower {
            if ch == first || ch == second { continue }
            if first == nil { first = ch } else if second == nil { second = ch } else { return false }
        }
        return true
    }

    private struct Correction {
        let word: String
        /// Typing distance plus rarity. The lowest wins.
        let score: Double
        /// Raw typing edit cost without rarity.
        let cost: Double
        /// Frequency rank (log2) of the candidate.
        let rank: Float
        /// How many letters the word adds, when it only continues what was typed.
        let missingEnding: Int
        let isListed: Bool
        /// Whether it changes a letter instead of adding accents and capitals.
        let isSlip: Bool
        /// Whether it changes the letters of a rare name or splits a word. “Novadigital” is a brand.
        let isDoubtful: Bool

        func isConfidentTypedEdit(of token: String, lead: Double, dictionaries: Dictionaries,
                                  ranking: KeyboardLexicon.Ranking) -> Bool {
            guard !isDoubtful else { return false }
            if missingEnding == 1 { return true }
            // Never turn an unfamiliar lowercase name into a capitalized proper noun via a slip.
            guard !(word.first?.isUppercase == true && token.first?.isLowercase == true),
                  let typed = TypingDistance.keys(token), let intended = TypingDistance.keys(word) else { return false }
            guard TypingDistance.isOneSlip(typed, intended) else { return false }
            if !isListed {
                return token.count >= 7 && lead >= 0.4 && dictionaries.accept(word)
            }
            if typed.count != intended.count {
                if typed.count >= 4 {
                    // In Portuguese, “família” narrowly beats English “family” for “famila”.
                    let restoresAccent = ranking.first == .pt && intended.count > typed.count
                        && intended.contains { $0 >= 128 }
                    return lead >= 0.1 || (lead > 0 && restoresAccent)
                }
                // 3-letter deletion of a very common 4-letter word (e.g. "ths"->"this", "tht"->"that", "tdo"->"tudo").
                return typed.count == 3 && intended.count == 4 && rank < 8.5 && lead >= 0.35
            }
            var changed: Int?
            for i in typed.indices where TypingDistance.plain(typed[i]) != TypingDistance.plain(intended[i]) {
                // Under the one-slip constraint, two changed positions must be a swap (e.g. "teh"->"the", "freind"->"friend").
                if changed != nil { return typed.count < 4 || !ranking.hasOneLetterEnding(typed) }
                changed = i
            }
            guard let index = changed else { return false }
            let neighborKey = TypingDistance.neighbors(of: TypingDistance.plain(typed[index]))
                .contains(TypingDistance.plain(intended[index]))
            // 3–4 letter substitution: require adjacent key, high frequency and clear lead so short names stay untouched.
            if typed.count < 5 {
                return neighborKey && rank <= 10.5 && lead >= 0.30
            }
            // Longer words (8+ letters) with a single slip and clear lead are unambiguous even on non-adjacent keys.
            if typed.count >= 8 { return lead >= 0.2 }
            // 5–7 letter substitution: require adjacent key and clear lead. When an accent is also added
            // on a 5-letter centered tap (such as "fadil" vs "fácil"), require a same-row horizontal neighbor,
            // top-tier frequency, or score <= 1.55 so unknown 5-letter names stay literal while "otimp"->"ótimo" and "emtao"->"então" fix.
            guard lead >= 0.2, neighborKey else { return false }
            let addsAccent = intended.contains { $0 >= 128 }
            if !addsAccent || typed.count >= 6 { return true }
            let sameRow = TypingDistance.isHorizontalNeighbor(TypingDistance.plain(typed[index]),
                                                              TypingDistance.plain(intended[index]))
            return score <= 1.55 || rank < 8.5 || (sameRow && rank < 11.0)
        }
    }

    /// The words the user may have meant, likeliest first.
    private func corrections(for token: String, plainToken: String, ranking: KeyboardLexicon.Ranking,
                             dictionaries: Dictionaries, checker: any KeyboardSpellChecking) -> [Correction] {
        func candidates(_ words: [String]) -> [KeyboardLexicon.Candidate] {
            words.filter(ranking.allowsSystemSuggestion).map { word in
                KeyboardLexicon.Candidate(word: word, isOffered: true, rank: ranking.rank(of: word))
            }
        }
        let near = rank(ranking.neighbors(of: plainToken), areListed: true, for: token)
        // The lists miss rarer words. “Mostrarao” lacks an accent, so it is “mostrarão” rather than a slip for “mostraram”.
        // Defer this multi-probe UITextChecker loop during rapid mid-word typing so letters stay instant; Space/pause run it immediately.
        let clearlyEnglish = ranking.first == .en && ranking.isClear
        if dictionaries.hasPortuguese, !clearlyEnglish, near.first?.isSlip != false {
            if checker.defersDeepSystemProbes {
                checker.noteDeferredLookup()
            } else if let rawAccent = TypingDistance.firstAccentedForm(of: plainToken, where: { form in
                let shaped = applyCaseShape(form, matching: plainToken)
                return dictionaries.acceptInPortuguese(shaped) && ranking.allowsSystemSuggestion(shaped)
            }) {
                let accentedWord = applyCaseShape(rawAccent, matching: token)
                let accented = rank(candidates([accentedWord]), areListed: false, for: token)
                return (accented + near).sorted { $0.score < $1.score }
            }
        }
        guard near.isEmpty else { return near }
        if checker.defersDeepSystemProbes {
            checker.noteDeferredLookup()
            return []
        }
        // iOS takes several milliseconds to guess, but it also knows names and longer slips.
        let name = plainToken.count > 3 ? dictionaries.capitalized(plainToken) : nil
        return rank(candidates([name].compactMap { $0 } + dictionaries.guesses(for: plainToken)), areListed: false, for: token)
    }

    private func rank(_ candidates: [KeyboardLexicon.Candidate], areListed: Bool, for token: String) -> [Correction] {
        var typedBuf: [UInt8] = []
        guard TypingDistance.keys(token, into: &typedBuf), !typedBuf.isEmpty else { return [] }
        let typed = typedBuf
        var keysBuf: [UInt8] = []
        keysBuf.reserveCapacity(24)
        var scratchA: [Double] = [Double](repeating: 0, count: 32)
        var scratchB: [Double] = [Double](repeating: 0, count: 32)
        var scratchC: [Double] = [Double](repeating: 0, count: 32)
        var scored: [(candidate: KeyboardLexicon.Candidate, cost: Double, score: Double, order: Double, missingEnding: Int, isRareName: Bool, isProperSlip: Bool)] = []
        scored.reserveCapacity(candidates.count)
        let tokenStartsLower = token.first?.isLowercase == true
        for candidate in candidates {
            guard TypingDistance.keys(candidate.word, into: &keysBuf), !keysBuf.isEmpty else { continue }
            let cost = TypingDistance.cost(typed, keysBuf, scratchA: &scratchA, scratchB: &scratchB, scratchC: &scratchC)
            // Penalize rewriting a lowercase typo into a capitalized proper name (e.g. "famila"->"Camila", "chang"->"Chang").
            let isProperSlip = tokenStartsLower && cost >= TypingDistance.smallestSlip && candidate.word.first?.isUppercase == true
            let score = cost + 0.1 * Double(candidate.rank) + (isProperSlip ? 0.55 : 0.0)
            let isRareName = cost == 0 && candidate.isOffered && candidate.rank >= Self.rareName
            // People skip accents on purpose but hit a wrong key by accident. “Doi” is “dói” and “fucou” is “fuçou”,
            // while ultra-rare forms like “hão” (rank >= 15) still lose to top-frequency “não” (1.0+ score gap).
            let isDeliberate = cost < TypingDistance.smallestSlip && !isRareName
            let accentBonus = isDeliberate ? 0.70 : 0.0
            scored.append((candidate, cost, score, score - accentBonus,
                           TypingDistance.missingEnding(of: typed, in: keysBuf), isRareName, isProperSlip))
        }
        // Whatever iOS thinks of “lara”, it is no slip for “para”. At most it lacks a capital or an accent.
        if scored.contains(where: { $0.cost == 0 && !$0.isRareName }) {
            scored.removeAll { $0.cost >= TypingDistance.smallestSlip }
        }
        let isRareName = scored.contains(where: \.isRareName)
        var ranked: [Correction] = []
        scored.sort(by: { $0.order < $1.order })
        for (candidate, cost, score, _, missingEnding, _, isProperSlip) in scored where ranked.count < 2 {
            // A word that nobody vouches for is still what the user typed.
            guard let word = candidate.isOffered ? candidate.word : cost == 0 ? token : nil,
                  !ranked.contains(where: { $0.word.lowercased() == word.lowercased() }) else { continue }
            let isSlip = cost >= TypingDistance.smallestSlip
            ranked.append(Correction(word: applyCaseShape(word, matching: token), score: score, cost: cost,
                                     rank: candidate.rank, missingEnding: missingEnding,
                                     isListed: areListed, isSlip: isSlip,
                                     isDoubtful: isSlip && (isRareName || isProperSlip || word.contains { $0 == " " || $0 == "-" })))
        }
        return ranked
    }

    /// True only when `word` changes accents/diacritics of `token` rather than capitalization or another letter.
    private func isAccentOnlyFix(_ word: String, token: String) -> Bool {
        if word.utf8.allSatisfy({ $0 < 128 }), token.utf8.allSatisfy({ $0 < 128 }) { return false }
        let lowerW = word.lowercased(), lowerT = token.lowercased()
        guard lowerW != lowerT else { return false }
        return Self.accentFoldedKey(lowerW) == Self.accentFoldedKey(lowerT)
    }

    /// Diacritic-folded scalar key without Foundation `String.folding` NSString bridging (~0.2 µs vs ~23 µs per key).
    /// Combines combining marks 0x300–0x36F are skipped; unmapped non-ASCII scalars keep their exact code point.
    private static func accentFoldedKey(_ lowered: String) -> [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity(16)
        for ch in lowered.unicodeScalars {
            let v = ch.value
            if v < 128 {
                out.append(v)
            } else if v >= 0x0300 && v <= 0x036F {
                continue
            } else {
                switch v {
                case 0x00E0...0x00E5: out.append(0x61) // à á â ã ä å
                case 0x00E7: out.append(0x63) // ç
                case 0x00E8...0x00EB: out.append(0x65) // è é ê ë
                case 0x00EC...0x00EF: out.append(0x69) // ì í î ï
                case 0x00F1: out.append(0x6E) // ñ
                case 0x00F2...0x00F6: out.append(0x6F) // ò ó ô õ ö
                case 0x00F9...0x00FC: out.append(0x75) // ù ú û ü
                case 0x00FD, 0x00FF: out.append(0x79) // ý ÿ
                default: out.append(v)
                }
            }
        }
        return out
    }

    private func applyCaseShape(_ replacement: String, matching source: String) -> String {
        guard !source.isEmpty else { return replacement }
        // ASCII fast path avoids Unicode binary-property lookups on ordinary tokens.
        var sourceAscii = true, allUpperAscii = true, firstUpperAscii = false, firstByte = true
        for b in source.utf8 {
            if b >= 0x80 { sourceAscii = false; break }
            if firstByte { firstUpperAscii = (b >= 65 && b <= 90); firstByte = false }
            if !(b >= 65 && b <= 90) { allUpperAscii = false }
        }
        if sourceAscii {
            if source.count > 1, allUpperAscii { return replacement.uppercased() }
            if firstUpperAscii {
                let ru = replacement.utf8
                let innerUpper: Bool
                if ru.allSatisfy({ $0 < 0x80 }) {
                    var found = false, firstB = true
                    for b in ru {
                        if !firstB, b >= 65 && b <= 90 { found = true; break }
                        firstB = false
                    }
                    innerUpper = found
                } else {
                    innerUpper = replacement.dropFirst().contains(where: \.isUppercase)
                }
                if !innerUpper {
                    return replacement.prefix(1).uppercased() + replacement.dropFirst()
                }
            }
            return replacement
        }
        let cased: String
        if source.count > 1, source.allSatisfy(\.isUppercase) {
            cased = replacement.uppercased()
        } else if source.first?.isUppercase == true, !replacement.dropFirst().contains(where: \.isUppercase) {
            // Keep “iPhone” and “WhatsApp” as they are at the start of a sentence.
            cased = replacement.prefix(1).uppercased() + replacement.dropFirst()
        } else {
            cased = replacement
        }
        return source.contains("\u{2019}") && cased.contains("'")
            ? cased.replacingOccurrences(of: "'", with: "\u{2019}")
            : cased
    }

    private func deduplicatedPreservingOrder(_ items: [String]) -> [String] {
        var seen: [String] = []
        seen.reserveCapacity(min(items.count, 12))
        var result: [String] = []
        result.reserveCapacity(min(items.count, 12))
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if !seen.contains(key) {
                seen.append(key)
                result.append(trimmed)
            }
        }
        return result
    }
}
