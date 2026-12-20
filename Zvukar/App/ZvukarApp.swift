import SwiftUI

@main
struct ZvukarApp: App {
    @StateObject private var store = DSPStore()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TabView {
                MainView().tabItem { Label("zvuk", systemImage: "car") }
                SoundView().tabItem { Label("eq", systemImage: "slider.vertical.3") }
                StatusView().tabItem { Label("víc", systemImage: "ellipsis.circle") }
            }
            .environmentObject(store)
            .onAppear { store.start() }
        }
        .onChange(of: phase) { p in
            // po návratu do popředí obnovit spojení a načíst čerstvý stav
            if p == .active {
                store.start()
                if store.link.isUsable { store.refresh() }
            }
        }
    }
}
