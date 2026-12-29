import SwiftUI
import UIKit
import UserNotifications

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
    func icon(selected: Bool) -> String {
        switch self {
        case .overview: return selected ? "house.fill" : "house"
        case .schedule: return "calendar"
        case .freeRooms: return selected ? "building.2.fill" : "building.2"
        case .grades: return selected ? "chart.bar.fill" : "chart.bar"
        case .more: return selected ? "ellipsis.circle.fill" : "ellipsis.circle"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var tab: Tab = .overview
    @State private var showLogin = false
    @State private var showNotifications = false
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var refreshTapCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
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
        // 底栏走 safeAreaInset 占位，内容区自动避让，不再靠各页底部 padding 硬凑。
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .sensoryFeedback(.selection, trigger: tab)
        .sensoryFeedback(.impact(weight: .light), trigger: refreshTapCount)
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(isPresented: $showNotifications) { notificationSheet }
        .task { await refreshNotificationStatus() }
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
                guard !state.isLoading else { return }
                refreshTapCount += 1
                Task { await state.refresh() }
            } label: {
                Group {
                    if state.isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
            }
            .disabled(state.isLoading)
            .accessibilityLabel(state.isLoading ? "正在刷新" : "刷新")
            Button {
                showNotifications = true
                Task { await refreshNotificationStatus() }
            } label: {
                Image(systemName: notificationIcon)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(alignment: .topTrailing) {
                        if state.classReminder && notificationStatus == .denied {
                            Circle().fill(Color.red)
                                .frame(width: 9, height: 9)
                                .offset(x: -6, y: 6)
                        }
                    }
            }
            .accessibilityLabel("通知状态")
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private var notificationIcon: String {
        if state.classReminder && notificationStatus == .denied {
            return "bell.slash"
        }
        return state.classReminder ? "bell.badge" : "bell"
    }

    private var notificationStatusText: String {
        switch notificationStatus {
        case .authorized: return "已授权"
        case .provisional: return "已授权（静默送达）"
        case .ephemeral: return "已临时授权"
        case .denied: return "未授权（系统设置中已关闭）"
        case .notDetermined: return "尚未决定"
        @unknown default: return "未知"
        }
    }

    private var upcomingExamCount: Int {
        state.exams.filter { $0.date >= Date() }.count
    }

    /// 铃铛打开的是真实的通知状态：提醒开关、提前量、系统权限与近期考试数，
    /// 并给出对应的下一步操作（申请授权 / 去系统设置 / 去「更多」调整）。
    private var notificationSheet: some View {
        NavigationStack {
            List {
                Section("上课提醒") {
                    LabeledContent("提醒", value: state.classReminder ? "已开启" : "已关闭")
                    LabeledContent("提前时间", value: "\(state.reminderMinutes) 分钟")
                    LabeledContent("系统通知权限", value: notificationStatusText)
                    if state.classReminder && notificationStatus == .denied {
                        Label("提醒已开启，但系统通知权限被关闭，上课前不会收到通知。",
                              systemImage: "exclamationmark.triangle")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                }
                Section("近期考试") {
                    LabeledContent("未考场次", value: "\(upcomingExamCount) 场")
                }
                Section {
                    if notificationStatus == .notDetermined {
                        Button("申请通知权限") {
                            Task {
                                _ = await NotificationManager.requestAuthorization()
                                await refreshNotificationStatus()
                            }
                        }
                    } else if notificationStatus == .denied {
                        Button("去系统设置开启通知") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                    Button("去「更多」调整提醒设置") {
                        showNotifications = false
                        tab = .more
                    }
                }
            }
            .navigationTitle("通知")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showNotifications = false }
                }
            }
            .task { await refreshNotificationStatus() }
        }
        .presentationDetents([.medium, .large])
    }

    private func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationStatus = settings.authorizationStatus
    }

    /// 悬浮胶囊底栏：五栏（概览/课表/空闲教室/成绩/更多），系统材质+语义字号随 Dynamic Type 缩放。
    private var bottomBar: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { item in
                Button {
                    if reduceMotion {
                        tab = item
                    } else {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tab = item }
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon(selected: tab == item)).font(.body)
                        Text(item.title).font(.caption2)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(tab == item ? Color.accentColor.opacity(0.18) : Color.clear,
                                in: Capsule())
                    .foregroundStyle(tab == item ? Color.accentColor : Color.secondary)
                    .contentShape(Capsule())
                }
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(tab == item ? [.isSelected] : [])
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }
}
