import AVFoundation

/// Reads French aloud with the best installed voice.
@MainActor final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    var onChange: (Bool) -> Void = { _ in }
    private let synthesizer = AVSpeechSynthesizer()
    private lazy var voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "fr-FR" }
        .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "fr-FR")

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func say(_ text: String, micInUse: Bool) {
        synthesizer.stopSpeaking(at: .immediate)
        if !micInUse {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        }
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        onChange(true)
        synthesizer.speak(u)
    }

    func stop() { synthesizer.stopSpeaking(at: .immediate) }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finished() }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { finished() }
    private nonisolated func finished() {
        Task { @MainActor in if !synthesizer.isSpeaking { onChange(false) } }
    }
}
