import SwiftUI

// MARK: - 课表增强界面（列表视图/学期成绩单/课程详情/设置开关行）
//
// 与 ScheduleExtrasModels 的本地 Store 配套：Pages.swift 只做接线
// （视图切换、学期选择、点开详情、设置分组插入本文件开关行）。
// 课程详情集中呈现调课标记、课程笔记增删改与教务课颜色自定义。

/// 设置页「课表增强」开关行组：五项默认开，关只隐藏/停用呈现不删数据。
struct ScheduleExtrasSettingsRows: View {
    @ObservedObject private var extrasStore = ScheduleExtrasStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScheduleExtrasToggleRow(
                title: "课表列表视图",
                subtitle: "课表可在整周网格与按星期列表之间切换",
                isOn: $extrasStore.listViewEnabled)
            scheduleExtrasDivider
            ScheduleExtrasToggleRow(
                title: "学年学期筛选",
                subtitle: "按成绩学期查看历史学期课程；课表接口只提供当前学期排课",
                isOn: $extrasStore.termFilterEnabled)
            scheduleExtrasDivider
            ScheduleExtrasToggleRow(
                title: "课程笔记",
                subtitle: "在课程详情里记笔记，只存本机",
                isOn: $extrasStore.courseNotesEnabled)
            scheduleExtrasDivider
            ScheduleExtrasToggleRow(
                title: "调课标记",
                subtitle: "课表时间/教室/周次变化时在课表与详情标记；关闭期间不标记，重新开启后从当前课表对比",
                isOn: $extrasStore.rescheduleMarkEnabled)
            scheduleExtrasDivider
            ScheduleExtrasToggleRow(
                title: "课程颜色自定义",
                subtitle: "教务课可在课程详情选色，优先于自适应色，课表与概览同步",
                isOn: $extrasStore.courseColorEnabled)
            if !extrasStore.customColors.isEmpty {
                scheduleExtrasDivider
                Button {
                    extrasStore.resetAllCustomColors()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.counterclockwise")
                            .foregroundStyle(ZK.primary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("恢复全部课程默认颜色")
                                .font(ZK.fontBody).foregroundStyle(ZK.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("已自定义 \(extrasStore.customColors.count) 门课，恢复后用自适应色")
                                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 8)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("恢复全部课程默认颜色")
                .zkSettingsRow(id: "resetCourseColors", query: settingsQuery,
                               isLoggedIn: settingsLoggedIn)
            }
            if extrasStore.loadFailed {
                Text("课表增强的本地数据损坏读不出，已保留原文备份；新写入的数据可正常保存。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            } else if !extrasStore.lastSaveSucceeded {
                Text("课表增强数据上次保存未通过回读校验，请检查本机存储空间后重试。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            }
        }
    }

    @Environment(\.zkSettingsQuery) private var settingsQuery
    @Environment(\.zkSettingsLoggedIn) private var settingsLoggedIn

    @ViewBuilder
    private var scheduleExtrasDivider: some View {
        if !SettingsSearchLogic.isSearching(settingsQuery) {
            Rectangle().fill(ZK.separator).frame(height: 0.5)
        }
    }
}

private struct ScheduleExtrasToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    @Environment(\.zkSettingsQuery) private var settingsQuery
    @Environment(\.zkSettingsLoggedIn) private var settingsLoggedIn

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(ZK.primary)
                .accessibilityLabel(title)
        }
        .padding(.vertical, 8)
        .zkSettingsTitleRow(title: title, query: settingsQuery,
                            isLoggedIn: settingsLoggedIn)
    }
}

/// 课表列表视图：按星期分组、组内按节次排序，未排时间课程单独成组；
/// 本周不上弱化口径与网格一致，点行打开课程详情。
struct ScheduleListView: View {
    let courses: [Course]
    var displayWeek: Int = 0
    var highlightCurrentWeek: Bool = true
    var conflictingIDs: Set<String> = []
    var onSelect: ((Course) -> Void)? = nil

    private var listSections: [ScheduleListGrouping.Section] {
        ScheduleListGrouping.sections(courses: courses)
    }

    private var todayWeekdayValue: Int { CourseSchedule.appWeekday(for: Date()) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if listSections.isEmpty {
                    Text("没有符合筛选的课程")
                        .font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .zkCard()
                }
                ForEach(listSections, id: \.weekday) { section in
                    HStack(spacing: 8) {
                        Text(section.title)
                            .font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if section.weekday == todayWeekdayValue {
                            Text("今天")
                                .font(ZK.fontMicroBold).foregroundStyle(Color.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(ZK.primary, in: Capsule())
                        }
                        Spacer(minLength: 8)
                        Text("\(section.courses.count) 门")
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .fixedSize()
                    }
                    ForEach(section.courses) { course in
                        Button {
                            onSelect?(course)
                        } label: {
                            CourseRow(
                                course: course,
                                dimmed: highlightCurrentWeek
                                    && !CourseSchedule.isInWeek(course, week: displayWeek),
                                isConflict: conflictingIDs.contains(course.id))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("打开课程详情")
                    }
                }
            }
            .padding(.horizontal, ZK.pagePadding)
            .padding(.bottom, ZK.pagePadding)
        }
    }
}

/// 历史学期视图：课表接口只返回当前学期排课，历史学期如实展示
/// 该学期已出成绩课程，不编造当时的上课时间与教室。
struct TermGradeListView: View {
    let term: String
    let grades: [Grade]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(term).font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                    Text("教务课表接口只提供当前学期排课，历史学期没有排课数据；下面是该学期已出成绩的课程。切回当前学期可看课表。")
                        .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .zkCard()
                if grades.isEmpty {
                    Text("该学期暂无已出成绩课程")
                        .font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .zkCard()
                }
                ForEach(grades) { grade in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(grade.courseName)
                                .font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                            Text("\(grade.term) · \(String(format: "%.1f", grade.credit)) 学分")
                                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Text(grade.displayScore)
                            .font(ZK.fontCardTitle).monospacedDigit()
                            .foregroundStyle(ZK.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .fixedSize()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .zkCard()
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, ZK.pagePadding)
            .padding(.bottom, ZK.pagePadding)
        }
    }
}

/// 课程详情：基本信息 + 调课标记 + 课程笔记增删改 + 颜色自定义/恢复默认。
struct CourseDetailView: View {
    let course: Course
    var isConflict: Bool = false
    @ObservedObject private var detailStore = ScheduleExtrasStore.shared
    @Environment(\.dismiss) private var dismissDetail
    @State private var noteDraft = ""
    @State private var editingNoteID: String? = nil
    @State private var pendingDeleteNote: CourseNote? = nil

    private var detailColor: Color {
        ZK.courseColor(detailStore.resolvedColorIndex(for: course))
    }

    private var detailMark: RescheduleMark? {
        detailStore.rescheduleMarkEnabled ? detailStore.mark(for: course) : nil
    }

    private var detailNotes: [CourseNote] { detailStore.notes(for: course) }

    private var detailIsCustom: Bool { CustomCourse.isCustomID(course.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    detailHeader
                    if detailStore.rescheduleMarkEnabled {
                        rescheduleSection
                    }
                    if detailStore.courseNotesEnabled {
                        notesSection
                    }
                    if detailStore.courseColorEnabled {
                        colorSection
                    }
                }
                .padding(ZK.pagePadding)
            }
            .background(ZK.background)
            .navigationTitle("课程详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismissDetail() }
                }
            }
            .confirmationDialog(
                "删除这条笔记？",
                isPresented: Binding(
                    get: { pendingDeleteNote != nil },
                    set: { if !$0 { pendingDeleteNote = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let pendingDeleteNote {
                        detailStore.deleteNote(id: pendingDeleteNote.id)
                        if editingNoteID == pendingDeleteNote.id {
                            editingNoteID = nil
                            noteDraft = ""
                        }
                    }
                    pendingDeleteNote = nil
                }
                Button("取消", role: .cancel) { pendingDeleteNote = nil }
            }
        }
    }

    private var detailHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(detailColor)
                    .frame(width: 5, height: 28)
                Text(course.name).font(ZK.fontCardTitle)
                    .foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 0)
            }
            // 徽章自适应换行：四个徽章 + 大字号也不溢出卡片。
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72, maximum: 120),
                                         spacing: 6, alignment: .leading)],
                      alignment: .leading, spacing: 6) {
                if detailIsCustom { detailBadge(text: "自加课", color: ZK.primary) }
                if isConflict { detailBadge(text: "时间冲突", color: ZK.danger) }
                if detailMark != nil { detailBadge(text: "已调课", color: ZK.warning) }
                if detailStore.courseNotesEnabled, !detailNotes.isEmpty {
                    detailBadge(text: "笔记 \(detailNotes.count)", color: ZK.primary)
                }
            }
            detailInfoRow(label: "时间",
                          value: ScheduleChangeDetector.sessionText(course))
            if let range = detailPeriodRange {
                detailInfoRow(label: "上课时刻", value: range)
            }
            detailInfoRow(label: "教室", value: course.room.isEmpty ? "未公布" : course.room)
            detailInfoRow(label: "教师",
                          value: course.teacher.isEmpty ? "未公布" : course.teacher)
            detailInfoRow(label: "周次", value: course.weeks.isEmpty ? "未标注" : course.weeks)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .zkCard()
    }

    private var detailPeriodRange: String? {
        guard let start = CourseSchedule.periodStart(period: course.startPeriod),
              let end = CourseSchedule.periodEnd(period: course.endPeriod) else {
            return nil
        }
        return String(format: "%02d:%02d-%02d:%02d",
                      start.hour, start.minute, end.hour, end.minute)
    }

    @ViewBuilder
    private var rescheduleSection: some View {
        if let mark = detailMark {
            VStack(alignment: .leading, spacing: 6) {
                Label("调课标记", systemImage: "arrow.triangle.2.circlepath")
                    .font(ZK.fontCardTitle).foregroundStyle(ZK.warning)
                Text(mark.detail)
                    .font(ZK.fontSub).foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(mark.source.label) · 检测于 \(ZKFormat.dateTime(mark.detectedAt))")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                Button("清除标记") { detailStore.clearMark(for: course) }
                    .font(ZK.fontSubBold).foregroundStyle(ZK.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(ZK.warning.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: ZK.radiusCard))
        } else {
            Text("未检测到调课（与上次同步课表及变动留档对比；首次启用只建立对比基线）。")
                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .zkCard()
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("课程笔记").font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                Spacer()
                Text(detailNotes.isEmpty ? "暂无" : "\(detailNotes.count) 条")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize()
            }
            if detailNotes.isEmpty {
                Text("记下作业要求、复习重点等，只存本机，调课后仍跟着这门课。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(detailNotes) { note in
                VStack(alignment: .leading, spacing: 6) {
                    Text(note.text)
                        .font(ZK.fontSub).foregroundStyle(ZK.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Text("更新于 \(ZKFormat.dateTime(note.updatedAt))")
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 8)
                        Button {
                            editingNoteID = note.id
                            noteDraft = note.text
                        } label: {
                            Label("编辑", systemImage: "pencil")
                                .font(ZK.fontCaptionBold)
                                .fixedSize()
                        }
                        .foregroundStyle(ZK.primary)
                        Button {
                            pendingDeleteNote = note
                        } label: {
                            Label("删除", systemImage: "trash")
                                .font(ZK.fontCaptionBold)
                                .fixedSize()
                        }
                        .foregroundStyle(ZK.danger)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(ZK.cardElevated,
                            in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
            }
            TextEditor(text: $noteDraft)
                .frame(maxWidth: .infinity, minHeight: 72)
                .padding(8)
                .background(ZK.cardElevated,
                            in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                .overlay {
                    RoundedRectangle(cornerRadius: ZK.radiusSmall)
                        .stroke(ZK.separator, lineWidth: 0.5)
                }
                .accessibilityLabel(editingNoteID == nil ? "新笔记内容" : "编辑笔记内容")
            HStack(spacing: 12) {
                if editingNoteID != nil {
                    Button("取消编辑") {
                        editingNoteID = nil
                        noteDraft = ""
                    }
                    .font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                }
                Spacer()
                Button(editingNoteID == nil ? "添加笔记" : "保存修改") {
                    saveNoteDraft()
                }
                .buttonStyle(.borderedProminent)
                .tint(ZK.primary)
                .disabled(noteDraft.trimmingCharacters(
                    in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .zkCard()
    }

    private func saveNoteDraft() {
        if let editingNoteID {
            if detailStore.updateNote(id: editingNoteID, text: noteDraft) {
                self.editingNoteID = nil
                noteDraft = ""
            }
        } else if detailStore.addNote(course: course, text: noteDraft) != nil {
            noteDraft = ""
        }
    }

    @ViewBuilder
    private var colorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("课程颜色").font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
            if detailIsCustom {
                Text("自加课颜色在自加课编辑中修改，此处不覆盖。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(detailStore.hasCustomColor(for: course)
                     ? "当前为自定义颜色，优先于自适应色，课表与概览同步显示。"
                     : "当前为自适应颜色，选一个颜色后同名课程时段一并生效。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)],
                          spacing: 10) {
                    ForEach(0..<CourseColorResolver.paletteCount, id: \.self) { index in
                        Button {
                            detailStore.setCustomColor(course: course, index: index)
                        } label: {
                            Circle()
                                .fill(ZK.courseColor(index))
                                .frame(width: 36, height: 36)
                                .overlay {
                                    if detailStore.resolvedColorIndex(for: course) == index {
                                        Circle().stroke(ZK.textPrimary, lineWidth: 2)
                                            .frame(width: 42, height: 42)
                                    }
                                }
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("颜色 \(index + 1)")
                        .accessibilityAddTraits(
                            detailStore.resolvedColorIndex(for: course) == index
                                ? .isSelected : [])
                    }
                }
                Button("恢复默认颜色") { detailStore.resetCustomColor(course: course) }
                    .font(ZK.fontSubBold)
                    .foregroundStyle(detailStore.hasCustomColor(for: course)
                                     ? ZK.primary : ZK.textSecondary)
                    .disabled(!detailStore.hasCustomColor(for: course))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .zkCard()
    }

    private func detailBadge(text: String, color: Color) -> some View {
        Text(text)
            .font(ZK.fontMicroBold)
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .frame(maxWidth: .infinity)
            .background(color.opacity(0.14), in: Capsule())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func detailInfoRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: 64, alignment: .leading)
            Text(value).font(ZK.fontSub).foregroundStyle(ZK.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 0)
        }
    }
}
