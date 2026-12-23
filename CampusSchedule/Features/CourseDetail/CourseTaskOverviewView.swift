import SwiftUI

struct CourseTaskOverviewView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Row?
    @State private var adding = false
    @State private var addingCourse = false
    @State private var showingCourse: Row?
    @State private var actionError: String?
    @State private var feedback = 0
    private let combined: Bool

    init(combined: Bool = false) {
        self.combined = combined
    }

    private var includesBoth: Bool { combined && store.hasBothRoles }
    private var visibleTerms: [TermSummary] { includesBoth ? store.allTerms : store.terms }

    private struct Row: Identifiable {
        let term: TermSummary
        let role: ScheduleRole
        let course: DemoCourse
        let task: CourseTask
        var id: String { "\(term.id):\(task.id.uuidString)" }
    }

    private enum Group: String, CaseIterable {
        case overdue = "逾期"
        case today = "今天"
        case thisWeek = "本周"
        case later = "之后"
        case noDueDate = "无截止时间"
        case finished = "已完成"

        init(task: CourseTask, now: Date) {
            if task.isCompleted { self = .finished; return }
            guard let due = task.due else { self = .noDueDate; return }
            if AgendaTask.isOverdue(due: due, at: now) { self = .overdue; return }
            let calendar = ScheduleRules.calendar
            if calendar.isDate(due, inSameDayAs: now) { self = .today; return }
            let weekday = calendar.component(.weekday, from: now)
            let daysUntilNextMonday = 7 - (weekday + 5) % 7
            let nextMonday = calendar.date(byAdding: .day, value: daysUntilNextMonday, to: calendar.startOfDay(for: now)) ?? now
            self = due < nextMonday ? .thisWeek : .later
        }
    }

    private var rows: [Row] {
        visibleTerms.flatMap { term -> [Row] in
            guard let role = store.termContents[term.id]?.role else { return [] }
            return CourseTask.ordered(store.courseTasks(in: term.id)).compactMap { task in
                guard let course = store.course(withID: task.courseID, in: term.id) else { return nil }
                return Row(term: term, role: role, course: course, task: task)
            }
        }.sorted { ($0.task.due ?? .distantFuture) < ($1.task.due ?? .distantFuture) }
    }

    private var emptyMessage: String {
        if includesBoth { return "把上课和授课要做的事记在一起。" }
        return store.activeRole == .teacher ? "记下备课、批改或要带的材料。" : "记下作业、截止时间或需要带的东西。"
    }

    var body: some View {
        let hasCourses = visibleTerms.contains { !store.courses(in: $0.id).isEmpty }
        let allRows = rows
        NavigationStack {
            List {
                let grouped = Dictionary(grouping: allRows, by: { Group(task: $0.task, now: store.now) })
                ForEach(Group.allCases, id: \.self) { group in
                    if let entries = grouped[group] {
                        Section(group.rawValue) {
                            ForEach(entries) { row in taskRow(row) }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .overlay {
                if allRows.isEmpty {
                    ContentUnavailableView {
                        Label("还没有课程待办", systemImage: "checklist")
                    } description: {
                        Text(hasCourses ? emptyMessage : "请先添加课程，再为它安排待办。")
                    } actions: {
                        Button(hasCourses ? "添加待办" : "添加课程") {
                            if hasCourses { adding = true }
                            else if !store.beginCalendarIfNeeded(.manual, in: store.todayTermID) { addingCourse = true }
                        }
                        .buttonStyle(.bordered).disabled(store.storageReadOnly)
                    }
                }
            }
            .navigationTitle("待办总览")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: feedback)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                if hasCourses {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("添加待办", systemImage: "plus") { adding = true }
                            .disabled(store.storageReadOnly).accessibilityIdentifier("course-task.overview.add")
                    }
                }
            }
            .sheet(isPresented: $adding) { CourseTaskEditor(now: store.now, combined: includesBoth) }
            .sheet(isPresented: $addingCourse) { CourseEditorView(targetTermID: store.todayTermID) }
            .sheet(item: $editing) { row in
                CourseTaskEditor(task: row.task, termID: row.term.id, now: store.now, combined: includesBoth)
            }
            .sheet(item: $showingCourse) { row in
                CourseDetailView(course: row.course, linkedTermID: row.term.id)
            }
            .alert("未能更新待办", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(actionError ?? "") }
        }
    }

    private var saveError: String { store.errorMessage ?? "课程或待办已变化，请返回后重试。" }

    private func taskRow(_ row: Row) -> some View {
        let source = CourseTaskSource.label(row.course, term: row.term.name, role: row.role, combined: includesBoth)
        return HStack(spacing: 8) {
            Button {
                if store.setTaskCompletion(!row.task.isCompleted, matching: row.task, termID: row.term.id) {
                    feedback += 1
                } else { actionError = saveError }
            } label: {
                Image(systemName: row.task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.task.isCompleted ? "将\(row.task.title)标为未完成" : "完成\(row.task.title)")
            .accessibilityHint(source)
            .disabled(store.storageReadOnly)
            Button { editing = row } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.task.title).strikethrough(row.task.isCompleted)
                    Text(source)
                        .font(.caption).foregroundStyle(.secondary)
                    if let due = row.task.due {
                        Text(CourseTaskDueLabel.text(due, now: store.now, completed: row.task.isCompleted))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(store.storageReadOnly)
            .accessibilityHint("编辑待办")
            .accessibilityIdentifier("course-task.overview.edit.\(row.term.id).\(row.course.id).\(row.task.title)")
        }
        .swipeActions(allowsFullSwipe: false) {
            Button("查看课程", systemImage: "book") { showingCourse = row }
            Button("删除待办", systemImage: "trash", role: .destructive) {
                if !store.courseTasks(in: row.term.id).contains(row.task) {
                    actionError = "待办已更新或移除，请确认后重试。"
                } else if !store.updateCourseTask(row.task, termID: row.term.id, deleting: true) {
                    actionError = saveError
                }
            }
            .disabled(store.storageReadOnly)
        }
        .contextMenu {
            Button("查看课程", systemImage: "book") { showingCourse = row }
            Button("编辑待办", systemImage: "pencil") { editing = row }
                .disabled(store.storageReadOnly)
        }
    }
}
