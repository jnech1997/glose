import GloseKit
import SwiftUI

/// The home list: books first, then recent words.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var isAdding = false

    var body: some View {
        let v = model.vocabulary
        List {
            if v.items.isEmpty {
                Text("Dites « Que veut dire louche ? »\nou « Ça s'écrit L, O, U, C, H, E, cherche ».\nAjoutez « dans la phrase… » pour le contexte.")
                    .foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
            Section {
                ForEach(v.books) { book in
                    NavigationLink(value: book.id) {
                        HStack {
                            Image(systemName: book.id == v.currentBookID ? "book.fill" : "book.closed").foregroundStyle(.tint)
                            VStack(alignment: .leading) {
                                Text(book.title).lineLimit(2)
                                if book.id == v.currentBookID { Text("En cours").font(.caption).foregroundStyle(.tint) }
                            }
                            Spacer()
                            Text("\(v.words(in: book.id).count)").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                Button("Nouveau livre", systemImage: "plus") { isAdding = true }
            } header: { Text("Livres") } footer: {
                Text(v.currentBook == nil ? "Ajoutez un livre pour y ranger votre vocabulaire." : "Sur un mot, touchez « Ajouter » pour le ranger dans le livre en cours.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !v.recent.isEmpty {
                Section("Mots récents") {
                    ForEach(v.recent) { item in WordRow(item: item) { model.open(item, from: nil) } }
                        .onDelete { offsets in offsets.map { v.recent[$0].id }.forEach { id in model.edit { $0.deleteFromRecent(id) } } }
                }
            }
        }
        .listStyle(.plain)
        .modifier(BookTitleAlert(title: "Nouveau livre", isPresented: $isAdding, initial: "") { t in model.edit { $0.addBook(t) } })
    }
}

struct BookView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @AppStorage("sortByName") private var sortByName = false
    @State private var isRenaming = false
    @State private var isDeleting = false

    var body: some View {
        let v = model.vocabulary, isCurrent = v.currentBookID == id
        let words = sortByName ? v.words(in: id).sorted { $0.word.localizedStandardCompare($1.word) == .orderedAscending } : v.words(in: id)
        List {
            Section {
                ForEach(words) { item in WordRow(item: item, gloss: model.gloss(item.word)) { model.open(item, from: id) } }
                    .onDelete { offsets in offsets.map { words[$0].id }.forEach { w in model.edit { $0.toggle(w, in: id) } } }
            } header: { if !words.isEmpty { Text(words.count == 1 ? "1 mot" : "\(words.count) mots") } }
        }
        .listStyle(.plain)
        .overlay {
            if words.isEmpty {
                ContentUnavailableView("Aucun mot", systemImage: "book",
                                       description: Text(isCurrent ? "Cherchez un mot, puis touchez « Ajouter »." : "Choisissez « Lire ce livre », puis ajoutez des mots."))
            }
        }
        .navigationTitle(v.book(id)?.title ?? "").navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .bottom) {
            if !isCurrent {
                Button("Lire ce livre", systemImage: "book.fill") { model.edit { $0.currentBookID = id } }.buttonStyle(.glassProminent).padding(.bottom, 8)
            }
        }
        .toolbar {
            Menu("Options", systemImage: "ellipsis") {
                Toggle("Trier de A à Z", isOn: $sortByName)
                if isCurrent { Button("Arrêter la lecture", systemImage: "book.closed") { model.edit { $0.currentBookID = nil } } }
                Button("Renommer", systemImage: "pencil") { isRenaming = true }
                Button("Supprimer le livre", systemImage: "trash", role: .destructive) { isDeleting = true }
            }
        }
        .modifier(BookTitleAlert(title: "Renommer", isPresented: $isRenaming, initial: v.book(id)?.title ?? "") { t in model.edit { $0.rename(id, to: t) } })
        .alert("Supprimer ce livre ?", isPresented: $isDeleting) {
            Button("Supprimer", role: .destructive) { dismiss(); model.edit { $0.deleteBook(id) } }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Les mots restent dans « Mots récents », sauf ceux que vous en avez retirés.") }
    }
}

/// Adds the word on screen to the current book, or takes it out.
struct AddToBook: View {
    @Environment(AppModel.self) private var model
    @State private var isAdding = false

    var body: some View {
        let v = model.vocabulary
        if let item = v.item(model.itemID) {
            HStack {
                if let book = v.currentBook {
                    let isIn = item.books.contains(book.id)
                    Button { toggle(item, book) } label: {
                        Label(isIn ? "Dans \(book.title)" : "Ajouter à \(book.title)", systemImage: isIn ? "checkmark" : "plus").lineLimit(1)
                    }
                    .tint(isIn ? .green : .accentColor)
                    .sensoryFeedback(.success, trigger: isIn) { _, new in new }
                } else if v.books.isEmpty {
                    Button("Ajouter à un livre", systemImage: "plus") { isAdding = true }
                }
                if v.books.count > (v.currentBook == nil ? 0 : 1) {
                    Menu {
                        ForEach(v.books) { b in
                            Toggle(b.title, isOn: Binding(get: { item.books.contains(b.id) }, set: { _ in toggle(item, b) }))
                        }
                    } label: {
                        if v.currentBook == nil { Label("Ajouter à un livre", systemImage: "plus") } else { Image(systemName: "books.vertical") }
                    }
                    .accessibilityLabel("Choisir un livre")
                }
            }
            .font(.callout).buttonStyle(.bordered).buttonBorderShape(.capsule)
            .modifier(BookTitleAlert(title: "Nouveau livre", isPresented: $isAdding, initial: "") { title in
                model.edit { v in if let b = v.addBook(title) { v.toggle(item.id, in: b.id) } }
            })
        }
    }

    private func toggle(_ item: VocabularyItem, _ book: Book) { model.edit { $0.toggle(item.id, in: book.id) } }
}

private struct WordRow: View {
    let item: VocabularyItem
    var gloss: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.word).font(.title3).fontDesign(.serif).foregroundStyle(Color.primary)
                if let gloss { Text(gloss).font(.footnote).foregroundStyle(Color.secondary).lineLimit(2) }
                if let c = item.context { Text("« \(c) »").font(.footnote).italic().foregroundStyle(Color.secondary).lineLimit(1) }
            }
        }
    }
}

private struct BookTitleAlert: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    let initial: String
    let save: (String) -> Void
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { if isPresented { text = initial } }
            .alert(title, isPresented: $isPresented) {
                TextField("Titre, auteur", text: $text)
                Button("Annuler", role: .cancel) {}
                Button("OK") { save(text) }
            }
    }
}
