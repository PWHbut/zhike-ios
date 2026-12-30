import SwiftUI

// MARK: - 自加课 / 画布排课页面（iOS 原生形态：List + Form sheet + 拖选手势）
//
// 接线方式（由接线方在 Pages/ContentView 完成，本文件不改现有页面）：
// - 入口：课表页工具栏或「更多」常用组加一行，开关开启时呈现
//   CustomCoursesView(academicCourses: state.courses, store: .shared)
//   （push 或 sheet 均可，页面自带 navigationTitle）。
// - 合并显示：课表/概览/提醒改消费
//   CustomCourseSchedule.mergedCourses(academic: state.courses,
//       custom: CustomCourseStore.shared.courses, enabled: state.customCourseEnabled)
//   自加课 id 带 custom- 前缀，可据此加「自加」标记/冲突角标
//   （CustomCourseSchedule.conflictingCourseIDs(in:) 给冲突 id 集合）。
// - 设置开关：AppState 加 customCourseEnabled（默认开、didSet 存
//   zk.customCourseEnabled），关时入口隐藏且合并 enabled=false，数据不删。

extension CanvasSelection: Identifiable {
    var id: String {
        "\(anchor.weekday)-\(anchor.period)-\(current.weekday)-\(current.period)"
    }
}

private let customCourseWeekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
private let customCourseColorNames = ["蓝", "青绿", "橙", "紫", "粉红", "绿",
                                      "黄", "天蓝", "红", "靛蓝", "棕橙", "灰绿"]

// MARK: - 颜色选择（12 色，与课表同色板）

private struct CustomCourseColorPicker: View {
    @Binding var selection: Int

    var body: some View {
        // 自适应网格：一屏完整显示 12 色，不横向滚动、不溢出。
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)],
                  spacing: 8) {
            ForEach(0..<CustomCourse.paletteCount, id: \.self) { index in
                Button {
                    selection = index
                } label: {
                    ZStack {
                        Circle()
                            .fill(ZK.courseColor(index))
                            .frame(width: 36, height: 36)
                        if selection == index {
                            Image(systemName: "checkmark")
                                .font(ZK.fontSubBold)
                                .foregroundStyle(Color.white)
                        }
                    }
                    .overlay {
                        Circle()
                            .strokeBorder(ZK.separator, lineWidth: 0.5)
                            .frame(width: 36, height: 36)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("颜色\(customCourseColorNames[index])")
                .accessibilityAddTraits(selection == index ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 自加课列表（增删改入口 + 画布排课入口）

struct CustomCoursesView: View {
    /// 教务课表（冲突检测基准）；自加课从 store 读。
    let academicCourses: [Course]
    @ObservedObject var store: CustomCourseStore
    /// 震动反馈开关（接线方传 state.hapticsEnabled，转发给画布排课）。
    var hapticsEnabled: Bool

    @State private var showAddEditor = false
    @State private var editingCourse: CustomCourse?
    @State private var showCanvas = false
    @State private var pendingDelete: CustomCourse?

    init(academicCourses: [Course], store: CustomCourseStore,
         hapticsEnabled: Bool = true) {
        self.academicCourses = academicCourses
        self.store = store
        self.hapticsEnabled = hapticsEnabled
    }

    /// 教务 + 自加合并课表（冲突检测与角标口径与课表显示一致）。
    private var mergedCourses: [Course] {
        CustomCourseSchedule.mergedCourses(academic: academicCourses, custom: store.courses)
    }

    private var conflictedCustomCount: Int {
        let merged = mergedCourses
        return store.courses.filter {
            !CustomCourseSchedule.conflicts(for: $0, against: merged).isEmpty
        }.count
    }

    var body: some View {
        List {
            if store.loadFailed {
                Section {
                    Label("本地自加课数据读取失败，已保留原文备份；新增保存后将以新数据为准。",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(ZK.fontSub)
                        .foregroundStyle(ZK.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !store.lastSaveSucceeded {
                Section {
                    Label("最近一次保存未写入本地存储，请检查设备存储空间后重试。",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(ZK.fontSub)
                        .foregroundStyle(ZK.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                if store.courses.isEmpty {
                    emptyState
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                } else {
                    ForEach(store.courses) { course in
                        courseRow(course)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    pendingDelete = course
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    editingCourse = course
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                .tint(ZK.primary)
                            }
                            .contextMenu {
                                Button {
                                    editingCourse = course
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    pendingDelete = course
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                    }
                }
            } header: {
                Text(store.courses.isEmpty
                     ? "自加课"
                     : "自加课 · 共 \(store.courses.count) 门"
                        + (conflictedCustomCount > 0
                           ? " · \(conflictedCustomCount) 门与已有课程冲突" : ""))
            } footer: {
                Text("自加课只保存在本机，会与教务课表合并显示；与已有课程时间重叠时标红提醒，不会阻止保存。")
            }

            Section {
                Button {
                    showAddEditor = true
                } label: {
                    Label("表单添加自加课", systemImage: "plus.circle")
                }
                Button {
                    showCanvas = true
                } label: {
                    Label("画布排课（点选/拖选节次）", systemImage: "square.grid.3x3")
                }
            }
        }
        .background(ZK.background)
        .navigationTitle("自加课")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showAddEditor = true
                    } label: {
                        Label("表单添加", systemImage: "plus.circle")
                    }
                    Button {
                        showCanvas = true
                    } label: {
                        Label("画布排课", systemImage: "square.grid.3x3")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加自加课")
            }
        }
        .sheet(isPresented: $showAddEditor) {
            CustomCourseEditorView(mode: .single(existing: nil),
                                   academicCourses: academicCourses, store: store,
                                   suggestedColorIndex: store.courses.count)
                .presentationDetents([.large])
        }
        .sheet(item: $editingCourse) { course in
            CustomCourseEditorView(mode: .single(existing: course),
                                   academicCourses: academicCourses, store: store)
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showCanvas) {
            NavigationStack {
                CanvasScheduleView(academicCourses: academicCourses, store: store,
                                   hapticsEnabled: hapticsEnabled)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showCanvas = false }
                        }
                    }
            }
            .presentationDetents([.large])
        }
        .confirmationDialog(
            "删除自加课「\(pendingDelete?.name ?? "")」？",
            isPresented: Binding(get: { pendingDelete != nil },
                                 set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let pendingDelete { store.delete(id: pendingDelete.id) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("只删除本机这门自加课，不影响教务课表。")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "calendar.badge.plus")
                .font(ZK.fontPageTitle)
                .foregroundStyle(ZK.textSecondary)
                .accessibilityHidden(true)
            Text("还没有自加课")
                .font(ZK.fontCardTitle)
                .foregroundStyle(ZK.textPrimary)
            Text("把选修、实验、社团活动等教务课表外的安排加进来，与教务课一起显示和提醒。")
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, ZK.pagePadding)
    }

    private func courseRow(_ course: CustomCourse) -> some View {
        let conflicts = CustomCourseSchedule.conflicts(for: course, against: mergedCourses)
        return Button {
            editingCourse = course
        } label: {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(ZK.courseColor(course.colorIndex))
                    .frame(width: 6)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(course.name)
                            .font(ZK.fontBodyBold)
                            .foregroundStyle(ZK.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                        if !conflicts.isEmpty {
                            Text("冲突")
                                .font(ZK.fontMicroBold)
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(ZK.danger, in: Capsule())
                                .fixedSize()
                        }
                    }
                    Text(course.scheduleDescription)
                        .font(ZK.fontSub)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    let detail = [course.teacher, course.room, course.note]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                    if !detail.isEmpty {
                        Text(detail)
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(conflicts) { conflict in
                        Text(conflict.summary)
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(ZK.fontCaptionBold)
                    .foregroundStyle(ZK.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(course.name)，\(course.scheduleDescription)"
                + (conflicts.isEmpty ? "" : "，与已有课程冲突"))
        .accessibilityHint("点按编辑")
    }
}

// MARK: - 自加课编辑器（表单添加/编辑 + 画布选区保存共用）

struct CustomCourseEditorView: View {
    enum Mode {
        /// 表单模式：existing 为 nil 是新增，否则编辑该门（星期/节次可改）。
        case single(existing: CustomCourse?)
        /// 画布模式：星期/节次由选区决定（跨天多段一次保存多门）。
        case canvas(CanvasSelection)
    }

    let mode: Mode
    let academicCourses: [Course]
    @ObservedObject var store: CustomCourseStore
    var onSaved: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    @State private var draftID: String
    @State private var name: String
    @State private var teacher: String
    @State private var room: String
    @State private var note: String
    @State private var weekday: Int
    @State private var startPeriod: Int
    @State private var endPeriod: Int
    @State private var startWeek: Int
    @State private var endWeek: Int
    @State private var parity: CustomCourseWeekParity
    @State private var colorIndex: Int
    @State private var showConflictConfirm = false
    @State private var showSaveFailure = false

    init(mode: Mode,
         academicCourses: [Course],
         store: CustomCourseStore,
         suggestedColorIndex: Int = 0,
         onSaved: (() -> Void)? = nil) {
        self.mode = mode
        self.academicCourses = academicCourses
        self.store = store
        self.onSaved = onSaved
        switch mode {
        case .single(let existing):
            _draftID = State(initialValue: existing?.id ?? CustomCourse.makeID())
            _name = State(initialValue: existing?.name ?? "")
            _teacher = State(initialValue: existing?.teacher ?? "")
            _room = State(initialValue: existing?.room ?? "")
            _note = State(initialValue: existing?.note ?? "")
            _weekday = State(initialValue: existing?.weekday
                             ?? CourseSchedule.appWeekday(for: Date()))
            _startPeriod = State(initialValue: existing?.startPeriod ?? 1)
            _endPeriod = State(initialValue: existing?.endPeriod ?? 2)
            _startWeek = State(initialValue: existing?.startWeek ?? 1)
            _endWeek = State(initialValue: existing?.endWeek ?? 16)
            _parity = State(initialValue: existing?.parity ?? .all)
            _colorIndex = State(initialValue: existing?.colorIndex ?? suggestedColorIndex)
        case .canvas(let selection):
            _draftID = State(initialValue: CustomCourse.makeID())
            _name = State(initialValue: "")
            _teacher = State(initialValue: "")
            _room = State(initialValue: "")
            _note = State(initialValue: "")
            _weekday = State(initialValue: selection.weekdayRange.lowerBound)
            _startPeriod = State(initialValue: selection.periodRange.lowerBound)
            _endPeriod = State(initialValue: selection.periodRange.upperBound)
            _startWeek = State(initialValue: 1)
            _endWeek = State(initialValue: 16)
            _parity = State(initialValue: .all)
            _colorIndex = State(initialValue: suggestedColorIndex)
        }
    }

    private var isEditing: Bool {
        if case .single(let existing) = mode { return existing != nil }
        return false
    }

    private var title: String {
        switch mode {
        case .single(let existing): return existing == nil ? "添加自加课" : "编辑自加课"
        case .canvas: return "保存排课"
        }
    }

    /// 当前表单对应的待保存自加课（画布模式一段一门）。
    private var candidates: [CustomCourse] {
        switch mode {
        case .single:
            return [CustomCourse(id: draftID, name: name, teacher: teacher, room: room,
                                 weekday: weekday, startPeriod: startPeriod,
                                 endPeriod: endPeriod, startWeek: startWeek,
                                 endWeek: endWeek, parity: parity,
                                 colorIndex: colorIndex, note: note).normalized]
        case .canvas(let selection):
            return selection.makeCustomCourses(
                name: name, teacher: teacher, room: room,
                startWeek: startWeek, endWeek: endWeek, parity: parity,
                colorIndex: colorIndex, note: note)
        }
    }

    private var validationMessage: String? {
        candidates.first?.validationMessage
    }

    private var conflicts: [CustomCourseConflict] {
        let merged = CustomCourseSchedule.mergedCourses(
            academic: academicCourses, custom: store.courses)
        return CustomCourseSchedule.conflicts(for: candidates, against: merged)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("课程") {
                    TextField("课程名称（必填）", text: $name)
                    TextField("教师（可选）", text: $teacher)
                    TextField("教室 / 地点（可选）", text: $room)
                    TextField("备注（可选）", text: $note)
                }

                Section("时间") {
                    switch mode {
                    case .single:
                        Picker("星期", selection: $weekday) {
                            ForEach(1...7, id: \.self) { day in
                                Text(customCourseWeekdayNames[day - 1]).tag(day)
                            }
                        }
                        .pickerStyle(.menu)
                        Picker("开始节次", selection: $startPeriod) {
                            ForEach(1...CustomCourse.maxPeriod, id: \.self) { period in
                                Text(periodLabel(period)).tag(period)
                            }
                        }
                        .pickerStyle(.menu)
                        Picker("结束节次", selection: $endPeriod) {
                            ForEach(startPeriod...CustomCourse.maxPeriod, id: \.self) { period in
                                Text(periodLabel(period)).tag(period)
                            }
                        }
                        .pickerStyle(.menu)
                    case .canvas(let selection):
                        VStack(alignment: .leading, spacing: 2) {
                            Text("画布选区")
                                .font(ZK.fontCaption)
                                .foregroundStyle(ZK.textSecondary)
                            Text(selection.summary)
                                .font(ZK.fontSub)
                                .foregroundStyle(ZK.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(selection.spans) { span in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(span.summary)
                                    .font(ZK.fontSub)
                                    .foregroundStyle(ZK.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .layoutPriority(1)
                                Spacer(minLength: 8)
                                Text(periodRangeLabel(span.startPeriod,
                                                      span.endPeriod))
                                    .font(ZK.fontSub)
                                    .foregroundStyle(ZK.textSecondary)
                                    .monospacedDigit()
                                    .fixedSize()
                            }
                        }
                        Text("跨天选区会按天拆成多门同名自加课；要改星期/节次请返回画布重新框选，或保存后逐门编辑。")
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("周次") {
                    Picker("起始周", selection: $startWeek) {
                        ForEach(1...CustomCourse.maxWeek, id: \.self) { week in
                            Text("第\(week)周").tag(week)
                        }
                    }
                    .pickerStyle(.menu)
                    Picker("结束周", selection: $endWeek) {
                        ForEach(startWeek...CustomCourse.maxWeek, id: \.self) { week in
                            Text("第\(week)周").tag(week)
                        }
                    }
                    .pickerStyle(.menu)
                    Picker("单双周", selection: $parity) {
                        ForEach(CustomCourseWeekParity.allCases, id: \.self) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    if let first = candidates.first {
                        LabeledContent("周次预览", value: first.weeksDescription)
                    }
                }

                Section("颜色") {
                    CustomCourseColorPicker(selection: $colorIndex)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }

                if let validationMessage {
                    Section {
                        Label(validationMessage, systemImage: "exclamationmark.circle")
                            .font(ZK.fontSub)
                            .foregroundStyle(ZK.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !conflicts.isEmpty {
                    Section {
                        ForEach(conflicts) { conflict in
                            Label(conflict.summary, systemImage: "exclamationmark.triangle.fill")
                                .font(ZK.fontSub)
                                .foregroundStyle(ZK.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } header: {
                        Text("时间冲突（\(conflicts.count) 处）")
                    } footer: {
                        Text("冲突只做提醒：保存后课表里会标出重叠，仍可保存。")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "保存修改" : "保存") { attemptSave() }
                        .disabled(validationMessage != nil)
                }
            }
            .onChange(of: startPeriod) { _, newValue in
                if endPeriod < newValue { endPeriod = newValue }
            }
            .onChange(of: startWeek) { _, newValue in
                if endWeek < newValue { endWeek = newValue }
            }
            .confirmationDialog("与已有课程冲突", isPresented: $showConflictConfirm,
                                titleVisibility: .visible) {
                Button("仍要保存", role: .destructive) { performSave() }
                Button("返回修改", role: .cancel) {}
            } message: {
                Text(conflicts.map(\.summary).joined(separator: "\n"))
            }
            .alert("保存失败", isPresented: $showSaveFailure) {
                Button("好", role: .cancel) {}
            } message: {
                Text("未能写入本地存储，请检查设备存储空间后重试。")
            }
        }
    }

    private func periodLabel(_ period: Int) -> String {
        guard let start = CourseSchedule.periodStart(period: period) else {
            return "第\(period)节"
        }
        return String(format: "第%d节 %02d:%02d", period, start.hour, start.minute)
    }

    private func periodRangeLabel(_ start: Int, _ end: Int) -> String {
        guard let startTime = CourseSchedule.periodStart(period: start),
              let endTime = CourseSchedule.periodEnd(period: end) else {
            return "第\(start)-\(end)节"
        }
        return String(format: "%02d:%02d-%02d:%02d",
                      startTime.hour, startTime.minute, endTime.hour, endTime.minute)
    }

    private func attemptSave() {
        guard validationMessage == nil else { return }
        if conflicts.isEmpty {
            performSave()
        } else {
            showConflictConfirm = true
        }
    }

    private func performSave() {
        let saved: Bool
        switch mode {
        case .single:
            saved = candidates.first.map { store.upsert($0) } ?? false
        case .canvas:
            saved = store.add(contentsOf: candidates) == candidates.count
        }
        guard saved, store.lastSaveSucceeded else {
            showSaveFailure = true
            return
        }
        onSaved?()
        dismiss()
    }
}

// MARK: - 画布排课（整周网格点选/拖选节次）

struct CanvasScheduleView: View {
    let academicCourses: [Course]
    @ObservedObject var store: CustomCourseStore
    /// 震动反馈开关（接线方传 state.hapticsEnabled，默认开）。
    var hapticsEnabled: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var selection: CanvasSelection?
    @State private var editorSelection: CanvasSelection?

    init(academicCourses: [Course],
         store: CustomCourseStore,
         hapticsEnabled: Bool = true) {
        self.academicCourses = academicCourses
        self.store = store
        self.hapticsEnabled = hapticsEnabled
    }

    private var mergedCourses: [Course] {
        CustomCourseSchedule.mergedCourses(academic: academicCourses, custom: store.courses)
    }

    private var currentWeek: Int { CourseSchedule.currentWeek() }
    private var todayWeekday: Int { CourseSchedule.appWeekday(for: Date()) }

    /// 本周该格已有的课（底纹提示；保存冲突按所选周次全量检测，不只本周）。
    private func occupyingCourse(weekday: Int, period: Int) -> Course? {
        mergedCourses.first {
            $0.weekday == weekday
                && period >= max(1, $0.startPeriod)
                && period <= min(CustomCourse.maxPeriod, $0.endPeriod)
                && CourseSchedule.isInWeek($0, week: currentWeek)
        }
    }

    var body: some View {
        VStack(spacing: ZK.spacing) {
            Text("点选一格或拖动框选节次，可跨天；底纹为本周已有课程，保存前按所选周次检测冲突。")
                .font(ZK.fontCaption)
                .foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            canvasGrid
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomPanel
        }
        .padding(ZK.pagePadding)
        .background(ZK.background)
        .navigationTitle("画布排课")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: hapticsEnabled ? selection : nil)
        .sheet(item: $editorSelection) { picked in
            CustomCourseEditorView(mode: .canvas(picked),
                                   academicCourses: academicCourses, store: store,
                                   suggestedColorIndex: store.courses.count) {
                selection = nil
                dismiss()
            }
            .presentationDetents([.large])
        }
    }

    private var bottomPanel: some View {
        // 摘要与按钮分两行：窄屏/大字号下按钮不挤压摘要文字。
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selection?.summary ?? "尚未选择节次")
                    .font(ZK.fontSubBold)
                    .foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(selection.map { "将生成 \($0.spans.count) 门自加课" }
                     ?? "在上方网格点选或拖选")
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                if selection != nil {
                    Button("清除") { selection = nil }
                        .font(ZK.fontSub)
                        .foregroundStyle(ZK.textSecondary)
                }
                Button("填写信息并保存") {
                    editorSelection = selection
                }
                .font(ZK.fontSubBold)
                .buttonStyle(.borderedProminent)
                .tint(ZK.primary)
                .disabled(selection == nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .zkCard()
    }

    private var canvasGrid: some View {
        GeometryReader { geo in
            // 7 列 x 10 行按可用空间精确均分（宁小勿切）：
            // 不设最小宽高下限，否则小屏/大字号下网格溢出压住底部面板。
            let spacing: CGFloat = 4
            let railWidth = min(44, max(32, geo.size.width * 0.11))
            let headerHeight: CGFloat = 30
            let columnWidth = max(0, (geo.size.width - railWidth
                                      - spacing * 7) / 7)
            let rowHeight = max(0, (geo.size.height - headerHeight
                                    - spacing * CGFloat(CustomCourse.maxPeriod))
                                / CGFloat(CustomCourse.maxPeriod))
            ZStack(alignment: .topLeading) {
                headerRow(columnWidth: columnWidth, headerHeight: headerHeight,
                          railWidth: railWidth, spacing: spacing)
                periodRail(rowHeight: rowHeight, headerHeight: headerHeight,
                           railWidth: railWidth, spacing: spacing)
                cells(columnWidth: columnWidth, rowHeight: rowHeight,
                      headerHeight: headerHeight, railWidth: railWidth, spacing: spacing)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        let cell = cellAt(location: value.location,
                                          columnWidth: columnWidth, rowHeight: rowHeight,
                                          headerHeight: headerHeight,
                                          railWidth: railWidth, spacing: spacing)
                        guard let cell else { return }
                        if let current = selection, value.translation != .zero {
                            selection = CanvasSelection(anchor: current.anchor, current: cell)
                        } else if selection?.anchor != cell || selection?.current != cell {
                            selection = CanvasSelection(anchor: cell, current: cell)
                        }
                    }
            )
        }
    }

    /// 触点 -> 网格格；落在节次栏/星期头上返回 nil（不误选）。
    private func cellAt(location: CGPoint,
                        columnWidth: CGFloat, rowHeight: CGFloat,
                        headerHeight: CGFloat, railWidth: CGFloat,
                        spacing: CGFloat) -> CanvasCell? {
        let gridX = location.x - railWidth - spacing
        let gridY = location.y - headerHeight - spacing
        guard gridX >= 0, gridY >= 0 else { return nil }
        let weekday = Int(gridX / (columnWidth + spacing)) + 1
        let period = Int(gridY / (rowHeight + spacing)) + 1
        guard (1...7).contains(weekday),
              (1...CustomCourse.maxPeriod).contains(period) else { return nil }
        return CanvasCell(weekday: weekday, period: period)
    }

    @ViewBuilder
    private func headerRow(columnWidth: CGFloat, headerHeight: CGFloat,
                           railWidth: CGFloat, spacing: CGFloat) -> some View {
        ForEach(1...7, id: \.self) { weekday in
            Text(customCourseWeekdayNames[weekday - 1])
                .font(ZK.fontCaptionBold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(weekday == todayWeekday ? Color.white : ZK.textPrimary)
                .frame(width: columnWidth, height: headerHeight)
                .background(weekday == todayWeekday ? ZK.primary : ZK.card,
                            in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                .offset(x: railWidth + spacing
                        + CGFloat(weekday - 1) * (columnWidth + spacing), y: 0)
                .accessibilityLabel(weekday == todayWeekday
                                    ? "\(customCourseWeekdayNames[weekday - 1])，今天"
                                    : customCourseWeekdayNames[weekday - 1])
        }
    }

    @ViewBuilder
    private func periodRail(rowHeight: CGFloat, headerHeight: CGFloat,
                            railWidth: CGFloat, spacing: CGFloat) -> some View {
        ForEach(1...CustomCourse.maxPeriod, id: \.self) { period in
            VStack(spacing: 1) {
                Text("\(period)")
                    .font(ZK.fontCaptionBold)
                    .foregroundStyle(ZK.textPrimary)
                    .monospacedDigit()
                // 行高不足时只显示节次号，时刻不与相邻行重叠。
                if rowHeight >= 40,
                   let start = CourseSchedule.periodStart(period: period) {
                    Text(String(format: "%02d:%02d", start.hour, start.minute))
                        .font(ZK.fontMicro)
                        .foregroundStyle(ZK.textSecondary)
                        .monospacedDigit()
                        .minimumScaleFactor(0.55)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: railWidth, height: rowHeight)
            .offset(x: 0, y: headerHeight + spacing
                    + CGFloat(period - 1) * (rowHeight + spacing))
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func cells(columnWidth: CGFloat, rowHeight: CGFloat,
                       headerHeight: CGFloat, railWidth: CGFloat,
                       spacing: CGFloat) -> some View {
        ForEach(1...CustomCourse.maxPeriod, id: \.self) { period in
            ForEach(1...7, id: \.self) { weekday in
                cellView(weekday: weekday, period: period,
                         columnWidth: columnWidth, rowHeight: rowHeight)
                    .offset(x: railWidth + spacing
                            + CGFloat(weekday - 1) * (columnWidth + spacing),
                            y: headerHeight + spacing
                            + CGFloat(period - 1) * (rowHeight + spacing))
            }
        }
    }

    private func cellView(weekday: Int, period: Int,
                          columnWidth: CGFloat, rowHeight: CGFloat) -> some View {
        let occupied = occupyingCourse(weekday: weekday, period: period)
        let isSelected = selection?.contains(weekday: weekday, period: period) ?? false
        let occupiedColor = occupied.map { ZK.courseColor($0.colorIndex) }
        return ZStack {
            RoundedRectangle(cornerRadius: ZK.radiusSmall, style: .continuous)
                .fill(isSelected
                      ? ZK.primary.opacity(0.85)
                      : (occupiedColor?.opacity(0.18) ?? ZK.cardElevated.opacity(0.55)))
            if let occupied, period == max(1, occupied.startPeriod) {
                Text(occupied.name)
                    .font(ZK.fontMicroBold)
                    .foregroundStyle(isSelected ? Color.white : ZK.textPrimary)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .lineLimit(rowHeight < 44 ? 2 : 3)
                    .padding(2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isSelected {
                Image(systemName: "checkmark")
                    .font(ZK.fontCaptionBold)
                    .foregroundStyle(Color.white)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: columnWidth, height: rowHeight)
        .clipped()
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: ZK.radiusSmall, style: .continuous)
                    .strokeBorder(ZK.primary, lineWidth: 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(customCourseWeekdayNames[weekday - 1])第\(period)节"
                + (occupied.map { "，本周已有\($0.name)" } ?? "，空闲"))
        .accessibilityValue(isSelected ? "已选中" : "未选中")
    }
}
