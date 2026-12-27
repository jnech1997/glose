import Foundation

/// What the reader asked for, taken from one transcript.
public struct SpokenQuery: Equatable, Sendable {
    /// The word or expression as the recognizer wrote it.
    public var term: String
    /// Other readings of the same speech, mainly decoded spelling ("c'est hache" -> "ch").
    public var spellings: [String]
    /// The sentence from the book, if the reader said "... dans la phrase ...".
    public var context: String?
    /// True if the reader used a question such as "que veut dire".
    public var hasTrigger: Bool
    /// True if the reader said "ça s'écrit", "j'épelle", etc.
    public var isExplicitSpelling: Bool
    /// True if the reader ended with "cherche", so the app can search at once.
    public var isFinished = false

    /// Lookup order. The first one that the dictionary knows wins.
    public var candidates: [String] { isExplicitSpelling ? spellings + [term] : [term] + spellings }

    /// The transcript to show while the reader speaks. "Cherche" is a command, so it is not shown.
    public static func displayText(_ transcript: String) -> String {
        let text = separateEndWord(transcript)
        guard parse(text)?.isFinished == true,
              let r = text.range(of: endWord, options: [.regularExpression, .caseInsensitive]) else { return transcript }
        return String(text[..<r.lowerBound]).trimmingCharacters(in: junk)
    }

    /// The engine can join the end word to the letters: "LOUCHECHERCHE" -> "LOUCHE cherche".
    /// "RECHERCHE" stays, because it is a real word.
    private static func separateEndWord(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<=\p{Lu})(?<!\bRE)CHERCHE(?:S|R|Z)?[\s.,!?]*$"#, with: " cherche", options: .regularExpression)
    }

    public static func parse(_ transcript: String) -> SpokenQuery? {
        var text = separateEndWord(transcript.replacingOccurrences(of: "’", with: "'"))
        var hasTrigger = false, explicit = false, context: String?

        // Use the last trigger, so that a false start is ignored.
        if let r = lastMatch(of: trigger, in: text) {
            hasTrigger = true
            text = String(text[r.upperBound...])
        }
        if let r = text.range(of: contextMarker, options: [.regularExpression, .caseInsensitive]) {
            context = String(text[r.upperBound...]).trimmingCharacters(in: junk)
            if context?.isEmpty == true { context = nil }
            text = String(text[..<r.lowerBound])
        }
        if let r = lastMatch(of: spellCue, in: text) {
            explicit = true
            let before = String(text[..<r.lowerBound]).trimmingCharacters(in: junk)
            text = String(text[r.upperBound...])
            // "que veut dire raturer, ça s'écrit" with nothing after it: keep the word.
            if text.trimmingCharacters(in: junk).isEmpty { text = before; explicit = false }
        }
        if let r = text.range(of: filler, options: [.regularExpression, .caseInsensitive]) { text = String(text[r.upperBound...]) }
        var term = text.trimmingCharacters(in: junk), spellings = Spelling.decode(term), finished = false
        if context == nil, let r = term.range(of: endWord, options: [.regularExpression, .caseInsensitive]) {
            let rest = String(term[..<r.lowerBound]).trimmingCharacters(in: junk)
            let letters = Spelling.decode(rest, beforeEndWord: true)
            let isFullEndWord = term[r].lowercased().contains("cherche")
            // "cher" alone is a real word, so it ends the search only after letters.
            if !letters.isEmpty || (isFullEndWord && !rest.isEmpty && !subjects.contains(rest.lowercased())) {
                (term, spellings, finished) = (rest, letters, true)
            }
        }
        guard !term.isEmpty else { return nil }
        // "L O U C H E cherche" is a clear request, even without "que veut dire".
        return SpokenQuery(term: term, spellings: spellings, context: context,
                           hasTrigger: hasTrigger || explicit || (finished && !spellings.isEmpty),
                           isExplicitSpelling: explicit, isFinished: finished)
    }

    /// Parses every transcript. Those with the end word come first, because the engine
    /// can also hear "H E cherche" as "HER".
    public static func ranked(_ transcripts: [String]) -> [SpokenQuery] {
        let all = transcripts.compactMap(parse)
        return all.filter(\.isFinished) + all.filter { !$0.isFinished }
    }

    private static let endWord = #"(?<=[\s,.])(?:cherche(?:s|r|z|nt)?|cherché|chers?|share)[\s.,!?]*$"#
    private static let subjects: Set<String> = ["je", "tu", "il", "elle", "on", "ils", "elles", "qui", "le", "la", "les", "se", "me", "te"]

    private static let junk = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "?!.,;:…«»\"“”"))
    private static let trigger = #"\b(?:(?:qu'est[- ]ce[- ]que?|que|ce que|quoi)\s+(?:ça\s+|cela\s+)?(?:veu[tx]|voulait|voudrait|veulent)[- ]dire|qu'est[- ]ce[- ]que?\s+(?:signifie|c'est(?:\s+que)?)|que\s+signifie(?:nt)?|ça\s+veut\s+dire\s+quoi|c'est\s+quoi|(?:quel(?:le)?\s+est\s+)?(?:la\s+|le\s+)?(?:définition|sens|signification)\s+(?:de|du(?=\s+(?:mot|verbe|terme))|d'))(?=\s|$|(?<=d'))"#
    private static let contextMarker = #"[\s,]+(?:dans\s+(?:la|cette)\s+phrase|dans\s+le\s+contexte|comme\s+dans)\b[\s:,]*"#
    private static let spellCue = #"\b(?:(?:ça|cela|qui|il|elle)\s+s'\s*(?:écrit|épelle)|j'épelle|épelle[rz]?|épelé|en\s+toutes\s+lettres)(?=\s|$|[,:.])[\s:,]*"#
    private static let filler = #"^\s*(?:le\s+mot|du\s+mot|mot|le\s+verbe|du\s+verbe|verbe|l'expression|le\s+terme|l'adjectif|le\s+nom)\s+"#

    private static func lastMatch(of pattern: String, in text: String) -> Range<String.Index>? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.matches(in: text, range: NSRange(text.startIndex..., in: text)).last else { return nil }
        return Range(m.range, in: text)
    }
}

/// Turns spoken letter names, as the recognizer writes them, back into words.
public enum Spelling {
    /// Letter names and the ordinary words that sound the same. Accents do not matter here,
    /// because the dictionary lookup ignores them.
    private static let sounds: [String: [String]] = {
        let table: [(String, String)] = [
            ("a", "a ah à as ha"), ("b", "b bé bee"), ("c", "c cé c'est ces ses sait s'est"), ("d", "d dé des"),
            ("e", "e eux euh eu heu é ai et est hé è"), ("f", "f effe eff"), ("g", "g gé j'ai"),
            ("h", "h hache ache hash ah"), ("i", "i y il hi"), ("j", "j ji gi j'y"), ("k", "k ka cas"),
            ("l", "l elle ailes aile el"), ("m", "m aime emme em"), ("n", "n haine enne aine en"),
            ("o", "o au oh eau haut ô aux"), ("p", "p pé pet paix"), ("q", "q cul ku"),
            ("r", "r air erre hère aire ère hier her"), ("s", "s esse est-ce"), ("t", "t té thé tes t'es"),
            ("u", "u eu hue eût"), ("v", "v vé"), ("w", "w"), ("x", "x ixe"), ("y", "y"), ("z", "z zède zed aide"),
        ]
        var out: [String: [String]] = [:]
        for (letter, names) in table { for n in names.split(separator: " ") { out[String(n), default: []].append(letter) } }
        return out
    }()

    /// The engine expects grammar, so it writes "E cherche" as "je cherche" or "tu cherches".
    private static let beforeCherche = ["je": ["e"], "tu": ["e", "u", "tu"], "te": ["e", "te"], "de": ["e", "de"]]

    /// Returns possible words, or an empty list if the text is not a series of letters.
    public static func decode(_ text: String, beforeEndWord: Bool = false, limit: Int = 32) -> [String] {
        var t = " " + text.replacingOccurrences(of: "’", with: "'") + " "
        func sub(_ pattern: String, _ with: String) {
            t = t.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
        }
        sub(#"[.,;:?!]"#, " ")
        sub(#"\bdouble[- ]v[ée]\b"#, " W "); sub(#"\bi[- ]grec\b"#, " Y ")
        sub(#"\be\s+dans\s+l'o\b|\bo\s*,?\s*e\s+(?:collés?|liés?)\b"#, " OE ")
        sub(#"\btrait\s+d'union\b"#, " - ")
        sub(#"\b(?:deux|double)\s+(\p{L})\b"#, " $1 $1 ")
        // "R comme Robert": the example word adds nothing.
        sub(#"\s+comme\s+\p{L}+"#, " ")
        // "l'accent aiguë" with no letter before it is a swallowed "é". A repeat of the phrase is an echo.
        let accent = #"accent\s+(?:aigu[eë]?|grave|circonflexe)|tréma|cédille"#
        sub("(?:l'|un\\s+|une\\s+)?(?:\(accent))(?:\\s+(?:\(accent)))+", " @ ")
        sub("^\\s*(?:l'|un\\s+|une\\s+)?(?:\(accent))", " E ")
        sub("^\\s*@", " E "); sub("@|\(accent)", " ")

        let tokens = t.split(whereSeparator: \.isWhitespace).map(String.init)
        var words = [""], letterCount = 0
        for (i, token) in tokens.enumerated() {
            let options: [String]
            if beforeEndWord, i > 0, i == tokens.count - 1, let heard = beforeCherche[token.lowercased()] {
                options = heard
            } else if token == "-" {
                options = ["-"]
            } else if token.count > 1, token.allSatisfy(\.isLetter), token == token.uppercased() {
                // "RATU": the engine already joined letters. "AH" can also be one letter name.
                options = [token.lowercased()] + (sounds[token.lowercased()] ?? [])
            } else if let letters = sounds[token.lowercased()] {
                options = letters
            } else {
                return []
            }
            letterCount += options[0].count
            words = words.flatMap { w in options.map { w + $0 } }
            if words.count > limit { words = Array(words.prefix(limit)) }
        }
        return letterCount >= 2 ? words : []
    }
}
