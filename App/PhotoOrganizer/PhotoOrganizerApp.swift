import SwiftUI

@main
struct PhotoOrganizerApp: App {
    @StateObject private var store = OrganizerStore.shared

    init() {
        // Must be registered before launch finishes.
        BackgroundScanner.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .task { await store.start() }
        }
    }
}
