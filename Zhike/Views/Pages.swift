import SwiftUI
import UIKit

private let courseColors: [Color] = [.blue, .teal, .orange, .purple, .pink, .green, .indigo, .red]

struct CourseRow: View {
    let course: Course
    /// colorIndex 可能为负数（服务端/旧数据），直接取模会得到负下标崩溃，做安全取模。
    private var color: Color {
        courseColors[course.safeColorIndex(paletteCount: courseColors.count)]
    }
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(course.name).font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("第\(course.startPeriod)-\(course.endPeriod)节 · \(course.room) · \(course.teacher)")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(course.weeks).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button {
                UIPasteboard.general.string =
                    "\(course.name) 第\(course.startPeriod)-\(course.endPeriod)节 \(course.room) \(course.teacher)"
            } label: {
                Label("复制课程信息", systemImage: "doc.on.doc")
            }
            Button {
                UIPasteboard.general.string = course.room
            } label: {
                Label("复制教室", systemImage: "mappin.and.ellipse")
            }
        }
    }
}

struct OverviewView: View {
    @EnvironmentObject var state: AppState
    /// 只显示还没考的考试，并按时间从近到远排序（已考完的不再占位）。
    private var upcomingExams: [Exam] {
        state.exams.filter { $0.date >= Date() }.sorted { $0.date < $1.date }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !state.isLoggedIn {
                    Label("尚未登录教务，当前为演示数据", systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text("今日课程").font(.headline)
                if state.todayCourses.isEmpty {
                    Text("今天没有课").foregroundStyle(.secondary)
                } else {
                    ForEach(state.todayCourses) { (course: Course) in CourseRow(course: course) }
                }
                Text("近期考试").font(.headline)
                if upcomingExams.isEmpty {
                    Text("暂无近期考试").foregroundStyle(.secondary)
                }
                ForEach(upcomingExams) { (exam: Exam) in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(exam.courseName).font(.headline)
                            Text("\(exam.date.formatted(date: .abbreviated, time: .shortened)) · \(exam.room)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(max(0, Calendar.current.dateComponents([.day], from: Date(), to: exam.date).day ?? 0)) 天")
                            .font(.headline).foregroundStyle(.orange)
                    }
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding()
        }
        .refreshable { await state.refresh() }
    }
}

struct ScheduleView: View {
    @EnvironmentObject var state: AppState
    /// 默认选中今天（1=周一 ... 7=周日），而不是写死周一。
    @State private var weekday: Int = CourseSchedule.appWeekday(for: Date())
    private let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    var body: some View {
        VStack(spacing: 12) {
            Picker("星期", selection: $weekday) {
                ForEach(1...7, id: \.self) { Text(names[$0 - 1]).tag($0) }
            }
            .pickerStyle(.segmented).padding(.horizontal)
            ScrollView {
                VStack(spacing: 12) {
                    let list = state.courses.filter { $0.weekday == weekday }
                        .sorted { $0.startPeriod < $1.startPeriod }
                    if list.isEmpty { Text("这一天没有课").foregroundStyle(.secondary).padding(.top, 40) }
                    ForEach(list) { (course: Course) in CourseRow(course: course) }
                }
                .padding()
            }
            .refreshable { await state.refresh() }
        }
        .padding(.top, 12)
    }
}

struct FreeRoomsView: View {
    @EnvironmentObject var state: AppState
    @State private var building = "全部"

    private var buildings: [String] {
        ["全部"] + Array(Set(state.freeRooms.map(\.building))).sorted()
    }

    /// 数据刷新后原选楼栋可能已不存在，此时回退到「全部」，避免筛选失效/空白。
    private var effectiveBuilding: String {
        buildings.contains(building) ? building : "全部"
    }

    private var filteredRooms: [FreeRoom] {
        state.freeRooms.filter { effectiveBuilding == "全部" || $0.building == effectiveBuilding }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("教学楼").font(.headline)
                Spacer()
                // 楼栋数量多时 segmented 会溢出挤压，改用 menu 选择。
                Picker("教学楼", selection: Binding(
                    get: { effectiveBuilding },
                    set: { building = $0 }
                )) {
                    ForEach(buildings, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            }
            .padding(.horizontal)
            if filteredRooms.isEmpty {
                Spacer()
                Text(state.freeRooms.isEmpty ? "暂无空闲教室数据" : "该教学楼暂无空闲教室")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(filteredRooms) { (room: FreeRoom) in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(room.building) \(room.room)").font(.headline)
                            Text("空闲：\(room.freePeriods)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(room.capacity) 座").foregroundStyle(.secondary)
                    }
                }
                .listStyle(.plain)
                .refreshable { await state.refresh() }
            }
        }
        .padding(.top, 12)
        .onChange(of: state.freeRooms) { _, rooms in
            if building != "全部" && !rooms.contains(where: { $0.building == building }) {
                building = "全部"
            }
        }
    }
}

struct GradesView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    // 无成绩时显示 --，避免 0.0 被误读成真实成绩。
                    StatCard(title: "加权平均分",
                             value: state.grades.isEmpty ? "--" : String(format: "%.1f", state.gpa))
                    StatCard(title: "已修学分",
                             value: state.grades.isEmpty ? "--"
                                 : String(format: "%.1f", state.grades.reduce(0) { $0 + $1.credit }))
                    StatCard(title: "课程数", value: "\(state.grades.count)")
                }
                if state.grades.isEmpty {
                    Text("暂无成绩数据").foregroundStyle(.secondary).padding(.top, 24)
                }
                ForEach(state.grades) { (grade: Grade) in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(grade.courseName).font(.headline)
                            Text("\(grade.term) · \(String(format: "%.1f", grade.credit)) 学分")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(String(format: "%.0f", grade.score))
                            .font(.title3.bold())
                            .foregroundStyle(grade.score >= 60 ? Color.primary : Color.red)
                    }
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding()
        }
        .refreshable { await state.refresh() }
    }
}

struct StatCard: View {
    let title: String; let value: String
    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(.title2.bold()).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct MoreView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (version, build) {
        case let (version?, build?) where !version.isEmpty && !build.isEmpty:
            return "iOS \(version)（\(build)）"
        case let (version?, _) where !version.isEmpty:
            return "iOS \(version)"
        default:
            return "--"
        }
    }

    var body: some View {
        Form {
            Section("账号") {
                if state.isLoggedIn {
                    LabeledContent("学号", value: state.username)
                    Button("退出登录", role: .destructive) { state.logout() }
                } else {
                    Button("登录教务") { showLogin = true }
                }
            }
            Section {
                // 开关状态以服务层结果为准：申请权限被拒时 setClassReminder 不会置为开启，
                // 开关如实保持关闭，不做假开启。
                Toggle("上课提醒", isOn: Binding(
                    get: { state.classReminder },
                    set: { on in Task { await state.setClassReminder(on) } }
                ))
                Stepper("提前 \(state.reminderMinutes) 分钟",
                        value: $state.reminderMinutes, in: 0...60, step: 5)
                    .onChange(of: state.reminderMinutes) { _, _ in
                        // 提前量变了，已排的提醒要按新提前量重排
                        // （服务层 didSet 也会重排，这里显式再排一次确保生效）。
                        if state.classReminder {
                            Task { await state.rescheduleClassReminders() }
                        }
                    }
            } header: {
                Text("提醒")
            } footer: {
                Text("开启时会申请系统通知权限；若被拒绝，开关会保持关闭，可在系统设置中开启通知后再打开。")
            }
            Section {
                // 设备不支持/未录入生物识别时如实显示关闭并禁用，不假装可用。
                Toggle("\(BiometricAuth.kindName) 登录", isOn: Binding(
                    get: { BiometricAuth.isAvailable && state.biometricLogin },
                    set: { state.biometricLogin = $0 }
                ))
                .disabled(!BiometricAuth.isAvailable)
            } header: {
                Text("安全")
            } footer: {
                if !BiometricAuth.isAvailable {
                    Text("此设备未设置或不支持\(BiometricAuth.kindName)，该开关不可用。")
                } else if !state.hasSavedCredentials {
                    Text("尚未保存登录凭据，登录一次后才能用\(BiometricAuth.kindName)快速登录。")
                }
            }
            Section("关于") {
                LabeledContent("版本", value: versionText)
                Text("与安卓版独立开发；教务接口移植中，当前为演示数据。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .refreshable { await state.refresh() }
    }
}

struct LoginView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var username = ""
    @State private var password = ""

    private var trimmedUsername: String {
        username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var biometricIcon: String {
        switch BiometricAuth.kindName {
        case "Face ID": return "faceid"
        case "Touch ID": return "touchid"
        default: return "lock.shield"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label {
                        Text("演示数据：教务接口尚未接入，登录后看到的是示例课程、成绩与考试，不是你的真实教务数据。")
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                Section("教务账号") {
                    // 学号不一定是纯数字，不用 numberPad 限制输入。
                    TextField("学号", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    SecureField("密码", text: $password).textContentType(.password)
                }
                Section {
                    Button(state.isLoading ? "登录中…" : "登录") {
                        Task {
                            await state.login(username: trimmedUsername, password: password)
                            if state.isLoggedIn { dismiss() }
                        }
                    }
                    .disabled(state.isLoading || trimmedUsername.isEmpty || password.isEmpty)
                    if BiometricAuth.isAvailable && state.hasSavedCredentials
                        && state.biometricLogin {
                        Button {
                            Task { if await state.biometricUnlock() { dismiss() } }
                        } label: {
                            Label("用 \(BiometricAuth.kindName) 登录", systemImage: biometricIcon)
                        }
                        .disabled(state.isLoading)
                    }
                } footer: {
                    Text("账号密码只保存在本机 Keychain，不上传。")
                }
            }
            .navigationTitle("登录知课")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
