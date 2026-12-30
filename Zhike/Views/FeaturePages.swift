import SwiftUI
import UIKit
import UserNotifications

// MARK: - 功能页（v0.4.0 第二/三批）：通知 / 搜索 / 学分 / 个人信息 / 学期报告 /
// 天气 / 电费 / 乐校通 / 学习通。只引用 Theme.swift 的 ZK 令牌与 zkCard()，
// 不引用 Pages.swift 的 private 组件；数据与回调由主会话接线注入。
// 口径：空态如实、来源如实、敏感信息默认回掩；电费/乐校通/学习通守只读边界。

// MARK: - 本文件私有小组件（FP 前缀，避免与 Pages.swift 撞名）

private struct FPEmptyCard: View {
    let icon: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(ZK.fontCardTitle)
                .foregroundStyle(ZK.textSecondary)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(ZK.fontSubBold)
                    .foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .zkCard()
        .accessibilityElement(children: .combine)
    }
}

/// 提示横幅：警告/说明文案如实呈现，不掩盖失败原因。
private struct FPBanner: View {
    let icon: String
    let text: String
    var tint: Color = ZK.warning

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)
            Text(text)
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .zkCard()
        .accessibilityElement(children: .combine)
    }
}

private struct FPPrimaryButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(ZK.fontSubBold)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(ZK.primary, in: RoundedRectangle(cornerRadius: ZK.radiusSmall, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: ZK.radiusSmall, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct FPSecondaryButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(ZK.fontSubBold)
                .foregroundStyle(ZK.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(ZK.cardElevated, in: RoundedRectangle(cornerRadius: ZK.radiusSmall, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: ZK.radiusSmall, style: .continuous)
                        .strokeBorder(ZK.separator, lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: ZK.radiusSmall, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct FPBadge: View {
    let text: String
    var tint: Color = ZK.primary

    var body: some View {
        Text(text)
            .font(ZK.fontMicroBold)
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 指标卡：数值 + 标签，Dynamic Type 放大时靠自适应网格换行、不截断。
private struct FPKPICard: View {
    let title: String
    let value: String
    let icon: String
    var tint: Color = ZK.primary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(ZK.fontCaption)
                .foregroundStyle(ZK.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(value)
                .font(ZK.fontCardTitle)
                .foregroundStyle(tint)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .topLeading)
        .padding(16)
        .zkCard()
        .accessibilityElement(children: .combine)
    }
}

private struct FPInfoRow: View {
    let label: String
    let value: String
    var valueTint: Color = ZK.textPrimary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: true, vertical: true)
                .layoutPriority(1)
            Text(value)
                .font(ZK.fontSub)
                .foregroundStyle(valueTint)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private enum FPFormat {
    static func number(_ value: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", value)
    }

    static var versionText: String {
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
}

/// 系统玻璃/材质卡：iOS 26 起 glassEffect，iOS 17–25 回退系统 regularMaterial。
/// 只用系统材质、不自创玻璃参数（HIG 形态，功能与安卓对齐、形态 iOS 化）。
private struct FPGlassCard: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(
                .regular,
                in: RoundedRectangle(cornerRadius: ZK.radiusCard, style: .continuous)
            )
        } else {
            content.background(
                .regularMaterial,
                in: RoundedRectangle(cornerRadius: ZK.radiusCard, style: .continuous)
            )
        }
    }
}

private extension View {
    func fpGlassCard() -> some View { modifier(FPGlassCard()) }

    /// 原生 List 的统一外观：insetGrouped 分组 + 主题底色透出。
    func fpListStyle() -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .environment(\.defaultMinListRowHeight, 40)
            .scrollContentBackground(.hidden)
            .background(ZK.background)
    }
}

// MARK: - 通知中心

/// 教务通知 + 本地变动留档同列（原生 List + 分段 Picker，下拉刷新）；
/// 点开正文即标记已读，也可单独点「标为已读」。
struct NoticesView: View {
    let notices: [AcademicNotice]
    let onRefresh: () async -> Void
    let onMarkRead: (String) -> Void
    var bounceEnabled: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var filter = 0 // 0 全部 / 1 未读 / 2 变动留档
    @State private var expandedID: String?
    @State private var copiedAttachmentID: String?

    private var unreadCount: Int { notices.filter { !$0.isRead }.count }
    private var changeLogCount: Int { notices.filter(\.isChangeLog).count }

    private var visibleNotices: [AcademicNotice] {
        switch filter {
        case 1: return notices.filter { !$0.isRead }
        case 2: return notices.filter(\.isChangeLog)
        default: return notices
        }
    }

    var body: some View {
        List {
            Section {
                Picker("筛选", selection: $filter) {
                    Text("全部").tag(0)
                    Text("未读").tag(1)
                    Text("变动留档").tag(2)
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("通知筛选")
            } header: {
                Text(notices.isEmpty
                     ? "通知"
                     : "通知 · 未读 \(unreadCount) 条 · 变动留档 \(changeLogCount) 条")
            }

            Section {
                if visibleNotices.isEmpty {
                    FPEmptyCard(
                        icon: "bell.slash",
                        title: notices.isEmpty ? "暂无通知" : "该分类下暂无通知",
                        subtitle: notices.isEmpty
                            ? "教务通知与课表、成绩、考试的变动留档会显示在这里，可下拉刷新。"
                            : "切换到「全部」可查看所有通知。"
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } else {
                    ForEach(visibleNotices) { notice in
                        noticeRow(notice)
                    }
                }
            }

            Section {
                Button {
                    Task { await onRefresh() }
                } label: {
                    Label("刷新通知", systemImage: "arrow.clockwise")
                }
            }
        }
        .fpListStyle()
        .refreshable { await onRefresh() }
        .navigationTitle("通知中心")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func noticeRow(_ notice: AcademicNotice) -> some View {
        let expanded = expandedID == notice.id
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(ZK.animation(bounceEnabled: bounceEnabled,
                                           reduceMotion: reduceMotion)) {
                    expandedID = expanded ? nil : notice.id
                }
                if !notice.isRead { onMarkRead(notice.id) }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: notice.isChangeLog ? "arrow.triangle.2.circlepath" : "bell.fill")
                        .foregroundStyle(notice.isRead ? ZK.textSecondary : ZK.primary)
                        .frame(width: 22, alignment: .center)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(notice.title)
                                .font(notice.isRead ? ZK.fontSub : ZK.fontSubBold)
                                .foregroundStyle(ZK.textPrimary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                            if !notice.isRead {
                                Circle()
                                    .fill(ZK.danger)
                                    .frame(width: 8, height: 8)
                                    .accessibilityLabel("未读")
                            }
                        }
                        HStack(spacing: 6) {
                            if notice.isChangeLog {
                                FPBadge(text: "变动留档")
                            }
                            if !notice.dateText.isEmpty {
                                Text(notice.dateText)
                                    .font(ZK.fontCaption)
                                    .foregroundStyle(ZK.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(ZK.fontCaptionBold)
                        .foregroundStyle(ZK.textSecondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(notice.title)\(notice.isRead ? "" : "，未读")")
            .accessibilityHint(expanded ? "点按收起正文" : "点按展开正文")

            if expanded {
                if notice.body.isEmpty {
                    Text("该通知暂无正文内容。")
                        .font(ZK.fontSub)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(notice.body)
                        .font(ZK.fontSub)
                        .foregroundStyle(ZK.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if !notice.attachment.isEmpty {
                    // 附件真实可用：是链接则打开，非链接则复制附件信息，不留假入口。
                    if let url = URL(string: notice.attachment),
                       let scheme = url.scheme?.lowercased(),
                       scheme == "http" || scheme == "https" {
                        Link(destination: url) {
                            Label("打开附件", systemImage: "paperclip")
                                .font(ZK.fontCaptionBold)
                                .foregroundStyle(ZK.primary)
                        }
                    } else {
                        Button {
                            UIPasteboard.general.string = notice.attachment
                            copiedAttachmentID = notice.id
                        } label: {
                            Label(copiedAttachmentID == notice.id
                                  ? "已复制附件信息"
                                  : "附件：\(notice.attachment)（点按复制）",
                                  systemImage: "paperclip")
                                .font(ZK.fontCaption)
                                .foregroundStyle(ZK.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !notice.isRead {
                Button {
                    onMarkRead(notice.id)
                } label: {
                    Label("标为已读", systemImage: "checkmark.circle")
                        .font(ZK.fontCaptionBold)
                        .foregroundStyle(ZK.primary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if !notice.isRead {
                Button {
                    onMarkRead(notice.id)
                } label: {
                    Label("标为已读", systemImage: "checkmark.circle")
                }
                .tint(ZK.primary)
            }
        }
    }
}

// MARK: - 全局搜索

/// 原生 searchable + List：搜课程 / 成绩 / 考试 / 功能入口，
/// 点结果经 onNavigate 交主会话跳页。未输入时展示功能快捷入口；
/// 未登录时如实说明课程类数据暂不可搜。
struct GlobalSearchView: View {
    let onNavigate: (String) -> Void

    @EnvironmentObject var state: AppState
    @State private var query = ""

    /// 功能开关关时对应入口不出现在搜索里（与更多页隐藏口径一致，
    /// 不留搜得到点进去的假关闭）。
    private func featureVisible(_ dest: String) -> Bool {
        switch dest {
        case "customcourses", "canvas": return state.customCourseEnabled
        case "sandbox", "studytree": return state.gradePlanEnabled
        case "courseselection": return state.courseSelectionEnabled
        case "weather": return state.weatherEnabled
        case "electricity": return state.electricityEnabled
        case "chaoxing": return state.chaoxingEnabled
        case "notices": return state.noticesEnabled
        case "timeline": return state.timelineEnabled
        case "remindercenter": return state.reminderCenterEnabled
        case "lexiaotong", "lexiaotongpay": return state.lexiaotongEnabled
        default: return true
        }
    }

    private var visibleFeatureEntries: [(title: String, subtitle: String, dest: String)] {
        GlobalSearch.featureEntries.filter { featureVisible($0.dest) }
    }

    private var hits: [SearchHit] {
        // 课程按合并课表搜（自加课可搜，开关关时合并结果自动不含自加课）。
        GlobalSearch.search(query: query, courses: state.mergedCourses,
                            grades: state.grades, exams: state.exams)
            .filter { featureVisible($0.destination) }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        List {
            if !state.isLoggedIn {
                Section {
                    FPBanner(
                        icon: "person.crop.circle.badge.exclamationmark",
                        text: "尚未登录，课程、成绩、考试暂无数据可搜；功能入口仍可搜索和跳转。登录同步后可搜全部内容。"
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }

            if trimmedQuery.isEmpty {
                Section("功能入口") {
                    ForEach(visibleFeatureEntries, id: \.title) { entry in
                        resultRow(kind: "功能", title: entry.title,
                                  subtitle: entry.subtitle, destination: entry.dest)
                    }
                }
            } else if hits.isEmpty {
                Section {
                    FPEmptyCard(
                        icon: "magnifyingglass",
                        title: "没有找到「\(trimmedQuery)」",
                        subtitle: "可换个关键词试试，例如课程名、教师、教室，或「天气」「电费」等功能名。"
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            } else {
                Section("搜索结果 · \(hits.count) 条") {
                    ForEach(hits) { hit in
                        resultRow(kind: hit.kind, title: hit.title,
                                  subtitle: hit.subtitle, destination: hit.destination)
                    }
                }
            }
        }
        .fpListStyle()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "搜索课程、成绩、考试或功能")
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func icon(for kind: String) -> String {
        switch kind {
        case "课程": return "book.fill"
        case "成绩": return "chart.bar.fill"
        case "考试": return "doc.text.fill"
        default: return "square.grid.2x2.fill"
        }
    }

    @ViewBuilder
    private func resultRow(kind: String, title: String, subtitle: String,
                           destination: String) -> some View {
        Button {
            onNavigate(destination)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon(for: kind))
                    .foregroundStyle(ZK.primary)
                    .frame(width: 22, alignment: .center)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(title)
                            .font(ZK.fontSubBold)
                            .foregroundStyle(ZK.textPrimary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                        FPBadge(text: kind)
                            .fixedSize()
                    }
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(ZK.fontCaptionBold)
                    .foregroundStyle(ZK.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .accessibilityLabel("\(kind)：\(title)，\(subtitle)")
        .accessibilityHint("点按前往")
    }
}

// MARK: - 学分与培养

/// 本地派生口径：已出成绩 + 本学期在修。partial 如实标注，
/// 不编造培养方案未修计划全集，不代替教务培养方案核对。
struct TrainingView: View {
    @EnvironmentObject var state: AppState

    private var summary: TrainingSummary {
        GradeAnalytics.trainingSummary(grades: state.grades, courses: state.courses)
    }

    private var termAverages: [(term: String, average: Double, credit: Double)] {
        GradeAnalytics.termAverages(state.grades)
    }

    var body: some View {
        List {
            if !state.isLoggedIn {
                Section {
                    FPBanner(
                        icon: "person.crop.circle.badge.exclamationmark",
                        text: "尚未登录，暂无成绩与课表数据可派生学分完成情况。登录同步后自动计算。"
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }

            if let warning = summary.warningText {
                Section {
                    FPBanner(icon: "exclamationmark.triangle.fill",
                             text: warning, tint: ZK.danger)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }

            Section("学分完成（本地派生）") {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 140, maximum: 240), spacing: ZK.spacing)],
                    spacing: ZK.spacing
                ) {
                    FPKPICard(title: "已通过学分",
                              value: "\(FPFormat.number(summary.earnedCredit)) 学分",
                              icon: "checkmark.seal.fill", tint: ZK.success)
                    FPKPICard(title: "已通过",
                              value: "\(summary.passedCount) 门",
                              icon: "checkmark.circle.fill", tint: ZK.success)
                    FPKPICard(title: "未通过",
                              value: summary.failedCount == 0
                                  ? "0 门"
                                  : "\(summary.failedCount) 门 · \(FPFormat.number(summary.failedCredit)) 学分",
                              icon: "xmark.circle.fill",
                              tint: summary.failedCount == 0 ? ZK.textSecondary : ZK.danger)
                    FPKPICard(title: "本学期在修",
                              value: "\(summary.currentCourseCount) 门",
                              icon: "book.fill")
                    FPKPICard(title: "GPA",
                              value: GradeAnalytics.gpa(state.grades)
                                  .map { FPFormat.number($0, digits: 2) } ?? "--",
                              icon: "chart.bar.fill")
                    FPKPICard(title: "加权平均",
                              value: state.grades.contains(where: { $0.numericScore != nil })
                                  ? FPFormat.number(state.gpa) : "--",
                              icon: "function")
                    if summary.levelCount > 0 {
                        FPKPICard(title: "等级制课程",
                                  value: "\(summary.levelCount) 门",
                                  icon: "list.bullet.clipboard.fill",
                                  tint: ZK.textSecondary)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .padding(.vertical, 4)
            }

            if summary.partial {
                Section {
                    Label {
                        Text("当前为本地派生口径：只含已出成绩与本学期在修课程，不含培养方案的未修计划全集，学分完成率等结论请以教务培养方案核对为准。")
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "info.circle")
                            .foregroundStyle(ZK.textSecondary)
                    }
                }
            }

            Section("各学期加权平均") {
                if termAverages.isEmpty {
                    FPEmptyCard(
                        icon: "chart.line.uptrend.xyaxis",
                        title: "暂无学期成绩数据",
                        subtitle: state.isLoggedIn
                            ? "成绩同步后，这里按学期展示加权平均与学分。"
                            : "登录并同步成绩后自动生成。"
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } else {
                    ForEach(termAverages, id: \.term) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.term)
                                    .font(ZK.fontSubBold)
                                    .foregroundStyle(ZK.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .layoutPriority(1)
                                Text("\(FPFormat.number(item.average)) 分 · \(FPFormat.number(item.credit)) 学分")
                                    .font(ZK.fontCaption)
                                    .foregroundStyle(ZK.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .multilineTextAlignment(.trailing)
                            }
                            ProgressView(value: min(max(item.average, 0), 100), total: 100)
                                .tint(ZK.primary)
                                .accessibilityLabel("\(item.term)加权平均 \(FPFormat.number(item.average)) 分")
                        }
                        .padding(.vertical, 2)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16,
                                                  bottom: 8, trailing: 16))
                    }
                }
            }
        }
        .fpListStyle()
        .navigationTitle("学分与培养")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 个人信息与自测

/// 学籍字段原生 List 呈现；敏感字段默认回掩，点按经系统确认弹窗后
/// 明文显示 30 秒自动回掩。自测区如实读 state 与系统通知权限。
struct ProfileView: View {
    let fields: [ProfileField]
    let onRefresh: () async -> Void

    @EnvironmentObject var state: AppState
    @State private var revealedID: String?
    @State private var pendingField: ProfileField?
    @State private var notificationStatusText = "检测中…"

    var body: some View {
        List {
            Section("个人信息") {
                if fields.isEmpty {
                    FPEmptyCard(
                        icon: "person.text.rectangle",
                        title: "暂无个人信息",
                        subtitle: state.isLoggedIn
                            ? "可下拉刷新重新同步学籍信息。"
                            : "登录并同步后，这里显示学籍信息。"
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } else {
                    ForEach(fields) { field in
                        fieldRow(field)
                    }
                }
            }

            Section {
                Button {
                    Task {
                        await onRefresh()
                        await checkNotificationStatus()
                    }
                } label: {
                    Label("刷新个人信息", systemImage: "arrow.clockwise")
                }
            } footer: {
                Text("敏感字段默认回掩；点按眼睛图标并确认后明文显示 30 秒，随后自动回掩。")
            }

            Section("自测") {
                FPInfoRow(label: "通知权限", value: notificationStatusText)
                FPInfoRow(label: "小组件共享", value: widgetShareText,
                          valueTint: widgetShareTint)
                FPInfoRow(label: "登录状态",
                          value: state.isLoggedIn ? "已登录" : "未登录")
                FPInfoRow(label: "本地数据",
                          value: "课程 \(state.courses.count) · 成绩 \(state.grades.count) · 考试 \(state.exams.count) · 空闲教室 \(state.freeRooms.count)")
                FPInfoRow(label: "数据更新于",
                          value: state.updatedAt.map(ZKFormat.dateTime) ?? "尚未同步")
                FPInfoRow(label: "版本", value: FPFormat.versionText)
                Button {
                    Task { await checkNotificationStatus() }
                } label: {
                    Label("重新检测通知权限", systemImage: "bell.badge")
                }
            }
        }
        .fpListStyle()
        .refreshable {
            await onRefresh()
            await checkNotificationStatus()
        }
        .task { await checkNotificationStatus() }
        .task(id: revealedID) {
            // 明文 30 秒自动回掩；切换/手动回掩会取消旧计时。
            guard revealedID != nil else { return }
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            if !Task.isCancelled { revealedID = nil }
        }
        .confirmationDialog(
            "显示敏感信息？",
            isPresented: Binding(
                get: { pendingField != nil },
                set: { if !$0 { pendingField = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("显示 30 秒") {
                revealedID = pendingField?.id
                pendingField = nil
            }
            Button("取消", role: .cancel) { pendingField = nil }
        } message: {
            Text("「\(pendingField?.label ?? "该字段")」将明文显示 30 秒后自动回掩，请注意周围环境。")
        }
        .navigationTitle("个人信息")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var widgetShareText: String {
        switch state.widgetShareOK {
        case .some(true): return "正常（写后回读一致）"
        case .some(false): return "异常（共享写入未回读一致）"
        case .none: return "尚未同步校验"
        }
    }

    private var widgetShareTint: Color {
        switch state.widgetShareOK {
        case .some(true): return ZK.success
        case .some(false): return ZK.danger
        case .none: return ZK.textSecondary
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: ProfileField) -> some View {
        let revealed = field.sensitive && revealedID == field.id
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(field.label)
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: true, vertical: true)
                .layoutPriority(1)
            // 敏感字段不开放文本选择，减少明文被复制带走的机会。
            if field.sensitive {
                Text(revealed ? field.value : field.maskedValue)
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textPrimary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                Text(field.value)
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textPrimary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .textSelection(.enabled)
            }
            if field.sensitive {
                Button {
                    if revealed {
                        revealedID = nil
                    } else {
                        pendingField = field
                    }
                } label: {
                    Image(systemName: revealed ? "eye.slash.fill" : "eye.fill")
                        .foregroundStyle(ZK.primary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealed ? "立即回掩\(field.label)" : "显示\(field.label)")
            }
        }
        .padding(.vertical, 2)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    private func checkNotificationStatus() async {
        let status = await UNUserNotificationCenter.current()
            .notificationSettings().authorizationStatus
        switch status {
        case .authorized:
            notificationStatusText = "已允许"
        case .denied:
            notificationStatusText = "已拒绝（请在系统设置中开启）"
        case .notDetermined:
            notificationStatusText = "未询问"
        case .provisional:
            notificationStatusText = "临时允许"
        case .ephemeral:
            notificationStatusText = "临时授权（App Clip）"
        @unknown default:
            notificationStatusText = "未知状态"
        }
    }
}

// MARK: - 学期报告

/// 纯文本学期报告（不含学号）：原生 ShareLink 分享 + 复制到剪贴板。
struct SemesterReportView: View {
    @EnvironmentObject var state: AppState
    @State private var copied = false

    private var report: String {
        GradeAnalytics.semesterReport(grades: state.grades,
                                      courses: state.courses,
                                      exams: state.exams)
    }

    private var hasData: Bool {
        !state.grades.isEmpty || !state.courses.isEmpty || !state.exams.isEmpty
    }

    var body: some View {
        List {
            if !hasData {
                Section {
                    FPEmptyCard(
                        icon: "doc.text",
                        title: state.isLoggedIn ? "暂无可汇总的数据" : "尚未登录",
                        subtitle: state.isLoggedIn
                            ? "课表、成绩、考试同步后自动生成报告；下方仅为空汇总。"
                            : "登录同步后自动生成学期报告；下方仅为空汇总。"
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }

            Section("报告内容") {
                Text(report)
                    .font(ZK.fontSub.monospaced())
                    .foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.vertical, 4)
            }

            Section {
                Button {
                    UIPasteboard.general.string = report
                    copied = true
                } label: {
                    Label(copied ? "已复制" : "复制报告",
                          systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        .foregroundStyle(copied ? ZK.success : ZK.primary)
                }
                ShareLink(item: report) {
                    Label("分享报告", systemImage: "square.and.arrow.up")
                }
            } footer: {
                Text("报告只含本人数据汇总，不含学号；GPA 与学分口径同「学分与培养」的本地派生。")
            }
        }
        .fpListStyle()
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { copied = false }
        }
        .navigationTitle("学期报告")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 天气

/// 当前 / 逐小时横滚 / 近 7 日 / 天气详情（空气质量/分钟降水/日出日落/
/// 风力/生活指数，见 WeatherExtras.swift）/ 多模型合成（§8.2：
/// ECMWF/CMA/GFS/ICON 等权中位数+区间+一致性，只合成温度，当前值为主源）。
/// 开关落盘键与 WeatherMultiModel.defaultsKey 一致，默认开，切换即刷新；
/// 单模型缺失/全失败/开关关均如实标注降级，不冒充已合成。
struct WeatherView: View {
    let snapshot: WeatherSnapshot?
    let message: String?
    let onRefresh: () async -> Void
    @AppStorage("zk.weatherMultiModel") private var multiModelEnabled = true

    var body: some View {
        List {
            if let message, !message.isEmpty {
                Section {
                    FPBanner(icon: "exclamationmark.triangle.fill", text: message)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }

            if let snapshot {
                Section {
                    currentCard(snapshot)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }

                Section("逐小时") {
                    if snapshot.hourly.isEmpty {
                        Text("暂无逐小时预报数据。")
                            .font(ZK.fontSub)
                            .foregroundStyle(ZK.textSecondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: ZK.spacing) {
                                ForEach(snapshot.hourly) { hour in
                                    VStack(spacing: 6) {
                                        Text(hourLabel(hour.time))
                                            .font(ZK.fontCaption)
                                            .foregroundStyle(ZK.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text("\(FPFormat.number(hour.temperature, digits: 0))°")
                                            .font(ZK.fontSubBold)
                                            .foregroundStyle(ZK.textPrimary)
                                        Label("\(hour.precipitationProbability)%",
                                              systemImage: "drop.fill")
                                            .font(ZK.fontMicro)
                                            .foregroundStyle(ZK.primary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                    }
                                    .frame(minWidth: 52)
                                    .padding(.vertical, 8)
                                    .padding(.horizontal, 10)
                                    .background(ZK.cardElevated,
                                                in: RoundedRectangle(cornerRadius: ZK.radiusSmall, style: .continuous))
                                    .accessibilityElement(children: .combine)
                                    .accessibilityLabel("\(hourLabel(hour.time)) \(FPFormat.number(hour.temperature, digits: 0)) 度，降水概率 \(hour.precipitationProbability)%")
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("近 7 日") {
                    if snapshot.daily.isEmpty {
                        Text("暂无近 7 日预报数据。")
                            .font(ZK.fontSub)
                            .foregroundStyle(ZK.textSecondary)
                    } else {
                        let weekMin = snapshot.daily.map(\.minTemp).min() ?? 0
                        let weekMax = snapshot.daily.map(\.maxTemp).max() ?? 0
                        ForEach(snapshot.daily) { day in
                            dayRow(day, weekMin: weekMin, weekMax: weekMax)
                        }
                    }
                }

                // 天气详情：空气质量/分钟降水/日出日落/风力/生活指数
                // （WeatherExtras.swift，含开关与逐项降级标注）。
                WeatherExtrasSections(snapshot: snapshot, onRefresh: onRefresh)
            } else {
                Section {
                    FPEmptyCard(
                        icon: "cloud.sun",
                        title: "暂无天气数据",
                        subtitle: "点按下方刷新获取定位天气；若定位权限未开启，请先在系统设置中允许知课使用位置。"
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }

            multiModelSection(snapshot)

            Section {
                Button {
                    Task { await onRefresh() }
                } label: {
                    Label("刷新天气", systemImage: "arrow.clockwise")
                }
            } footer: {
                Text("数据来源：\(sourceText(snapshot))；更新于时间以卡片标注为准。")
            }
        }
        .fpListStyle()
        .refreshable { await onRefresh() }
        .navigationTitle("天气")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func currentCard(_ snapshot: WeatherSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if !snapshot.placeName.isEmpty {
                        Label(snapshot.placeName, systemImage: "location.fill")
                            .font(ZK.fontSubBold)
                            .foregroundStyle(ZK.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Text("\(FPFormat.number(snapshot.temperature, digits: 0))°")
                        .font(.system(.largeTitle, design: .rounded).bold())
                        .foregroundStyle(ZK.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("\(snapshot.conditionText) · 今日 \(FPFormat.number(snapshot.todayMin, digits: 0))° – \(FPFormat.number(snapshot.todayMax, digits: 0))°")
                        .font(ZK.fontSub)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: WeatherText.symbol(code: snapshot.weatherCode))
                    .font(ZK.fontPageTitle)
                    .foregroundStyle(ZK.primary)
                    .frame(width: 36, alignment: .center)
                    .accessibilityHidden(true)
            }
            Divider()
            FPInfoRow(label: "体感温度",
                      value: "\(FPFormat.number(snapshot.feelsLike, digits: 0))°")
            FPInfoRow(label: "湿度", value: "\(snapshot.humidity)%")
            FPInfoRow(label: "风速",
                      value: "\(FPFormat.number(snapshot.windSpeed)) km/h")
            FPInfoRow(label: "更新于", value: ZKFormat.dateTime(snapshot.updatedAt))
            FPInfoRow(label: "数据来源", value: sourceText(snapshot))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .fpGlassCard()
        .accessibilityElement(children: .contain)
    }

    /// 来源如实标注：已合成写明参与模型与「仅温度、当前值主源」，
    /// 降级/开关关/旧缓存分别写明，不冒充多模型合成。
    private func sourceText(_ snapshot: WeatherSnapshot?) -> String {
        guard multiModelEnabled, let multi = snapshot?.multiModel,
              multi.enabled else {
            return "Open-Meteo（单源）"
        }
        if multi.isSynthesized {
            return "Open-Meteo 主源 + \(multi.modelsUsed.joined(separator: "/")) "
                + "等权中位数（仅温度，当前值为主源）"
        }
        return "Open-Meteo（单源，多模型未合成）"
    }

    /// 多模型合成段：开关 + 一致性/平均区间宽度 + 参与/缺失模型 +
    /// 逐时中位数与区间横滚 + 逐日最高中位数/区间与最低中位数。
    @ViewBuilder
    private func multiModelSection(_ snapshot: WeatherSnapshot?) -> some View {
        Section("多模型合成") {
            Toggle("多模型温度合成", isOn: $multiModelEnabled)
                .tint(ZK.primary)
                .onChange(of: multiModelEnabled) { _, _ in
                    Task { await onRefresh() }
                }
            if !multiModelEnabled {
                Text("已关闭：只显示 Open-Meteo 单源数据。")
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let multi = snapshot?.multiModel, multi.enabled {
                if let note = multi.degradedNote {
                    FPBanner(icon: "exclamationmark.triangle.fill", text: note)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                if multi.isSynthesized {
                    FPInfoRow(label: "参与模型",
                              value: multi.modelsUsed.joined(separator: "、"))
                    if !multi.modelsFailed.isEmpty {
                        FPInfoRow(label: "缺失模型",
                                  value: multi.modelsFailed.joined(separator: "、"))
                    }
                    if let avgWidth = multi.avgWidth,
                       let consistency = multi.consistencyText {
                        FPInfoRow(
                            label: "模型一致性",
                            value: "\(consistency)（平均区间宽度 "
                                + "\(FPFormat.number(avgWidth))°）")
                    }
                    if !multi.hourly.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: ZK.spacing) {
                                ForEach(multi.hourly) { hour in
                                    VStack(spacing: 6) {
                                        Text(hourLabel(hour.time))
                                            .font(ZK.fontCaption)
                                            .foregroundStyle(ZK.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text("\(FPFormat.number(hour.median, digits: 0))°")
                                            .font(ZK.fontSubBold)
                                            .foregroundStyle(ZK.textPrimary)
                                        Text("\(FPFormat.number(hour.low, digits: 0))–\(FPFormat.number(hour.high, digits: 0))°")
                                            .font(ZK.fontMicro)
                                            .foregroundStyle(ZK.textSecondary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                    }
                                    .frame(minWidth: 60)
                                    .padding(.vertical, 8)
                                    .padding(.horizontal, 10)
                                    .background(ZK.cardElevated,
                                                in: RoundedRectangle(cornerRadius: ZK.radiusSmall, style: .continuous))
                                    .accessibilityElement(children: .combine)
                                    .accessibilityLabel("\(hourLabel(hour.time)) 合成中位数 \(FPFormat.number(hour.median, digits: 0)) 度，模型区间 \(FPFormat.number(hour.low, digits: 0)) 到 \(FPFormat.number(hour.high, digits: 0)) 度，\(hour.modelCount) 个模型")
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    ForEach(multi.daily) { day in
                        if let maxMedian = day.maxMedian {
                            FPInfoRow(
                                label: dayLabel(day.date),
                                value: multiDayText(day, maxMedian: maxMedian))
                        }
                    }
                }
            } else {
                Text("暂无多模型合成数据，刷新天气后按 ECMWF/CMA/GFS/ICON 等权中位数合成温度。")
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 逐日合成文案：最高中位数（区间）· 最低中位数（§8.2 最低不给区间）。
    private func multiDayText(_ day: WeatherSnapshot.MultiModel.DayPoint,
                              maxMedian: Double) -> String {
        var text = "最高 \(FPFormat.number(maxMedian, digits: 0))°"
        if let low = day.maxLow, let high = day.maxHigh {
            text += "（\(FPFormat.number(low, digits: 0))–\(FPFormat.number(high, digits: 0))°）"
        }
        if let minMedian = day.minMedian {
            text += " · 最低 \(FPFormat.number(minMedian, digits: 0))°"
        }
        return text
    }

    @ViewBuilder
    private func dayRow(_ day: WeatherSnapshot.DayPoint,
                        weekMin: Double, weekMax: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(dayLabel(day.date))
                    .font(ZK.fontSubBold)
                    .foregroundStyle(ZK.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(2)
                Label(WeatherText.text(code: day.weatherCode),
                      systemImage: WeatherText.symbol(code: day.weatherCode))
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                Text("\(FPFormat.number(day.minTemp, digits: 0))° – \(FPFormat.number(day.maxTemp, digits: 0))°")
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: true, vertical: true)
            }
            FPTempRangeBar(minTemp: day.minTemp, maxTemp: day.maxTemp,
                           weekMin: weekMin, weekMax: weekMax)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(dayLabel(day.date)) \(WeatherText.text(code: day.weatherCode))，\(FPFormat.number(day.minTemp, digits: 0)) 到 \(FPFormat.number(day.maxTemp, digits: 0)) 度")
    }

    /// 逐小时时间可能是 ISO 串（2026-12-30T14:00）或已格式化文本，兼容两者。
    private func hourLabel(_ raw: String) -> String {
        if let tIndex = raw.firstIndex(of: "T") {
            let tail = raw[raw.index(after: tIndex)...]
            return String(tail.prefix(5))
        }
        return raw
    }

    /// 每日日期可能是 yyyy-MM-dd，解析成功显示中文日期星期，否则原样呈现。
    private func dayLabel(_ raw: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "zh_CN")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: raw) else { return raw }
        return ZKFormat.date(date)
    }
}

/// 近 7 日温度区间条：相对全周最低/最高定位，不截断文字信息。
private struct FPTempRangeBar: View {
    let minTemp: Double
    let maxTemp: Double
    let weekMin: Double
    let weekMax: Double

    var body: some View {
        GeometryReader { geo in
            let span = max(weekMax - weekMin, 1)
            let start = min(max((minTemp - weekMin) / span, 0), 1)
            let end = min(max((maxTemp - weekMin) / span, start), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ZK.separator)
                Capsule()
                    .fill(ZK.primary)
                    .frame(width: max(geo.size.width * (end - start), 6))
                    .offset(x: geo.size.width * start)
            }
        }
        .frame(height: 6)
    }
}

// MARK: - 电费（照明 / 空调，只读）

/// 原生 Form：手动记录、粘贴绑定链接、跳微信官方充值。
/// 守只读边界：知课只显示余额/度数，不下单、不代付、不碰支付密码。
struct ElectricityView: View {
    let records: [ElectricityRecord]
    let onSaveManual: (String, Double, String) -> Void
    let onBindLink: (String, String) -> Void
    let onOpenOfficial: (String) -> Void

    @State private var lightingValue = ""
    @State private var lightingRoom = ""
    @State private var lightingLink = ""
    @State private var airconValue = ""
    @State private var airconRoom = ""
    @State private var airconLink = ""
    @State private var feedback: String?
    @State private var feedbackIsError = false

    var body: some View {
        Form {
            Section {
                FPBanner(
                    icon: "bolt.fill",
                    text: "知课只读显示照明余额与空调剩余度数；充值一律跳微信官方完成，知课不下单、不代付、不碰支付密码。"
                )
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            if let feedback {
                Section {
                    FPBanner(
                        icon: feedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                        text: feedback,
                        tint: feedbackIsError ? ZK.danger : ZK.success
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }

            electricitySections(
                kind: "lighting", title: "照明电费", icon: "lightbulb.fill",
                valueText: $lightingValue, roomText: $lightingRoom,
                linkText: $lightingLink
            )
            electricitySections(
                kind: "aircon", title: "空调电费", icon: "snowflake",
                valueText: $airconValue, roomText: $airconRoom,
                linkText: $airconLink
            )
        }
        .listSectionSpacing(.compact)
        .environment(\.defaultMinListRowHeight, 40)
        .scrollContentBackground(.hidden)
        .background(ZK.background)
        .navigationTitle("电费")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func electricitySections(
        kind: String, title: String, icon: String,
        valueText: Binding<String>, roomText: Binding<String>,
        linkText: Binding<String>
    ) -> some View {
        let record = records.first { $0.kind == kind }
        let fallback = ElectricityRecord(kind: kind)
        let unit = record?.unit ?? fallback.unit
        let threshold = record?.threshold ?? fallback.threshold

        Section(title) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(ZK.primary)
                    .frame(width: 22, alignment: .center)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    if let value = record?.value {
                        Text("\(FPFormat.number(value, digits: kind == "lighting" ? 2 : 1)) \(unit)")
                            .font(ZK.fontCardTitle)
                            .foregroundStyle(record?.isLow == true ? ZK.danger : ZK.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } else {
                        Text("暂无记录")
                            .font(ZK.fontCardTitle)
                            .foregroundStyle(ZK.textSecondary)
                    }
                    if let room = record?.roomText, !room.isEmpty {
                        Text(room)
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(record.map { record in
                        var parts = ["来源：\(record.source)"]
                        if let updatedAt = record.updatedAt {
                            parts.append("更新于 \(ZKFormat.dateTime(updatedAt))")
                        }
                        return parts.joined(separator: " · ")
                    } ?? "可手动记录，或粘贴绑定链接后只读刷新。")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if record?.isLow == true {
                    FPBadge(text: "低于低线", tint: ZK.danger)
                        .fixedSize()
                }
            }
            .padding(.vertical, 2)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            if record?.isLow == true {
                Label("已低于低线 \(FPFormat.number(threshold, digits: 0)) \(unit)，建议尽快到微信官方充值。",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.danger)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                FPInfoRow(label: "低线提醒",
                          value: "低于 \(FPFormat.number(threshold, digits: 0)) \(unit) 时提示")
            }

            Button {
                onOpenOfficial(kind)
            } label: {
                Label("去微信官方充值", systemImage: "arrow.up.forward.app.fill")
            }
        }

        Section("\(title) · 手动记录") {
            TextField(kind == "lighting" ? "余额（元）" : "剩余度数（度）",
                      text: valueText)
                .keyboardType(.decimalPad)
                .accessibilityLabel("\(title)手动记录数值")
            TextField("房间（可选）", text: roomText)
                .accessibilityLabel("\(title)房间")
            Button {
                saveManual(kind: kind, title: title,
                           valueText: valueText, roomText: roomText)
            } label: {
                Label("保存手动记录", systemImage: "square.and.pencil")
            }
        }

        Section {
            SecureField("粘贴缴费页链接", text: linkText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("\(title)绑定链接")
            Button {
                bindLink(kind: kind, title: title, linkText: linkText)
            } label: {
                Label("绑定链接并只读刷新", systemImage: "link")
            }
        } header: {
            Text("\(title) · 粘贴绑定")
        } footer: {
            Text(kind == "aircon"
                 ? "空调缴费入口在微信公众号 i湖工：在微信内打开缴费页后复制链接粘贴到这里。绑定链接只保存在本机安全存储中，失效后需重新粘贴；微信登录只能在微信内完成，知课无法替你登录。"
                 : "在微信内打开照明缴费页后复制链接粘贴到这里。绑定链接只保存在本机安全存储中，失效后需重新粘贴；微信登录只能在微信内完成，知课无法替你登录。")
        }
    }

    private func saveManual(kind: String, title: String,
                            valueText: Binding<String>, roomText: Binding<String>) {
        let normalized = valueText.wrappedValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value >= 0 else {
            feedback = "\(title)：请输入有效的非负数值后再保存。"
            feedbackIsError = true
            return
        }
        onSaveManual(kind, value,
                     roomText.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines))
        valueText.wrappedValue = ""
        feedback = "已保存\(title)手动记录。"
        feedbackIsError = false
    }

    private func bindLink(kind: String, title: String, linkText: Binding<String>) {
        let link = linkText.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard link.lowercased().hasPrefix("http://") || link.lowercased().hasPrefix("https://") else {
            feedback = "\(title)：请粘贴完整的缴费页链接（以 http:// 或 https:// 开头）。"
            feedbackIsError = true
            return
        }
        onBindLink(kind, link)
        // 链接含登录态参数，提交后立即清空输入框、不在本页留存。
        linkText.wrappedValue = ""
        feedback = "已提交\(title)绑定链接，将只读刷新；若链接已失效，请在微信内重新打开缴费页后再次粘贴。"
        feedbackIsError = false
    }
}

// MARK: - 乐校通

/// 如实说明：设备码是普通链接二维码，外部打开无法免扫直达，
/// 每次使用都要扫码进官方小程序；知课不碰账号、余额、蓝牙与支付。
struct LexiaotongView: View {
    let onOpenWeChatScan: () -> Void
    let onOpenAlipayScan: () -> Void
    let onOpenOfficialApp: () -> Void
    /// 从「乐校通付款码」入口进入时付款码分区置顶并改标题，
    /// 普通乐校通入口付款码分区在扫码分区之后。
    var focusPayment: Bool = false

    var body: some View {
        List {
            Section {
                FPBanner(
                    icon: "qrcode.viewfinder",
                    text: "乐校通设备码是普通链接二维码，从外部打开只能跳到微信或支付宝，无法免扫直达设备页。每次使用都需要扫一扫扫描设备码，在官方小程序内完成操作，知课不承诺免扫。"
                )
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            if focusPayment {
                LexiaotongPaymentSection(
                    onOpenWeChatScan: onOpenWeChatScan,
                    onOpenAlipayScan: onOpenAlipayScan,
                    onOpenOfficialApp: onOpenOfficialApp)
            }

            Section("扫码使用") {
                Button(action: onOpenWeChatScan) {
                    Label("微信扫一扫", systemImage: "qrcode.viewfinder")
                }
                Button(action: onOpenAlipayScan) {
                    Label("支付宝扫一扫", systemImage: "qrcode.viewfinder")
                }
                Button(action: onOpenOfficialApp) {
                    Label("打开乐校通官方 App", systemImage: "arrow.up.forward.app.fill")
                }
            }

            if !focusPayment {
                LexiaotongPaymentSection(
                    onOpenWeChatScan: onOpenWeChatScan,
                    onOpenAlipayScan: onOpenAlipayScan,
                    onOpenOfficialApp: onOpenOfficialApp)
            }

            Section("使用步骤") {
                stepRow(number: 1, text: "点按上方「微信扫一扫」或「支付宝扫一扫」。")
                stepRow(number: 2, text: "扫描设备上的乐校通二维码，进入官方小程序。")
                stepRow(number: 3, text: "在官方小程序内完成后续操作；下次使用仍需重新扫码。")
            }

            Section {
                Label {
                    Text("知课不保存乐校通账号，不读取余额，不连接蓝牙，不参与支付。若未安装对应 App 或扫码失败，请在乐校通官方 App 或小程序内重试，知课无法代为操作设备。")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(ZK.textSecondary)
                }
            }
        }
        .fpListStyle()
        .navigationTitle(focusPayment ? "乐校通付款码" : "乐校通")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func stepRow(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(ZK.fontCaptionBold)
                .foregroundStyle(Color.white)
                .frame(width: 22, height: 22)
                .background(ZK.primary, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("第 \(number) 步：\(text)")
    }
}

// MARK: - 学习通

/// 原生 List 按 kind 分组 + Menu 筛选 + Toggle 忽略 + sheet 手动签到确认。
/// 边界：只读查看；不自动答题、不代签、不刷课/刷视频/刷任务点。
/// 签到只能由本人手动完成，手势/签到码/验证码不自动填充。
struct ChaoxingView: View {
    let items: [ChaoxingItem]
    let bound: Bool
    let message: String?
    let onBind: () -> Void
    let onRefresh: () async -> Void
    let onToggleIgnore: (String) -> Void
    let onManualSign: (ChaoxingItem) -> Void

    @State private var filter = 0 // 0 全部 / 1 未忽略 / 2 已忽略
    @State private var pendingSignItem: ChaoxingItem?

    private var visibleItems: [ChaoxingItem] {
        switch filter {
        case 1: return items.filter { !$0.ignored }
        case 2: return items.filter(\.ignored)
        default: return items
        }
    }

    /// 分组顺序固定：签到最靠前，其余按作业/考试/通知/课件，未知 kind 殿后。
    private var groups: [(kind: String, items: [ChaoxingItem])] {
        let order = ["签到", "作业", "考试", "通知", "课件"]
        let grouped = Dictionary(grouping: visibleItems, by: \.kind)
        let known = order.compactMap { kind -> (kind: String, items: [ChaoxingItem])? in
            guard let list = grouped[kind], !list.isEmpty else { return nil }
            return (kind, sorted(list))
        }
        let unknown = grouped.keys
            .filter { !order.contains($0) }
            .sorted()
            .map { (kind: $0, items: sorted(grouped[$0] ?? [])) }
        return known + unknown
    }

    private func sorted(_ list: [ChaoxingItem]) -> [ChaoxingItem] {
        list.sorted { lhs, rhs in
            if lhs.ignored != rhs.ignored { return !lhs.ignored }
            switch (lhs.deadline, rhs.deadline) {
            case let (left?, right?): return left < right
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.title < rhs.title
            }
        }
    }

    private var filterTitle: String {
        switch filter {
        case 1: return "未忽略"
        case 2: return "已忽略"
        default: return "全部"
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(bound ? "已绑定学习通（只读同步）" : "尚未绑定学习通",
                          systemImage: bound ? "checkmark.circle.fill" : "link.badge.plus")
                        .font(ZK.fontSubBold)
                        .foregroundStyle(bound ? ZK.success : ZK.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("作业、考试、通知、课件只读查看；忽略的条目不再提醒。")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if bound {
                        FPSecondaryButton(title: "刷新学习通", icon: "arrow.clockwise") {
                            Task { await onRefresh() }
                        }
                    } else {
                        FPPrimaryButton(title: "绑定学习通", icon: "link") {
                            onBind()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .fpGlassCard()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            if let message, !message.isEmpty {
                Section {
                    FPBanner(icon: "exclamationmark.triangle.fill", text: message)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }

            Section {
                Label {
                    Text("知课不自动答题、不代签、不刷课、不刷视频或任务点。签到只能由你本人手动完成：位置签到使用手机真实定位，手势、签到码与验证码由你本人输入，知课不自动填充；人脸签到需到学习通内完成。")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(ZK.textSecondary)
                }
            }

            if bound && !items.isEmpty {
                Section {
                    Menu {
                        Picker("筛选", selection: $filter) {
                            Text("全部").tag(0)
                            Text("未忽略").tag(1)
                            Text("已忽略").tag(2)
                        }
                    } label: {
                        Label("筛选：\(filterTitle)", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityLabel("条目筛选，当前\(filterTitle)")
                }
            }

            if groups.isEmpty {
                Section {
                    FPEmptyCard(
                        icon: "books.vertical",
                        title: bound ? "暂无学习通条目" : "绑定后查看学习通条目",
                        subtitle: bound
                            ? (items.isEmpty
                               ? "可下拉刷新重新同步作业、考试、通知与课件。"
                               : "该筛选下暂无条目，可切换到「全部」查看。")
                            : "绑定学习通后，这里按签到、作业、考试、通知、课件分组只读展示。"
                    )
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            } else {
                ForEach(groups, id: \.kind) { group in
                    Section("\(group.kind) · \(group.items.count) 条") {
                        ForEach(group.items) { item in
                            itemRow(item)
                        }
                    }
                }
            }
        }
        .fpListStyle()
        .refreshable {
            if bound { await onRefresh() }
        }
        .sheet(item: $pendingSignItem) { item in
            signSheet(item)
        }
        .navigationTitle("学习通")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func icon(for kind: String) -> String {
        switch kind {
        case "签到": return "hand.tap.fill"
        case "作业": return "pencil.and.list.clipboard"
        case "考试": return "doc.text.fill"
        case "通知": return "bell.fill"
        case "课件": return "folder.fill"
        default: return "books.vertical.fill"
        }
    }

    @ViewBuilder
    private func itemRow(_ item: ChaoxingItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon(for: item.kind))
                    .foregroundStyle(item.ignored ? ZK.textSecondary : ZK.primary)
                    .frame(width: 22, alignment: .center)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    if !item.courseName.isEmpty {
                        Text(item.courseName)
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(item.title)
                        .font(ZK.fontSubBold)
                        .foregroundStyle(item.ignored ? ZK.textSecondary : ZK.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6) {
                        if item.kind == "签到", !item.signKind.isEmpty {
                            FPBadge(text: "\(item.signKind)签到")
                        }
                        if !item.status.isEmpty {
                            FPBadge(text: item.status, tint: ZK.textSecondary)
                        }
                        if item.ignored {
                            FPBadge(text: "已忽略", tint: ZK.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let deadline = item.deadline {
                        Text(deadlineText(deadline))
                            .font(ZK.fontCaption)
                            .foregroundStyle(deadline < Date() && !item.ignored
                                             ? ZK.danger : ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Toggle(isOn: Binding(
                get: { item.ignored },
                set: { _ in onToggleIgnore(item.id) }
            )) {
                Text("忽略提醒")
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textPrimary)
            }
            .tint(ZK.primary)
            .accessibilityLabel("忽略提醒：\(item.title)")

            if item.kind == "签到" {
                Button {
                    pendingSignItem = item
                } label: {
                    Label(item.signKind == "人脸" ? "手动签到（人脸需到学习通）" : "手动签到",
                          systemImage: "hand.tap.fill")
                        .font(ZK.fontSubBold)
                        .foregroundStyle(ZK.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .buttonStyle(.plain)
                .accessibilityHint("打开确认页后由你本人完成签到")
            }
        }
        .padding(.vertical, 2)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    private func deadlineText(_ deadline: Date) -> String {
        let base = "截止 \(ZKFormat.dateTime(deadline))"
        return deadline < Date() ? "\(base) · 已截止" : base
    }

    /// 手动签到确认 sheet：明确本人操作与各类型口径，确认后才回调接线层。
    @ViewBuilder
    private func signSheet(_ item: ChaoxingItem) -> some View {
        NavigationStack {
            List {
                Section("签到活动") {
                    FPInfoRow(label: "课程",
                              value: item.courseName.isEmpty ? "--" : item.courseName)
                    FPInfoRow(label: "活动", value: item.title)
                    if !item.signKind.isEmpty {
                        FPInfoRow(label: "类型", value: "\(item.signKind)签到")
                    }
                    if let deadline = item.deadline {
                        FPInfoRow(label: "截止", value: ZKFormat.dateTime(deadline))
                    }
                }
                Section {
                    Label {
                        Text(signGuidance(item))
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "hand.raised.fill")
                            .foregroundStyle(ZK.textSecondary)
                    }
                }
                Section {
                    Button {
                        pendingSignItem = nil
                        onManualSign(item)
                    } label: {
                        Label("确认，由我本人手动签到", systemImage: "hand.tap.fill")
                    }
                    Button(role: .cancel) {
                        pendingSignItem = nil
                    } label: {
                        Text("取消")
                    }
                }
            }
            .fpListStyle()
            .navigationTitle("手动签到")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { pendingSignItem = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func signGuidance(_ item: ChaoxingItem) -> String {
        switch item.signKind {
        case "位置":
            return "位置签到只使用手机真实定位，不使用虚假坐标，也不能在地图上选点。"
        case "二维码":
            return "二维码签到需由你本人扫描教师出示的二维码。"
        case "拍照":
            return "拍照签到需由你本人现场拍照上传。"
        case "手势":
            return "手势图案由你本人输入，知课不会读取或自动填充。"
        case "签到码":
            return "签到码由你本人输入，知课不会读取或自动填充。"
        case "验证码":
            return "验证码由你本人输入，知课不会自动填充。"
        case "人脸":
            return "人脸签到需跳转到学习通内完成，知课只做提醒与跳转。"
        default:
            return "签到由你本人手动完成，知课不代签、不自动签到。"
        }
    }
}
