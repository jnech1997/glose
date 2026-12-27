import GloseKit
import SwiftUI
import Translation

@MainActor @Observable final class Translator {
    enum State: Equatable { case idle, working, done(String), failed(String) }

    var input = ""
    private(set) var source = TextLanguage.french
    private(set) var result = State.idle
    /// A change to this value makes SwiftUI call run(_:) with a new session.
    private(set) var configuration: TranslationSession.Configuration?

    @ObservationIgnored private var isManual = false
    @ObservationIgnored private var delay: Task<Void, Never>?

    private var text: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    func inputChanged() {
        delay?.cancel()
        guard !text.isEmpty else {
            (result, isManual) = (.idle, false)
            return
        }
        delay = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            if !isManual, let found = TextLanguage.detect(text) { source = found }
            request()
        }
    }

    /// The speaker chose the language, so do not guess it from the text.
    func dictated(_ text: String) {
        isManual = true
        input = text
    }

    /// Reverses the direction. If there is a translation, it becomes the new text.
    func swap() {
        let translated: String? = if case .done(let t) = result { t } else { nil }
        source = source.other
        isManual = true
        if let translated { input = translated } else if !text.isEmpty { request() }
    }

    private func request() {
        result = .working
        if configuration?.source == source.locale { configuration?.invalidate() } else {
            configuration = .init(source: source.locale, target: source.other.locale)
        }
    }

    func run(_ session: TranslationSession) async {
        let asked = text
        guard !asked.isEmpty else { return }
        do {
            // The first use asks to download the languages.
            let answer = try await session.translate(asked).targetText
            if asked == text { result = .done(answer) }
        } catch {
            if asked == text, !Task.isCancelled, !(error is CancellationError) { result = .failed(error.localizedDescription) }
        }
    }
}

struct TranslateView: View {
    @Environment(AppModel.self) private var model
    @Bindable var translator: Translator
    /// Opens a word in the dictionary, with its sentence.
    let open: (_ word: String, _ sentence: String) -> Void
    @FocusState private var typing: Bool
    @State private var verbs: [Lookup] = []

    private var isDictating: Bool { if case .dictation = model.listener.mode { model.listener.state == .listening } else { false } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(name(translator.source)).frame(maxWidth: .infinity)
                    Button("Inverser", systemImage: "arrow.left.arrow.right") { model.listener.cancel(); translator.swap() }
                        .labelStyle(.iconOnly).buttonStyle(.glass)
                    Text(name(translator.source.other)).frame(maxWidth: .infinity)
                }
                .font(.headline)

                VStack(alignment: .leading, spacing: 10) {
                    if isDictating {
                        Text(model.listener.transcript.isEmpty ? "…" : model.listener.transcript)
                            .font(.title3).frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
                    } else {
                        TextField("Écrivez ou dictez une phrase, en français ou en anglais…", text: $translator.input, axis: .vertical)
                            .focused($typing).font(.title3).lineLimit(3...12)
                    }
                    if !translator.input.isEmpty, !isDictating {
                        HStack(spacing: 20) {
                            if translator.source == .french { speak(translator.input) }
                            Spacer()
                            Button("Effacer", systemImage: "xmark.circle.fill") { translator.input = ""; typing = true }
                                .foregroundStyle(.secondary)
                        }
                        .labelStyle(.iconOnly)
                    }
                }
                .padding(16).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 18))

                answer(translator.result)
                if !verbs.isEmpty { reflexiveVerbs }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: translator.input) { translator.inputChanged() }
        .task(id: [translator.input, translator.source.rawValue]) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let found = translator.source == .french ? await model.reflexiveVerbs(in: translator.input) : []
            if !Task.isCancelled { verbs = found }
        }
        .safeAreaInset(edge: .bottom) { if typing { typingBar } else { dictationBar } }
        .translationTask(translator.configuration) { await translator.run($0) }
    }

    /// The translation engine often gets these verbs wrong. The dictionary does not.
    private var reflexiveVerbs: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Verbes pronominaux").font(.caption).foregroundStyle(.secondary)
            ForEach(verbs, id: \.word) { v in
                Button { open(v.word, translator.input) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(v.word).font(.headline).fontDesign(.serif).foregroundStyle(.tint)
                        if let entry = v.entries.first {
                            if !entry.english.isEmpty { Text(entry.english.prefix(4).joined(separator: " ; ")).font(.callout) }
                            Text(entry.senses.prefix(3).map(\.definition).joined(separator: " • "))
                                .font(.callout).foregroundStyle(.secondary).lineLimit(4)
                        }
                    }
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func toggleDictation() {
        typing = false
        if model.listener.state == .idle { model.dictate(translator.source) { translator.dictated($0) } } else { model.toggleListening() }
    }

    /// Above the keyboard. A keyboard toolbar would touch the keys.
    private var typingBar: some View {
        HStack {
            Button("Dicter", systemImage: "mic.fill") { toggleDictation() }.buttonStyle(.glass)
            Spacer()
            Button("OK") { typing = false }.buttonStyle(.glassProminent)
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
    }

    private var dictationBar: some View {
        let l = model.listener, language = translator.source == .french ? "français" : "anglais"
        let hint = switch l.state {
        case .idle: "Touchez, puis parlez en \(language)"
        case .preparing: l.isDownloading ? "Téléchargement du modèle \(language) (une seule fois)…" : "Préparation…"
        case .listening: "Je vous écoute. Touchez pour terminer."
        }
        return VStack(spacing: 10) {
            if let m = model.message { Text(m).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
            Text(hint).font(.footnote).foregroundStyle(.secondary)
            MicButton(symbol: "mic.fill") { toggleDictation() }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8).frame(maxWidth: .infinity)
        .background { Rectangle().fill(.bar).ignoresSafeArea() }
    }

    @ViewBuilder private func answer(_ state: Translator.State) -> some View {
        switch state {
        case .idle: EmptyView()
        case .working: ProgressView().frame(maxWidth: .infinity)
        case .failed(let why): Text(why).font(.callout).foregroundStyle(.secondary)
        case .done(let text):
            VStack(alignment: .leading, spacing: 10) {
                Text(text).font(.title3).fontDesign(.serif).textSelection(.enabled)
                HStack(spacing: 20) {
                    if translator.source == .english { speak(text) }
                    Spacer()
                    Button("Copier", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                }
                .labelStyle(.iconOnly)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.tint.opacity(0.1), in: .rect(cornerRadius: 18))
        }
    }

    private func speak(_ text: String) -> some View {
        Button("Prononcer", systemImage: "speaker.wave.2.fill") { model.say(text) }
    }

    private func name(_ l: TextLanguage) -> String { l == .french ? "Français" : "Anglais" }
}
