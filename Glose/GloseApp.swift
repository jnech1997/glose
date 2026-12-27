import AppIntents
import SwiftUI

@main struct GloseApp: App {
    @State private var model = AppModel()
    var body: some Scene {
        WindowGroup { MainView().environment(model) }
    }
}

struct GloseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ListenIntent(), phrases: ["Écoute avec \(.applicationName)", "Ask \(.applicationName)", "Demande à \(.applicationName)"],
                    shortTitle: "Que veut dire…", systemImageName: "character.book.closed.fill")
    }
}
