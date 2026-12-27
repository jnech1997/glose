import SwiftUI
import WidgetKit

@main struct GloseWidget: WidgetBundle {
    var body: some Widget { ListenControl() }
}

struct ListenControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "glose.listen") {
            ControlWidgetButton(action: ListenIntent()) { Label("Que veut dire…", systemImage: "character.book.closed.fill") }
        }
        .displayName("Que veut dire…")
        .description("Ouvre Glose et écoute un mot.")
    }
}
