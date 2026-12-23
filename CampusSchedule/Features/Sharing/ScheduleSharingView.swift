import SwiftUI

struct ScheduleSharingView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var sender: Sender?
    @State private var selected: Set<String> = []
    @State private var includeRooms = false
    @State private var includeTeachers = false
    @State private var preview: ScheduleEnvelope?
    @State private var issue: String?

    private struct Sender {
        let termID: String
        let term: PreviewStore.TermContent
        let courses: [DemoCourse]
        var all: Set<String> { Set(courses.map(\.id)) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        FreeTimeShareView()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("只分享空闲时间").font(.headline)
                                Text("约自习、找空档，隐藏所有课程信息")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "clock.badge.checkmark") }
                    }
                    .accessibilityIdentifier("schedule.share.free")
                }
                if let sender {
                    if store.activeTermID != sender.termID || store.termContents[sender.termID] != sender.term {
                        Section {
                            Text("课表有变化，请重新核对要分享的课程。")
                            Button("重新选择", action: load)
                        }
                    } else if sender.term.role == .teacher {
                        Section { Text("授课身份可分享空闲时间。要分享课程，请先切换到学生课表。") }
                    } else if sender.courses.isEmpty {
                        ContentUnavailableView("这个学期还没有课程", systemImage: "calendar",
                            description: Text("在课表中添加或导入课程后，就可以分享给同学。"))
                    } else {
                        options(sender)
                        selection(sender)
                    }
                }
            }
            .navigationTitle("分享课表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let sender, sender.term.role == .student, !sender.courses.isEmpty {
                        Button("预览") { prepare(sender) }
                            .disabled(selected.isEmpty || store.activeTermID != sender.termID
                                      || store.termContents[sender.termID] != sender.term)
                            .accessibilityIdentifier("schedule.share.preview")
                    }
                }
            }
            .onAppear { if sender == nil { load() } }
            .sheet(item: $preview) { item in
                ScheduleSharePreview(document: item.document) {
                    guard let sender else { return false }
                    return !store.storageReadOnly && sender.termID == store.activeTermID
                        && sender.term == store.termContents[sender.termID]
                }
            }
            .alert("暂时无法分享", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(issue ?? "") }
        }
    }

    private func options(_ sender: Sender) -> some View {
        Section {
            LabeledContent(sender.term.name, value: "\(sender.term.totalWeeks) 周")
            Toggle("包含教室", isOn: $includeRooms).accessibilityIdentifier("schedule.share.rooms")
            Toggle("包含任课老师", isOn: $includeTeachers).accessibilityIdentifier("schedule.share.teachers")
        } header: {
            Text("发给同学")
        } footer: {
            Text("只分享「\(sender.term.name)」中勾选的课程、作息、日期和相关调停课。学期名称、考试、待办、纪念日及登录信息不会写入文件。")
        }
    }

    private func selection(_ sender: Sender) -> some View {
        Section {
            ForEach(sender.courses) { course in
                let checked = selected.contains(course.id)
                Button {
                    if checked { selected.remove(course.id) } else { selected.insert(course.id) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(checked ? Color.primary : Color.secondary).font(.title3)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(course.title).font(.headline)
                            Text(scheduleSlot(course.weekday, course.startPeriod, course.endPeriod,
                                              course.weeks, sender.term.totalWeeks))
                                .font(.subheadline).foregroundStyle(.secondary)
                            let details = CourseDisplay.details([CourseDisplay.room(course.room), CourseDisplay.teacher(course.teacher)])
                            if !details.isEmpty {
                                Text(details).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("schedule.share.course.\(course.id)")
                .accessibilityValue(checked ? "已选择" : "未选择")
                .accessibilityAddTraits(checked ? .isSelected : [])
            }
        } header: {
            HStack {
                Text("已选 \(selected.count) / \(sender.courses.count) 条")
                Spacer()
                Button(selected == sender.all ? "取消全选" : "全选") {
                    selected = selected == sender.all ? [] : sender.all
                }.accessibilityIdentifier("schedule.share.all")
            }
        } footer: {
            Text("这里显示本机课程，点「预览」查看同学实际会收到的内容。")
        }
    }

    private func load() {
        let id = store.activeTermID
        guard let term = store.termContents[id] else { return }
        let courses = term.courses.filter { $0.teaching == nil }.sorted {
            ($0.weekday, $0.startPeriod, $0.title, $0.id) < ($1.weekday, $1.startPeriod, $1.title, $1.id)
        }
        sender = Sender(termID: id, term: term, courses: courses)
        selected = Set(courses.map(\.id))
        includeRooms = false
        includeTeachers = false
    }

    private func prepare(_ sender: Sender) {
        guard sender.termID == store.activeTermID, sender.term == store.termContents[sender.termID] else {
            issue = "课表已变化，请重新选择。"
            return
        }
        do {
            preview = try ScheduleEnvelope(document: sender.term.sharing(ids: selected, rooms: includeRooms, teachers: includeTeachers))
        } catch { issue = error.localizedDescription }
    }
}

struct ScheduleEnvelope: Identifiable {
    let id = UUID()
    let document: ClassmateSchedule
}

private struct ScheduleSharePreview: View {
    let document: ClassmateSchedule
    let isCurrent: @MainActor () -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var outgoing: OutgoingSchedule?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SharedTermSummary(term: document.term)
                    if !isCurrent() {
                        Label("课表已变化，请返回重新核对。", systemImage: "exclamationmark.circle")
                            .font(.subheadline)
                    }
                    Button("隔空投送或分享文件", systemImage: "square.and.arrow.up") {
                        guard isCurrent() else { errorMessage = "课表已变化，请返回重新核对。"; return }
                        do { outgoing = try OutgoingSchedule(document: document) }
                        catch { errorMessage = error.localizedDescription }
                    }
                    .disabled(!isCurrent() || outgoing != nil)
                    .accessibilityIdentifier("schedule.share.send")
                    .popover(item: $outgoing) { item in
                        ScheduleActivitySheet(item: item) { error in
                            outgoing = nil
                            errorMessage = error
                        }
                        .presentationCompactAdaptation(.sheet)
                        .presentationDetents([.medium, .large])
                    }
                } header: {
                    Text("同学会收到这些内容")
                } footer: {
                    Text("对方可用课间册打开 .kejiance 文件。请先核对课名中有没有私人信息。发出后无法收回，之后的改动不会自动同步。")
                }
                Section("课程安排 · \(document.lessons.count) 条") {
                    ForEach(document.lessons.indices, id: \.self) { index in
                        SharedLessonLabel(lesson: document.lessons[index], term: document.term)
                            .accessibilityIdentifier("schedule.share.lesson.\(index)")
                    }
                }
            }
            .navigationTitle("分享预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() } } }
            .alert("分享未完成", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }
}

private func scheduleSlot(_ day: Int, _ start: Int, _ end: Int, _ weeks: Set<Int>, _ total: Int) -> String {
    let period = start == end ? "第 \(start) 节" : "第 \(start)–\(end) 节"
    return "\(CourseSearch.weekdayName(day)) · \(period) · \(CourseSearch.weeksText(weeks, totalWeeks: total))"
}

struct SharedTermSummary: View {
    let term: ClassmateSchedule.Term
    var body: some View {
        LabeledContent("第一周周一", value: term.firstMonday)
        DisclosureGroup("共 \(term.totalWeeks) 周 · 每天 \(term.periods.count) 节") {
            Text("课程和调课时间均为北京时间").font(.footnote).foregroundStyle(.secondary)
            ForEach(term.periods.indices, id: \.self) { index in
                let period = term.periods[index]
                LabeledContent("第 \(index + 1) 节", value: "\(period.start)–\(period.end)")
                    .font(.subheadline.monospacedDigit())
            }
        }
    }
}

struct SharedLessonLabel: View {
    let lesson: ClassmateSchedule.Lesson
    let term: ClassmateSchedule.Term

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(lesson.title).font(.headline)
            Text(scheduleSlot(lesson.weekday, lesson.startPeriod, lesson.endPeriod, Set(lesson.weeks), term.totalWeeks))
                .font(.subheadline).foregroundStyle(.secondary)
            let details = CourseDisplay.details([lesson.room, lesson.teacher])
            if !details.isEmpty { Text(details).font(.subheadline) }
            ForEach(lesson.changes, id: \.originalWeek) { change in
                Text(description(change)).font(.footnote.weight(.medium))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func description(_ change: ClassmateSchedule.Change) -> String {
        if change.cancelled { return "第 \(change.originalWeek) 周停课" }
        guard let offset = change.newDayOffset, let start = change.start, let end = change.end,
              let first = term.startDate, let date = ScheduleRules.calendar.date(byAdding: .day, value: offset, to: first)
        else { return "第 \(change.originalWeek) 周有调整" }
        if offset == (change.originalWeek - 1) * 7 + lesson.weekday,
           start == term.periods[lesson.startPeriod - 1].start, end == term.periods[lesson.endPeriod - 1].end,
           let room = change.room {
            return "第 \(change.originalWeek) 周换到 \(room)"
        }
        let summary = "第 \(change.originalWeek) 周调至 \(ScheduleRules.lessonDay(date)) \(start)–\(end)"
        return CourseDisplay.details([summary, change.room])
    }
}
