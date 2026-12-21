import SwiftUI

struct CourseTaskSection: View {
    @Environment(PreviewStore.self) private var store
    @Binding var editing: CourseTask?
    @State private var actionError: String?
    @State private var feedback = 0
    let courseID: String
    let termID: String

    var body: some View {
        let tasks = CourseTask.ordered(store.courseTasks(in: termID).filter { $0.courseID == courseID })
        let hasFutureAlerts = tasks.contains { task in
            guard !task.isCompleted, let due = task.due, let reminder = task.reminder else { return false }
            return reminder.date(for: due) > store.now
        }
        Section {
            if tasks.isEmpty {
                addButton
            } else {
                ForEach(tasks) { task in taskRow(task) }
            }
        } header: {
            if !tasks.isEmpty {
                HStack {
                    Text("课程待办").font(.headline).foregroundStyle(.primary)
                    Spacer()
                    addButton.labelStyle(.iconOnly)
                }
                .textCase(nil)
            }
        } footer: {
            if hasFutureAlerts { NotificationPermissionPrompt() }
        }
        .listRowBackground(DesignSystem.inkCard)
        .sensoryFeedback(.selection, trigger: feedback)
        .alert("未能更新待办", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("好") { actionError = nil }
        } message: { Text(actionError ?? "") }
    }

    private var addButton: some View {
        Button { editing = CourseTask(courseID: courseID) } label: {
            Label("添加课程待办", systemImage: "plus.circle")
                .font(.body).foregroundStyle(.primary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("course-task.add")
        .disabled(store.storageReadOnly)
    }

    private func taskRow(_ task: CourseTask) -> some View {
        HStack(spacing: 6) {
            Button {
                if store.setTaskCompletion(!task.isCompleted, matching: task, termID: termID) {
                    feedback += 1
                } else {
                    actionError = store.errorMessage ?? "待办已更新或移除，请确认后重试。"
                }
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .foregroundStyle(task.isCompleted ? Color.secondary : DesignSystem.accent)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(task.isCompleted ? "将\(task.title)标为未完成" : "完成\(task.title)")
            .accessibilityIdentifier("course-task.toggle.\(task.title)")

            Button { editing = task } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.title).foregroundStyle(task.isCompleted ? .secondary : .primary)
                            .strikethrough(task.isCompleted)
                        if let due = task.due {
                            HStack(spacing: 4) {
                                Text(CourseTaskDueLabel.text(due, now: store.now, completed: task.isCompleted))
                                if !task.isCompleted, let reminder = task.reminder,
                                   reminder.date(for: due) > store.now {
                                    Image(systemName: "bell")
                                        .accessibilityLabel("计划\(reminder.label)提醒")
                                }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("编辑待办")
        }
        .disabled(store.storageReadOnly)
        .swipeActions(allowsFullSwipe: false) {
            Button("删除待办", systemImage: "trash", role: .destructive) {
                if !store.updateCourseTask(task, termID: termID, deleting: true) {
                    actionError = store.errorMessage ?? "请确认课程仍在原学期。"
                }
            }
                .disabled(store.storageReadOnly)
        }
    }
}

struct CourseTaskEditor: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var hasDue: Bool
    @State private var due: Date
    @State private var reminder: CourseTaskReminder?
    @State private var owner: CourseTaskOwner?
    private let initial: CourseTask?

    /// A task opened in its course is pinned to that term. A new task from the overview asks for a course.
    init(task: CourseTask? = nil, termID: String? = nil, now: Date) {
        initial = task
        let owner = task.flatMap { task in termID.map { CourseTaskOwner(termID: $0, courseID: task.courseID) } }
        _owner = State(initialValue: owner)
        _title = State(initialValue: task?.title ?? "")
        _hasDue = State(initialValue: task?.due != nil)
        _reminder = State(initialValue: task?.reminder)
        let tomorrow = ScheduleRules.calendar.date(byAdding: .day, value: 1, to: now) ?? now
        _due = State(initialValue: task?.due ?? ScheduleRules.calendar.dateInterval(of: .minute, for: tomorrow)?.start ?? tomorrow)
    }

    private var ownerTitle: String {
        guard let owner, let course = store.course(withID: owner.courseID, in: owner.termID),
              let term = store.termContents[owner.termID] else { return "选择课程" }
        return "\(course.title) · \(term.name)"
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var reminderTime: Date? {
        guard hasDue, initial?.isCompleted != true else { return nil }
        return reminder?.date(for: due)
    }

    private var requestsNotification: Bool {
        guard let reminderTime, reminderTime > store.now else { return false }
        return initial?.reminder != reminder || initial?.due != due
    }

    var body: some View {
        EventEditorForm(title: "课程待办", validationError: nil, requestsNotification: requestsNotification,
                        saveDisabled: trimmedTitle.isEmpty || owner == nil,
                        onSave: save, onCancel: { dismiss() }) {
            Section {
                if initial == nil {
                    NavigationLink {
                        CourseTaskOwnerList(selection: $owner)
                    } label: {
                        Label(ownerTitle, systemImage: "book")
                    }
                    .accessibilityIdentifier("course-task.owner")
                }
                TextField("例如交作业、带实验服", text: $title)
                    .accessibilityIdentifier("course-task.title")
            }
            Section {
                Toggle("设置截止时间", isOn: $hasDue)
                    .tint(DesignSystem.switchTint)
                    .accessibilityIdentifier("course-task.has-due")
                if hasDue {
                    DatePicker("截止时间", selection: $due)
                    Picker("待办提醒", selection: $reminder) {
                        Text("不提醒").tag(nil as CourseTaskReminder?)
                        ForEach(CourseTaskReminder.allCases, id: \.self) { choice in
                            Text(choice.label).tag(Optional(choice))
                        }
                    }
                    .accessibilityIdentifier("course-task.reminder")
                }
            } footer: {
                if hasDue, reminder != nil {
                    if let reminderTime {
                        if reminderTime > store.now {
                            Text(eventReminderSummary([reminderTime], now: store.now))
                            NotificationPermissionPrompt(askOnSave: requestsNotification)
                        } else {
                            Text("提醒时间已过。请调整提醒或截止时间。")
                        }
                    } else {
                        Text("已完成的待办暂停提醒。")
                    }
                }
            }
        }
    }

    private func save() -> String? {
        guard let owner else { return "请先选择课程。" }
        var draft = initial ?? CourseTask(courseID: owner.courseID)
        if let initial, initial.isValid,
           store.courseTasks(in: owner.termID).first(where: { $0.id == initial.id }) != initial {
            return "待办已更新或移除，请返回列表重新打开。"
        }
        draft.title = trimmedTitle
        draft.due = hasDue ? due : nil
        draft.reminder = hasDue ? reminder : nil
        guard store.updateCourseTask(draft, termID: owner.termID) else {
            return store.errorMessage ?? "未能保存待办。请确认课程仍在原学期。"
        }
        dismiss()
        return nil
    }
}

private struct CourseTaskOwner: Equatable {
    let termID: String
    let courseID: String
}

private struct CourseTaskOwnerList: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: CourseTaskOwner?
    @State private var search = ""

    private struct GroupedCourses: Identifiable {
        let term: TermSummary
        let courses: [DemoCourse]
        var id: String { term.id }
    }

    private var groups: [GroupedCourses] {
        let filter = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = store.terms
        let current = store.todayTermID
        let ordered = terms.filter { $0.id == current } + terms.filter { $0.id != current }
        return ordered.compactMap { term in
            let courses = store.courses(in: term.id).filter {
                filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter)
                    || CourseDisplay.room($0.room)?.localizedCaseInsensitiveContains(filter) == true
                    || CourseDisplay.teacher($0.teacher)?.localizedCaseInsensitiveContains(filter) == true
            }
            return courses.isEmpty ? nil : GroupedCourses(term: term, courses: courses)
        }
    }

    var body: some View {
        let filtered = groups
        List {
            ForEach(filtered) { group in
                Section(group.term.name) {
                    ForEach(group.courses) { course in
                        let target = CourseTaskOwner(termID: group.term.id, courseID: course.id)
                        Button {
                            selection = target
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                InkBadge(symbol: .course(course.title), size: 28)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(course.title).font(.headline)
                                    Text(schedule(course)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selection == target { Image(systemName: "checkmark") }
                            }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("course-task.owner.\(group.term.id).\(course.id)")
                    }
                }
            }
        }
        .navigationTitle("选择课程")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索课程、教室或教师")
        .overlay {
            if filtered.isEmpty { ContentUnavailableView.search(text: search) }
        }
    }

    private func schedule(_ course: DemoCourse) -> String {
        let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let day = weekdays.indices.contains(course.weekday) ? weekdays[course.weekday] : ""
        return CourseDisplay.details([day, course.startTime, CourseDisplay.room(course.room), CourseDisplay.teacher(course.teacher)])
    }
}

enum CourseTaskDueLabel {
    static func text(_ due: Date, now: Date, completed: Bool = false) -> String {
        let calendar = ScheduleRules.calendar
        let day: String
        if calendar.isDate(due, inSameDayAs: now) {
            day = "今天"
        } else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
                  calendar.isDate(due, inSameDayAs: tomorrow) {
            day = "明天"
        } else {
            let year = calendar.isDate(due, equalTo: now, toGranularity: .year) ? "" : "\(calendar.component(.year, from: due))年"
            day = "\(year)\(calendar.component(.month, from: due))月\(calendar.component(.day, from: due))日"
        }
        return "\(!completed && due < now ? "已逾期 · " : "")\(day) \(ScheduleRules.time(due))"
    }
}
