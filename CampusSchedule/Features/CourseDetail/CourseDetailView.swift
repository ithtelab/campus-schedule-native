import SwiftUI

struct CourseDetailView: View {
    let course: DemoCourse
    var tasksOnly = false
    var onClose: (() -> Void)? = nil
    var linkedTermID: String? = nil
    var systemTarget: CourseDeepLink.Target? = nil
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editor: Editor?
    @State private var pendingDeletion: Removal?
    @State private var activityMessage: String?
    @State private var editingTask: CourseTask?
    @State private var teachingEditor: TeachingPlanSnapshot?
    @State private var teachingSaveCount = 0

    private enum Editor: String, Identifiable {
        case series, exception, makeup
        var id: String { rawValue }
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
            let tip = parts.count == 1 ? "只想停这一次课，可在「更多」里选择「单次停课或调课」。" : ""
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
        if let systemTarget { return systemTarget }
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
        NavigationStack {
            Group {
                if let original, systemTarget == nil || selected != nil {
                    details(original, selected: selected)
                } else {
                    unavailable
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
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
                    case .exception:
                        CourseExceptionView(course: original, termID: termID, initialOccurrenceID: selected?.id)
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

    private func details(_ original: DemoCourse, selected: CourseOccurrence?) -> some View {
        List {
            Section {
                if tasksOnly {
                    title(original)
                } else if let selected {
                    VStack(spacing: 0) {
                        CourseSessionHeader(item: selected, original: original, termID: termID)
                            .accessibilityElement(children: .contain)
                        if systemTarget == nil {
                            FirstUseNote(.lesson, isTeaching
                                ? "每次授课都能单独记备课。只改这一次的时间或教室，点「更多」。"
                                : "只改这一次的时间或教室，点「更多」里的「单次停课或调课」。")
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
                    }
                    .padding(18)
                    .background(DesignSystem.inkCard, in: .rect(cornerRadius: 23))
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if !tasksOnly && isTeaching {
                TeachingJournalSection(course: original, termID: termID,
                                       occurrenceID: selected?.id ?? target?.occurrenceID,
                                       editor: $teachingEditor)
            }
            CourseTaskSection(editing: $editingTask, courseID: original.id, termID: termID)
            if !tasksOnly {
                Section {
                    reminderRow(original)
                    if systemTarget == nil {
                        if selected != nil {
                            DisclosureGroup {
                                seriesInfo(original)
                            } label: {
                                Label("整门课的安排", systemImage: "calendar")
                            }
                        }
                        Button("编辑整门课程", systemImage: "pencil") { editor = .series }
                            .disabled(store.storageReadOnly)
                    }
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

    @ViewBuilder private func reminderRow(_ original: DemoCourse) -> some View {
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
                            Text(reminderSummary).font(.footnote).foregroundStyle(DesignSystem.inkNote)
                        }
                    }
                } icon: { Image(systemName: "bell") }
            }
            .tint(DesignSystem.switchTint).disabled(store.storageReadOnly)
        }
    }

    private var reminderSummary: String {
        var labels: [String] = []
        if store.reminderPreview { labels.append("上课前 \(store.reminderMinutes) 分钟") }
        if store.endReminder { labels.append(store.endLead == 0 ? "下课时" : "下课前 \(store.endLead) 分钟") }
        return labels.joined(separator: " · ")
    }

    private func courseMenu(selected: CourseOccurrence?) -> some View {
        Menu {
            Section {
                Button("单次停课或调课", systemImage: "calendar.badge.clock") { editor = .exception }
                Button("添加一次补课", systemImage: "calendar.badge.plus") { editor = .makeup }
                if systemTarget != nil {
                    Button("编辑整门课程", systemImage: "pencil") { editor = .series }
                }
            }
            if let selected, canShowOnLockScreen(selected) {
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
    private func canShowOnLockScreen(_ item: CourseOccurrence) -> Bool {
        guard !store.isPreview, !store.storageReadOnly, store.liveEnabled,
              CourseLivePlan.canStartManually(item, now: store.now, lead: store.reminderMinutes),
              store.liveAgendaOccurrences(at: store.now).contains(where: {
                  $0.occurrenceKey == item.occurrenceKey.resolvingTerm(termID)
              }) else { return false }
        return CourseLiveActivities.shared.canOfferManualStart(item, termID: termID)
    }

    private func showOnLockScreen(_ item: CourseOccurrence) {
        guard let target, let latest = occurrence(for: target), latest == item,
              canShowOnLockScreen(latest) else { return }
        do {
            try CourseLiveActivities.shared.start(latest, lead: store.reminderMinutes,
                                                  termID: termID, appearance: store.appearance)
        } catch {
            activityMessage = error.localizedDescription
        }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
}

struct CourseExceptionView: View {
    let course: DemoCourse
    let termID: String
    let initialOccurrenceID: String?
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID = ""
    @State private var action: Adjustment = .reschedule
    @State private var start = Date()
    @State private var end = Date()
    @State private var room = ""
    @State private var saveError: String?
    @State private var pendingReview: AdjustmentReview?

    private struct AdjustmentReview {
        let original: PreviewStore.TermContent
        let adjustment: CourseException
        let deleting: Bool
        let conflicts: [ScheduleConflict]
    }

    private enum Adjustment: String, CaseIterable, Identifiable {
        case reschedule = "调课"
        case cancel = "停课"
        var id: Self { self }
    }

    @State private var occurrences: [CourseOccurrence] = []
    @State private var loadedOccurrence: CourseOccurrence?
    private var items: [CourseOccurrence] {
        occurrences.filter { $0.courseID == course.id && ($0.end > store.now || $0.id == initialOccurrenceID) }
    }
    private var chosen: CourseOccurrence? { items.first { $0.id == selectedID } }
    private var exceptions: [CourseException] {
        store.termContents[termID]?.exceptions.filter { $0.courseID == course.id } ?? []
    }

    private var validationMessage: String? {
        guard let term = store.allTerms.first(where: { $0.id == termID }),
              let current = store.course(withID: course.id, in: termID),
              PreviewStore.parsedCourse(current) == PreviewStore.parsedCourse(course),
              let chosen, chosen == loadedOccurrence else {
            return "这次课的安排已变化，请重新打开后核对。"
        }
        guard action == .reschedule else { return nil }
        guard end > start else { return "结束时间需要晚于开始时间。" }
        guard term.contains(start), term.contains(end) else { return "请选择这个学期内的日期。" }
        guard ScheduleRules.calendar.isDate(start, inSameDayAs: end) else { return "开始和结束时间需要在同一天。" }
        let normalized = room.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextRoom = normalized.isEmpty ? course.room : normalized
        if chosen.start == start && chosen.end == end && chosen.room == nextRoom {
            return "请修改上课时间或教室。"
        }
        if let conflict = ScheduleRules.newConflict(in: occurrences, replacing: selectedID, start: start, end: end) {
            return "时间与「\(conflict.title)」\(store.time(conflict.start))–\(store.time(conflict.end)) 重叠。"
        }
        return nil
    }

    private var newStart: Binding<Date> {
        Binding(get: { start }, set: { date in
            let duration = end.timeIntervalSince(start)
            if duration > 0 && (!ScheduleRules.calendar.isDate(start, inSameDayAs: date) || date >= end) {
                end = date.addingTimeInterval(duration)
            }
            start = date
        })
    }

    private func examConflicts(start: Date, end: Date, previous: CourseOccurrence?) -> [ScheduleConflict] {
        let overlaps = ScheduleConflicts.overlaps(start: start, end: end, courses: [], exams: store.exams(in: termID))
        return ScheduleConflicts.newOverlaps(overlaps, start: start, end: end,
                                              previousStart: previous?.start, previousEnd: previous?.end)
    }

    var body: some View {
        NavigationStack {
            Form {
                if items.isEmpty {
                    Text("目前没有可调整的课程。已停课的安排可以在下方恢复。")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("选择一次课程", selection: $selectedID) {
                        Text("请选择").tag("")
                        ForEach(items) { item in
                            Text("\(item.start.formatted(courseDateStyle)) \(store.time(item.start))").tag(item.id)
                        }
                    }
                }
                if chosen != nil {
                    Section {
                        Picker("操作", selection: $action) {
                            ForEach(Adjustment.allCases) { value in Text(value.rawValue).tag(value) }
                        }
                        .pickerStyle(.segmented)
                        if action == .reschedule {
                            DatePicker("开始时间", selection: newStart)
                            DatePicker("结束时间", selection: $end)
                            TextField("新的教室", text: $room)
                                .accessibilityLabel("新的教室")
                                .accessibilityIdentifier("course.adjustment.room")
                        }
                    } footer: {
                        if action == .cancel && validationMessage == nil {
                            Text("只停这一次课，其他周照常。可在「已调整的课程」里恢复。")
                        } else if let validationMessage {
                            Text(validationMessage)
                        } else {
                            Text("只调整选中的这一次课，其他周照常。")
                            ScheduleConflictWarning(conflicts: examConflicts(start: start, end: end, previous: chosen))
                        }
                    }
                }
                if !exceptions.isEmpty {
                    Section("已调整的课程") {
                        ForEach(exceptions.sorted { $0.day < $1.day }) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(item.day.formatted(courseDateStyle)) · \(item.cancelled ? "停课" : "调课")")
                                    if let newStart = item.start {
                                        Text("调整至 \(newStart.formatted(courseDateStyle)) \(store.time(newStart))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    if let newRoom = item.room, newRoom != course.room {
                                        Text(newRoom).font(.caption.weight(.medium))
                                    }
                                }
                                Spacer()
                                Button("恢复") { save(item, deleting: true) }
                                    .buttonStyle(.borderless)
                                    .disabled(store.storageReadOnly)
                            }
                        }
                    }
                }
            }
            .navigationTitle("单次调整").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action == .cancel ? "确认停课" : "保存", action: saveSelection)
                        .disabled(chosen == nil || validationMessage != nil || store.storageReadOnly)
                }
            }
            .task {
                occurrences = store.occurrences(in: termID)
                if let initialOccurrenceID, items.contains(where: { $0.id == initialOccurrenceID }) {
                    selectedID = initialOccurrenceID
                } else if let next = items.first {
                    selectedID = next.id
                }
                load()
            }
            .onChange(of: store.termContents[termID]) { _, _ in
                occurrences = store.occurrences(in: termID)
                if chosen == nil { selectedID = "" }
            }
            .onChange(of: selectedID) { _, _ in load() }
            .alert("与考试时间重叠", isPresented: Binding(
                get: { pendingReview != nil }, set: { if !$0 { pendingReview = nil } }
            ), presenting: pendingReview) { review in
                Button(review.deleting ? "仍然恢复" : "仍然保存") {
                    guard review.original == store.termContents[termID] else {
                        saveError = "本学期的安排已更新，请重新确认。"
                        return
                    }
                    persist(review.adjustment, deleting: review.deleting)
                }
                Button("返回修改", role: .cancel) {}
            } message: { review in
                ScheduleConflictWarning.message(for: review.conflicts)
            }
            .alert("未能更新课程", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(saveError ?? "") }
        }
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
    }
    private func originalDay(of occurrence: CourseOccurrence) -> Date {
        let stamp = occurrence.id.split(separator: ":").last.flatMap { TimeInterval($0) }
        return stamp.map { Date(timeIntervalSince1970: $0) } ?? occurrence.start
    }

    private func load() {
        action = .reschedule
        loadedOccurrence = chosen
        guard let chosen else { return }
        start = chosen.start
        end = chosen.end
        room = CourseDisplay.room(chosen.room) ?? ""
    }

    private func saveSelection() {
        guard let chosen, validationMessage == nil else { return }
        let cancelled = action == .cancel
        let day = originalDay(of: chosen)
        let room = room.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = exceptions.last { ScheduleRules.calendar.isDate($0.day, inSameDayAs: day) }
        if !cancelled, let existing, start == ScheduleRules.date(day: day, time: course.startTime),
           end == ScheduleRules.date(day: day, time: course.endTime), (room.isEmpty || room == course.room) {
            save(existing, deleting: true)
            return
        }
        save(.init(id: existing?.id ?? UUID(), courseID: course.id, day: day, cancelled: cancelled,
                   start: cancelled ? nil : start, end: cancelled ? nil : end,
                   room: cancelled || room.isEmpty || room == course.room ? nil : room))
    }

    private func save(_ adjustment: CourseException, deleting: Bool = false) {
        // 恢复停课时没有当前课次；直接取原定日期与原课程时间检查。
        if deleting || !adjustment.cancelled {
            guard let content = store.termContents[termID],
                  let current = content.courses.first(where: { $0.id == adjustment.courseID }),
                  let from = deleting ? ScheduleRules.date(day: adjustment.day, time: current.startTime) : adjustment.start,
                  let to = deleting ? ScheduleRules.date(day: adjustment.day, time: current.endTime) : adjustment.end else {
                saveError = "未找到这次课的时间，请重新打开课程。"
                return
            }
            let day = ScheduleRules.calendar.startOfDay(for: adjustment.day)
            let id = "\(current.id):\(Int(day.timeIntervalSince1970))"
            let schedule = store.occurrences(in: termID)
            if let other = ScheduleRules.newConflict(in: schedule, replacing: id, start: from, end: to) {
                saveError = "时间与「\(other.title)」\(store.time(other.start))–\(store.time(other.end)) 重叠。"
                return
            }
            let conflicts = examConflicts(start: from, end: to, previous: schedule.first { $0.id == id })
            if !conflicts.isEmpty {
                pendingReview = .init(original: content, adjustment: adjustment, deleting: deleting, conflicts: conflicts)
                return
            }
        }
        persist(adjustment, deleting: deleting)
    }

    private func persist(_ adjustment: CourseException, deleting: Bool) {
        guard store.updateCourseException(adjustment, termID: termID, deleting: deleting) else {
            saveError = store.errorMessage ?? "请检查这门课程是否仍在该学期。"
            return
        }
        if deleting {
            occurrences = store.occurrences(in: termID)
            load()
        } else { dismiss() }
    }
}

private var courseDateStyle: Date.FormatStyle {
    var style = Date.FormatStyle.dateTime.year().month().day().weekday(.abbreviated)
    style.calendar = ScheduleRules.calendar
    style.timeZone = ScheduleRules.calendar.timeZone
    return style
}
