import GloseKit
import SwiftUI

struct EntryView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showEnglish") private var showEnglish = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                switch model.result {
                case .none: EmptyView()
                case .found(let l): found(l)
                case .missing(let word, let near): missing(word, near)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .id(model.word)
        .textSelection(.enabled)
    }

    @ViewBuilder private func found(_ l: Lookup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(l.word).font(.system(size: 40, weight: .semibold, design: .serif)).minimumScaleFactor(0.5)
                Button("Prononcer", systemImage: "speaker.wave.2.fill") { model.say(l.word) }.labelStyle(.iconOnly).font(.title3)
                Spacer()
                Toggle("EN", isOn: $showEnglish.animation()).toggleStyle(.button).buttonStyle(.glass)
                    .accessibilityLabel("Afficher l'anglais")
            }
            if let ipa = l.entries.first(where: { $0.word == l.word })?.ipa { Text("[\(ipa)]").foregroundStyle(.secondary) }
            ForEach(l.inflections.prefix(3), id: \.self) { Text($0).font(.callout).italic().foregroundStyle(.secondary) }
            if let c = model.context { Text("« \(c) »").font(.callout).italic().padding(.top, 4) }
            AddToBook().padding(.top, 6)
        }
        if let other = l.counterpart { WordChips(title: "Voir aussi", words: [other]) { model.search($0) } }
        if !model.alsoHeard.isEmpty { WordChips(title: "Aussi entendu", words: model.alsoHeard) { model.correct(to: $0) } }
        ForEach(l.entries) { DictionaryEntry(entry: $0, headword: l.word, showEnglish: showEnglish) }
        if !l.homophones.isEmpty { WordChips(title: "Même prononciation", words: l.homophones) { model.search($0) } }
    }

    @ViewBuilder private func missing(_ word: String, _ near: [String]) -> some View {
        Text(word).font(.system(size: 34, weight: .semibold, design: .serif))
        Text("Ce mot n'est pas dans le dictionnaire. Corrigez-le ci-dessus, ou épelez-le.").foregroundStyle(.secondary)
        if !near.isEmpty { WordChips(title: "Vouliez-vous dire", words: near) { model.correct(to: $0) } }
    }
}

private struct DictionaryEntry: View {
    @Environment(AppModel.self) private var model
    let entry: Entry
    let headword: String
    let showEnglish: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if entry.word != headword { Text(entry.word).font(.title2).fontDesign(.serif).bold() }
                Text(entry.partOfSpeech).font(.subheadline).foregroundStyle(.tint)
            }
            // Some words exist only in the English source, so show the English.
            if !entry.english.isEmpty, showEnglish || entry.senses.isEmpty {
                Text(entry.english.joined(separator: " ; ")).font(.callout).padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading).background(.tint.opacity(0.1), in: .rect(cornerRadius: 10))
            }
            ForEach(Array(entry.senses.prefix(expanded ? .max : 3).enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1).").foregroundStyle(.secondary).monospacedDigit()
                    VStack(alignment: .leading, spacing: 6) {
                        if !s.labels.isEmpty { Text(s.labels.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                        Text(s.definition)
                        ForEach(s.examples.prefix(expanded ? 2 : 1), id: \.t) { Quote(text: $0.t, source: $0.r) }
                    }
                }
            }
            if entry.senses.count > 3 {
                Button(expanded ? "Réduire" : "Voir les \(entry.senses.count) sens") { withAnimation { expanded.toggle() } }.font(.callout)
            }
            if !entry.synonyms.isEmpty { WordChips(title: "Synonymes", words: entry.synonyms) { model.search($0) } }
            if expanded, let e = entry.etymology { Text("Étymologie : \(e)").font(.footnote).foregroundStyle(.secondary) }
        }
    }
}

private struct Quote: View {
    let text: String
    var source: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.callout).fontDesign(.serif).italic()
            if let source { Text(source).font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Capsule().fill(.tint.opacity(0.4)).frame(width: 2) }
    }
}

private struct WordChips: View {
    let title: String
    let words: [String]
    let action: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack { ForEach(words, id: \.self) { w in Button(w) { action(w) }.buttonStyle(.bordered).buttonBorderShape(.capsule) } }
            }
            .scrollIndicators(.hidden)
        }
    }
}
