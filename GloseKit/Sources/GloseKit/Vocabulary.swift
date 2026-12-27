import Foundation

public struct Book: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var title: String
    public var created = Date()
    public init(title: String) { self.title = title }
}

/// One word that the reader looked up. New fields must be optional, so that older files still load.
public struct VocabularyItem: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var word: String
    public var context: String?
    public var date = Date()
    var bookIDs: [UUID]?
    /// Deleted from the recent words, but still in a book.
    var isHidden: Bool?

    public var books: [UUID] { bookIDs ?? [] }
}

/// The recent words and the books. A word can be in more than one book.
public struct Vocabulary: Equatable, Sendable {
    /// What one lookup changed, so that a correction can undo it.
    public struct Receipt: Equatable, Sendable {
        public let itemID: UUID
        let wasNew: Bool
    }

    public private(set) var items: [VocabularyItem]
    public private(set) var books: [Book]
    public var currentBookID: UUID? { didSet { if book(currentBookID) == nil { currentBookID = nil } } }

    public init(items: [VocabularyItem] = [], books: [Book] = [], currentBookID: UUID? = nil) {
        (self.items, self.books) = (items, books)
        self.currentBookID = books.contains { $0.id == currentBookID } ? currentBookID : nil
    }

    public var recent: [VocabularyItem] { items.filter { $0.isHidden != true } }
    public var currentBook: Book? { book(currentBookID) }
    public func book(_ id: UUID?) -> Book? { books.first { $0.id == id } }
    public func item(_ id: UUID?) -> VocabularyItem? { items.first { $0.id == id } }
    public func words(in book: UUID) -> [VocabularyItem] { items.filter { $0.books.contains(book) } }

    // MARK: - Words

    /// Puts the word at the top of the recent words. Only toggle(_:in:) puts it in a book.
    @discardableResult
    public mutating func remember(_ word: String, context: String?, limit: Int = 2000) -> Receipt {
        var item = VocabularyItem(word: word, context: context)
        let old = items.firstIndex { $0.word == word }.map { items.remove(at: $0) }
        if let old {
            (item.id, item.bookIDs) = (old.id, old.bookIDs)
            if context == nil { item.context = old.context }
        }
        items.insert(item, at: 0)
        // Words in a book are never dropped.
        if items.count > limit, let last = items.lastIndex(where: { $0.books.isEmpty }), last > 0 { items.remove(at: last) }
        return Receipt(itemID: item.id, wasNew: old == nil)
    }

    /// The app misheard the word: take it out again.
    public mutating func undo(_ receipt: Receipt) {
        guard let i = items.firstIndex(where: { $0.id == receipt.itemID }) else { return }
        if receipt.wasNew, items[i].books.isEmpty { items.remove(at: i) }
    }

    public mutating func deleteFromRecent(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if items[i].books.isEmpty { items.remove(at: i) } else { items[i].isHidden = true }
    }

    public mutating func toggle(_ id: UUID, in book: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), self.book(book) != nil else { return }
        if items[i].books.contains(book) { items[i].bookIDs?.removeAll { $0 == book } } else { items[i].bookIDs = items[i].books + [book] }
        dropOrphans()
    }

    // MARK: - Books

    @discardableResult
    public mutating func addBook(_ title: String) -> Book? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let book = Book(title: title)
        books.insert(book, at: 0)
        currentBookID = book.id
        return book
    }

    public mutating func rename(_ id: UUID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, let i = books.firstIndex(where: { $0.id == id }) { books[i].title = title }
    }

    /// The words stay in the recent words.
    public mutating func deleteBook(_ id: UUID) {
        books.removeAll { $0.id == id }
        for i in items.indices { items[i].bookIDs?.removeAll { $0 == id } }
        if currentBookID == id { currentBookID = nil }
        dropOrphans()
    }

    private mutating func dropOrphans() { items.removeAll { $0.isHidden == true && $0.books.isEmpty } }
}

/// Saves the vocabulary as JSON files in one folder.
public struct VocabularyStore: Sendable {
    let folder: URL
    public init(folder: URL) { self.folder = folder }

    public func load(currentBookID: UUID?) -> Vocabulary {
        Vocabulary(items: read("history.json") ?? [], books: read("books.json") ?? [], currentBookID: currentBookID)
    }

    public func save(_ v: Vocabulary) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(v.items).write(to: folder.appending(path: "history.json"), options: .atomic)
        try? JSONEncoder().encode(v.books).write(to: folder.appending(path: "books.json"), options: .atomic)
    }

    private func read<T: Decodable>(_ name: String) -> T? {
        let url = folder.appending(path: name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        // Keep a file that does not load. The next save would replace it.
        try? data.write(to: folder.appending(path: "unreadable-\(Int(Date().timeIntervalSince1970))-\(name)"))
        return nil
    }
}
