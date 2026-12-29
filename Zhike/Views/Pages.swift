import SwiftUI

private let courseColors: [Color] = [.blue, .teal, .orange, .purple, .pink, .green, .indigo, .red]

struct CourseRow: View {
    let course: Course
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3)
                .fill(courseColors[course.colorIndex % courseColors.count])
                .frame(width: 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(course.name).font(.headline)
                Text("第\(course.startPeriod)-\(course.endPeriod)节 · \(course.room) · \(course.teacher)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(course.weeks).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct OverviewView: View {
    @EnvironmentObject var state: AppState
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
                ForEach(state.exams) { (exam: Exam) in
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
            .padding().padding(.bottom, 90)
        }
        .refreshable { await state.refresh() }
    }
}

struct ScheduleView: View {
    @EnvironmentObject var state: AppState
    @State private var weekday = 1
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
                .padding().padding(.bottom, 90)
            }
        }
        .padding(.top, 12)
    }
}

struct FreeRoomsView: View {
    @EnvironmentObject var state: AppState
    @State private var building = "全部"
    var body: some View {
        let buildings = ["全部"] + Array(Set(state.freeRooms.map(\.building))).sorted()
        VStack(spacing: 12) {
            Picker("教学楼", selection: $building) {
                ForEach(buildings, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented).padding(.horizontal)
            List(state.freeRooms.filter { building == "全部" || $0.building == building }) { (room: FreeRoom) in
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
        }
        .padding(.top, 12).padding(.bottom, 80)
    }
}

struct GradesView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    StatCard(title: "加权平均分", value: String(format: "%.1f", state.gpa))
                    StatCard(title: "已修学分", value: String(format: "%.1f", state.grades.reduce(0) { $0 + $1.credit }))
                    StatCard(title: "课程数", value: "\(state.grades.count)")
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
            .padding().padding(.bottom, 90)
        }
        .refreshable { await state.refresh() }
    }
}

struct StatCard: View {
    let title: String; let value: String
    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(.title2.bold()).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct MoreView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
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
            Section("提醒") {
                Toggle("上课提醒", isOn: $state.classReminder)
                    .onChange(of: state.classReminder) { _, on in
                        if on { Task { _ = await NotificationManager.requestAuthorization() } }
                    }
                Stepper("提前 \(state.reminderMinutes) 分钟", value: $state.reminderMinutes, in: 0...60, step: 5)
            }
            Section("安全") {
                Toggle("\(BiometricAuth.kindName) 登录", isOn: $state.biometricLogin)
                    .disabled(!BiometricAuth.isAvailable)
            }
            Section("关于") {
                LabeledContent("版本", value: "iOS 0.1.0（第一版）")
                Text("与安卓版独立开发；教务接口移植中，当前为演示数据。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 80)
    }
}

struct LoginView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var username = ""
    @State private var password = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("教务账号") {
                    TextField("学号", text: $username)
                        .keyboardType(.numberPad).textContentType(.username)
                    SecureField("密码", text: $password).textContentType(.password)
                }
                Section {
                    Button(state.isLoading ? "登录中…" : "登录") {
                        Task {
                            await state.login(username: username, password: password)
                            if state.isLoggedIn { dismiss() }
                        }
                    }
                    .disabled(state.isLoading || username.isEmpty || password.isEmpty)
                    if BiometricAuth.isAvailable && KeychainStore.load() != nil {
                        Button("用 \(BiometricAuth.kindName) 登录") {
                            Task { if await state.biometricUnlock() { dismiss() } }
                        }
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
