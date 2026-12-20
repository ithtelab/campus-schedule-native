import SwiftUI

struct CourseDetailView: View {
    let course: DemoCourse
    var character: CampusCharacterPlayer? = nil
    var tasksOnly = false
    var onClose: (() -> Void)? = nil
    var linkedTermID: String? = nil
    var systemTarget: CourseDeepLink.Target? = nil
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editor: Editor?
    @State private var deleting = false
    @State private var confirmLive = false
    @State private var activityMessage: String?
    @State private var editingTask: CourseTask?
    @State private var liveStarted = false

    private enum Editor: String, Identifiable {
        case series, exception, makeup
        var id: String { rawValue }
    }

    private var termID: String { linkedTermID ?? store.activeTermID }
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

    private var activityOccurrence: CourseOccurrence? {
        occurrence(for: target ?? .init(courseID: courseID, termID: termID))
    }

    private func canStartActivity(_ item: CourseOccurrence?) -> Bool {
        guard !store.isPreview, !store.storageReadOnly,
              let item, termID == store.todayTermID else { return false }
        return CourseLivePlan.canStartManually(item, now: store.now, lead: store.reminderMinutes)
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
                if systemTarget != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("返回课表", systemImage: "chevron.left", action: close)
                    }
                    if selected != nil {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                courseActions
                                startButton(selected)
                            } label: {
                                Label("课程操作", systemImage: "ellipsis")
                            }
                        }
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("完成", action: close) }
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
            .alert("未能完成操作", isPresented: Binding(get: { activityMessage != nil }, set: { if !$0 { activityMessage = nil } })) {
                Button("好") { activityMessage = nil }
            } message: { Text(activityMessage ?? "") }
            .confirmationDialog("删除课程及其所有安排？", isPresented: $deleting, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    if store.deleteCourse(courseID, termID: termID) { close() }
                    else { activityMessage = store.errorMessage ?? "未能删除课程。" }
                }
            } message: {
                if store.courseTasks(in: termID).contains(where: { $0.courseID == courseID }) {
                    Text("这门课关联的待办也会一起删除。")
                }
            }
            .confirmationDialog("开启课程实时活动？", isPresented: $confirmLive, titleVisibility: .visible) {
                Button("开启并显示本次课程") { startActivity() }
            } message: {
                Text("当前和之后的课程会按课表显示在锁屏和灵动岛，可在设置中关闭。")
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
            if tasksOnly {
                HStack(spacing: 12) {
                    InkBadge(symbol: .course(original.title))
                    Text(original.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                }
                .listRowBackground(Color.clear)
            } else if let selected {
                CourseSessionHeader(item: selected, original: original, termID: termID)
                    .accessibilityElement(children: .contain)
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                if target != nil {
                    Label("这次课程已取消或调整，可在单次调整里查看。", systemImage: "calendar.badge.clock")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section {
                    HStack(spacing: 12) {
                        InkBadge(symbol: .course(original.title))
                        Text(original.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    }
                    seriesInfo(original)
                }
            }
            CourseTaskSection(editing: $editingTask, courseID: original.id, termID: termID)
            if !tasksOnly {
                reminderSection(original)
                if systemTarget == nil {
                    Section {
                        courseActions
                        if selected != nil {
                            DisclosureGroup("整门课程 · 原安排") { seriesInfo(original) }
                        }
                    }
                    Section {
                        startButton(selected ?? (target == nil ? activityOccurrence : nil))
                    } footer: {
                        Text("在课前 \(store.reminderMinutes) 分钟内或上课中可开启实时活动。")
                    }
                    Section {
                        Button("删除整门课程", role: .destructive) { deleting = true }
                            .disabled(store.storageReadOnly)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .accessibilityIdentifier(systemTarget == nil ? "course.detail" : "course.now")
    }

    @ViewBuilder private func seriesInfo(_ original: DemoCourse) -> some View {
        if !original.teacher.isEmpty { LabeledContent("教师", value: original.teacher) }
        LabeledContent("地点", value: original.room.isEmpty ? "地点待确认" : original.room)
        LabeledContent("时间", value: "\(original.startTime)–\(original.endTime)")
        LabeledContent("周次", value: original.weeks.sorted().map(String.init).joined(separator: "、"))
    }

    private func reminderSection(_ original: DemoCourse) -> some View {
        Section {
            Toggle(isOn: Binding(get: { original.remindersEnabled }, set: { enabled in
                if !store.setCourseReminders(enabled, courseID: original.id, termID: termID) {
                    activityMessage = store.errorMessage ?? "未能保存课程提醒。"
                }
            })) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("此课程允许提醒", systemImage: "bell")
                    if original.remindersEnabled {
                        Text(reminderSummary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .tint(DesignSystem.switchTint).disabled(store.storageReadOnly)
        }
    }

    private var reminderSummary: String {
        var labels: [String] = []
        if store.reminderPreview { labels.append("上课前 \(store.reminderMinutes) 分钟") }
        if store.endReminder { labels.append(store.endLead == 0 ? "下课时" : "下课前 \(store.endLead) 分钟") }
        return labels.isEmpty ? "请先在设置中打开上课或下课提醒" : labels.joined(separator: " · ")
    }

    @ViewBuilder private var courseActions: some View {
        Button("编辑整门课程", systemImage: "pencil") { editor = .series }
            .disabled(store.storageReadOnly)
        Button("单次停课或调课", systemImage: "calendar.badge.clock") { editor = .exception }
            .disabled(store.storageReadOnly)
        Button("添加一次补课", systemImage: "calendar.badge.plus") { editor = .makeup }
            .disabled(store.storageReadOnly)
    }

    private func startButton(_ item: CourseOccurrence?) -> some View {
        Button(liveStarted ? "已开启本次实时活动" : "开始本次实时活动", systemImage: "waveform") {
            if store.liveEnabled { startActivity() } else { confirmLive = true }
        }
        .disabled(!canStartActivity(item) || liveStarted)
    }

    private func startActivity() {
        guard let item = activityOccurrence, canStartActivity(item) else {
            activityMessage = "请核对当前学期和本次上课时间。"
            return
        }
        do {
            try CourseLiveActivities.shared.start(item, lead: store.reminderMinutes, termID: termID, appearance: store.appearance)
            if !store.liveEnabled { store.liveEnabled = true }
            liveStarted = true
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
    @State private var action: Adjustment?
    @State private var start = Date()
    @State private var end = Date()
    @State private var room = ""
    @State private var saveError: String?

    private enum Adjustment: String, CaseIterable, Identifiable {
        case reschedule = "调课"
        case cancel = "停课"
        var id: Self { self }
    }

    @State private var occurrences: [CourseOccurrence] = []
    private var items: [CourseOccurrence] {
        occurrences.filter { $0.courseID == course.id && ($0.end > store.now || $0.id == initialOccurrenceID) }
    }
    private var chosen: CourseOccurrence? { items.first { $0.id == selectedID } }
    private var exceptions: [CourseException] {
        store.termContents[termID]?.exceptions.filter { $0.courseID == course.id } ?? []
    }

    private var validationMessage: String? {
        guard action == .reschedule, let term = store.terms.first(where: { $0.id == termID }) else { return nil }
        guard end > start else { return "结束时间需要晚于开始时间。" }
        guard term.contains(start), term.contains(end) else { return "请选择这个学期内的日期。" }
        guard ScheduleRules.calendar.isDate(start, inSameDayAs: end) else { return "开始和结束时间需要在同一天。" }
        if let chosen {
            let normalized = room.trimmingCharacters(in: .whitespacesAndNewlines)
            let nextRoom = normalized.isEmpty ? course.room : normalized
            if chosen.start == start && chosen.end == end && chosen.room == nextRoom {
                return "请修改上课时间或教室。"
            }
        }
        if let conflict = occurrences.first(where: { $0.id != selectedID && $0.start < end && $0.end > start }) {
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
                    Picker("操作", selection: $action) {
                        Text("请选择").tag(nil as Adjustment?)
                        ForEach(Adjustment.allCases) { value in Text(value.rawValue).tag(Optional(value)) }
                    }
                    .disabled(chosen == nil)
                }
                if action == .reschedule {
                    DatePicker("新的开始时间", selection: newStart)
                    DatePicker("新的结束时间", selection: $end)
                    TextField("新的教室", text: $room)
                }
                Text("只影响选中的这一次课程，其他教学周保持不变。")
                if let validationMessage { Text(validationMessage).foregroundStyle(.secondary) }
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
                    Button("保存", action: saveSelection)
                    .disabled(chosen == nil || action == nil || validationMessage != nil || store.storageReadOnly)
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
        guard let chosen else { action = nil; return }
        let day = originalDay(of: chosen)
        let existing = exceptions.last { ScheduleRules.calendar.isDate($0.day, inSameDayAs: day) }
        action = existing.map { $0.cancelled ? .cancel : .reschedule }
        start = chosen.start
        end = chosen.end
        room = chosen.room
    }

    private func saveSelection() {
        guard let chosen, let action, validationMessage == nil else { return }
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
