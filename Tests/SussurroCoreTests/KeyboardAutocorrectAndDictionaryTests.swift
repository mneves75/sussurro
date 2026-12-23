import Foundation
import SussurroCore
import Testing

@MainActor
struct KeyboardAutocorrectAndDictionaryTests {
    private struct BilingualStubSpellChecker: KeyboardSpellChecking {
        let ptWords: Set<String> = ["amanha", "faca", "esta", "sao", "olá", "casa", "obrigado", "teclado", "computador", "bom", "dia", "não", "você"]
        let enWords: Set<String> = ["hello", "world", "swift", "keyboard", "build", "test", "review", "thanks", "ill", "lets", "cant", "voce"]

        func isWordValid(_ word: String, language: String) -> Bool {
            let lower = word.lowercased()
            if language.hasPrefix("pt") { return ptWords.contains(lower) }
            return enWords.contains(lower)
        }

        func guesses(forWord word: String, language: String) -> [String] {
            let lower = word.lowercased()
            if language.hasPrefix("pt") {
                if lower == "teh" { return ["teu"] }
                if lower == "tecaldo" { return ["teclado", "retalho"] }
                if lower == "obrigdo" { return ["obrigado", "abrigado"] }
            } else {
                if lower == "teh" { return ["the"] }
                if lower == "keybaord" { return ["keyboard", "keycard"] }
            }
            return []
        }
    }

    /// The word lists the keyboard ships with.
    private static let lexicon = KeyboardLexicon(portuguese: Data(shipped("Lexicon-pt_br").utf8), english: Data(shipped("Lexicon-en").utf8))

    private static func shipped(_ list: String) -> String {
        let repository = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return (try? String(contentsOf: repository.appending(path: "ios/SussurroKeyboard/\(list).txt"), encoding: .utf8)) ?? ""
    }

    private struct BrokenSimulatorChecker: KeyboardSpellChecking {
        func isWordValid(_ word: String, language: String) -> Bool { true }
        func guesses(forWord word: String, language: String) -> [String] { ["should-not-use"] }
    }

    @Test func typoRankingKeepsBestCorrectionAndStableAlternatives() {
        struct Guesses: KeyboardSpellChecking {
            func isWordValid(_ word: String, language: String) -> Bool { false }
            func guesses(forWord word: String, language: String) -> [String] {
                ["tecnologia", "atalho", "teclado", "teclados", "telhado", "mercado", "texto", "tecido",
                 "tecla", "teclas", "recado", "ditado", "testado", "telados", "tocado", "teclando"]
            }
        }
        var engine = KeyboardAutocorrectEngine()
        let start = ContinuousClock.now
        var errors = 0
        for _ in 0..<12 {
            let result = engine.suggestions(contextBefore: "tecaldo", primaryLanguage: .pt, checker: Guesses(),
                learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [])
            if result.count != 3 || result[1].replacement != "teclado" || !result[1].willAutoReplace { errors += 1 }
        }
        print("[RANK] keys=12 errors=\(errors) elapsed=\(start.duration(to: .now))")
        #expect(errors == 0)
    }

    @Test func keyboardVocabularyReplay() {
        let checker = BilingualStubSpellChecker()
        let prefixes = ["s", "su", "sus", "suss", "sussu", "sussur", "sussurr", "sussurro", "nao", "ID"]
        for count in [0, 2_000] {
            var engine = KeyboardAutocorrectEngine()
            let words = (0..<count).map { "entrada\($0)" } + ["Sussurro", "Sussurrar", "ID"]
            var samples: [Double] = []
            var errors = 0
            for _ in 0..<12 {
                for prefix in prefixes {
                    let start = ContinuousClock.now
                    let result = engine.suggestions(contextBefore: prefix, primaryLanguage: .pt,
                        checker: checker, learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: words)
                    samples.append(Double(start.duration(to: .now).components.attoseconds) / 1e12)
                    if result.first?.replacement != prefix || result.contains(where: \.willAutoReplace) != (prefix == "nao") {
                        errors += 1
                    }
                }
            }
            samples.sort()
            print("[KEYS] extra=\(count) keys=\(samples.count) errors=\(errors) p50_us=\(samples[60]) p95_us=\(samples[114])")
            #expect(errors == 0)
        }
    }

    @Test func autocorrectionProtectsOnlyTheCurrentURL() {
        var engine = KeyboardAutocorrectEngine()
        func replaces(_ context: String) -> Bool {
            engine.suggestions(contextBefore: context, primaryLanguage: .pt, checker: BilingualStubSpellChecker(),
                               learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [])
                .contains { $0.willAutoReplace }
        }
        #expect(!replaces("Visite https://exemplo.com/nao"))
        #expect(replaces("Visite https://exemplo.com/ nao"))
    }

    @Test func bilingualEngineRestoresPTDiacriticsPreservesEnglishAndRanksTypos() {
        var engine = KeyboardAutocorrectEngine()
        let checker = BilingualStubSpellChecker()

        // 1. PT diacritics restore with matching capitalization
        let ptDia = engine.suggestions(
            contextBefore: "Eu ",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(ptDia.isEmpty || ptDia.count <= 3)

        let naoSlots = engine.suggestions(
            contextBefore: "Isso nao",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(naoSlots[1].replacement == "não")
        #expect(naoSlots[1].willAutoReplace)

        let capNao = engine.suggestions(
            contextBefore: "NAO",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(capNao[1].replacement == "NÃO")

        // 2. Valid English word while keyboard is PT must NEVER auto-replace
        let enInPT = engine.suggestions(
            contextBefore: "O build",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(enInPT.allSatisfy { !$0.willAutoReplace })

        // 3. QWERTY typo ranks close keyboard mistake as auto-replace primary
        let typoSlots = engine.suggestions(
            contextBefore: "Novo tecaldo",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(typoSlots[0].kind == .keepLiteral)
        #expect(typoSlots[1].replacement == "teclado")
        #expect(typoSlots[1].willAutoReplace)
    }

    @Test(arguments: [SupportedLanguage.pt, .en])
    func bilingualCorrectionsRespectValidWordsInEitherDictionary(_ primary: SupportedLanguage) {
        var engine = KeyboardAutocorrectEngine()
        func choices(_ input: String) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: input, primaryLanguage: primary, checker: BilingualStubSpellChecker(),
                               learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [])
        }
        #expect(choices("teh").contains { $0.replacement == "the" && $0.willAutoReplace })
        #expect(choices("Amanha").contains { $0.replacement == "Amanhã" && $0.willAutoReplace })
        #expect(choices("AMANHA").allSatisfy { !$0.willAutoReplace })
        let pronoun = choices("Voce").first { $0.replacement == "Você" }
        #expect(pronoun?.willAutoReplace == true)
        #expect(choices("Agora voce").contains { $0.willAutoReplace })
        #expect(choices("mezza voce").allSatisfy { !$0.willAutoReplace })
        #expect(choices("sotto voce").allSatisfy { !$0.willAutoReplace })
        #expect(choices("I feel ill").contains { $0.replacement == "I'll" && !$0.willAutoReplace })
        #expect(choices("She lets").allSatisfy { !$0.willAutoReplace })
        #expect(choices("technical cant").contains { $0.replacement == "can't" && !$0.willAutoReplace })
        #expect(choices("I dont").contains { $0.replacement == "don't" && $0.willAutoReplace })
        #expect(choices("Eu nao").contains { $0.replacement == "não" && $0.willAutoReplace })
        for (literal, alternative) in [("meus pais", "país"), ("a cafe", "café"), ("nos", "nós"),
                                       ("feel well", "we'll"), ("we were", "we're"), ("its", "it's")] {
            let slots = choices(literal)
            #expect(slots.allSatisfy { !$0.willAutoReplace }, "Preserve \(literal)")
            #expect(slots.contains { $0.replacement == alternative }, "Offer \(alternative)")
        }
        for typed in ["we’re", "don’t", "I’ll", "it’s", "d’água"] {
            let slots = choices(typed)
            #expect(slots.first?.replacement == typed && slots.allSatisfy { !$0.willAutoReplace })
        }
    }

    @Test(arguments: [SupportedLanguage.pt, .en])
    func contextualCorrections(_ language: SupportedLanguage) {
        var engine = KeyboardAutocorrectEngine()
        let checker = BilingualStubSpellChecker()
        func correction(_ text: String, learned: [String] = []) -> String? {
            engine.suggestions(contextBefore: text, primaryLanguage: language, checker: checker,
                               learnedWords: learned, personalVocabulary: [], replacementRules: [], lexiconTerms: [])
                .first(where: \.willAutoReplace)?.replacement
        }
        for (text, expected) in [("Agora faca", "faça"), ("Agora,  faca", "faça"),
                                 ("Uma vez quero que você faca", "faça"), ("Quero que voce faca", "faça"),
                                 ("Quero que voce", "você"), ("Você faca", "faça"), ("Que ele faca", "faça"),
                                 ("Please check, quero que você faca", "faça"), ("Espero que ela faca", "faça"),
                                 ("Quer que eu faca", "faça"), ("Quero que faca", "faça"),
                                 ("Por favor, faca", "faça"), ("Não faca", "faça"),
                                 ("Você esta", "está"), ("Como esta", "está"), ("Eles sao", "são"),
                                 ("Ela sera", "será"), ("Eles serao", "serão"), ("Vocês estao", "estão"),
                                 ("I cant", "can't"), ("They wont", "won't"), ("Agora Faca", "Faça"),
                                 ("meu pais", "país"), ("neste pais", "país"), ("do pais", "país"),
                                 ("um cafe", "café"), ("tomar cafe", "café"), ("de cafe", "café")] {
            #expect(correction(text) == expected, "Input \(text)")
        }
        for text in ["uma faca", "Pegue a faca", "faca", "Agora. faca", "Agora\nfaca",
                     "Que faca", "Você quer que faca", "qualquer faca", "você, faca", "você. faca", "voce\nfaca",
                     "sotto voce faca", "mezza voce faca", "a sua faca", "que você use uma faca",
                     "desagora faca", "Agora FACA", "Agora fAca", "Agora #faca", "Agora /faca",
                     "Esta", "Quero esta", "Quero uma como esta", "Sao", "technical cant",
                     "favor faca", "agora_faca", "https://exemplo.com/agora faca", "`Agora faca",
                     "meus pais", "dos pais", "meu\npais", "my cafe", "do PAIS", "https://example.org/meu pais"] {
            #expect(correction(text) == nil, "Input \(text)")
        }
        #expect(correction("Quero que você faca", learned: ["faca"]) == nil)
        #expect(correction("Agora faca", learned: ["faca"]) == nil)
        engine.isAutocorrectEnabled = false
        #expect(correction("Agora faca") == nil)
    }

    @Test func contextualReplay() {
        var engine = KeyboardAutocorrectEngine()
        let checker = BilingualStubSpellChecker()
        var samples = [UInt64]()
        for i in 0..<2100 {
            let text = ["Agora faca", "uma faca", "Você esta", "I cant", "bom dia"][i % 5]
            let start = DispatchTime.now().uptimeNanoseconds
            let slots = engine.suggestions(contextBefore: text, primaryLanguage: .pt, checker: checker,
                                           learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [])
            if i >= 100 { samples.append(DispatchTime.now().uptimeNanoseconds - start) }
            #expect(!slots.isEmpty)
        }
        samples.sort()
        print("contextual replay ns p50=\(samples[1000]) p95=\(samples[1900])")
    }

    @Test func customDictionaryExpansionAndLearnedWordsProtectionWork() {
        let suite = "dev.mneves.Sussurro.learned.\(UUID().uuidString)"
        let store = LearnedWordsStore(suiteName: suite)
        defer { store.clearAll() }

        store.learnExplicitly("iMarcus")
        store.recordStandingWord("SussurroCore", sessionID: 1)
        #expect(!store.contains("SussurroCore"))
        store.recordStandingWord("SussurroCore", sessionID: 2)
        store.recordStandingWord("SussurroCore", sessionID: 3)
        #expect(store.contains("SussurroCore"))
        #expect(store.contains("iMarcus"))

        var engine = KeyboardAutocorrectEngine()
        let checker = BilingualStubSpellChecker()

        // ReplacementRule takes highest priority
        let ruleSlots = engine.suggestions(
            contextBefore: "Testando coerimetal",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: store.allWords(),
            personalVocabulary: ["NeuralEngineX"],
            replacementRules: AppSettings.defaultStarterRules,
            lexiconTerms: []
        )
        #expect(ruleSlots[1].replacement == "cohere-metal")
        #expect(ruleSlots[1].willAutoReplace)
        // What a rule writes is never corrected again.
        for (output, text, isCorrected) in [("teh", "teh", false), ("eu nao", "Eu nao", false), ("eu nao", "meu nao", true)] {
            let written = engine.suggestions(contextBefore: text, primaryLanguage: .en, checker: checker, learnedWords: [], personalVocabulary: [],
                                             replacementRules: [ReplacementRule(find: "xyz", replace: output)], lexiconTerms: [])
            #expect(written.contains(where: \.willAutoReplace) == isCorrected, "Wrote \(text)")
        }

        // Personal vocabulary autocomplete prefix
        let prefixSlots = engine.suggestions(
            contextBefore: "Usando Neural",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: store.allWords(),
            personalVocabulary: ["NeuralEngineX"],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(prefixSlots.contains(where: { $0.replacement == "NeuralEngineX" }))
    }

    @Test func brazilianTypingDistinguishesAccentsAndPrioritizesTheTypedPrefix() {
        var engine = KeyboardAutocorrectEngine()
        func choices(_ input: String, custom: [String] = []) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: input, primaryLanguage: .pt, checker: BilingualStubSpellChecker(),
                               learnedWords: [], personalVocabulary: custom, replacementRules: [], lexiconTerms: [])
        }
        #expect(choices("voce", custom: ["voce"]).allSatisfy { !$0.willAutoReplace })
        #expect(choices("esta").contains { $0.replacement == "está" && !$0.willAutoReplace })
        #expect(choices("publico").allSatisfy { !$0.willAutoReplace })
        #expect(choices("ID").allSatisfy { !$0.willAutoReplace })
        #expect(choices("sugestoes").contains { $0.replacement == "sugestões" && $0.willAutoReplace })
        #expect(choices("Opcao").contains { $0.replacement == "Opção" && $0.willAutoReplace })
        #expect(choices("sao", custom: ["São Paulo"]).contains { $0.replacement == "São Paulo" })
        #expect(choices("tecaldo", custom: ["TecaldoX"]).contains { $0.replacement == "TecaldoX" })
        #expect(choices("bom ").first?.replacement == "dia")
        #expect(choices("bom.").first?.replacement != "dia")
        #expect(choices("bom. ").first?.replacement != "dia")
        #expect(engine.nextWordInsertion("dia", contextBefore: "bom.") == " dia ")
        #expect(engine.nextWordInsertion("dia", contextBefore: "bom ") == "dia ")
        #expect(choices("muito ").contains { $0.replacement == "obrigado" })
    }

    @Test func feedbackPreferencesRoundTripIndependently() throws {
        for strength in KeyboardHapticStrength.allCases {
            for sounds in [true, false] {
                var prefs = IOSKeyboardPreferences()
                prefs.hapticStrength = strength
                prefs.keySounds = sounds
                prefs.theme = .navy
                let data = try JSONEncoder().encode(prefs)
                if sounds { #expect(!String(decoding: data, as: UTF8.self).contains("clicksEnabled")) }
                let decoded = try JSONDecoder().decode(IOSKeyboardPreferences.self, from: data)
                #expect(decoded == prefs)
                #expect(decoded.keySounds == sounds)
                #expect((decoded.hapticStrength.intensity == nil) == (strength == .off))
            }
        }
    }

    @Test func vocabularyInvalidatesWhenTermsChangeWithoutChangingCount() {
        var engine = KeyboardAutocorrectEngine()
        func choices(_ prefix: String, _ words: [String]) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: prefix, primaryLanguage: .pt, checker: BilingualStubSpellChecker(),
                learnedWords: [], personalVocabulary: words, replacementRules: [], lexiconTerms: [])
        }
        for _ in 0..<20 {
            #expect(choices("a", ["Árvore", "árvore", "Abelha"]).map(\.replacement) == ["a", "Árvore", "Abelha"])
            #expect(choices("a", ["Azul", "âmbar", "Ave"]).map(\.replacement) == ["a", "Azul", "âmbar"])
            #expect(!choices("nao", ["nao"]).contains { $0.willAutoReplace })
            #expect(choices("nao", ["ora"]).contains { $0.willAutoReplace })
        }
    }

    @Test func keyboardPredictionIsOptInBoundedAndNeverAutocorrects() throws {
        let decoder = JSONDecoder()
        var original = IOSKeyboardPreferences()
        original.showNumberRow = true
        var prefs = try decoder.decode(IOSKeyboardPreferences.self, from: JSONEncoder().encode(original))
        #expect(prefs.showNumberRow)
        #expect(!prefs.typing.predictWithAppleIntelligence)
        #expect(prefs.typing.language.resolve(dictation: .en) == .en)
        prefs.typing.language = .ptBR
        prefs.typing.predictWithAppleIntelligence = true
        let saved = try decoder.decode(IOSKeyboardPreferences.self, from: JSONEncoder().encode(prefs))
        #expect(saved.typing.language.resolve(dictation: .en) == .pt)
        #expect(saved.typing.predictWithAppleIntelligence)
        func context(_ text: String, _ selection: String = "", _ after: String = "") -> String? {
            KeyboardNextWord.context(from: .init(documentID: UUID(), beforeInput: text, selectedText: selection, afterInput: after))
        }
        #expect(context("eu quero saber se você pode ajudar ") == "quero saber se você pode ajudar")
        #expect(context("eu quero") == nil)
        #expect(context("eu quero ", "algo") == nil)
        #expect(context("eu quero ", "", "algo") == nil)
        #expect(context("meu código 12345 ") == nil)
        #expect(context("veja https://example.com ") == nil)
        let ordinary = ["de", "uma", "que"].map { KeyboardSuggestion(displayText: $0, replacement: $0, kind: .nextWord) }
        for invalid in ["", "uma", "DE", "duas palavras", "texto.", "1234", String(repeating: "a", count: 25)] {
            #expect(KeyboardNextWord.adding(invalid, to: ordinary) == ordinary)
        }
        let predicted = KeyboardNextWord.adding("amanhã", to: ordinary)
        #expect(predicted.map(\.replacement) == ["de", "uma", "amanhã"])
        #expect(predicted.allSatisfy { !$0.willAutoReplace })
        let undo = [KeyboardSuggestion(displayText: "undo", replacement: "original", kind: .revert)]
        #expect(KeyboardNextWord.adding("amanhã", to: undo) == undo)
    }

    @Test(arguments: [SupportedLanguage.pt, .en])
    func commonFormsWithoutSystemSpelling(_ language: SupportedLanguage) {
        var engine = KeyboardAutocorrectEngine()
        func automatic(_ typed: String) -> String? {
            engine.suggestions(contextBefore: typed, primaryLanguage: language, checker: BrokenSimulatorChecker(),
                               learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
                .first(where: \.willAutoReplace)?.replacement
        }
        for word in ["alguém", "ninguém", "mãe", "três", "família", "história", "água", "música",
                     "razão", "árvore", "irmãos", "ônibus", "avó", "café", "país", "nós",
                     "autenticação", "atualizações", "configurações", "orçamentos",
                     "empréstimo", "apresentação", "comunicação", "reuniões", "transcrições", "relatórios"] {
            let plain = word.folding(options: .diacriticInsensitive, locale: nil)
            if ["avo", "cafe", "pais", "nos"].contains(plain) {
                #expect(automatic(plain) == nil)
            } else {
                #expect(automatic(plain) == word, "Accent \(word)")
            }
        }
        for (typed, expected) in [("teh", "the"), ("adn", "and"), ("taht", "that"),
                                  ("thnaks", "thanks"), ("youre", "you're"), ("theyll", "they'll"),
                                  ("wouldve", "would've"), ("shouldve", "should've"), ("couldve", "could've"),
                                  ("doesnt", "doesn't"), ("whos", "who's"),
                                  ("thier", "their"), ("waht", "what"), ("wiht", "with")] {
            #expect(automatic(typed) == expected, "Swap \(typed)")
        }
    }

    /// Build 29 got most of these wrong. The answers must not depend on what iOS can spell.
    @Test(arguments: [SupportedLanguage.pt, .en])
    func bundledWordsWithoutSystemSpelling(_ language: SupportedLanguage) {
        var engine = KeyboardAutocorrectEngine()
        func choices(_ text: String, learned: [String] = []) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: text, primaryLanguage: language, checker: BrokenSimulatorChecker(),
                               learnedWords: learned, personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
        }
        func automatic(_ text: String, learned: [String] = []) -> String? {
            choices(text, learned: learned).first(where: \.willAutoReplace)?.replacement
        }
        for (typed, expected) in [
            // Names and brands need only their capitals.
            ("friday", "Friday"), ("iphone", "iPhone"), ("cpf", "CPF"), ("ifood", "iFood"), ("curitiba", "Curitiba"), ("nba", "NBA"),
            ("rodrigues", "Rodrigues"), ("fernandes", "Fernandes"),
            // Accents: missing, wrong and written before the 2009 reform.
            ("informacoes", "informações"), ("instituicao", "instituição"), ("nâo", "não"), ("ideía", "ideia"),
            // Slips, also in the first letter.
            ("Porutgues", "Português"), ("mensgaem", "mensagem"), ("wuando", "quando"), ("bolteo", "boleto"), ("comprovnate", "comprovante"),
            ("bceause", "because"), ("recieve", "receive"), ("freind", "friend"), ("tomorow", "tomorrow"), ("langauge", "language"),
            ("definately", "definitely"), ("writting", "writing"), ("worklfow", "workflow"), ("hte", "the"),
            ("Minha saude", "saúde"), ("Cuide da saude", "saúde"), ("This wont", "won't"), ("tomar cafe", "café"),
            // One missing last letter, when a single word clearly fits.
            ("quand", "quando"), ("woul", "would"), ("tomorro", "tomorrow"),
            // A listed singular vouches for its plural.
            ("iphones", "iPhones"), ("usbs", "USBs"), ("chacaras", "chácaras"), ("viagems", "viagens"),
            // WhatsApp styles and alternatives are still prose.
            ("_nao", "não"), ("~nao", "não"), ("sim/nao", "não")
        ] {
            #expect(automatic(typed) == expected, "Typed \(typed)")
        }
        for literal in ["sla", "qnd", "kkkk", "voo", "ideia", "tranquilo", "colour", "casa", "porque", "saúde", "sauce", "writing", "ill",
                        "uma faca", "tEclado", "https://example.org/freind", "recieve2", "que ele saude", "Espero que a saude",
                        "where do cafe", "me chama no whats",
                        // One slip from a more common word.
                        "mão", "som", "via", "quê", "eba", "too", "thus", "tour", "you've", "my mother's",
                        // Slang, new words and plurals that iOS may not know.
                        "uai", "véi", "tamos", "obs", "vape", "açaí", "memes", "influencers", "pizzarias", "motoboys", "tho", "vloggers",
                        // The capital is only an offer.
                        "they march", "an apple", "paris", "500 mg", "sus", "ong",
                        // Unfinished words can end in several ways.
                        "obrigad", "filh", "I say eh",
                        // Names, tags, identifiers and paths.
                        "@joao", "#nao", "foo_bar_nao", "example.com/nao", "/tmp/nao", "~/nao", "C:/tmp/nao",
                        // Never offered, but never replaced either.
                        "caralho", "fudido", "idiotas", "fucking", "arse", "naked"] {
            #expect(automatic(literal) == nil, "Typed \(literal)")
        }
        for (typed, expected) in [("idei", "ideia"), ("tranq", "tranquilo"), ("Transcriç", "Transcrição"), ("workfl", "workflow"),
                                  ("feij", "feijoada"), ("Você ta", "tá"), ("Eu to", "tô")] {
            #expect(choices(typed).contains { $0.replacement == expected } && automatic(typed) == nil, "Typed \(typed)")
        }
        #expect(!choices("I want to").contains { $0.replacement == "tô" })
        let vulgar: Set = ["puta", "porra", "caralho", "merda", "foda", "fuck", "fucking", "shit", "bitch", "ass", "dick", "dipshit", "douchebag"]
        for typed in ["put", "por", "car", "caral", "mer", "fod", "fuc", "shi", "bit", "as", "dic", "fck", "sht", "dipsh", "doucheb"] {
            #expect(vulgar.isDisjoint(with: choices(typed).map { $0.replacement.lowercased() }), "Typed \(typed)")
        }
        #expect(automatic("freind", learned: ["freind"]) == nil)
        engine.isAutocorrectEnabled = false
        #expect(automatic("informacoes") == nil)
    }

    /// Listed words that turned into more common neighbors when iOS did not know them. At most they gain a capital.
    @Test(arguments: [SupportedLanguage.pt, .en])
    func listedWordsNeverBecomeOtherWords(_ language: SupportedLanguage) {
        /// iOS knows every word except the typed one.
        struct Doubting: KeyboardSpellChecking {
            let typed: String
            func isWordValid(_ word: String, language: String) -> Bool { word != typed && word != KeyboardAutocorrectEngine.healthProbeWord }
            func guesses(forWord word: String, language: String) -> [String] { [] }
        }
        var engine = KeyboardAutocorrectEngine()
        for word in ["nhs", "dea", "misa", "teo", "thanos", "metre", "pretence", "quiero", "wat", "nein"] {
            let slots = engine.suggestions(contextBefore: word, primaryLanguage: language, checker: Doubting(typed: word), learnedWords: [],
                                           personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
            #expect((slots.first(where: \.willAutoReplace)?.replacement ?? word).lowercased() == word)
        }
    }

    private struct Guessing: KeyboardSpellChecking {
        let guess: String
        func isWordValid(_ word: String, language: String) -> Bool { false }
        func guesses(forWord word: String, language: String) -> [String] { [guess] }
    }

    /// Only the lists can tell that “obrigad” has two endings. Before they load, Space adds none.
    @Test(arguments: ["obriga", "obrigad"])
    func spaceNeverAddsAnEndingFromIOS(_ typed: String) {
        var engine = KeyboardAutocorrectEngine()
        let slots = engine.suggestions(contextBefore: typed, primaryLanguage: .pt, checker: Guessing(guess: "obrigado"), learnedWords: [],
                                       personalVocabulary: [], replacementRules: [], lexiconTerms: [])
        #expect(slots.map(\.replacement) == [typed, "obrigado"] && slots.allSatisfy { !$0.willAutoReplace })
    }

    /// The lists know which words are vulgar. iOS guesses them all the same.
    @Test(arguments: ["douchebag", "douchebags"])
    func vulgarGuessesStayOut(_ guess: String) {
        var engine = KeyboardAutocorrectEngine()
        let slots = engine.suggestions(contextBefore: String(guess.dropLast(2)), primaryLanguage: .en, checker: Guessing(guess: guess), learnedWords: [],
                                       personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
        #expect(!slots.contains { $0.replacement == guess })
    }

    /// iOS takes “im”, “whats” and “nasa” for words. In English the first two lack an apostrophe, but in Portuguese “whats” is WhatsApp.
    @Test(arguments: [SupportedLanguage.pt, .en])
    func iOSOverlooksCapitalsAndApostrophes(_ language: SupportedLanguage) {
        struct Lenient: KeyboardSpellChecking {
            func isWordValid(_ word: String, language: String) -> Bool { word != KeyboardAutocorrectEngine.healthProbeWord }
            func guesses(forWord word: String, language: String) -> [String] { [] }
        }
        var engine = KeyboardAutocorrectEngine()
        func automatic(_ text: String) -> String? {
            engine.suggestions(contextBefore: text, primaryLanguage: language, checker: Lenient(), learnedWords: [],
                               personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
                .first(where: \.willAutoReplace)?.replacement
        }
        for (typed, expected) in [("nasa", "NASA"), ("curitiba", "Curitiba"), ("i'm", "I'm"), ("I think im", "I'm"), ("I think thats", "that's"),
                                  ("whats", language == .en ? "what's" : nil), ("me chama no whats", nil), ("ele usa", nil), ("I think its", nil), ("contrato.pdf", nil)] {
            #expect(automatic(typed) == expected, "Typed \(typed)")
        }
    }

    @Test(arguments: [SupportedLanguage.pt, .en])
    func namesNeedOnlyTheirCapital(_ language: SupportedLanguage) {
        struct Names: KeyboardSpellChecking {
            func isWordValid(_ word: String, language: String) -> Bool {
                ["João", "London", "jogo", "Lara", "para", "Ana", "and", "Luke", "like"].contains(word)
            }
            func guesses(forWord word: String, language: String) -> [String] { ["jogo", "Landon"] }
        }
        var engine = KeyboardAutocorrectEngine()
        for (typed, name) in [("joão", "João"), ("london", "London"), ("lara", "Lara"), ("ana", "Ana"), ("luke", "Luke")] {
            let slots = engine.suggestions(contextBefore: typed, primaryLanguage: language, checker: Names(), learnedWords: [],
                                           personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
            #expect(slots.first(where: \.willAutoReplace)?.replacement == name, "Typed \(typed)")
        }
    }

    @Test func contactsWaitForTheThirdLetterAndLeaveASlot() {
        var engine = KeyboardAutocorrectEngine()
        let contacts: Set = ["Carla", "Carlos", "Carolina"]
        func offered(_ text: String) -> [String] {
            engine.suggestions(contextBefore: text, primaryLanguage: .pt, checker: BrokenSimulatorChecker(), learnedWords: [],
                               personalVocabulary: [], replacementRules: [], lexiconTerms: contacts.sorted(), lexicon: Self.lexicon)
                .dropFirst().map(\.replacement)
        }
        #expect(offered("ca").count == 2 && contacts.isDisjoint(with: offered("ca")))
        #expect(offered("car").first == "Carla" && offered("car").count == 2 && !contacts.contains(offered("car")[1]))
    }

    @Test(arguments: ["Lexicon-pt_br", "Glide-pt_br"])
    func bundledPortugueseFollowsTheSpellingReform(_ list: String) {
        let words = Self.shipped(list).replacingOccurrences(of: "\n", with: " ")
        #expect(words.count > 200_000)
        for old in ["qüe", "qüi", "güe", "güi", "éia ", "éias ", "óia ", "óias ", "óide", "éico ", "óico ", "ôo ", "ôos ", "êem ", " pára "] {
            #expect(!words.contains(old), "Old spelling \(old)")
        }
    }

    @Test func brokenAcceptAllDictionaryDoesNotTriggerSpuriousAutocorrect() {
        var engine = KeyboardAutocorrectEngine()
        let broken = BrokenSimulatorChecker()
        let slots = engine.suggestions(
            contextBefore: "Qualquer",
            primaryLanguage: .pt,
            checker: broken,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(slots.allSatisfy { !$0.willAutoReplace })
        #expect(!slots.contains(where: { $0.replacement == "should-not-use" }))
        let ambiguous = engine.suggestions(
            contextBefore: "I feel ill", primaryLanguage: .pt, checker: broken,
            learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: []
        )
        #expect(ambiguous.allSatisfy { !$0.willAutoReplace })
    }

    @Test func cloudSyncMergerUnionsPersonalVocabularyDeduplicatingCaseInsensitively() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let local = SyncSnapshot(personalVocabulary: ["Sussurro", "iMarcus"], updatedAt: t0)
        let remote = SyncSnapshot(personalVocabulary: ["imarcus", "CohereMetal"], updatedAt: t0)
        let merged = CloudSyncMerger.merge(local: local, remote: remote)
        #expect(merged.personalVocabulary == ["Sussurro", "iMarcus", "CohereMetal"])

        let deletingLocal = SyncSnapshot(
            personalVocabulary: ["Sussurro"],
            vocabularyTombstones: ["imarcus": Date(timeIntervalSince1970: 2_000)],
            updatedAt: Date(timeIntervalSince1970: 2_000)
        )
        let afterDelete = CloudSyncMerger.merge(local: deletingLocal, remote: remote)
        #expect(afterDelete.personalVocabulary == ["Sussurro", "CohereMetal"])
    }

    @Test func fuzzyVocabularyMatcherPreservesAdjacentNonASCIIWords() {
        let output = ReplacementDictionary.apply("Cohere não funciona.", rules: [], vocabulary: ["Cohere"])
        #expect(output == "Cohere não funciona.")
    }
}
