import SwiftUI

struct CourseDetailView: View {
    let course: DemoCourse
    var tasksOnly = false
    var onClose: (() -> Void)? = nil
    var linkedTermID: String? = nil
    var systemTarget: CourseDeepLink.Target? = nil
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editor: Editor?
    @State private var pinnedOccurrenceID: String?
    @State private var pendingDeletion: Removal?
    @State private var activityMessage: String?
    @State private var editingTask: CourseTask?
    @State private var teachingEditor: TeachingPlanSnapshot?
    @State private var teachingSaveCount = 0

    private enum Editor: Identifiable, Hashable {
        case series, exception(String?, term: String, swap: Bool = false), makeup
        var id: Self { self }
    }

    /// A sync or an edit can arrive while the confirmation is open.
    private struct Removal: Equatable {
        let termID: String
        let role: ScheduleRole
        let course: DemoCourse
        let tasks: [CourseTask]
        let adjustments: [CourseException]
        let records: [TeachingRecord]

        var warning: String {
            var parts = ["全部课次"]
            if !tasks.isEmpty { parts.append("\(tasks.count) 项关联待办") }
            if !records.isEmpty { parts.append("\(records.count) 份备课记录") }
            let scope = parts.joined(separator: "、")
            let tip = parts.count == 1 ? "只想停一次课，可在「更多」里选择「单次停课或调课」。" : ""
            return "将删除「\(course.title)」本学期的\(scope)。\(tip)"
        }
    }

    private var removal: Removal? {
        guard let original, let term = store.termContents[termID] else { return nil }
        return Removal(termID: termID, role: term.role, course: original,
                       tasks: term.courseTasks.filter { $0.courseID == courseID },
                       adjustments: term.exceptions.filter { $0.courseID == courseID },
                       records: term.teachingRecords.filter { $0.courseID == courseID })
    }

    private var termID: String { linkedTermID ?? store.activeTermID }
    private var isTeaching: Bool { store.termContents[termID]?.role == .teacher }
    private var courseID: String { systemTarget?.courseID ?? course.sourceID ?? course.id }
    private var original: DemoCourse? { store.course(withID: courseID, in: termID) }
    private var target: CourseDeepLink.Target? {
        if var systemTarget {
            // 旧链接只指定课程。首次打开后锁定显示的课次，停课后不跳到下一周。
            if systemTarget.occurrenceID == nil { systemTarget.occurrenceID = pinnedOccurrenceID }
            return systemTarget
        }
        guard course.sourceID != nil else { return nil }
        return .init(courseID: courseID, termID: termID, occurrenceID: course.id)
    }
    private var navigationTitle: String {
        if tasksOnly { return "课程待办" }
        return systemTarget == nil ? "课程详情" : "本次课程"
    }

    private func occurrence(for target: CourseDeepLink.Target) -> CourseOccurrence? {
        CourseDeepLink.occurrence(for: target, in: store.occurrences(in: termID), now: store.now)
    }

    var body: some View {
        let selected = tasksOnly ? nil : target.flatMap { occurrence(for: $0) }
        let cancelled = selected == nil ? cancelledLesson : nil
        NavigationStack {
            Group {
                if let original, systemTarget == nil || selected != nil || cancelled != nil {
                    details(original, selected: selected, cancelled: cancelled)
                } else {
                    unavailable
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if systemTarget != nil, pinnedOccurrenceID == nil { pinnedOccurrenceID = selected?.id }
            }
            .toolbar {
                if original != nil, !tasksOnly {
                    if systemTarget != nil {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("返回课表", systemImage: "chevron.left", action: close)
                        }
                        if selected != nil {
                            ToolbarItem(placement: .topBarTrailing) {
                                courseMenu(selected: selected)
                            }
                        }
                    } else {
                        ToolbarItem(placement: .topBarLeading) {
                            courseMenu(selected: selected)
                        }
                    }
                }
                if systemTarget == nil {
                    ToolbarItem(placement: .confirmationAction) { Button("完成", action: close) }
                } else if original == nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("返回课表", systemImage: "chevron.left", action: close)
                    }
                }
            }
            .sheet(item: $editor) { route in
                if let original {
                    switch route {
                    case .series: CourseEditorView(editing: original, targetTermID: termID)
                    case .exception(let occurrenceID, let requestedTerm, let swap):
                        if requestedTerm == termID {
                            CourseExceptionView(course: original, termID: requestedTerm,
                                                initialOccurrenceID: occurrenceID, swapFirst: swap,
                                                isTeaching: isTeaching)
                        } else {
                            ContentUnavailableView("学期已切换", systemImage: "calendar.badge.exclamationmark",
                                                   description: Text("请返回课表重新选择要调整的课次。"))
                        }
                    case .makeup: CourseEditorView(template: original, targetTermID: termID)
                    }
                } else {
                    ContentUnavailableView("课程已移除", systemImage: "calendar.badge.exclamationmark")
                }
            }
            .sheet(item: $editingTask) { task in
                CourseTaskEditor(task: task, termID: termID, now: store.now)
            }
            // A Section in a List can have multiple presentation hosts or be
            // recycled. Keep the editor alive on the stable course screen.
            .sheet(item: $teachingEditor) { snapshot in
                TeachingRecordEditor(snapshot: snapshot) { teachingSaveCount += 1 }
            }
            .sensoryFeedback(.success, trigger: teachingSaveCount)
            .alert("未能完成操作", isPresented: Binding(get: { activityMessage != nil }, set: { if !$0 { activityMessage = nil } })) {
                Button("好") { activityMessage = nil }
            } message: { Text(activityMessage ?? "") }
            .alert("删除整门课程？", isPresented: Binding(
                get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
            ), presenting: pendingDeletion) { request in
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    guard removal == request else {
                        activityMessage = "课程或关联内容已更新，请核对后再删除。"
                        return
                    }
                    if store.deleteCourse(request.course.id, termID: request.termID) { close() }
                    else { activityMessage = store.errorMessage ?? "未能删除课程。" }
                }
            } message: { request in
                Text(request.warning)
            }
        }
        .presentationDetents([.large])
    }

    private var unavailable: some View {
        ContentUnavailableView {
            Label(original == nil ? "课程已移除" : (target?.occurrenceID == nil ? "暂无待上的安排" : "本次安排已更新"),
                  systemImage: "calendar.badge.clock")
        } description: {
            Text("请返回课表查看 \(course.title) 的最新安排。")
        } actions: {
            Button("返回课表", action: close)
        }
    }

    private var cancelledLesson: CourseAdjustment? {
        guard !tasksOnly, let id = target?.occurrenceID, let original,
              let lesson = CourseAdjustment(course: original, occurrenceID: id, termID: termID, store: store),
              lesson.cancelled else { return nil }
        return lesson
    }

    private func details(_ original: DemoCourse, selected: CourseOccurrence?, cancelled: CourseAdjustment?) -> some View {
        let occurrenceID = selected?.id ?? cancelled?.occurrenceID
        return List {
            Section {
                if tasksOnly {
                    title(original)
                } else if let occurrenceID {
                    VStack(spacing: 10) {
                        if let selected {
                            CourseSessionHeader(item: selected, original: original, termID: termID)
                                .accessibilityElement(children: .contain)
                        } else if let cancelled {
                            VStack(alignment: .leading, spacing: 10) {
                                title(original)
                                Label("本次已停课", systemImage: "calendar.badge.minus")
                                    .font(.headline)
                                Text(cancelled.scheduled.summary(for: original.teaching)).monospacedDigit()
                                if cancelled.scheduled != cancelled.original {
                                    Text("原定 \(cancelled.original.summary(for: original.teaching))")
                                        .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(18)
                            .background(DesignSystem.inkCard, in: .rect(cornerRadius: 23))
                        }
                        if isTeaching && cancelled == nil {
                            teachingActions(for: original, occurrenceID: occurrenceID)
                        } else {
                            CourseSessionActions(cancelled: cancelled != nil, onAdjust: {
                                editor = .exception(occurrenceID, term: termID)
                            }, onAddTask: {
                                editingTask = CourseTask(courseID: original.id)
                            })
                            .disabled(store.storageReadOnly)
                        }
                        if systemTarget == nil && cancelled == nil {
                            FirstUseNote(.lesson, isTeaching
                                ? "调课只改这一次，换课和另一节互换时段。备课记录跟着原课次走。"
                                : "点「改本次」可以换教室、调课或停课，其他周照常。")
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        if target != nil {
                            Label("这次课已调整，以下是整门课的安排。", systemImage: "calendar.badge.clock")
                                .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                        }
                        title(original)
                        Divider()
                        seriesInfo(original)
                        if isTeaching { teachingActions(for: original, occurrenceID: nil) }
                    }
                    .padding(18)
                    .background(DesignSystem.inkCard, in: .rect(cornerRadius: 23))
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if !tasksOnly && isTeaching {
                if let occurrenceID,
                   let adjustment = CourseAdjustment(course: original, occurrenceID: occurrenceID, termID: termID, store: store),
                   let notice = teachingNotice(for: original, adjustment: adjustment) {
                    Section {
                        TeachingChangeNoticeRow(notice: notice)
                    }
                    .listRowBackground(DesignSystem.inkCard)
                }
                TeachingJournalSection(course: original, termID: termID,
                                       occurrenceID: selected?.id ?? target?.occurrenceID,
                                       editor: $teachingEditor)
            }
            CourseTaskSection(editing: $editingTask, courseID: original.id, termID: termID,
                              showsAddButton: occurrenceID == nil)
            if !tasksOnly {
                Section {
                    reminderRow(original, selected: selected)
                    if systemTarget == nil {
                        if occurrenceID != nil {
                            DisclosureGroup {
                                seriesInfo(original)
                            } label: {
                                Label("整门课的安排", systemImage: "calendar")
                            }
                        }
                        let hasChanges = store.termContents[termID]?.exceptions.contains { $0.courseID == original.id } == true
                        Button(hasChanges ? "调课与停课记录" : "选择课次调整",
                               systemImage: hasChanges ? "clock.arrow.circlepath" : "calendar.badge.clock") {
                            editor = .exception(nil, term: termID)
                        }
                        .accessibilityIdentifier("course.adjustment.history")
                        Button("编辑整门课程", systemImage: "pencil") { editor = .series }
                            .disabled(store.storageReadOnly)
                    }
                } header: {
                    Text("整门课程").font(.headline).foregroundStyle(DesignSystem.inkTitle)
                }
                .listRowBackground(DesignSystem.inkCard)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(13)
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .accessibilityIdentifier(systemTarget == nil ? "course.detail" : "course.now")
    }

    private func teachingNotice(for course: DemoCourse, adjustment: CourseAdjustment) -> TeachingChangeNotice? {
        let receipt = store.teachingSwapUndo(termID: termID, occurrenceID: adjustment.id)
        return TeachingChangeNotice(title: course.title, campus: course.teaching?.campus, saved: adjustment,
                                    beforeSwap: receipt?.review.swap.previousSlot(for: adjustment))
    }

    private func teachingActions(for original: DemoCourse, occurrenceID: String?) -> some View {
        let layout = typeSize >= .xLarge
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        let canSwap = termID == store.activeTermID
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                Button { editor = .exception(occurrenceID, term: termID) } label: {
                    Label("调课", systemImage: "calendar.badge.clock")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityHint("单独修改这一次的上课时间、教室或停课")
                .accessibilityIdentifier("course.adjustment.open")
                Button { editor = .exception(occurrenceID, term: termID, swap: true) } label: {
                    Label("换课", systemImage: "arrow.left.arrow.right")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(!canSwap)
                .accessibilityHint("在同一学期选择另一节课，互换两次授课的时段")
                .accessibilityIdentifier("teacher.swap.open")
                if occurrenceID != nil {
                    Button { editingTask = CourseTask(courseID: original.id) } label: {
                        Label("加待办", systemImage: "plus.circle")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("course-task.add")
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.roundedRectangle(radius: 15))
            .tint(DesignSystem.inkTitle)
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .disabled(store.storageReadOnly)
            if !canSwap {
                Text("请先切换到这门课所在的授课学期再换课。")
                    .font(.footnote).foregroundStyle(DesignSystem.inkNote)
            }
        }
    }

    private func title(_ course: DemoCourse) -> some View {
        HStack(spacing: 12) {
            if store.showsCharacter { InkBadge(symbol: .course(course.title), size: 36, ink: DesignSystem.inkTitle) }
            Text(course.title)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("course.now.title")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func seriesInfo(_ original: DemoCourse) -> some View {
        let count = store.termContents[termID]?.totalWeeks ?? store.totalWeeks
        let weeks = CourseSearch.weeksText(original.weeks, totalWeeks: count)
        let slot = "\(CourseSearch.weekdayName(original.weekday)) · \(original.startTime)–\(original.endTime)"
        LabeledContent("时间", value: slot)
        LabeledContent("地点", value: CourseLivePlan.knownRoom(original.room) ?? "地点待确认")
        if isTeaching {
            if let assignment = original.teaching {
                if !assignment.groupLabel.isEmpty {
                    LabeledContent("教学班", value: assignment.groupLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !assignment.campus.isEmpty { LabeledContent("校区", value: assignment.campus) }
            }
        } else if let teacher = CourseDisplay.teacher(original.teacher) {
            LabeledContent("教师", value: teacher)
        }
        LabeledContent("周次", value: weeks)
    }

    @ViewBuilder private func reminderRow(_ original: DemoCourse, selected: CourseOccurrence?) -> some View {
        if !store.reminderPreview && !store.endReminder {
            NavigationLink {
                ReminderSettingsView()
            } label: {
                HStack {
                    Label("课程提醒", systemImage: "bell")
                    Spacer(minLength: 6)
                    Text("未开启").font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                }
            }
            .accessibilityHint("前往提醒与实时活动设置")
        } else {
            Toggle(isOn: Binding(get: { original.remindersEnabled }, set: { enabled in
                if !store.setCourseReminders(enabled, courseID: original.id, termID: termID) {
                    activityMessage = store.errorMessage ?? "未能保存课程提醒。"
                }
            })) {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("这门课的提醒")
                        if original.remindersEnabled {
                            Text(reminderSummary(for: selected)).font(.footnote).foregroundStyle(DesignSystem.inkNote)
                        }
                    }
                } icon: { Image(systemName: "bell") }
            }
            .tint(DesignSystem.switchTint).disabled(store.storageReadOnly)
        }
    }

    private func reminderSummary(for selected: CourseOccurrence?) -> String {
        var labels: [String] = []
        if store.reminderPreview { labels.append("上课前 \(store.reminderMinutes) 分钟") }
        if store.endReminder {
            let lead = selected.map { NotificationPlan.endLeadMinutes(for: $0, requested: store.endLead) } ?? store.endLead
            let atEnd = lead == store.endLead ? "下课时" : "本次课较短，改在下课时提醒"
            labels.append(lead == 0 ? atEnd : "下课前 \(lead) 分钟")
        }
        return labels.joined(separator: " · ")
    }

    private func courseMenu(selected: CourseOccurrence?) -> some View {
        Menu {
            Section {
                Button("单次停课或调课", systemImage: "calendar.badge.clock") {
                    editor = .exception(selected?.id ?? target?.occurrenceID, term: termID)
                }
                Button("添加一次补课", systemImage: "calendar.badge.plus") { editor = .makeup }
                if systemTarget != nil {
                    Button("编辑整门课程", systemImage: "pencil") { editor = .series }
                }
            }
            if let selected, lockScreenOccurrence(for: selected) != nil {
                Button("在锁屏显示本次课", systemImage: "rectangle.badge.checkmark") {
                    showOnLockScreen(selected)
                }
            }
            if systemTarget == nil {
                Section {
                    Button("删除整门课程", systemImage: "trash", role: .destructive) { pendingDeletion = removal }
                }
            }
        } label: {
            Label("更多", systemImage: "ellipsis")
        }
        .disabled(store.storageReadOnly)
        .accessibilityIdentifier("course.more")
    }

    /// Manual display only fills a gap in an existing opt-in. A course action
    /// never changes the global preference or reopens a dismissed activity.
    private func lockScreenOccurrence(for item: CourseOccurrence) -> CourseOccurrence? {
        let now = store.now
        guard !store.isPreview, !store.storageReadOnly, store.liveEnabled,
              CourseLivePlan.canStartManually(item, now: now, lead: store.reminderMinutes) else { return nil }
        let visible = CourseLivePlan.visible(items: store.liveAgendaOccurrences(at: now), now: now)
        let key = item.occurrenceKey.resolvingTerm(termID)
        guard let live = visible.first(where: { $0.occurrenceKey == key }),
              CourseLiveActivities.shared.canOfferManualStart(live, termID: termID) else { return nil }
        return live
    }

    private func showOnLockScreen(_ item: CourseOccurrence) {
        guard let target, let latest = occurrence(for: target), latest == item,
              let live = lockScreenOccurrence(for: latest) else { return }
        do {
            try CourseLiveActivities.shared.start(live, lead: store.reminderMinutes,
                                                  termID: termID, appearance: store.appearance)
        } catch {
            activityMessage = error.localizedDescription
        }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
}
