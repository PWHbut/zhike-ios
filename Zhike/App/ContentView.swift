import SwiftUI

enum Tab: Int, CaseIterable {
    case overview, schedule, freeRooms, grades, more
    var title: String {
        switch self {
        case .overview: return "概览"
        case .schedule: return "课表"
        case .freeRooms: return "空闲教室"
        case .grades: return "成绩"
        case .more: return "更多"
        }
    }
    var icon: String {
        switch self {
        case .overview: return "house"
        case .schedule: return "calendar"
        case .freeRooms: return "door.left.hand.open"
        case .grades: return "chart.bar"
        case .more: return "ellipsis.circle"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var tab: Tab = .overview
    @State private var showLogin = false

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topBar
                Group {
                    switch tab {
                    case .overview: OverviewView()
                    case .schedule: ScheduleView()
                    case .freeRooms: FreeRoomsView()
                    case .grades: GradesView()
                    case .more: MoreView(showLogin: $showLogin)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            bottomBar
        }
        .sheet(isPresented: $showLogin) { LoginView() }
        .alert("提示", isPresented: Binding(
            get: { state.errorMessage != nil },
            set: { if !$0 { state.errorMessage = nil } }
        )) { Button("好", role: .cancel) {} } message: { Text(state.errorMessage ?? "") }
    }

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.title).font(.title2.bold())
                if let updated = state.updatedAt {
                    Text("更新于 \(updated.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                Task { await state.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }
            Button {} label: {
                Image(systemName: "bell")
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    /// 悬浮胶囊底栏：五栏与安卓正式版一致（概览/课表/空闲教室/成绩/更多）。
    private var bottomBar: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { item in
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tab = item }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon).font(.system(size: 18))
                        Text(item.title).font(.system(size: 10))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(tab == item ? Color.accentColor.opacity(0.18) : Color.clear,
                                in: Capsule())
                    .foregroundStyle(tab == item ? Color.accentColor : Color.secondary)
                }
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }
}
