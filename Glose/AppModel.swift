import GloseKit
import SwiftUI

@MainActor @Observable final class AppModel {
    enum Result: Equatable {
        case none
        case found(Lookup)
        case missing(String, suggestions: [String])
    }

    /// The one text field: live transcript, correction and typed search.
    var text = ""
    var message: String?
    private(set) var result = Result.none
    private(set) var context: String?
    private(set) var suggestions: [String] = []
    private(set) var alsoHeard: [String] = []
    /// The saved word on screen, if there is one.
    private(set) var itemID: UUID?
    private(set) var openedFrom: UUID?
    private(set) var vocabulary: Vocabulary
    /// Goes up with each new lookup, so that the views can show it.
    private(set) var lookupCount = 0

    var readAloud = UserDefaults.standard.bool(forKey: "readAloud") { didSet { UserDefaults.standard.set(readAloud, forKey: "readAloud") } }

    let listener = SpeechListener()
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private let dictionary = Bundle.main.url(forResource: "dictionary", withExtension: "sqlite").flatMap(FrenchDictionary.init(url:))
    @ObservationIgnored private let store = VocabularyStore(folder: .applicationSupportDirectory)
    @ObservationIgnored private var receipt: Vocabulary.Receipt?
    @ObservationIgnored private var glosses: [String: String] = [:]
    @ObservationIgnored private var suggestTask: Task<Void, Never>?
    @ObservationIgnored private var onDictation: (String) -> Void = { _ in }

    init() {
        let defaults = UserDefaults.standard
        LegacyKey.delete()
        for key in ["model", "autoClaude"] { defaults.removeObject(forKey: key) }
        vocabulary = store.load(currentBookID: defaults.string(forKey: "currentBook").flatMap(UUID.init(uuidString:)))
        // The first version had one book title in the settings.
        if let title = defaults.string(forKey: "book") {
            defaults.removeObject(forKey: "book")
            edit { $0.addBook(title) }
        }
        listener.onUtterance = { [weak self] in self?.heard($0, mode: $1) }
        listener.onError = { [weak self] in self?.message = $0.localizedDescription }
        speaker.onChange = { [weak self] in self?.listener.setPaused($0) }
        if dictionary == nil { message = "Dictionnaire absent. Voir README : tools/build_dictionary.py." }
    }

    var word: String? {
        switch result {
        case .none: nil
        case .found(let l): l.word
        case .missing(let w, _): w
        }
    }

    // MARK: - Voice

    func toggleListening() {
        switch listener.state {
        case .idle: listen(.single)
        case .preparing: listener.cancel()
        case .listening: Task { await listener.finish() }
        }
    }

    func listen(_ mode: SpeechListener.Mode) {
        speaker.stop()
        message = nil
        Task { await listener.start(mode) }
    }

    /// Listens to full sentences. Gives the text to the caller, with no dictionary lookup.
    func dictate(_ language: TextLanguage, then use: @escaping (String) -> Void) {
        onDictation = use
        listen(.dictation(language))
    }

    private func heard(_ variants: [String], mode: SpeechListener.Mode) {
        if case .dictation = mode { return onDictation(variants[0]) }
        let queries = SpokenQuery.ranked(variants)
        guard let best = queries.first else {
            if mode == .single { text = variants[0] }
            return
        }
        // During a session the mic hears everything. Answer only a direct question.
        if mode == .session, !best.hasTrigger { return }
        resolve(queries, spoken: true)
    }

    // MARK: - Lookup

    func search(_ typed: String, context: String? = nil) {
        guard var q = SpokenQuery.parse(typed) else { return }
        q.context = q.context ?? context
        resolve([q], spoken: false)
    }

    /// The app misheard, and the reader chose the right word.
    func correct(to word: String) {
        if let receipt { edit { $0.undo(receipt) } }
        let sentence = context
        guard var q = SpokenQuery.parse(word) else { return }
        q.context = sentence
        resolve([q], spoken: false)
    }

    private func resolve(_ queries: [SpokenQuery], spoken: Bool) {
        guard let best = queries.first else { return }
        suggestTask?.cancel()
        var seen = Set<String>()
        let candidates = queries.flatMap(\.candidates).filter { seen.insert($0.searchKey).inserted }
        context = best.context
        (itemID, openedFrom, receipt) = (nil, nil, nil)
        lookupCount += 1
        (suggestions, alsoHeard, message) = ([], [], nil)
        if let hit = dictionary?.lookup(anyOf: candidates) {
            result = .found(hit)
            text = hit.word
            alsoHeard = dictionary?.alternatives(in: queries, except: hit.word) ?? []
        } else {
            let term = best.spellings.first ?? best.term
            result = .missing(term, suggestions: dictionary?.corrections(for: best) ?? [])
            text = term
        }
        if spoken { UINotificationFeedbackGenerator().notificationOccurred(result.isFound ? .success : .warning) }
        if spoken, readAloud, case .found(let l) = result, let d = l.entries.first?.senses.first?.definition { say("\(l.word). \(d)") }
        if case .found(let l) = result {
            let context = best.context
            var new: Vocabulary.Receipt?
            edit { new = $0.remember(l.word, context: context) }
            (receipt, itemID) = (new, new?.itemID)
        }
    }

    func updateSuggestions() {
        suggestTask?.cancel()
        let query = text
        guard query.count >= 2, query != word, let dictionary else { suggestions = []; return }
        suggestTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let found = await Task.detached { dictionary.suggestions(for: query) }.value
            if !Task.isCancelled, query == text { suggestions = found }
        }
    }

    func reflexiveVerbs(in text: String) async -> [Lookup] {
        guard let dictionary else { return [] }
        return await Task.detached { dictionary.reflexiveVerbs(in: text) }.value
    }

    func say(_ text: String) { speaker.say(text, micInUse: listener.state == .listening) }

    // MARK: - Vocabulary

    /// Changes the vocabulary and saves it.
    func edit(_ change: (inout Vocabulary) -> Void) {
        change(&vocabulary)
        store.save(vocabulary)
        UserDefaults.standard.set(vocabulary.currentBookID?.uuidString, forKey: "currentBook")
    }

    /// Shows a saved word. This is not a new lookup, so the order of the recent words does not change.
    func open(_ item: VocabularyItem, from book: UUID?) {
        guard let hit = dictionary?.lookup(item.word) else { return }
        suggestTask?.cancel()
        (result, text, context, itemID, openedFrom, receipt) = (.found(hit), hit.word, item.context, item.id, book, nil)
        (suggestions, alsoHeard, message) = ([], [], nil)
        lookupCount += 1
    }

    /// The first definition, for the word lists.
    func gloss(_ word: String) -> String? {
        if let known = glosses[word] { return known }
        let entry = dictionary?.lookup(word)?.entries.first
        let gloss = entry?.senses.first?.definition ?? entry?.english.first
        glosses[word] = gloss
        return gloss
    }

    func clear() {
        (text, result, context, suggestions, itemID, openedFrom, receipt) = ("", .none, nil, [], nil, nil, nil)
    }
}

extension AppModel.Result {
    var isFound: Bool { if case .found = self { true } else { false } }
}
