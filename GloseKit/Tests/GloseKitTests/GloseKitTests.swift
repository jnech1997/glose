import Foundation
import Testing
@testable import GloseKit

@Suite struct SpokenQueryTests {
    @Test(arguments: [
        ("Que veut dire résilier", "résilier"), ("Que veux dire résilier ?", "résilier"),
        ("Qu'est-ce que ça veut dire accabler", "accabler"), ("Que signifie tomber dans les pommes", "tomber dans les pommes"),
        ("qu’est-ce que c’est que un grimoire", "un grimoire"), ("C'est quoi un abîme", "un abîme"),
        ("la définition de louche", "louche"), ("la définition du mot louche", "louche"), ("le sens d'abîme", "abîme"),
        ("que veut dire euh que veut dire le mot raturer", "raturer"),
    ]) func trigger(_ said: String, _ term: String) {
        let q = SpokenQuery.parse(said)
        #expect(q?.term == term); #expect(q?.hasTrigger == true)
    }

    @Test func bareWordHasNoTrigger() {
        #expect(SpokenQuery.parse("Accabler") == SpokenQuery(term: "Accabler", spellings: [], context: nil, hasTrigger: false, isExplicitSpelling: false))
        #expect(SpokenQuery.parse("Que veut dire") == nil)
    }

    @Test func context() {
        let q = SpokenQuery.parse("Que veut dire louche dans la phrase cette affaire est louche")
        #expect(q?.term == "louche"); #expect(q?.context == "cette affaire est louche")
    }

    // The left side is real engine output for a synthetic French voice.
    @Test(arguments: [
        ("Que veut dire RATU RER", "raturer"),
        ("Ça s'écrit G R IM au y RE", "grimoire"), ("Ça s' écrit L au eu c'est HE", "louche"),
        ("Que veut dire l'accent aiguë accent aiguë c'est hache au eu eux air", "echouer"),
        ("que veut dire B O deux S E", "bosse"),
        ("ça s'écrit R comme Robert U E", "rue"),
    ]) func spelling(_ said: String, _ word: String) {
        #expect(SpokenQuery.parse(said)?.spellings.contains(word) == true)
    }

    // Real engine output for "…, cherche".
    @Test(arguments: [
        ("Ça s'écrit L O U C hache je cherche", "louche"), ("Ça s'écrit GR IM OIR je cherche", "grimoire"),
        ("Ça s'écrit BESO GN tu cherches", "besogne"), ("Ça s'écrit R a TU RER cherche", "raturer"),
        ("Ça s'écrit B eux air thé tu cherche", "bertu"), ("L O U C H E cherche", "louche"),
    ]) func endWord(_ said: String, _ word: String) {
        let q = SpokenQuery.parse(said)
        #expect(q?.isFinished == true); #expect(q?.hasTrigger == true)
        #expect(q?.spellings.contains(word) == true, "\(q?.spellings ?? [])")
    }

    @Test(arguments: [
        ("Ça s'écrit L O U C H E cherche", "Ça s'écrit L O U C H E"), ("Ça s'écrit LOUCHECHERCHE", "Ça s'écrit LOUCHE"),
        ("L O U C HE CHERCHE", "L O U C HE"), ("Que veut dire effleurer cherche", "Que veut dire effleurer"),
        ("Que veut dire chercher", "Que veut dire chercher"), ("Ça s'écrit RECHERCHE", "Ça s'écrit RECHERCHE"),
    ]) func endWordIsNeverShown(_ said: String, _ shown: String) {
        #expect(SpokenQuery.displayText(said) == shown)
        #expect(SpokenQuery.parse(said)?.spellings.contains { $0.hasSuffix("cherche") && $0 != "recherche" } != true)
    }

    @Test func joinedEndWordStillFindsTheWord() {
        #expect(SpokenQuery.parse("Ça s'écrit LOUCHECHERCHE")?.spellings.first == "louche")
        #expect(SpokenQuery.parse("Ça s'écrit RECHERCHE")?.spellings.first == "recherche")
    }

    /// The phrases in the app's settings (HowToSection).
    @Test(arguments: ["Que veut dire louche ?", "Que signifie louche", "C'est quoi louche", "La définition de louche",
                      "Ça s'écrit L, O, U, C, H, E, cherche", "J'épelle L, O, U, C, H, E",
                      "Que veut dire louche dans la phrase cette affaire est louche"])
    func howToPhrases(_ said: String) {
        let q = SpokenQuery.parse(said)
        #expect(q?.hasTrigger == true); #expect(q?.candidates.contains("louche") == true)
    }

    @Test func endWordKeepsRealWords() {
        #expect(SpokenQuery.parse("Que veut dire effleurer cherche")?.term == "effleurer")
        for word in ["chercher", "cherche", "cher", "il cherche"] {
            let q = SpokenQuery.parse("Que veut dire \(word)")
            #expect(q?.term == word); #expect(q?.isFinished == false)
        }
        #expect(SpokenQuery.parse("que veut dire louche dans la phrase il cherche")?.context == "il cherche")
        #expect(SpokenQuery.ranked(["Ça s'écrit L au eu c'est HER", "Ça s'écrit L au eu c'est HE cherche"]).first?.spellings.contains("louche") == true)
    }

    @Test func ordinaryWordsAreNotSpelling() {
        #expect(Spelling.decode("tomber dans les pommes").isEmpty)
        #expect(Spelling.decode("louche").isEmpty)
    }
}

@Suite struct TranscriptBufferTests {
    @Test func newerResultReplacesOverlap() {
        var b = TranscriptBuffer()
        b.add(.init(start: 0, end: 1, text: "que veux"))
        b.add(.init(start: 0, end: 0.5, text: "Que "))
        b.add(.init(start: 0.5, end: 1, text: "veut "))
        #expect(b.text == "Que veut")
        b.consume()
        b.add(.init(start: 0.5, end: 1, text: "late"))
        #expect(b.text.isEmpty)
        b.add(.init(start: 1, end: 2, text: "suite"))
        #expect(b.text == "suite")
    }

    @Test func variantsReachTheRightSpelling() {
        var b = TranscriptBuffer()
        b.add(.init(start: 0, end: 1, text: "Que veut "))
        b.add(.init(start: 1, end: 2, text: "dire AR", alternatives: ["dire AR", "dire R ", "dire a R "]))
        b.add(.init(start: 2, end: 3, text: "A", alternatives: ["A", "a "]))
        b.add(.init(start: 3, end: 4, text: "TURER"))
        #expect(b.variants().first == "Que veut dire AR A TURER")
        #expect(b.variants().contains { SpokenQuery.parse($0)?.spellings.contains("raturer") == true })
    }
}

@Suite struct TextLanguageTests {
    @Test(arguments: [("Il ne s'en est jamais remis.", TextLanguage.french), ("Je suis fatigué", .french), ("où est la gare", .french),
                      ("He never got over it.", .english), ("I am tired", .english), ("where is the station", .english)])
    func detectsLanguage(_ text: String, _ language: TextLanguage) { #expect(TextLanguage.detect(text) == language) }
}

/// These run only after tools/build_dictionary.py has made the dictionary.
@Suite(.enabled(if: FileManager.default.fileExists(atPath: dictionaryURL.path))) struct DictionaryTests {
    let dict = FrenchDictionary(url: dictionaryURL)!

    @Test(arguments: ["résilier", "accabler", "louche", "grimoire", "tomber dans les pommes", "œuvre", "peut-être", "dépaysement", "aujourd'hui"])
    func definesInFrench(_ word: String) {
        let hit = dict.lookup(word)
        #expect(hit?.word == word); #expect(hit?.entries.first?.senses.isEmpty == false)
        #expect(hit?.entries.contains { !$0.english.isEmpty } == true)
    }

    @Test(arguments: [("mangeait", "manger"), ("fussent", "être"), ("naquit", "naître"), ("yeux", "œil"), ("résilié", "résilier"), ("l'abîme", "abîme"), ("les grimoires", "grimoire"), ("raturer", "raturer"), ("echouer", "échouer"), ("belles", "beau")])
    func findsLemma(_ form: String, _ lemma: String) {
        #expect(dict.lookup(form)?.entries.contains { $0.word == lemma } == true, "\(form): \(dict.lookup(form)?.entries.map(\.word) ?? [])")
    }

    @Test(arguments: [
        ("se débine", "se débiner"), ("se tirer", "se tirer"), ("se tire", "se tirer"), ("me tire", "se tirer"), ("s'est tiré", "se tirer"),
        ("ce tirer", "se tirer"), ("tire-toi", "se tirer"), ("tirez-vous", "se tirer"), ("s’évanouit", "s'évanouir"), ("s'en va", "s'en aller"),
        ("va-t'en", "s'en aller"), ("s'en est tiré", "s'en tirer"), ("se la coule douce", "se la couler douce"), ("se souvient", "se souvenir"),
    ]) func findsReflexiveVerb(_ said: String, _ verb: String) {
        let hit = dict.lookup(said)
        // "tire-toi" is in the dictionary as a form, so it keeps its own title.
        #expect(hit?.entries.first?.word == verb); #expect(hit?.entries.first?.senses.isEmpty == false)
    }

    @Test(arguments: [
        ("Il se débine dès qu'il y a du travail.", ["se débiner"]), ("Je me suis vite tiré.", ["se tirer"]), ("Elle ne s'en est jamais remise.", ["se remettre"]),
        ("Il s'évanouit, puis il s'en alla.", ["s'évanouir", "s'en aller"]), ("Allez-vous-en !", ["s'en aller"]),
        ("Nous tirons la porte.", []), ("Il me tire par la manche.", []), ("Voulez-vous du pain ?", []), ("S'il vient chez toi, c'est bien.", []),
    ]) func findsReflexiveVerbsInText(_ text: String, _ verbs: [String]) {
        #expect(dict.reflexiveVerbs(in: text).map(\.word) == verbs)
    }

    @Test func reflexiveCounterpart() {
        #expect(dict.lookup("tirer")?.counterpart == "se tirer"); #expect(dict.lookup("se tirer")?.counterpart == "tirer")
        #expect(dict.lookup("débine")?.counterpart == "se débiner"); #expect(dict.lookup("grimoire")?.counterpart == nil)
    }

    @Test func recoversFromMisheardSpelling() throws {
        for (said, word) in [("Que veut dire ARATU RER", "raturer"), ("Que veut dire BE S OVNE", "besogne")] {
            let q = try #require(SpokenQuery.parse(said))
            #expect(dict.corrections(for: q).contains(word), "\(dict.corrections(for: q))")
        }
    }

    @Test func accentsHomophonesAndSuggestions() {
        #expect(dict.lookup("mangeait")?.inflections.first?.contains("manger") == true)
        #expect(dict.lookup("oeil")?.word == "œil")
        #expect(dict.lookup("pêche")?.word == "pêche"); #expect(dict.lookup("péché")?.word == "péché")
        #expect(dict.lookup("verre")?.homophones.contains("vert") == true, "\(dict.lookup("verre")?.homophones ?? [])")
        #expect(dict.lookup("zzxqy") == nil)
        #expect(dict.suggestions(for: "accab").contains("accabler"))
        #expect(dict.suggestions(for: "grimoir").contains("grimoire"))
        #expect(dict.suggestions(for: "acabler").contains("accabler"), "\(dict.suggestions(for: "acabler"))")
    }
}

let dictionaryURL = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../../Glose/Resources/dictionary.sqlite").standardizedFileURL
