import SwiftUI

@main
struct DictateApp: App {
    @State private var Prefs = AppSettings()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(Prefs)
        }
    }
}
