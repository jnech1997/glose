import GloseKit
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @FocusState private var typing: Bool
    @State private var showSettings = false
    @State private var page = Page.words
    /// The open book, if there is one.
    @State private var path: [UUID] = []
    @State private var translator = Translator()
    private enum Page { case words, translate }
    private let request = ListenRequest.shared

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            Group {
                if page == .words { words } else { TranslateView(translator: translator) { word, sentence in
                    page = .words
                    model.search(word, context: sentence)
                } }
            }
            .navigationTitle("Glose")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Page", selection: $page) {
                        Text("Mots").tag(Page.words)
                        Text("Traduire").tag(Page.translate)
                    }
                    .pickerStyle(.segmented).frame(width: 200)
                }
                ToolbarItem(placement: .topBarLeading) {
                    if page == .words, model.result != .none { 
                        Button("Retour", systemImage: "chevron.left") {
                            let book = model.openedFrom
                            model.clear()
                            if let book { path = [book] }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Réglages", systemImage: "gearshape") { showSettings = true } }
            }
            .navigationDestination(for: UUID.self) { BookView(id: $0) }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
        .onChange(of: model.text) { if typing { model.updateSuggestions() } }
        .onChange(of: request.count, initial: true) { _, n in if n > 0 { startFromOutside() } }
        .onChange(of: model.lookupCount) { path = [] }
        .onChange(of: page) { model.listener.cancel(); model.message = nil }
        .onChange(of: phase) { _, p in if p == .background { model.listener.cancel() } }
        .onChange(of: model.listener.state) { _, s in
            UIApplication.shared.isIdleTimerDisabled = s == .listening
            if s == .listening { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        }
        #if DEBUG
        .task { if let q = UserDefaults.standard.string(forKey: "query") { model.search(q) }
            if let t = UserDefaults.standard.string(forKey: "translate") { page = .translate; translator.input = t }
            if UserDefaults.standard.bool(forKey: "settings") { showSettings = true }
            if UserDefaults.standard.bool(forKey: "listen") { model.listen(.session) }
        }
        #endif
    }

    private var words: some View {
        // Keep the field outside the content that changes. If SwiftUI rebuilds the field, the keyboard loses focus.
        VStack(spacing: 0) {
            HStack {
                searchField
                if typing { Button("Annuler") { typing = false }.padding(.trailing) }
            }
            ZStack {
                if typing, !model.suggestions.isEmpty { suggestionList } else { content }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom) { if !typing { ListenBar() } }
    }

    private func startFromOutside() {
        page = .words
        path = []
        typing = false
        showSettings = false
        model.listener.cancel()
        model.listen(.single)
    }

    private var searchField: some View {
        @Bindable var model = model
        let live = model.listener.state == .listening && !model.listener.transcript.isEmpty
        return HStack {
            Image(systemName: live ? "waveform" : "magnifyingglass").foregroundStyle(.secondary)
                .symbolEffect(.variableColor, isActive: live)
            if live {
                Text(SpokenQuery.displayText(model.listener.transcript)).frame(maxWidth: .infinity, alignment: .leading).lineLimit(3)
            } else {
                TextField("Un mot, une expression…", text: $model.text)
                    .focused($typing)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { model.search(model.text) }
                if !model.text.isEmpty {
                    Button("Effacer", systemImage: "xmark.circle.fill") { model.text = ""; typing = true }
                        .labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
        }
        .font(.title3)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .glassEffect(in: .rect(cornerRadius: 22))
        .padding(.horizontal).padding(.bottom, 6)
    }

    private var suggestionList: some View {
        List(model.suggestions, id: \.self) { s in
            Button(s) { typing = false; model.search(s) }.foregroundStyle(.primary)
        }
        .listStyle(.plain)
    }

    @ViewBuilder private var content: some View {
        switch model.result {
        case .none: HomeView()
        case .found, .missing: EntryView()
        }
    }
}

struct MicButton: View {
    @Environment(AppModel.self) private var model
    let symbol: String
    let action: () -> Void

    var body: some View {
        let state = model.listener.state
        Button(action: action) {
            Group {
                if state == .preparing { ProgressView().tint(.white) } else {
                    Image(systemName: symbol).symbolEffect(.pulse, isActive: state == .listening)
                }
            }
            .font(.system(size: 34)).foregroundStyle(.white).frame(width: 84, height: 84)
        }
        .glassEffect(.regular.tint(state == .listening ? .red : .accentColor).interactive(), in: .circle)
        .accessibilityLabel(state == .idle ? "Écouter" : "Arrêter")
    }
}

struct ListenBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let l = model.listener, session = l.mode == .session && l.state != .idle
        VStack(spacing: 10) {
            if let m = model.message { Text(m).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
            Text(hint).font(.footnote).foregroundStyle(.secondary)
            ZStack {
                MicButton(symbol: session ? "stop.fill" : "mic.fill") {
                    if session { l.cancel() } else { model.toggleListening() }
                }
                HStack {
                    Spacer()
                    if l.state == .idle {
                        Button("Lecture", systemImage: "book") { model.listen(.session) }
                            .font(.footnote).buttonStyle(.glass)
                            .accessibilityHint("Le micro reste ouvert pendant la lecture")
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
        .background { Rectangle().fill(.bar).ignoresSafeArea() }
    }

    private var hint: String {
        let l = model.listener
        switch (l.state, l.mode) {
        case (.idle, _): return "Touchez, puis dites un mot ou épelez-le"
        case (.preparing, _): return l.isDownloading ? "Téléchargement du modèle français (une seule fois)…" : "Préparation…"
        case (.listening, .single), (.listening, .dictation): return "Je vous écoute"
        case (.listening, .session): return "Session de lecture : dites « Que veut dire… »"
        }
    }
}

/// Every phrase here must work in SpokenQuery.parse. The howToPhrases test checks them.
private struct HowToSection: View {
    var body: some View {
        Section {
            row("Demander un mot", "« Que veut dire louche ? »", "Aussi : « Que signifie… », « C'est quoi… », « La définition de… »")
            row("Épeler", "« Ça s'écrit L, O, U, C, H, E, cherche »", "Aussi : « J'épelle… ». Les accents sont inutiles.")
            row("Lancer la recherche", "« …cherche »", "À dire à la fin. Sinon, faites une pause.")
            row("Donner le contexte", "« Que veut dire louche dans la phrase cette affaire est louche »", "Terminez par une pause, sans « cherche ».")
        } header: { Text("Que dire ?") } footer: {
            Text("Avec le bouton micro, le mot seul suffit. En mode Lecture, commencez par une de ces phrases.")
        }
    }

    private func row(_ title: String, _ phrase: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(phrase).fontDesign(.serif).italic()
            Text(note).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                HowToSection()
                Section("Lecture") {
                    Picker("Livre en cours", selection: Binding(get: { model.vocabulary.currentBookID }, set: { id in model.edit { $0.currentBookID = id } })) {
                        Text("Aucun").tag(UUID?.none)
                        ForEach(model.vocabulary.books) { Text($0.title).tag(Optional($0.id)) }
                    }
                    Toggle("Lire la définition à voix haute", isOn: $model.readAloud)
                }
                Section("Confidentialité") {
                    Text("La dictée, la traduction et le dictionnaire fonctionnent sur l'iPhone. Une connexion sert seulement à télécharger les langues.").font(.footnote)
                }
                Section("Source") {
                    Text("Définitions : Wiktionnaire et Wiktionary, via kaikki.org, licence CC BY-SA 4.0.").font(.footnote)
                    Link("Wiktionnaire", destination: URL(string: "https://fr.wiktionary.org")!)
                }
            }
            .navigationTitle("Réglages").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
    }
}
