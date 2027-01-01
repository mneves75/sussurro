import Foundation
import SussurroCore
import Testing

@MainActor
struct KeyboardAutocorrectAndDictionaryTests {
    private struct BilingualStubSpellChecker: KeyboardSpellChecking {
        let ptWords: Set<String> = ["amanha", "faca", "esta", "sao", "olá", "casa", "obrigado", "teclado", "computador", "bom", "dia", "não", "você"]
        let enWords: Set<String> = ["the", "hello", "world", "swift", "keyboard", "build", "test", "review", "thanks", "ill", "lets", "cant", "voce"]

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
            } else {
                if lower == "teh" { return ["the"] }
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
        // iOS only guesses when no listed word is near.
        let lexicon = KeyboardLexicon(portuguese: Data("m0 mesa\nXf xpto".utf8), english: Data("Xf xyz".utf8))
        let start = ContinuousClock.now
        var errors = 0
        for _ in 0..<12 {
            let result = engine.suggestions(contextBefore: "tecaldo", primaryLanguage: .pt, checker: Guesses(),
                learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: lexicon)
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
        #expect(!replaces("src/nao"))
        #expect(!replaces("assets/freind"))
        #expect(replaces("sim/nao"))
        #expect(!replaces("`" + String(repeating: "code ", count: 100) + "nao"))
    }

    @Test(arguments: [SupportedLanguage.pt, .en])
    func bilingualCorrectionsRespectValidWordsInEitherDictionary(_ primary: SupportedLanguage) {
        var engine = KeyboardAutocorrectEngine()
        func choices(_ input: String) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: input, primaryLanguage: primary, checker: BilingualStubSpellChecker(),
                               learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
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
        #expect(choices("NAO").contains { $0.replacement == "NÃO" && $0.willAutoReplace })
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
        // Smart curly apostrophe still reaches contraction correction, replacement rules, and protection.
        let contractionFix = choices("would’t").first { $0.willAutoReplace }
        #expect(contractionFix?.replacement == "wouldn’t")
        let ruleSlots = engine.suggestions(
            contextBefore: "omw’s", primaryLanguage: primary, checker: BilingualStubSpellChecker(),
            learnedWords: [], personalVocabulary: [],
            replacementRules: [ReplacementRule(find: "omw's", replace: "on my way")],
            lexiconTerms: [], lexicon: Self.lexicon
        )
        #expect(ruleSlots.contains { $0.replacement == "on my way" && $0.willAutoReplace })
        let protectedSlots = engine.suggestions(
            contextBefore: "would’t", primaryLanguage: primary, checker: BilingualStubSpellChecker(),
            learnedWords: [], personalVocabulary: ["would't"],
            replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon
        )
        #expect(protectedSlots.allSatisfy { !$0.willAutoReplace })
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
                                 ("um cafe", "café"), ("tomar cafe", "café"), ("de cafe", "café"),
                                 ("eu so", "só"), ("vou ate", "até"), ("manda um audio", "áudio"),
                                 ("manda um video", "vídeo"), ("na area", "área"),
                                 ("nao da", "dá"), ("minha avo", "avó"), ("meu avo", "avô"),
                                 ("o publico", "público"), ("vou la", "lá"), ("isso eh", "é")] {
            #expect(correction(text) == expected, "Input \(text)")
        }
        // Short cues like "a pe", "pra ca", "com fe", "a serie", "abre a camera" require Portuguese preference/context.
        let ptWithLexicon: (String) -> String? = { text in
            engine.suggestions(contextBefore: text, primaryLanguage: .pt, checker: checker,
                               learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                               lexicon: Self.lexicon)
                .first(where: \.willAutoReplace)?.replacement
        }
        for (text, expected) in [("pra ca", "cá"), ("a pe", "pé"), ("com fe", "fé"), ("a serie", "série"), ("abre a camera", "câmera")] {
            #expect(ptWithLexicon(text) == expected, "PT input \(text)")
        }
        if language == .en {
            #expect(correction("a pe") == nil, "English priority must not rewrite 'a pe' without PT context")
            #expect(correction("a camera") == nil, "English priority must not rewrite 'a camera' without PT context")
        }
        for text in ["uma faca", "Pegue a faca", "faca", "Agora. faca", "Agora\nfaca",
                     "Que faca", "Você quer que faca", "qualquer faca", "você, faca", "você. faca", "voce\nfaca",
                     "sotto voce faca", "mezza voce faca", "a sua faca", "que você use uma faca",
                     "desagora faca", "Agora FACA", "Agora fAca", "Agora #faca", "Agora /faca",
                     "Esta", "Quero esta", "Quero uma como esta", "Sao", "technical cant",
                     "favor faca", "agora_faca", "https://exemplo.com/agora faca", "`Agora faca",
                     "meus pais", "dos pais", "meu\npais", "my cafe", "do PAIS", "https://example.org/meu pais",
                     "so good", "I ate", "watch a video", "my camera", "open area", "I say eh",
                     "para nos ajudar", "pra nos", "todos nos"] {
            #expect(correction(text) == nil, "Input \(text)")
        }
        if language == .en {
            #expect(correction("no audio") == nil, "English priority must preserve 'no audio'")
            #expect(correction("no video") == nil, "English priority must preserve 'no video'")
        }
        #expect(correction("Quero que você faca", learned: ["faca"]) == nil)
        #expect(correction("Agora faca", learned: ["faca"]) == nil)
        engine.isAutocorrectEnabled = false
        #expect(correction("Agora faca") == nil)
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
            lexiconTerms: [], lexicon: Self.lexicon
        )
        #expect(ruleSlots[1].replacement == "cohere-metal")
        #expect(ruleSlots[1].willAutoReplace)
        // What a rule writes is never corrected again.
        for (output, text, isCorrected) in [("teh", "teh", false), ("eu nao", "Eu nao", false), ("X,nao", "X,nao", false), ("eu nao", "meu nao", true)] {
            let written = engine.suggestions(contextBefore: text, primaryLanguage: .en, checker: checker, learnedWords: [], personalVocabulary: [],
                                             replacementRules: [ReplacementRule(find: "xyz", replace: output)], lexiconTerms: [], lexicon: Self.lexicon)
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
            lexiconTerms: [], lexicon: Self.lexicon
        )
        #expect(prefixSlots.contains(where: { $0.replacement == "NeuralEngineX" }))
    }

    @Test func brazilianTypingDistinguishesAccentsAndPrioritizesTheTypedPrefix() {
        var engine = KeyboardAutocorrectEngine()
        func choices(_ input: String, custom: [String] = []) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: input, primaryLanguage: .pt, checker: BilingualStubSpellChecker(),
                               learnedWords: [], personalVocabulary: custom, replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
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
        #expect(choices("thank ").contains { $0.replacement == "you" })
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
                learnedWords: [], personalVocabulary: words, replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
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
            ("informacoes", "informações"), ("instituicao", "instituição"), ("mae", "mãe"), ("nâo", "não"), ("ideía", "ideia"),
            // People skip accents on purpose. “Foi”, “Deus” and “alguns” are more common but need a wrong key.
            ("Nao doi", "dói"), ("ceus", "céus"), ("albuns", "álbuns"), ("laco", "laço"), ("hao", "não"),
            // Slips, also in the first letter.
            ("Porutgues", "Português"), ("mensgaem", "mensagem"), ("wuando", "quando"), ("bolteo", "boleto"), ("comprovnate", "comprovante"),
            ("bceause", "because"), ("recieve", "receive"), ("freind", "friend"), ("tomorow", "tomorrow"), ("langauge", "language"),
            ("definately", "definitely"), ("writting", "writing"), ("worklfow", "workflow"), ("hte", "the"), ("teh", "the"), ("adn", "and"),
            ("youre", "you're"), ("doesnt", "doesn't"),
            ("Minha saude", "saúde"), ("Cuide da saude", "saúde"), ("This wont", "won't"), ("tomar cafe", "café"),
            // One missing last letter, when a single word clearly fits.
            ("quand", "quando"), ("woul", "would"), ("tomorro", "tomorrow"),
            // A listed singular vouches for its plural.
            ("iphones", "iPhones"), ("usbs", "USBs"), ("chacaras", "chácaras"), ("viagems", "viagens"),
            // Words that people write together.
            ("concerteza", "com certeza"), ("Denovo", "De novo"), ("derrepente", "de repente"), ("devolta", "de volta"), ("porfavor", "por favor"),
            // These end like “cacheador” and “levinho”, but no listed word vouches for them.
            ("trasportadora", "transportadora"), ("poquinho", "pouquinho"),
            // WhatsApp styles and alternatives are still prose.
            ("_nao", "não"), ("~nao", "não"), ("sim/nao", "não")
        ] {
            #expect(automatic(typed) == expected, "Typed \(typed)")
        }
        for literal in ["sla", "qnd", "kkkk", "voo", "ideia", "tranquilo", "colour", "casa", "porque", "saúde", "sauce", "writing", "ill",
                        "uma faca", "tEclado", "https://example.org/freind", "recieve2", "que ele saude", "Espero que a saude",
                        "where do cafe", "me chama no whats", "pais", "nos", "avo",
                        // One slip from a more common word.
                        "mão", "som", "via", "quê", "eba", "too", "thus", "tour", "you've", "my mother's",
                        // Slang, new words and plurals that iOS may not know.
                        "uai", "véi", "tamos", "obs", "vape", "açaí", "memes", "influencers", "pizzarias", "motoboys", "tho", "vloggers",
                        // The capital is only an offer.
                        "they march", "an apple", "paris", "500 mg", "sus", "ong", "Eu caio", "a cuba da pia", "vou catar",
                        // Unfinished words can end in several ways.
                        "obrigad", "filh", "I say eh",
                        // Names, tags, identifiers and paths.
                        "@joao", "#nao", "foo_bar_nao", "example.com/nao", "/tmp/nao", "~/nao", "C:/tmp/nao",
                        // Never offered, but never replaced either.
                        "caralho", "fudido", "idiotas", "fucking", "arse", "naked"] {
            #expect(automatic(literal) == nil, "Typed \(literal)")
        }
        for (typed, expected) in [("idei", "ideia"), ("tranq", "tranquilo"), ("Transcriç", "Transcrição"), ("workfl", "workflow"),
                                  ("feij", "feijoada"), ("Você ta", "tá"), ("Eu to", "tô"), ("Falou com agente", "a gente"),
                                  ("encima", "em cima"), ("oque", "o que")] {
            #expect(choices(typed).contains { $0.replacement == expected } && automatic(typed) == nil, "Typed \(typed)")
        }
        #expect(!choices("I want to").contains { $0.replacement == "tô" })
        let vulgar: Set = ["puta", "porra", "caralho", "merda", "foda", "fuck", "fucking", "shit", "bitch", "ass", "dick", "dipshit", "douchebag"]
        for typed in ["put", "por", "car", "caral", "mer", "fod", "fuc", "shi", "bit", "as", "dic", "fck", "sht", "dipsh", "doucheb"] {
            #expect(vulgar.isDisjoint(with: choices(typed).map { $0.replacement.lowercased() }), "Typed \(typed)")
        }
        // Diminutives and other forms of a vulgar word are vulgar too.
        for word in ["bostinha", "fodo", "corna", "trepei", "tetinha", "veadinho", "mulatinha", "prostíbulos"] {
            #expect(!Self.lexicon.allowsSuggestion(word), "\(word) is offered")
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
        for word in ["nhs", "dea", "misa", "teo", "thanos", "metre", "pretence", "quiero", "wat", "nein", "casio", "eletro", "bão", "loko",
                     // “Leve”, “chato” and “cacheado” are listed.
                     "levinho", "chatinho", "travadinhas", "faquinha", "coraçãozinho", "cacheador", "barbadores", "led", "ips",
                     // Only “umidificado”, “negativado”, “probióticos” and “descomplicadas” are listed.
                     "umidificada", "negativada", "probióticas", "descomplicada"] {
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

    @Test(arguments: [SupportedLanguage.pt, .en])
    func suggestionsDuringVocabularyRecovery(_ language: SupportedLanguage) {
        var engine = KeyboardAutocorrectEngine()
        for lexicon in [nil, KeyboardLexicon(portuguese: Data(Self.shipped("Lexicon-pt_br").utf8), english: Data()), Self.lexicon] {
            func choices(_ text: String, guess: String) -> [KeyboardSuggestion] {
                engine.suggestions(contextBefore: text, primaryLanguage: language, checker: Guessing(guess: guess),
                    learnedWords: ["fuck"], personalVocabulary: ["Merda"], replacementRules: [], lexiconTerms: ["Shit"], lexicon: lexicon)
            }
            for (typed, guess) in [("gpt", "got"), ("openai", "opinai"), ("obriga", "obrigado"), ("obrigad", "obrigado")] {
                #expect(!choices(typed, guess: guess).contains { $0.replacement == guess && $0.willAutoReplace })
            }
            for (typed, hidden) in [("iranha", "piranha"), ("fuc", "fuck"), ("merd", "merda"), ("shi", "shit")] {
                #expect(!choices(typed, guess: hidden).contains { $0.replacement.lowercased() == hidden })
            }
            #expect(choices("merda", guess: "mesa").first?.replacement == "merda")
            #expect(choices("antes nao", guess: "no").contains { $0.willAutoReplace && $0.replacement == "não" })
        }
    }

    /// The lists miss rarer words, and the nearest listed one may mean something else: “mostraram” is the past of “mostrarão”.
    @Test(arguments: [SupportedLanguage.pt, .en])
    func iOSKnowsAccentsTheListsMiss(_ language: SupportedLanguage) {
        struct Rare: KeyboardSpellChecking {
            // iOS also accepts “platónico”, which is not Brazilian, and “divulgacão”, which is not a word.
            func isWordValid(_ word: String, language: String) -> Bool {
                language == "pt_BR" && ["mostrarão", "alcançarão", "saxões", "platónico", "platônico", "retém", "retêm", "bundão",
                                        "divulgacão", "divulgação"].contains(word.lowercased())
            }
            func guesses(forWord word: String, language: String) -> [String] { [] }
        }
        var engine = KeyboardAutocorrectEngine()
        for (typed, expected) in [("Eles mostrarao", "mostrarão"), ("Mostrarao", "Mostrarão"), ("alcancarao", "alcançarão"), ("saxoes", "saxões"),
                                  ("platonico", "platônico"), ("Ele retem", "retém"), ("divulgacao", "divulgação"), ("bundao", nil)] {
            let slots = engine.suggestions(contextBefore: typed, primaryLanguage: language, checker: Rare(), learnedWords: [],
                                           personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
            #expect(slots.first(where: \.willAutoReplace)?.replacement == expected, "Typed \(typed)")
        }
    }

    private func guessed(_ guess: String, for typed: String) -> KeyboardSuggestion? {
        var engine = KeyboardAutocorrectEngine()
        return engine.suggestions(contextBefore: typed, primaryLanguage: .pt, checker: Guessing(guess: guess), learnedWords: [], personalVocabulary: [],
                                  replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon).first { $0.replacement == guess }
    }

    /// The lists know which words are vulgar. iOS guesses them all the same.
    @Test(arguments: [("doucheb", "douchebag"), ("doucheba", "douchebags"), ("qualida", "qualira"), ("mocreiaa", "mocreia")])
    func vulgarGuessesStayOut(_ typed: String, _ guess: String) {
        #expect(guessed(guess, for: typed) == nil)
        #expect(Self.lexicon.allowsSuggestion("assess"))
    }

    @Test func guessesThatSplitAWordNeedATap() {
        #expect(guessed("nova-digital", for: "novadigital")?.willAutoReplace == false)
        #expect(guessed("super bonder", for: "superbonder")?.willAutoReplace == false)
        #expect(guessed("xilofonista", for: "xilofonistta")?.willAutoReplace == true)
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

    @Test func bundledPortugueseFollowsTheSpellingReform() {
        let words = Self.shipped("Lexicon-pt_br").replacingOccurrences(of: "\n", with: " ")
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
        for text in ["I feel ill", "Falei com o agente", "Uma palavra afim", "Ele encima a lista"] {
            let ambiguous = engine.suggestions(
                contextBefore: text, primaryLanguage: .pt, checker: broken,
                learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: []
            )
            #expect(ambiguous.allSatisfy { !$0.willAutoReplace }, "Typed \(text)")
        }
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

    @Test func portugueseAccentsSurviveEnglishCollisionsAndKeepNegativeControls() {
        struct BilingualRealisticChecker: KeyboardSpellChecking {
            let ptValid: Set<String> = [
                "você", "está", "são", "irmã", "chão", "mão", "vídeo", "câmera", "sofá", "até", "lá",
                "só", "café", "áudio", "é", "país", "avó", "tão", "cadê", "joão", "francês",
                "amiga", "família", "minha", "no", "a", "o", "vou", "eu", "quero", "um", "ele",
                "tudo", "aqui", "bom", "fala", "caiu", "meus", "pais", "uma", "faca", "como", "esta", "ta", "to",
                "mascara", "video", "cade", "cafe", "audio", "eh", "ate", "la", "ja", "gravei",
            ]
            let enValid: Set<String> = [
                "watch", "the", "video", "i", "ate", "lunch", "am", "so", "happy", "check", "audio",
                "a", "cafe", "my", "where", "do", "say", "eh", "camera", "sofa", "irma",
                "tao", "cade", "pais", "family", "no", "mascara",
            ]
            func isWordValid(_ word: String, language: String) -> Bool {
                let lower = word.lowercased()
                guard lower != KeyboardAutocorrectEngine.healthProbeWord else { return false }
                return language == KeyboardAutocorrectEngine.enUSLocale ? enValid.contains(lower) : ptValid.contains(lower)
            }
            func guesses(forWord word: String, language: String) -> [String] { [] }
        }
        var engine = KeyboardAutocorrectEngine()
        let checker = BilingualRealisticChecker()
        func choices(_ text: String, _ primary: SupportedLanguage, checker: any KeyboardSpellChecking = checker, personal: [String] = []) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: text, primaryLanguage: primary, checker: checker,
                               learnedWords: [], personalVocabulary: personal, replacementRules: [], lexiconTerms: [], lexicon: Self.lexicon)
        }
        func auto(_ text: String, _ primary: SupportedLanguage) -> String? {
            choices(text, primary).first(where: \.willAutoReplace)?.replacement
        }

        for (text, expected) in [
            ("Minha irma", "irmã"),
            ("meu avo", "avô"),
            ("minha avo", "avó"),
            ("pra ca", "cá"),
            ("a pe", "pé"),
            ("com fe", "fé"),
            ("a serie", "série"),
            ("as series", "séries"),
            ("as areas", "áreas"),
            ("as cameras", "câmeras"),
            ("o publico", "público"),
            ("na area", "área"),
            ("entre nos", "nós"),
            ("no chao", "chão"),
            ("a mao", "mão"),
            ("o video", "vídeo"),
            ("a camera", "câmera"),
            ("no sofa", "sofá"),
            ("vou ate", "até"),
            ("vou ate la", "lá"),
            ("eu so", "só"),
            ("no cafe", "café"),
            ("um audio", "áudio"),
            ("gravei no audio", "áudio"),
            ("ele eh", "é"),
            ("tudo esta", "está"),
            ("Aqui sao", "são"),
            ("o pais", "país"),
            ("minha avo", "avó"),
            ("tao", "tão"),
            ("cade", "cadê"),
            ("o joao", "João"),
            ("fala frances", "francês"),
            ("famila", "família"),
        ] {
            #expect(auto(text, .pt) == expected, "PT auto for '\(text)' got \(choices(text, .pt).map { $0.replacement + ($0.willAutoReplace ? "*" : "") })")
        }

        for (text, expected) in [
            ("Minha irma", "irmã"),
            ("o video", "vídeo"),
            ("um audio", "áudio"),
            ("gravei no audio", "áudio"),
            ("o joao", "João"),
            ("fala frances", "francês"),
            ("Agora faca", "faça"),
        ] {
            #expect(auto(text, .en) == expected, "EN clear-PT auto for '\(text)' got \(choices(text, .en).map { $0.replacement + ($0.willAutoReplace ? "*" : "") })")
        }

        for text in ["no audio", "do audio", "no cafe", "a camera", "no sofa", "Watch the video", "I ate", "I am so",
                     "Check the audio", "a cafe", "my cafe", "where do cafe", "I say eh", "A series",
                     "as series", "as areas", "as cameras", "such as series", "such as areas", "such as cameras"] {
            #expect(auto(text, .en) == nil, "EN negative control '\(text)' must not auto-replace, got \(auto(text, .en) ?? "")")
        }

        for text in ["no audio", "do audio", "ele mascara", "meus pais", "uma faca", "Quero uma como esta",
                     "Você ta", "Eu to", "oque", "todos nos", "para nos", "eu publico", "casa da", "A series"] {
            #expect(auto(text, .pt) == nil, "PT negative control '\(text)' must not auto-replace, got \(auto(text, .pt) ?? "")")
        }
        for language in [SupportedLanguage.pt, .en] {
            #expect(auto("não da", language) == "dá")
            #expect(auto("Agora? Não da", language) == "dá")
            #expect(auto("Hoje\nnao da", language) == "dá")
            for text in ["tira isso da", "para você da", "tire ele da", "com ela da", "saia já da",
                         "e não da", "nunca da", "para voce da", "saia ja da", "e nao da"] {
                #expect(auto(text, language) == nil, "Keep the preposition in '\(text)'")
            }
        }
        #expect(choices("oque", .pt).contains { $0.replacement == "o que" && !$0.willAutoReplace })

        // Protected shorthand stays literal when typed and never hijacks typos like "amga" or leaks via system guesses/completions.
        for abbr in ["amgs", "sla", "qnd", "tbm", "vlw", "obg"] {
            #expect(auto(abbr, .pt) == nil, "Shorthand '\(abbr)' must stay literal")
        }
        #expect(auto("amga", .pt) == nil)
        #expect(choices("amga", .pt).dropFirst().first?.replacement == "amiga")
        #expect(!choices("amga", .pt).contains { $0.replacement.lowercased() == "amgs" })
        struct LeakyChecker: KeyboardSpellChecking {
            func isWordValid(_ word: String, language: String) -> Bool { word != KeyboardAutocorrectEngine.healthProbeWord && word == "amg" }
            func guesses(forWord word: String, language: String) -> [String] { ["amgs", "sla"] }
            func completions(forPartialWord word: String, language: String) -> [String] { ["amgs", "sla"] }
        }
        let filtered = choices("amg", .pt, checker: LeakyChecker())
        #expect(!filtered.contains { ["amgs", "sla"].contains($0.replacement.lowercased()) })
        let personalAllowed = choices("amg", .pt, checker: LeakyChecker(), personal: ["amgs"])
        #expect(personalAllowed.contains { $0.replacement == "amgs" })
    }
}
