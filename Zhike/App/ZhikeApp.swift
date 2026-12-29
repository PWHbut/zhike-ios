import SwiftUI

@main
struct ZhikeApp: App {
    @StateObject private var state = AppState()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .task { if state.isLoggedIn { await state.refresh() } }
                .onChange(of: scenePhase) { _, phase in
                    // Live Activity 本地发起须在前台：回前台时补挂/更新。
                    if phase == .active, state.liveActivity {
                        Task { await LiveActivityManager.startOrUpdate(courses: state.courses) }
                    }
                }
        }
    }
}
