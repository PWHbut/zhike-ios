import SwiftUI

@main
struct ZhikeApp: App {
    @StateObject private var state = AppState()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .task { if state.isLoggedIn { await state.refresh() } }
        }
    }
}
