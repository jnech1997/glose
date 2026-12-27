import AppIntents
import Observation

/// Starts one lookup from the Lock Screen, Control Center, the Action Button or Siri.
struct ListenIntent: AppIntent {
    static let title: LocalizedStringResource = "Que veut dire…"
    static let description = IntentDescription("Ouvre Glose et écoute un mot.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        ListenRequest.shared.count += 1
        return .result()
    }
}

/// The app observes this. The system runs the intent in the app's process.
@MainActor @Observable final class ListenRequest {
    static let shared = ListenRequest()
    var count = 0
}
