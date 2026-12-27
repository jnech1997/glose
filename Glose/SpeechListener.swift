import AVFoundation
import GloseKit
import Observation
import Speech

/// Microphone -> on-device transcription. Audio never leaves the phone.
@MainActor @Observable final class SpeechListener {
    enum State { case idle, preparing, listening }
    enum Mode: Equatable {
        case single, session
        /// Full sentences to translate, in the given language.
        case dictation(TextLanguage)
    }
    enum Problem: LocalizedError {
        case noPermission, unsupported, noAudio, noSpeechService
        var errorDescription: String? {
            switch self {
            case .noPermission: "Glose n'a pas accès au micro. Activez-le dans Réglages > Glose."
            case .unsupported: "La dictée n'est pas disponible dans cette langue sur cet appareil."
            case .noSpeechService: "Le service de dictée ne répond pas. Réessayez."
            case .noAudio: "Le micro n'est pas disponible."
            }
        }
    }

    private(set) var state = State.idle
    private(set) var mode = Mode.single
    private(set) var transcript = ""
    private(set) var isDownloading = false

    /// Called at the end of each utterance, best transcript first.
    @ObservationIgnored var onUtterance: ([String], Mode) -> Void = { _, _ in }
    @ObservationIgnored var onError: (Error) -> Void = { _ in }

    @ObservationIgnored private var run: Run?
    @ObservationIgnored private var buffer = TranscriptBuffer()
    @ObservationIgnored private var lastChange = Date()
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private struct Run {
        let engine: AVAudioEngine
        let analyzer: SpeechAnalyzer
        let input: AsyncStream<AnalyzerInput>.Continuation
        let results: Task<Void, Never>
        let watcher: Task<Void, Never>
    }

    init() {
        // A phone call interrupts the session. A new audio route can stop the engine, but often does not.
        for name in [AVAudioSession.interruptionNotification, .AVAudioEngineConfigurationChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.state == .listening, !self.isPaused, self.run?.engine.isRunning == false else { return }
                    self.cancel()
                }
            })
        }
    }

    func start(_ mode: Mode) async {
        guard state == .idle else { return }
        generation += 1
        let mine = generation
        (state, self.mode, transcript, buffer) = (.preparing, mode, "", TranscriptBuffer())
        do {
            let new = try await makeRun(mine)
            // The user can cancel while the model loads.
            guard mine == generation else { return tearDown(new) }
            run = new
            lastChange = Date()
            state = .listening
        } catch {
            guard mine == generation else { return }
            cancel()
            onError(error)
        }
    }

    /// The user tapped to say "I'm done".
    func finish() async {
        guard state == .listening, let run else { return cancel() }
        let mine = generation
        run.watcher.cancel()
        stopAudio(run)
        run.input.finish()
        try? await run.analyzer.finalizeAndFinishThroughEndOfInput()
        await run.results.value
        guard mine == generation else { return }
        let variants = buffer.variants(), mode = mode
        cancel()
        if !variants.isEmpty { onUtterance(variants, mode) }
    }

    func cancel() {
        generation += 1
        if let run { tearDown(run) }
        (run, state, transcript, isDownloading, isPaused) = (nil, .idle, "", false, false)
    }

    /// Stops the mic while the app speaks, so that it does not hear itself.
    func setPaused(_ paused: Bool) {
        guard let run else { return }
        isPaused = paused
        if paused { run.engine.pause() } else { try? run.engine.start() }
        lastChange = Date()
    }

    // MARK: - Internals

    private func makeRun(_ mine: Int) async throws -> Run {
        guard await AVAudioApplication.requestRecordPermission() else { throw Problem.noPermission }
        // Apple's speech calls can wait forever if the speech service does not answer.
        let watchdog = Task { [weak self] in
            try await Task.sleep(for: .seconds(12))
            guard let self, mine == self.generation, self.state == .preparing, !self.isDownloading else { return }
            self.cancel()
            self.onError(Problem.noSpeechService)
        }
        defer { watchdog.cancel() }
        // Punctuation helps the translation of a sentence, but it only disturbs the search for a word.
        let (identifier, options): (String, Set<DictationTranscriber.TranscriptionOption>) = switch mode {
        case .single, .session: ("fr_FR", [])
        case .dictation(.french): ("fr_FR", [.punctuation])
        case .dictation(.english): ("en_US", [.punctuation])
        }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)) else { throw Problem.unsupported }
        let transcriber = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: options,
                                               reportingOptions: [.volatileResults, .alternativeTranscriptions], attributeOptions: [])
        if await AssetInventory.status(forModules: [transcriber]) != .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            isDownloading = true   // First launch only.
            defer { isDownloading = false }
            try await request.downloadAndInstall()
        }
        guard mine == generation else { throw CancellationError() }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        let engine = AVAudioEngine()
        let natural = engine.inputNode.outputFormat(forBus: 0)
        guard natural.sampleRate > 0, natural.channelCount > 0,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: natural),
              let converter = AVAudioConverter(from: natural, to: format) else { throw Problem.noAudio }

        // The model stays in memory, so the next tap starts at once.
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.prepareToAnalyze(in: format)
        try await analyzer.start(inputSequence: stream)
        Self.installTap(on: engine.inputNode, from: natural, converter: converter, to: input)
        engine.prepare()
        try engine.start()

        let results = Task { [weak self] in
            do {
                for try await r in transcriber.results {
                    guard let self, mine == self.generation else { return }
                    self.buffer.add(.init(start: r.range.start.seconds, end: r.range.end.seconds,
                                          text: String(r.text.characters), alternatives: r.alternatives.map { String($0.characters) }))
                    if self.buffer.text != self.transcript {
                        self.transcript = self.buffer.text
                        self.lastChange = Date()
                    }
                }
            } catch {
                guard let self, mine == self.generation else { return }
                self.cancel()
                self.onError(error)
            }
        }
        let watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, mine == self.generation else { return }
                await self.checkForPause()
            }
        }
        return Run(engine: engine, analyzer: analyzer, input: input, results: results, watcher: watcher)
    }

    private func checkForPause() async {
        guard state == .listening, let run else { return }
        let quiet = Date().timeIntervalSince(lastChange)
        guard !transcript.isEmpty else {
            if mode != .session, quiet > 8 { cancel() }
            return
        }
        if case .dictation = mode {
            // People stop to think in the middle of a sentence.
            if quiet > 2.5 {
                Task { await finish() }
                run.watcher.cancel()
            }
            return
        }
        let query = SpokenQuery.parse(transcript)
        // Wait longer after "que veut dire…" with no word yet, and between spelled letters. "Cherche" ends the wait.
        let patience: Double = if let query {
            query.isFinished ? 0.35 : query.isExplicitSpelling || !query.spellings.isEmpty ? 3.5 : 1.1
        } else { 4 }
        // The end word can be only in the alternatives ("HER" for "H E cherche"). Be less quick then.
        let maybeFinished = quiet > 1.5 && patience > 1.5 && SpokenQuery.ranked(buffer.variants()).first?.isFinished == true
        guard quiet > patience || maybeFinished else { return }

        if mode == .single {
            // finish() cancels this watcher task, so run it in its own task.
            Task { await finish() }
            run.watcher.cancel()
        } else {
            let mine = generation
            try? await run.analyzer.finalize(through: nil)
            try? await Task.sleep(for: .milliseconds(150))
            guard mine == generation else { return }
            let variants = buffer.variants()
            buffer.consume()
            transcript = ""
            lastChange = Date()
            if !variants.isEmpty { onUtterance(variants, .session) }
        }
    }

    private func stopAudio(_ run: Run) {
        run.engine.inputNode.removeTap(onBus: 0)
        run.engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func tearDown(_ run: Run) {
        run.watcher.cancel()
        run.results.cancel()
        if run.engine.isRunning { stopAudio(run) }
        run.input.finish()
        Task { await run.analyzer.cancelAndFinishNow() }
    }

    /// The tap runs on an audio thread, so this must not be on the main actor.
    private nonisolated static func installTap(on node: AVAudioInputNode, from natural: AVAudioFormat, converter: AVAudioConverter,
                                               to input: AsyncStream<AnalyzerInput>.Continuation) {
        let target = converter.outputFormat
        node.installTap(onBus: 0, bufferSize: 2048, format: natural) { pcm, _ in
            let capacity = AVAudioFrameCount(Double(pcm.frameLength) * target.sampleRate / natural.sampleRate) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var used = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = used ? .noDataNow : .haveData
                defer { used = true }
                return used ? nil : pcm
            }
            if out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
        }
    }
}
