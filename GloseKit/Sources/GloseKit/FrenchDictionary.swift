import Foundation
import SQLite3

public struct Entry: Identifiable, Sendable, Equatable {
    public struct Example: Codable, Sendable, Equatable { public let t: String; public let r: String? }
    public struct Sense: Codable, Sendable, Equatable {
        public let d: String
        public let l: [String]?
        public let e: [Example]?
        public var definition: String { d }
        public var labels: [String] { l ?? [] }
        public var examples: [Example] { e ?? [] }
    }
    /// Short keys keep the bundled file small. They match tools/build_dictionary.py.
    struct Body: Codable, Sendable, Equatable {
        let p, pt: String
        let s: [Sense]
        let g, en, y: [String]?
        let i, ety: String?
    }

    public let id: Int64
    public let word: String
    let score: Int
    let body: Body

    public var senses: [Sense] { body.s }
    public var english: [String] { body.en ?? [] }
    public var synonyms: [String] { body.y ?? [] }
    public var ipa: String? { body.i }
    public var etymology: String? { body.ety }
    public var partOfSpeech: String {
        let names = ["noun": "Nom", "verb": "Verbe", "adj": "Adjectif", "adv": "Adverbe", "phrase": "Locution",
                     "prep": "Préposition", "conj": "Conjonction", "pron": "Pronom", "intj": "Interjection"]
        let base = body.pt.isEmpty ? (names[body.p] ?? body.p.capitalized) : body.pt
        switch body.g ?? [] {
        case ["masculine"]: return base + " masculin"
        case ["feminine"]: return base + " féminin"
        default: return base
        }
    }
}

public struct Lookup: Sendable, Equatable {
    /// The headword, in dictionary spelling.
    public let word: String
    public let entries: [Entry]
    /// For example "Participe passé de résilier", if the reader asked for an inflected form.
    public let inflections: [String]
    public let homophones: [String]
    /// "se tirer" for "tirer", and "tirer" for "se tirer".
    public let counterpart: String?
    /// False for proper nouns, and for words that only the English source has.
    public let isCommon: Bool
}

/// Read-only access to the bundled dictionary. The connection opens in SQLite's serialized mode.
public final class FrenchDictionary: @unchecked Sendable {
    private let db: OpaquePointer

    public init?(url: URL) {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            return nil
        }
        db = handle
    }

    deinit { sqlite3_close(db) }

    /// Finds the first common word among the candidates. A proper noun wins only if nothing else matches.
    public func lookup(anyOf candidates: [String]) -> Lookup? {
        var fallback: Lookup?
        for c in candidates {
            guard let hit = lookup(c) else { continue }
            if hit.isCommon { return hit }
            fallback = fallback ?? hit
        }
        return fallback
    }

    public func lookup(_ term: String) -> Lookup? {
        let keys = Self.keys(for: term)
        if let full = keys.first, let hit = find(key: full, spelling: term) { return hit }
        // Do this before the lookup without "se". If not, "se débine" finds the noun "débine" (poverty).
        if let verb = Pronominal.term(term), let head = headword(of: verb) {
            return find(key: head.searchKey, spelling: head, inflections: ["Forme demandée : « \(term) »"])
        }
        return keys.dropFirst().lazy.compactMap { self.find(key: $0, spelling: term) }.first
    }

    /// The reflexive verbs of a sentence, in text order. "Il s'est tiré" gives "se tirer".
    public func reflexiveVerbs(in text: String, limit: Int = 4) -> [Lookup] {
        var out: [Lookup] = []
        for verb in Pronominal.all(in: text) where out.count < limit {
            guard let head = headword(of: verb), !out.contains(where: { $0.word == head }) else { continue }
            if let hit = find(key: head.searchKey, spelling: head) { out.append(hit) }
        }
        return out
    }

    /// Prefix completions first, then near misses if there are few completions.
    public func suggestions(for text: String, limit: Int = 8) -> [String] {
        let key = text.searchKey
        guard key.count >= 2 else { return [] }
        var out = strings("SELECT word FROM entry WHERE norm >= ?1 AND norm < ?2 GROUP BY word ORDER BY (norm = ?1) DESC, max(score) DESC LIMIT \(limit)",
                          key, key + "\u{10FFFF}")
        if out.count < 3 { out += nearMisses(key, limit: limit - out.count).filter { !out.contains($0) } }
        return out
    }

    /// Real words close to a term that was not found. Spelled words come first.
    public func corrections(for query: SpokenQuery, limit: Int = 6) -> [String] {
        var out: [String] = []
        for s in query.spellings.prefix(6) {
            // The engine often adds a sound before the first letter: "dire R" -> "dire AR".
            if let hit = lookup(String(s.dropFirst())), s.count > 4 { out.append(hit.word) }
            out += nearMisses(s.searchKey, limit: 3)
        }
        out += suggestions(for: query.term, limit: limit)
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0).inserted }.prefix(limit))
    }

    /// Other words that the engine thought it might have heard.
    public func alternatives(in queries: [SpokenQuery], except word: String, limit: Int = 4) -> [String] {
        var seen = Set([word]), out: [String] = []
        for q in queries.dropFirst() where out.count < limit {
            if let hit = lookup(q.term), hit.isCommon, seen.insert(hit.word).inserted { out.append(hit.word) }
        }
        return out
    }

    // MARK: - Internals

    private func headword(of p: Pronominal) -> String? {
        let infinitives = strings("""
            SELECT norm FROM entry WHERE norm = ?1 UNION
            SELECT e.norm FROM form f JOIN entry e ON e.id = f.lemma WHERE f.norm = ?1
            """, p.verb)
        // The longest headword wins: "s'en tirer" before "se tirer". Then the richest entry wins.
        var best: (word: String, length: Int, score: Int)?
        for infinitive in infinitives {
            for key in p.headwords(infinitive: infinitive) {
                guard let word = strings("SELECT word FROM entry WHERE norm = ?1 ORDER BY score DESC LIMIT 1", key).first else { continue }
                let length = key.split(whereSeparator: { $0 == " " || $0 == "'" }).count, score = score(word)
                if best.map({ (length, score) > ($0.length, $0.score) }) ?? true { best = (word, length, score) }
                break
            }
        }
        return best?.word
    }

    private func counterpart(of head: String, _ entries: [Entry]) -> String? {
        for prefix in ["se ", "s'"] where head.hasPrefix(prefix) {
            return strings("SELECT word FROM entry WHERE word = ?1 LIMIT 1", String(head.dropFirst(prefix.count))).first
        }
        guard let verb = entries.first(where: { $0.body.p == "verb" })?.word else { return nil }
        return strings("SELECT word FROM entry WHERE word IN (?1, ?2) ORDER BY score DESC LIMIT 1", "se " + verb, "s'" + verb).first
    }

    /// "l'abîme" -> ["l'abime", "abime"]; "se souvenir" -> ["se souvenir", "souvenir"].
    static func keys(for term: String) -> [String] {
        let full = term.searchKey
        guard !full.isEmpty else { return [] }
        if let r = full.range(of: #"^(?:(?:l|d|s|j|m|t|n|qu)'|(?:une?|les?|la|des|du|de|se|me|te|je|tu|ils?|elles?|on|nous|vous)\s+)"#, options: .regularExpression),
           r.upperBound < full.endIndex {
            return [full, String(full[r.upperBound...])]
        }
        return [full]
    }

    private func find(key: String, spelling: String, inflections: [String] = []) -> Lookup? {
        // Same letters, different accents ("pêche", "péché"): prefer the reader's spelling, then the richest word.
        let wanted = spelling.lowercased().replacingOccurrences(of: "’", with: "'").precomposedStringWithCanonicalMapping
        let words = strings("SELECT word FROM entry WHERE norm = ?1 GROUP BY word ORDER BY max(score) DESC", key)
        let forms = pairs("""
            SELECT iif(f.form = '', f.norm, f.form), e.word, replace(n.text, '~', e.word)
            FROM form f JOIN entry e ON e.id = f.lemma JOIN note n ON n.id = f.note WHERE f.norm = ?1
            """, key)
        var exactWord = words.first { $0 == spelling } ?? words.first { $0.lowercased() == wanted }
        // "oeil" has a stub entry of its own. The reader wants "œil".
        if let stub = exactWord, let best = words.first, best != stub, score(best) > 1, score(stub) <= 1 { exactWord = best }
        let exactForms = forms.filter { $0.0.lowercased() == wanted }

        var chosen: [String] = [], notes: [String] = [], head: String
        if let exactWord {
            head = exactWord
            chosen = [exactWord]
            notes = exactForms.map { Self.note($0) }
            chosen += exactForms.map(\.1)
        } else if !exactForms.isEmpty {
            head = exactForms[0].0
            chosen = exactForms.map(\.1)
            notes = exactForms.map { Self.note($0) }
        } else if let first = words.first {
            head = first
            chosen = [first]
        } else if let first = forms.first {
            head = first.0
            let same = forms.filter { $0.0 == first.0 }
            chosen = same.map(\.1)
            notes = same.map { Self.note($0) }
        } else {
            return nil
        }
        var seen = Set<String>()
        chosen = chosen.filter { seen.insert($0).inserted }
        let entries = chosen.prefix(4).flatMap { w in self.entries(w) }
        guard !entries.isEmpty else { return nil }
        return Lookup(word: head, entries: entries, inflections: inflections + notes.filter { !$0.isEmpty },
                      homophones: homophones(of: entries.filter { $0.word == head }, except: seen.union([head])),
                      counterpart: counterpart(of: head, entries),
                      isCommon: entries.contains { $0.score > 1 })
    }

    private static func note(_ f: (String, String, String)) -> String { f.2.isEmpty ? "Forme de « \(f.1) »" : f.2 }

    private func homophones(of entries: [Entry], except: Set<String>) -> [String] {
        guard let id = entries.first?.id else { return [] }
        return strings("SELECT word FROM entry WHERE ipa = (SELECT ipa FROM entry WHERE id = \(id)) AND score > 4 GROUP BY word ORDER BY max(score) DESC LIMIT 8")
            .filter { !except.contains($0) }.prefix(5).map { $0 }
    }

    private func score(_ word: String) -> Int { Int(strings("SELECT max(score) FROM entry WHERE word = ?1", word).first ?? "") ?? 0 }

    private func entries(_ word: String) -> [Entry] {
        var out: [Entry] = []
        run("SELECT id, word, body, score FROM entry WHERE word = ?1 ORDER BY id", [word]) { st in
            guard let bytes = sqlite3_column_blob(st, 2) else { return }
            let raw = Data(bytes: bytes, count: Int(sqlite3_column_bytes(st, 2)))
            guard let json = try? (raw as NSData).decompressed(using: .zlib) as Data,
                  let body = try? JSONDecoder().decode(Entry.Body.self, from: json) else { return }
            out.append(Entry(id: sqlite3_column_int64(st, 0), word: Self.text(st, 1), score: Int(sqlite3_column_int64(st, 3)), body: body))
        }
        return out
    }

    private func nearMisses(_ key: String, limit: Int) -> [String] {
        guard key.count >= 4, limit > 0 else { return [] }
        let prefix = String(key.prefix(2)), target = Array(key), budget = key.count >= 8 ? 2 : 1
        var hits: [(word: String, distance: Int, score: Int)] = []
        run("SELECT word, norm, max(score) FROM entry WHERE norm >= ?1 AND norm < ?2 AND length(norm) BETWEEN \(target.count - budget) AND \(target.count + budget) GROUP BY word",
            [prefix, prefix + "\u{10FFFF}"]) { st in
            let d = Self.distance(target, Array(Self.text(st, 1)))
            if d <= budget { hits.append((Self.text(st, 0), d, Int(sqlite3_column_int64(st, 2)))) }
        }
        return hits.sorted { ($0.distance, -$0.score) < ($1.distance, -$1.score) }.prefix(limit).map(\.word)
    }

    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where i <= a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...max(b.count, 1) where j <= b.count {
                let next = min(row[j] + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
                diagonal = row[j]
                row[j] = next
            }
        }
        return row[b.count]
    }

    private static func text(_ st: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
    private func strings(_ sql: String, _ args: String...) -> [String] {
        var out: [String] = []
        run(sql, args) { out.append(Self.text($0, 0)) }
        return out
    }
    private func pairs(_ sql: String, _ args: String...) -> [(String, String, String)] {
        var out: [(String, String, String)] = []
        run(sql, args) { out.append((Self.text($0, 0), Self.text($0, 1), Self.text($0, 2))) }
        return out
    }
    private func run(_ sql: String, _ args: [String], row: (OpaquePointer) -> Void) {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else {
            assertionFailure(String(cString: sqlite3_errmsg(db)))
            return
        }
        defer { sqlite3_finalize(st) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, a) in args.enumerated() { sqlite3_bind_text(st, Int32(i + 1), a, -1, transient) }
        while sqlite3_step(st) == SQLITE_ROW { row(st) }
    }
}
