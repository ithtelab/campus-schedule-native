import SwiftUI

fileprivate typealias TermPlan = NewTermPlan<DemoPeriod>

extension PreviewStore {
    fileprivate var periodSources: [TermPlan.Source] {
        terms.compactMap { term in
            guard let content = termContents[term.id], content.role == activeRole else { return nil }
            return .init(term: term, role: content.role, periods: content.periods)
        }
    }

    func newTermPlan(suggestedDay: Date? = nil) -> NewTermPlan<DemoPeriod>? {
        let sources = periodSources
        guard let current = sources.first(where: { $0.id == activeTermID }) else { return nil }
        return TermPlan(current: current, terms: sources.map(\.term), suggestedDay: suggestedDay)
    }
}

/// 学期列表：切换、新建、重命名、删除。
struct TermListView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: TermSummary?
    @State private var renameText = ""
    private struct Removal {
        let term: TermSummary
        let original: PreviewStore.TermContent
        let lastOfRole: Bool
    }
    @State private var pendingDeletion: Removal?
    @State private var deletionIssue: String?
    @State private var newTermPlan: TermPlan?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.terms) { term in
                        Button {
                            guard store.terms.contains(term) else { return }
                            store.selectTerm(term.id, now: store.now)
                            if store.activeTermID == term.id { dismiss() }
                        } label: {
                            row(term)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(term.id == store.activeTermID ? .isSelected : [])
                        .accessibilityIdentifier("term.\(term.id)")
                        .swipeActions(edge: .trailing) {
                            if store.allTerms.count > 1 && !store.storageReadOnly {
                                Button("删除", systemImage: "trash", role: .destructive) {
                                    if let content = store.termContents[term.id] {
                                        pendingDeletion = Removal(term: term, original: content, lastOfRole: store.terms.count == 1)
                                    }
                                }
                            }
                            Button("重命名", systemImage: "pencil") {
                                renameText = term.name
                                renaming = term
                            }
                            .disabled(store.storageReadOnly)
                        }
                    }
                } header: {
                    Text("\(store.activeRole.title) · 全部学期")
                } footer: {
                    Text(store.hasBothRoles ? "这里只显示当前身份的学期。两份课表分别按日期安排提醒。左滑移除最后一个学期时，也会移除这个身份。" : "轻点切换查看课表。课程提醒和组件按学期日期自动选择课表。")
                }
            }
            .navigationTitle("学期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("新建", systemImage: "plus") {
                        newTermPlan = store.newTermPlan()
                    }
                    .disabled(store.storageReadOnly)
                }
            }
            .alert("重命名学期", isPresented: .init(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            ), presenting: renaming) { term in
                TextField("学期名称", text: $renameText)
                Button("保存") {
                    if store.terms.contains(term) { store.renameTerm(term.id, to: renameText) }
                    renaming = nil
                }
                .disabled(store.storageReadOnly || !store.terms.contains(term)
                          || renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("取消", role: .cancel) { renaming = nil }
            }
            .alert("删除这个学期？", isPresented: .init(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ), presenting: pendingDeletion) { intent in
                Button("删除", role: .destructive) {
                    guard store.activeRole == intent.original.role, store.termContents[intent.term.id] == intent.original,
                          store.allTerms.count > 1, (store.terms.count == 1) == intent.lastOfRole else {
                        deletionIssue = "学期内容已变化，请重新核对后再删除。"
                        return
                    }
                    if !store.deleteTerm(intent.term.id, now: store.now) {
                        deletionIssue = store.errorMessage ?? "原学期已保留。"
                    }
                    pendingDeletion = nil
                }
                Button("取消", role: .cancel) { pendingDeletion = nil }
            } message: { intent in
                let extra = intent.lastOfRole ? "这是「\(intent.original.role.title)」的最后一个学期。删除后将移除这个身份并返回另一份课表。" : ""
                Text("\(extra)将删除「\(intent.term.name)」的课程、作息、调停课、考试、待办和备课记录。删除前会备份，可在「设置 → 数据与同步 → 备份记录与学期恢复」中恢复。")
            }
            .alert("未能删除学期", isPresented: .init(get: { deletionIssue != nil }, set: { if !$0 { deletionIssue = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: { Text(deletionIssue ?? "") }
            .sheet(item: $newTermPlan) { plan in NewTermView(plan: plan) }
        }
    }

    private func row(_ term: TermSummary) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(term.name).foregroundStyle(.primary)
                Text(dateRange(term)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if term.id == store.activeTermID {
                Image(systemName: "checkmark").foregroundStyle(DesignSystem.accent)
            }
        }
        .contentShape(Rectangle())
    }

    private func dateRange(_ term: TermSummary) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.calendar = ScheduleRules.calendar
        formatter.timeZone = ScheduleRules.calendar.timeZone
        formatter.dateFormat = "yyyy.MM.dd"
        return "\(formatter.string(from: term.startDate)) – \(formatter.string(from: term.endDate)) · \(term.totalWeeks) 周"
    }

}

struct NewTermView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var plan: TermPlan
    @State private var newTermID: String?
    @State private var importCourses = false
    @State private var addCourse = false
    @State private var message: String?

    init(plan: NewTermPlan<DemoPeriod>) {
        _plan = State(initialValue: plan)
    }

    private var isMonday: Bool { ScheduleRules.calendar.component(.weekday, from: plan.start) == 2 }
    private var hasName: Bool { !plan.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var periods: [DemoPeriod] { plan.source?.periods ?? PreviewStore.defaultPeriods }
    private var sources: [TermPlan.Source] { store.activeRole == plan.role ? store.periodSources : [] }
    private var accessIssue: String? {
        if store.storageReadOnly || store.pendingCloudConflict != nil {
            return store.storageIssue ?? "请先在「数据与同步」里核对课表。"
        }
        return nil
    }

    private var creationIssue: String? {
        accessIssue ?? plan.issue(currentID: store.activeTermID, currentRole: store.activeRole, sources: sources)
    }

    /// 导入页面使用当前学期。同步、恢复或切换身份后，不能改写新的当前学期。
    private var destination: TermSummary? {
        guard let newTermID, store.activeTermID == newTermID, store.activeRole == plan.role,
              accessIssue == nil else { return nil }
        return store.terms.first { $0.id == newTermID }
    }

    var body: some View {
        NavigationStack {
            Form {
                if newTermID == nil {
                    setup
                } else if let destination {
                    nextSteps(for: destination)
                } else {
                    Section { destinationNotice }
                }
                if let message { Section { Text(message).font(.footnote).foregroundStyle(.secondary) } }
            }
            .navigationTitle(newTermID == nil ? "新建学期" : "学期已创建")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if newTermID == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if newTermID != nil { Button("完成") { dismiss() } }
                    else { Button("创建") { create() }.disabled(!isMonday || !hasName || creationIssue != nil) }
                }
            }
            .sheet(isPresented: $importCourses) {
                if destination != nil { ImportView() }
                else { unavailableDestination }
            }
            .sheet(isPresented: $addCourse) {
                if let destination {
                    CourseEditorView(targetTermID: destination.id, suggestedDay: plan.courseDay(in: destination))
                } else { unavailableDestination }
            }
        }
        .tint(DesignSystem.toolbarTint)
        .environment(\.calendar, ScheduleRules.calendar)
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
    }

    @ViewBuilder
    private var setup: some View {
        if let creationIssue {
            Section { Label(creationIssue, systemImage: "exclamationmark.circle") }
        }
        Section("学期信息 · \(plan.role.title)") {
            TextField("学期名称", text: $plan.name)
            if !hasName { Text("请填写学期名称。").font(.footnote) }
            else if sources.contains(where: { $0.term.name == plan.name.trimmingCharacters(in: .whitespacesAndNewlines) }) {
                Text("已有同名学期，建议在名称里加上年份或季节。").font(.footnote)
            }
            DatePicker("第一周周一", selection: $plan.start, displayedComponents: .date)
                .accessibilityIdentifier("new-term.start")
            if !isMonday {
                Button("改为所选日期的周一", systemImage: "calendar.badge.exclamationmark") {
                    plan.start = TermSelection.firstMonday(containing: plan.start)
                }
            }
        }
        Section {
            sourceMenu
            Stepper("教学周数 · \(plan.weeks) 周", value: $plan.weeks, in: 1...53)
                .accessibilityIdentifier("new-term.weeks")
            if isMonday, store.activeRole == plan.role {
                TermDatePreview(term: plan.preview, otherTerms: store.terms)
                    .accessibilityIdentifier("new-term.range")
                if let day = plan.suggestedDay, plan.courseDay(in: plan.preview) == nil {
                    Label("所选的 \(ScheduleRules.lessonDay(day, includeYear: true)) 不在本学期内，添加课程时将不预填这一天。",
                          systemImage: "calendar.badge.exclamationmark")
                        .font(.footnote)
                }
            }
            if let first = periods.first, let last = periods.last {
                DisclosureGroup {
                    ForEach(periods) { period in
                        LabeledContent("第 \(period.id) 节", value: "\(period.start) – \(period.end)")
                            .font(.subheadline.monospacedDigit())
                    }
                } label: {
                    Text("每天 \(periods.count) 节 · \(first.start) – \(last.end)")
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("new-term.periods")
            }
        } header: {
            Text("作息与周数")
        } footer: {
            Text("选择学期后会带入作息和周数，周数可再调整。新学期从空课表开始，课程、调停课、考试、待办和备课记录都留在原学期。")
        }
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(sources) { source in
                let day = ScheduleRules.lessonDay(source.term.startDate, includeYear: true, includeWeekday: false)
                let title = "\(source.term.name) · \(day) · \(source.term.totalWeeks) 周 · \(source.periods.count) 节"
                Button {
                    plan.use(source)
                    message = nil
                } label: {
                    if source == plan.source { Label(title, systemImage: "checkmark") }
                    else { Text(title) }
                }
                .accessibilityIdentifier("new-term.source.\(source.id)")
            }
            Divider()
            Button {
                plan.use(nil)
                message = nil
            } label: {
                if plan.source == nil { Label("默认作息 · 20 周", systemImage: "checkmark") }
                else { Text("默认作息 · 20 周") }
            }
            .accessibilityIdentifier("new-term.default")
        } label: {
            HStack {
                Text(plan.source.map { "沿用「\($0.term.name)」" } ?? "使用默认作息")
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.footnote).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("选择作息与周数来源")
        .accessibilityValue(plan.source?.term.name ?? "默认作息")
        .accessibilityIdentifier("new-term.source")
    }

    @ViewBuilder
    private func nextSteps(for term: TermSummary) -> some View {
        @Bindable var settings = store
        Section {
            Button(plan.role == .teacher ? "导入授课模板" : "导入课表", systemImage: "square.and.arrow.down") {
                if destination?.id == term.id { importCourses = true }
            }
            .accessibilityIdentifier("new-term.import")
            Button(plan.role == .teacher ? "手动添加授课" : "手动添加", systemImage: "plus") {
                if destination?.id == term.id { addCourse = true }
            }
            .accessibilityIdentifier("new-term.add-course")
        } header: {
            Text("加入课程 · \(term.name)")
        } footer: {
            TermDatePreview(term: term, otherTerms: store.terms)
        }
        Section {
            Toggle("所有学期的上课提醒", isOn: $settings.reminderPreview)
                .tint(DesignSystem.switchTint)
                .accessibilityIdentifier("new-term.reminders")
                .disabled(store.storageReadOnly)
        } header: {
            Text("提醒与组件")
        } footer: {
            VStack(alignment: .leading, spacing: 10) {
                if settings.reminderPreview || settings.endReminder {
                    NotificationPermissionPrompt()
                }
                Text("长按桌面进入编辑，搜索「课间册」即可添加组件。")
            }
        }
    }

    private var destinationNotice: some View {
        Label(accessIssue ?? "当前学期已变化，请回到学期列表核对后再添加课程。", systemImage: "exclamationmark.circle")
    }

    private var unavailableDestination: some View {
        VStack(spacing: 16) {
            destinationNotice
            Button("关闭") {
                importCourses = false
                addCourse = false
            }
            .buttonStyle(.bordered)
        }
        .padding()
    }

    private func create() {
        guard newTermID == nil, hasName, isMonday, creationIssue == nil else { return }
        let id = store.addTerm(name: plan.name, start: plan.start, totalWeeks: plan.weeks,
                               reusePeriods: plan.source != nil, select: true, periodSourceID: plan.source?.id)
        guard id != plan.originID, store.activeTermID == id else {
            message = store.errorMessage ?? "未能新建学期，请稍后重试。"
            return
        }
        message = nil
        newTermID = id
    }
}
