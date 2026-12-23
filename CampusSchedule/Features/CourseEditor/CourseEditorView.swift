import SwiftUI

struct CourseEditorView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var room = ""
    @State private var teacher = ""
    @State private var initialRole: ScheduleRole?
    @State private var groups = ""
    @State private var campus = ""
    @State private var taskCode = ""
    @State private var weekday = 0
    @State private var startPeriod = 5
    @State private var endPeriod = 6
    @State private var color = CourseColor.blue
    @AppStorage("schedule.usesCourseColors") private var usesCourseColors = false
    @State private var draftColorMode: Bool?
    @State private var frequency = CourseRepetition.everyWeek
    @State private var customWeeks: Set<Int> = []
    @State private var singleWeek = 1
    @State private var initialDay: CourseDayTarget?
    @State private var draftID = UUID().uuidString
    @State private var pendingConflicts: [ScheduleConflict]?
    @State private var originalCourse: DemoCourse?
    @State private var makeupDate = Date()
    @State private var formTermID: String?
    @State private var saveError: String?
    var editing: DemoCourse? = nil
    var template: DemoCourse? = nil
    var targetTermID: String? = nil
    var suggestedDay: Date? = nil
    var dayTarget: CourseDayTarget? = nil
    var onSaved: (() -> Void)? = nil
    private let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    private var selectedTermID: String { formTermID ?? dayTarget?.term.id ?? targetTermID ?? store.activeTermID }
    private var term: TermSummary? { store.allTerms.first { $0.id == selectedTermID } }
    private var role: ScheduleRole? { store.termContents[selectedTermID]?.role }
    private var isTeaching: Bool { (initialRole ?? role) == .teacher }
    private var requiresGroup: Bool { editing == nil || editing?.teaching?.groups.isEmpty == false }
    private var groupNames: [String] {
        // 未动过的导入班名可能本身带分隔符，避免只改地点却拆开班名。
        if let existing = (originalCourse ?? editing ?? template)?.teaching, groups == existing.groupLabel {
            return existing.groups
        }
        return TeachingAssignment.parseGroups(groups)
    }
    private var missingGroup: Bool { isTeaching && requiresGroup && groupNames.isEmpty }
    private var assignment: TeachingAssignment? {
        guard isTeaching else { return nil }
        let value = TeachingAssignment(groups: groupNames,
                                       campus: campus.trimmingCharacters(in: .whitespacesAndNewlines),
                                       taskCode: taskCode.trimmingCharacters(in: .whitespacesAndNewlines))
        return value.isValid ? value : nil
    }
    private var periods: [DemoPeriod] { store.periods(in: selectedTermID) }
    private var totalWeeks: Int { term?.totalWeeks ?? 1 }
    private var makeupWeekday: Int { (ScheduleRules.calendar.component(.weekday, from: makeupDate) + 5) % 7 }
    private var addingByDate: Bool { editing == nil && template == nil && (dayTarget != nil || suggestedDay != nil) }
    private var dateIssue: String? {
        guard addingByDate, formTermID != nil else { return nil }
        guard let initialDay, initialDay.matches(term: term, role: role) else {
            return "所选日期的学期或身份有变化，请重新选择日期。"
        }
        if initialDay.term.courseDay(week: initialDay.week, weekday: initialDay.weekday) != initialDay.day {
            return "日期与课表中的星期不一致，请先在「学期与作息」核对第一周周一。"
        }
        return nil
    }

    private var weeks: Set<Int> {
        if template != nil, let term {
            guard term.contains(makeupDate) else { return [] }
            return [ScheduleRules.week(on: makeupDate, semesterStart: term.startDate)]
        }
        return frequency.weeks(total: totalWeeks, singleWeek: singleWeek, customWeeks: customWeeks)
    }

    private var firstLesson: String? {
        guard editing == nil, template == nil, dateIssue == nil, let term, let week = weeks.min(),
              let selectedPeriods else { return nil }
        guard let first = term.courseDay(week: week, weekday: weekday) else { return nil }
        let prefix = weeks.count == 1 ? "本次" : "首次"
        return "\(prefix) · 第 \(week) 周 · \(ScheduleRules.lessonDay(first, includeYear: true)) · \(selectedPeriods.start.start)–\(selectedPeriods.end.end)"
    }

    /// 只重新展开正在编辑的课程，保留调停课，用与日历相同的实际课次比较。
    /// 延续已有的课程冲突限制。与考试撞期则允许确认后保留。
    private var timeConflicts: [ScheduleConflict] {
        guard var content = store.termContents[selectedTermID], let draftCourse else { return [] }
        let before = store.occurrences(in: selectedTermID)
        content.courses = [draftCourse]
        let updated = PreviewStore.occurrences(in: content, termID: selectedTermID)
        let after = before.filter { $0.courseID != draftCourse.id } + updated
        return ScheduleConflicts.newOverlaps(before: before, after: after, exams: content.exams)
    }

    private func conflictMessage(_ other: ScheduleConflict) -> String {
        let week = term.map { ScheduleRules.week(on: other.start, semesterStart: $0.startDate) }
        let prefix = week.map { "第 \($0) 周" } ?? ""
        return "\(prefix)与「\(other.title)」\(ScheduleRules.time(other.start))–\(ScheduleRules.time(other.end)) 重叠，请调整时间或周次。"
    }

    private var selectedPeriods: (start: DemoPeriod, end: DemoPeriod)? {
        guard periods.indices.contains(startPeriod - 1),
              periods.indices.contains(endPeriod - 1), startPeriod <= endPeriod else { return nil }
        return (periods[startPeriod - 1], periods[endPeriod - 1])
    }

    var body: some View {
        let conflicts = timeConflicts
        let overlap = conflicts.first { $0.kind == .course }
        NavigationStack {
            Form {
                Section {
                    if let dateIssue {
                        Label(dateIssue, systemImage: "exclamationmark.triangle")
                    } else if addingByDate, let term, let role {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(CourseDisplay.details([role.title, term.name])).font(.headline)
                            Text(term.courseDateRange).font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("course-editor.target")
                    }
                    HStack(spacing: 12) {
                        InkBadge(symbol: .course(title), size: 32)
                        TextField("课程名称", text: $title).font(.title3.weight(.semibold))
                    }
                    TextField("上课地点，例如 A 楼 302", text: $room)
                    if !isTeaching { TextField("任课教师（选填）", text: $teacher) }
                } header: { Text("课程信息") }

                if isTeaching { teachingFields }

                Section {
                    if template != nil, let term {
                        let date = Binding(get: { min(term.endDate, max(term.startDate, makeupDate)) },
                                           set: { makeupDate = $0 })
                        DatePicker("补课日期", selection: date, in: term.startDate...term.endDate,
                                   displayedComponents: .date)
                    } else {
                        if addingByDate {
                            Picker("重复", selection: $frequency) {
                                ForEach(CourseRepetition.allCases, id: \.self) { option in
                                    Text(option.rawValue).tag(option)
                                }
                            }
                            .pickerStyle(.menu)
                            .accessibilityIdentifier("course-editor.repeat")
                        }
                        Picker("星期", selection: $weekday) {
                            ForEach(0..<7, id: \.self) { Text(weekdays[$0]).tag($0) }
                        }
                    }
                    Picker("开始节次", selection: Binding(get: { startPeriod }, set: { value in
                        startPeriod = value
                        endPeriod = max(endPeriod, value)
                    })) {
                        ForEach(1...max(1, periods.count), id: \.self) { Text("第 \($0) 节").tag($0) }
                    }
                    Picker("结束节次", selection: $endPeriod) {
                        ForEach(startPeriod...max(startPeriod, periods.count), id: \.self) { Text("第 \($0) 节").tag($0) }
                    }
                    if let firstLesson {
                        Text(firstLesson).font(.subheadline.monospacedDigit())
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("course-editor.first-lesson")
                        if frequency == .everyWeek {
                            Text("本学期每周一次，共 \(totalWeeks) 次。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if let selectedPeriods {
                        LabeledContent("对应时间", value: "\(selectedPeriods.start.start)–\(selectedPeriods.end.end)")
                            .foregroundStyle(.secondary)
                    }
                } header: { Text("上课时间") } footer: {
                    if let overlap {
                        Label(conflictMessage(overlap), systemImage: "exclamationmark.circle").foregroundStyle(.primary)
                    } else {
                        ScheduleConflictWarning(conflicts: conflicts)
                    }
                }

                Section {
                    Toggle("课表显示课程颜色", isOn: Binding(
                        get: { draftColorMode ?? usesCourseColors },
                        set: { draftColorMode = $0 }
                    ))
                    .tint(DesignSystem.switchTint)
                    if draftColorMode ?? usesCourseColors { courseColors }
                } header: { Text("外观") }

                if template == nil && (!addingByDate || frequency == .once || frequency == .custom) {
                    weekSection
                }

            }
            .navigationTitle(template != nil ? "添加一次补课" : editing == nil ? "添加课程" : "编辑课程").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "添加" : "保存") { addCourse() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || term == nil || missingGroup || store.storageReadOnly || dateIssue != nil
                                  || weeks.isEmpty || overlap != nil || selectedPeriods == nil)
                }
            }
            .confirmingScheduleConflicts($pendingConflicts) { approved in addCourse(approved: approved) }
            .task {
                guard formTermID == nil else { return }
                formTermID = selectedTermID
                initialRole = role
                originalCourse = editing ?? template
                if let teaching = originalCourse?.teaching {
                    groups = teaching.groupLabel
                    campus = teaching.campus
                    taskCode = teaching.taskCode
                }
                if let template {
                    title = template.title
                    room = CourseDisplay.room(template.room) ?? ""
                    teacher = CourseDisplay.teacher(template.teacher) ?? ""
                    startPeriod = template.startPeriod; endPeriod = template.endPeriod; color = template.color
                    if let term { makeupDate = min(term.endDate, max(term.startDate, store.now)) }
                }
                if let editing {
                    title = editing.title
                    room = CourseDisplay.room(editing.room) ?? ""
                    teacher = CourseDisplay.teacher(editing.teacher) ?? ""
                    weekday = editing.weekday
                    startPeriod = editing.startPeriod; endPeriod = editing.endPeriod; color = editing.color
                    customWeeks = editing.weeks
                    switch WeekPattern.infer(from: editing.weeks, totalWeeks: totalWeeks) {
                    case .everyWeek: frequency = .everyWeek
                    case .odd: frequency = .odd
                    case .even: frequency = .even
                    case .custom: frequency = .custom
                    }
                } else if let term {
                    if addingByDate, let role {
                        let target = dayTarget ?? suggestedDay.flatMap { CourseDayTarget(day: $0, term: term, role: role) }
                        initialDay = target
                        if let target {
                            weekday = target.weekday
                            singleWeek = target.week
                            customWeeks = [target.week]
                            frequency = .once
                        }
                    } else {
                        customWeeks = [min(totalWeeks, max(1, ScheduleRules.week(on: store.now, semesterStart: term.startDate)))]
                    }
                }
                #if targetEnvironment(simulator)
                if editing == nil && template == nil && store.isPreview &&
                    ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SHEET"] == "course" {
                    title = "线性代数"; room = "教学楼 A · 206"; teacher = "李老师"; frequency = .even
                }
                #endif
                // 新建课程按已用颜色轮换，避免所有新课程都是同一种颜色。
                if editing == nil && template == nil {
                    let palette = CourseColor.allCases
                    color = palette[store.courses(in: selectedTermID).count % palette.count]
                }
                startPeriod = min(startPeriod, max(1, periods.count))
                endPeriod = min(endPeriod, max(1, periods.count))
            }
            .alert("未能保存课程", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(saveError ?? "") }
        }
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
        .presentationDetents([.large])
    }

    private var weekSection: some View {
        Section {
            if !addingByDate {
                Picker("重复", selection: $frequency) {
                    Text("每周").tag(CourseRepetition.everyWeek)
                    Text("单周").tag(CourseRepetition.odd)
                    Text("双周").tag(CourseRepetition.even)
                    Text("指定").tag(CourseRepetition.custom)
                }
                .pickerStyle(.segmented)
            }
            if frequency == .custom || frequency == .once {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 8) {
                    ForEach(1...totalWeeks, id: \.self) { week in
                        let selected = frequency == .once ? singleWeek == week : customWeeks.contains(week)
                        Button {
                            if frequency == .once {
                                singleWeek = week
                                customWeeks = [week]
                            } else if customWeeks.contains(week) {
                                customWeeks.remove(week)
                            } else {
                                customWeeks.insert(week)
                            }
                        } label: {
                            Text("\(week)").font(.subheadline.monospacedDigit())
                                .foregroundStyle(selected ? DesignSystem.inverse : Color.primary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(selected ? DesignSystem.accent : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(week) 周")
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                    }
                }
            }
        } header: { Text("上课周次") } footer: {
            if frequency == .once { Text("只添加第 \(singleWeek) 周的这一次课。") }
            else { Text("已选择 \(weeks.count) 个教学周。指定周次适合短学期课程或集中授课。") }
        }
    }

    private var courseColors: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("课表颜色", value: color.name)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(CourseColor.allCases, id: \.self) { option in
                    Button { color = option } label: {
                        Circle()
                            .fill(option.accentColor)
                            .frame(width: 27, height: 27)
                            .overlay {
                                if color == option {
                                    Image(systemName: "checkmark.circle.fill")
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.black, .white)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.name)
                    .accessibilityAddTraits(color == option ? [.isSelected] : [])
                }
            }
        }
    }

    private var teachingFields: some View {
        Section {
            TextField(requiresGroup ? "教学班，例如 计科 1 班" : "教学班（选填）", text: $groups)
                .accessibilityLabel(requiresGroup ? "教学班，必填" : "教学班，选填")
                .accessibilityHint("合班请用顿号、逗号或斜杠分隔")
                .accessibilityIdentifier("teacher.groups")
            TextField("校区（选填）", text: $campus)
                .accessibilityIdentifier("teacher.campus")
            TextField("教务任务编号（选填）", text: $taskCode)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("teacher.taskCode")
        } header: {
            Text("授课信息")
        } footer: {
            if groupNames.count > 1 {
                Text("合班授课 · \(groupNames.count) 个班共用这门课的教案和进度。")
            } else {
                Text(missingGroup ? "请填写至少一个教学班。合班可用顿号、逗号或斜杠分隔。"
                                  : "合班授课时，用顿号、逗号或斜杠分隔班名。")
            }
        }
    }

    private var draftCourse: DemoCourse? {
        guard !weeks.isEmpty, let selectedPeriods else { return nil }
        let room = room.trimmingCharacters(in: .whitespacesAndNewlines)
        let teacher = teacher.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = editing == nil ? nil : (originalCourse ?? editing)
        var value = DemoCourse(
            id: existing?.id ?? draftID, sourceID: existing?.sourceID,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            room: room.isEmpty ? "地点待定" : room,
            teacher: isTeaching ? (existing?.teacher ?? "") : (teacher.isEmpty ? "教师待定" : teacher),
            weekday: template == nil ? weekday : makeupWeekday,
            startPeriod: startPeriod, endPeriod: endPeriod,
            startTime: selectedPeriods.start.start, endTime: selectedPeriods.end.end,
            color: color, weeks: weeks)
        value.teaching = assignment
        return value
    }

    private func addCourse(approved: [ScheduleConflict] = []) {
        if let dateIssue { saveError = dateIssue; return }
        guard !store.storageReadOnly, !missingGroup, let value = draftCourse, !value.title.isEmpty else { return }
        guard let initialRole, initialRole == role else {
            saveError = "学期已调整，请重新打开课程。"
            return
        }
        if let originalCourse, store.courses(in: selectedTermID).first(where: { $0.id == originalCourse.id }) != originalCourse {
            saveError = "课程已更新，请重新打开后编辑。"
            return
        }
        let conflicts = timeConflicts
        if let overlap = conflicts.first(where: { $0.kind == .course }) {
            saveError = conflictMessage(overlap)
            return
        }
        if !conflicts.isEmpty && approved != conflicts { pendingConflicts = conflicts; return }
        if store.saveCourse(value, replacingExisting: editing != nil, termID: selectedTermID) {
            if let draftColorMode { usesCourseColors = draftColorMode }
            onSaved?()
            dismiss()
        }
        else { saveError = store.errorMessage ?? "请检查学期和课程设置后重试。" }
    }
}
