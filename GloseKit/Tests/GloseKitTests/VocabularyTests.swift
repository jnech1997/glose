import Foundation
import Testing
@testable import GloseKit

@Suite struct VocabularyTests {
    @Test func onlyTheButtonAddsToABook() {
        var v = Vocabulary()
        let a = v.addBook(" Germinal ")!, b = v.addBook("Nana")!
        let id = v.remember("louche", context: nil).itemID
        #expect(v.words(in: a.id).isEmpty); #expect(v.words(in: b.id).isEmpty)
        v.toggle(id, in: a.id); v.toggle(id, in: b.id)
        v.remember("bizarre", context: nil)
        #expect(v.remember("louche", context: "un air louche").itemID == id)
        #expect(v.words(in: a.id).map(\.word) == ["louche"]); #expect(v.words(in: b.id).map(\.word) == ["louche"])
        v.toggle(id, in: b.id)
        #expect(v.words(in: b.id).isEmpty)
        #expect(a.title == "Germinal"); #expect(v.currentBook == b); #expect(v.addBook("  ") == nil)
        #expect(v.recent.map(\.word) == ["louche", "bizarre"])
    }

    @Test func correctionRemovesTheMisheardWord() {
        var v = Vocabulary()
        v.undo(v.remember("douche", context: nil))
        #expect(v.items.isEmpty)
        v.remember("douche", context: nil)
        v.undo(v.remember("douche", context: nil))   // It was there before, so it stays.
        #expect(v.items.count == 1)
    }

    @Test func deletingKeepsTheOtherPlace() {
        var v = Vocabulary()
        let a = v.addBook("Germinal")!, id = v.remember("louche", context: nil).itemID
        v.toggle(id, in: a.id)
        v.deleteFromRecent(id)
        #expect(v.recent.isEmpty); #expect(v.words(in: a.id).count == 1)
        v.remember("louche", context: nil)
        #expect(v.recent.count == 1)
        v.deleteBook(a.id)
        #expect(v.recent.count == 1); #expect(v.currentBook == nil); #expect(v.recent[0].books.isEmpty)
    }

    @Test func limitNeverDropsBookWords() {
        var v = Vocabulary()
        let a = v.addBook("Germinal")!
        v.toggle(v.remember("louche", context: nil).itemID, in: a.id)
        for i in 0..<5 { v.remember("mot\(i)", context: nil, limit: 3) }
        #expect(v.words(in: a.id).count == 1); #expect(v.items.count == 3)
    }

    /// This is the file format of the first version of the app. A field that the app no longer uses must not stop the load.
    @Test func loadsOldHistoryAndRoundTrips() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = #"[{"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","word":"louche","date":788000000,"context":"un air louche","claude":{"known":true,"headword":"louche"}},{"id":"6B29FC40-CA47-1067-B31D-00DD010662DB","word":"verre","date":788000001}]"#
        try Data(old.utf8).write(to: folder.appending(path: "history.json"))
        let store = VocabularyStore(folder: folder)
        var v = store.load(currentBookID: nil)
        #expect(v.recent.map(\.word) == ["louche", "verre"])
        let a = v.addBook("Germinal")!
        v.toggle(v.remember("verre", context: nil).itemID, in: a.id); store.save(v)
        #expect(store.load(currentBookID: v.currentBookID) == v)
        try Data("oops".utf8).write(to: folder.appending(path: "history.json"))
        #expect(store.load(currentBookID: nil).items.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("unreadable-") })
    }
}
