import Foundation

/// A reflexive verb as it occurs in a text: "se débine", "je me suis tiré", "s'en est tiré", "tire-toi".
struct Pronominal: Equatable {
    /// The words between "se" and the verb in the headword: "", "en ", "y ", "la "…
    let particles: String
    /// The conjugated verb, as a search key.
    let verb: String
    /// The words after the verb. They can belong to the headword: "se tirer d'affaire".
    let rest: [String]
    /// The matched words, as a search key.
    let matched: String

    /// Finds every reflexive verb in a sentence.
    static func all(in text: String) -> [Pronominal] { matches(sentence, in: text) }

    /// Reads a term that the reader asked for. It can be a fragment such as "me débine" or "tirez-vous".
    static func term(_ text: String) -> Pronominal? { matches(fragment, in: text).first }

    private static let sentence = regex(subject: #"(?:je\s(?:ne\s)?(?:me\s|m')|tu\s(?:ne\s)?(?:te\s|t')|nous\s(?:ne\s)?nous\s|vous\s(?:ne\s)?vous\s|se\s|s')"#,
                                        imperative: "toi(?:_en)?|t'en|vous_en|nous_en")
    // The engine writes "ce tirer" for "se tirer". Accept "ce" only before an infinitive.
    private static let fragment = regex(subject: #"(?:me\s|m'|te\s|t'|nous\snous\s|vous\svous\s|se\s|s'|ce\s(?=\p{L}+(?:er|ir|re)\b))"#,
                                        imperative: "toi(?:_en)?|t'en|vous(?:_en)?|nous(?:_en)?")

    /// Groups: 1 particles, 2 verb, 3 imperative verb, 4 imperative pronoun.
    private static func regex(subject: String, imperative: String) -> NSRegularExpression {
        let etre = "suis|es|est|sommes|etes|sont|etais|etait|etions|etiez|etaient|fus|fut|furent|sois|soit|soient|serai|seras|sera|serons|serez|seront|serais|serait|seraient|etre|etant"
        let adverb = "pas|plus|jamais|bien|mal|vite|deja|tous|toutes|tout|encore|enfin|aussitot|vraiment|toujours|presque"
        return try! NSRegularExpression(pattern: """
            (?<![\\p{L}'_])(?:\(subject)((?:(?:la|le|les|en|y)\\s|l')*)(?:(?:\(etre))\\s(?:(?:\(adverb))\\s)*)?(?!ils?\\b)(\\p{L}+)\
            |(\\p{L}+)_(\(imperative)))(?![\\p{L}_])
            """)
    }

    private static func matches(_ re: NSRegularExpression, in text: String) -> [Pronominal] {
        // searchKey changes a hyphen to a space, but "tire-toi" needs its hyphen.
        let key = text.replacingOccurrences(of: #"(?<=\p{L})[-‐‑](?=\p{L})"#, with: "_", options: .regularExpression).searchKey
        return re.matches(in: key, range: NSRange(key.startIndex..., in: key)).compactMap { m in
            func group(_ i: Int) -> String? { Range(m.range(at: i), in: key).map { String(key[$0]) } }
            guard let end = Range(m.range, in: key)?.upperBound, let verb = group(2) ?? group(3) else { return nil }
            let particles = group(1) ?? (group(4)?.hasSuffix("en") == true ? "en " : "")
            // Stop at punctuation.
            let clause = key[end...].prefix { $0.isLetter || $0 == "'" || $0 == " " || $0 == "_" }.replacingOccurrences(of: "_", with: " ")
            return Pronominal(particles: particles, verb: verb, rest: clause.split(separator: " ").prefix(4).map(String.init),
                              matched: (group(0) ?? "").replacingOccurrences(of: "_", with: "-"))
        }
    }

    /// Search keys of the possible headwords for one infinitive, the most specific first.
    func headwords(infinitive: String) -> [String] {
        var base = infinitive
        for p in ["se ", "s'"] where base.hasPrefix(p) { base = String(base.dropFirst(p.count)) }
        guard !base.contains(" ") else { return [] }
        var out: [String] = []
        // "s'" only before a vowel or an h. The dictionary also has bad titles such as "s'débiner".
        func pronouns(_ next: String) -> [String] {
            switch next.first {
            case "h": ["s'", "se "]
            case let c? where "aeiouy".contains(c): ["s'"]
            default: ["se "]
            }
        }
        for p in particles.isEmpty ? [""] : [particles, ""] {
            for n in stride(from: rest.count, through: 0, by: -1) {
                let words = ([p + base] + rest.prefix(n)).joined(separator: " ")
                out += pronouns(words).map { $0 + words }
            }
        }
        return out
    }
}
