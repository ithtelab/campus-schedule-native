import SwiftUI

/// Keep edits local until the user chooses how to add courses. The semester may have
/// changed while we were looking at the clock editor (for example, via iCloud).
struct FirstRunCalibration: View {
    private var teaching: Bool { draft.content.role == .teacher }
    let preferredAction: FirstRunView.Action?
    let onAction: (FirstRunView.Action) -> Void

    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draft: PreviewStore.CalendarDraft
    @State private var suggestedDay: Date?
    private var sourceID: String { draft.id }
    private var original: PreviewStore.TermContent { draft.content }
    @State private var start: Date
    @State private var weeks: Int
    @State private var clock: PeriodDraft<DemoPeriod>
    private var periods: [DemoPeriod] { clock.periods }
    @State private var openedImport = false
    @State private var issue: String?

    init(draft: PreviewStore.CalendarDraft, route: FirstRunRoute, onAction: @escaping (FirstRunView.Action) -> Void) {
        self.preferredAction = route.preferredAction
        self.onAction = onAction
        _draft = State(initialValue: draft)
        _suggestedDay = State(initialValue: route.suggestedDay)
        let term = draft.content
        _start = State(initialValue: term.canCalibrateInIntroduction
                       ? TermSelection.firstMonday(containing: term.startDate) : term.startDate)
        _weeks = State(initialValue: term.totalWeeks)
        _clock = State(initialValue: PeriodDraft(term.periods))
    }

    private var hasRecords: Bool { !original.canCalibrateInIntroduction }

    private var datePreview: some View {
        TermDatePreview(term: .init(id: sourceID, name: original.name, startDate: start, totalWeeks: weeks),
                        otherTerms: store.terms(for: original.role))
            .accessibilityIdentifier("firstRun.termRange")
    }

    private var week: Int { ScheduleRules.week(on: store.now, semesterStart: start) }

    private var weekLabel: String {
        if week < 1 { return "还没开学" }
        if week > weeks { return "学期已结束" }
        return "第 \(week) 周"
    }

    private var todayLabel: String {
        let calendar = ScheduleRules.calendar
        let date = store.now
        let day = "\(calendar.component(.month, from: date)) 月 \(calendar.component(.day, from: date)) 日"
        if week < 1 {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: start).day ?? 0
            return "今天 \(day) · 距开学还有 \(days) 天"
        }
        if week > weeks { return "今天 \(day) · 可重新选择第一周" }
        return "今天 \(day) · 本周是" + (week.isMultiple(of: 2) ? "双周" : "单周")
    }

    private var selectedWeek: Binding<Int> {
        Binding {
            min(weeks, max(1, week))
        } set: { value in
            start = TermSelection.firstMonday(containing: store.now, inWeek: value)
            issue = nil
        }
    }

    private var firstMonday: Binding<Date> {
        Binding(get: { start }, set: {
            start = TermSelection.firstMonday(containing: $0)
            issue = nil
        })
    }

    private var periodCount: Binding<Int> {
        Binding {
            periods.count
        } set: { count in
            guard clock.resize(to: count) else {
                issue = "今天放不下更多节次了，请先把最后一节的时间往前调。"
                return
            }
            issue = nil
        }
    }

    private var validation: String? {
        if let problem = store.draftIssue(draft) { return problem }
        if let suggestedDay, !(1...weeks).contains(ScheduleRules.week(on: suggestedDay, semesterStart: start)) {
            return "选中的上课日不在这个学期内。请重新选一天，或调整开学日和周数。"
        }
        guard !hasRecords else { return nil }
        if let index = periods.indices.first(where: { PeriodTimeRow.error(at: $0, in: periods) != nil }) {
            return "第 \(index + 1) 节时间有误，请点「每节课的时间」调整。"
        }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if hasRecords {
                    existingTerm
                } else {
                    academicWeek
                    schoolDay
                }
                if let day = Binding($suggestedDay) {
                    DatePicker("这次上课的日期", selection: day, displayedComponents: .date)
                        .accessibilityIdentifier("firstRun.courseDay")
                        .padding(16).background(DesignSystem.inkCard, in: .rect(cornerRadius: 20))
                }
                if let problem = validation ?? issue {
                    Label(problem, systemImage: "exclamationmark.circle")
                        .foregroundStyle(DesignSystem.inkTitle)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("firstRun.issue")
                }
                VStack(spacing: 10) {
                    if preferredAction != .addManually {
                        let title = preferredAction == .importSchedule ? "确认并导入" : (teaching ? "导入授课模板" : "导入课表")
                        action(title, primary: true) { proceed(.importSchedule) }
                            .accessibilityIdentifier("firstRun.import")
                    }
                    if preferredAction != .importSchedule {
                        let title = preferredAction == .addManually ? "确认并手动添加" : (teaching ? "手动添加授课" : "手动添加")
                        action(title, primary: preferredAction == .addManually) { proceed(.addManually) }
                            .accessibilityIdentifier("firstRun.manual")
                    }
                }
                .disabled(validation != nil)
                .opacity(validation == nil ? 1 : 0.55)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: 530)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(DesignSystem.inkTitle)
        .onChange(of: store.termContents[sourceID]) { _, term in
            acceptImportExpansion(from: term)
        }
    }

    /// Import may confirm extra periods or weeks before writing courses.
    /// Cancelling that import must retain the calendar the user just saved.
    private func acceptImportExpansion(from term: PreviewStore.TermContent?) {
        guard openedImport, !hasRecords, sourceID == store.activeTermID, let term,
              start == original.startDate, weeks == original.totalWeeks, periods == original.periods,
              term.periods.count > periods.count || term.totalWeeks > weeks,
              term.totalWeeks >= weeks, term.periods.starts(with: periods) else { return }
        var extended = original
        extended.periods = term.periods
        extended.totalWeeks = term.totalWeeks
        guard extended == term else { return }
        draft.content = term
        weeks = term.totalWeeks
        clock.acceptExpansion(term.periods)
        issue = nil
    }

    private var existingTerm: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(original.name).font(.title2.bold())
            Text("\(weekLabel) · 共 \(weeks) 周")
            datePreview
            Text("每天 \(periods.count) 节 · \(timeRange)")
                .monospacedDigit()
            Divider()
            Text("这里沿用已有的学期安排。如需调整，请到「设置 → 课表管理 → 学期与作息」。")
                .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 23, style: .continuous))
    }

    private var academicWeek: some View {
        VStack(alignment: .leading, spacing: 12) {
            if draft.targetTermID != nil || (!draft.creating && store.terms(for: original.role).count > 1) {
                Text("正在确认「\(original.name)」")
                    .font(.subheadline.weight(.medium)).foregroundStyle(DesignSystem.inkNote)
                    .accessibilityIdentifier("firstRun.targetTerm")
            }
            Text("今天是第几周？")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(todayLabel).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("firstRun.today")
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Menu {
                    ForEach(1...weeks, id: \.self) { value in
                        Button("第 \(value) 周") { selectedWeek.wrappedValue = value }
                            .accessibilityIdentifier("firstRun.week.\(value)")
                    }
                } label: {
                    HStack(spacing: 7) {
                        Text(weekLabel).font(.title.bold()).monospacedDigit()
                        Image(systemName: "chevron.down").font(.subheadline.bold())
                    }
                    .foregroundStyle(DesignSystem.inkTitle)
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("选择当前教学周")
                .accessibilityValue(weekLabel)
                .accessibilityIdentifier("firstRun.chooseWeek")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 5) }
                if (1...weeks).contains(week) {
                    Stepper("调整当前教学周", value: selectedWeek, in: 1...weeks)
                        .labelsHidden().accessibilityValue(weekLabel)
                        .accessibilityIdentifier("firstRun.week")
                } else {
                    Button("本周开学") { selectedWeek.wrappedValue = 1 }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("firstRun.thisWeek")
                }
            }
            Divider()
            Stepper("学期共 \(weeks) 周", value: $weeks, in: 1...53)
                .accessibilityIdentifier("firstRun.weeks")
            Divider()
            let picker = DatePicker("第一周周一", selection: firstMonday, displayedComponents: .date)
                .datePickerStyle(.compact)
                .accessibilityIdentifier("firstRun.start")
            if typeSize.isAccessibilitySize {
                Text("第一周周一")
                picker.labelsHidden()
            } else {
                picker
            }
            Text("选择日期后自动对齐到当周周一。")
                .font(.footnote).foregroundStyle(DesignSystem.inkNote)
                .fixedSize(horizontal: false, vertical: true)
            datePreview
        }
        .padding(18)
        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 23, style: .continuous))
    }

    private var timeRange: String {
        guard let first = periods.first, let last = periods.last else { return "暂无作息" }
        return "\(first.start) – \(last.end)"
    }

    private var timePreview: String? {
        guard validation == nil else { return nil }
        if !(1...weeks).contains(week), let first = periods.first {
            return "按这份作息，第一节 \(first.start) 上课，\(first.end) 下课。"
        }
        let now = ScheduleRules.time(store.now)
        if let current = periods.first(where: { $0.start <= now && now < $0.end }) {
            return "按这份作息，\(now) 在第 \(current.id) 节内，\(current.end) 下课。"
        }
        if let next = periods.first(where: { $0.start > now }) {
            return "现在 \(now)，第 \(next.id) 节 \(next.start) 开始。"
        }
        return "现在 \(now)，已过今天的最后一节。"
    }

    private var schoolDay: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper("每天 \(periods.count) 节", value: periodCount,
                    in: PreviewStore.supportedPeriodRange.lowerBound...clock.maximumCount)
                .font(.headline)
                .accessibilityIdentifier("firstRun.periodCount")
            if clock.maximumCount < PreviewStore.supportedPeriodRange.upperBound {
                Text("如需增加节次，请先将最后一节的下课时间提前。")
                    .font(.footnote).foregroundStyle(DesignSystem.inkNote)
            }
            Divider()
            NavigationLink {
                Form {
                    Section {
                        ForEach(periods.indices, id: \.self) { index in
                            PeriodTimeRow(index: index, periods: $clock.periods)
                        }
                    } footer: {
                        Text("按学校的作息填写，课间和午休可以留空。")
                    }
                }
                .navigationTitle("每节课的时间")
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                HStack {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text("每节课的时间").fixedSize()
                            Spacer(minLength: 6)
                            Text(timeRange).monospacedDigit().fixedSize().foregroundStyle(DesignSystem.inkNote)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("每节课的时间")
                            Text(timeRange).monospacedDigit().foregroundStyle(DesignSystem.inkNote)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Image(systemName: "chevron.right").font(.footnote.bold())
                        .foregroundStyle(DesignSystem.inkNote)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(DesignSystem.inkTitle)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityIdentifier("firstRun.periods")
            if let timePreview {
                Label(timePreview, systemImage: "clock")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(DesignSystem.inkNote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("firstRun.timePreview")
            }
        }
        .padding(18)
        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 23, style: .continuous))
        .onChange(of: periods) { _, _ in issue = nil }
    }

    private func action(_ title: String, primary: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title)
                .font(.headline)
                .foregroundStyle(primary ? DesignSystem.inverse : DesignSystem.inkTitle)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(primary ? DesignSystem.inkTitle : DesignSystem.inkCard, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(CampusPressStyle())
    }

    private func proceed(_ action: FirstRunView.Action) {
        guard validation == nil else { return }
        let saved = hasRecords ? store.commitCalendar(draft)
            : store.commitCalendar(draft, start: start, weeks: weeks, periods: periods)
        guard saved, store.activeTermID == sourceID,
              let current = store.calendarDraft(for: original.role, targetTermID: draft.targetTermID),
              current.id == sourceID else {
            issue = store.errorMessage ?? "没有保存成功，请检查学期与作息。"
            return
        }
        // A cancelled import or editor may reveal this same view again.
        draft = current
        openedImport = action == .importSchedule
        if action == .addManually, let suggestedDay { onAction(.addOnDay(suggestedDay)) }
        else { onAction(action) }
    }
}
