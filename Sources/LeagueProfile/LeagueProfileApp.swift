import SwiftUI

@main
struct LeagueProfileApp: App {
    var body: some Scene {
        Window("League Profile", id: "main") {
            ContentView()
                .environment(\.locale, Locale(identifier: "tr_TR"))
        }
        .defaultSize(width: 950, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}
