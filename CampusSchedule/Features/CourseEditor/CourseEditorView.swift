import SwiftUI

struct CourseEditorView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var room = ""
    @State private var teacher = ""
    @State private var weekday = 0
    @State private var startPeriod = 5
    @State private var endPeriod = 6
    @State private var color = CourseColor.blue
    @AppStorage("schedule.usesCourseColors") private var usesCourseColors = false
    @State private var draftColorMode: Bool?
    @State private var frequency = "每周"
    @State private var customWeeks: Set<Int> = []
    @State private var scheduledByDay: [Date: [CourseOccurrence]] = [:]
    @State private var makeupDate = Date()
    @State private var formTermID: String?
    @State private var saveError: String?
    var editing: DemoCourse? = nil
    var template: DemoCourse? = nil
    var targetTermID: String? = nil
    var suggestedDay: Date? = nil
    private let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    private var selectedTermID: String { formTermID ?? targetTermID ?? store.activeTermID }
    private var term: TermSummary? { store.terms.first { $0.id == selectedTermID } }
    private var periods: [DemoPeriod] { store.periods(in: selectedTermID) }
    private var totalWeeks: Int { term?.totalWeeks ?? 1 }
    private var makeupWeekday: Int { (ScheduleRules.calendar.component(.weekday, from: makeupDate) + 5) % 7 }

    private var weeks: Set<Int> {
        if template != nil, let term {
            guard term.contains(makeupDate) else { return [] }
            return [ScheduleRules.week(on: makeupDate, semesterStart: term.startDate)]
        }
        let all = Set(1...totalWeeks)
        switch frequency {
        case "单周": return all.filter { $0 % 2 == 1 }
        case "双周": return all.filter { $0 % 2 == 0 }
        case "指定": return customWeeks.intersection(all)
        default: return all
        }
    }

    /// Check actual days. A cancelled class frees a slot, a moved one occupies its new slot.
    /// Existing imported conflicts may be edited without enlarging the overlap.
    private var conflict: String? {
        guard let term, let selectedPeriods else { return nil }
        let calendar = ScheduleRules.calendar
        let exceptions = store.termContents[selectedTermID]?.exceptions ?? []
        for week in weeks.sorted() {
            let offset = (week - 1) * 7 + (template == nil ? weekday : makeupWeekday)
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: term.startDate)),
                  let others = scheduledByDay[day] else { continue }
            if let editing, let change = exceptions.last(where: {
                $0.courseID == editing.id && calendar.isDate($0.day, inSameDayAs: day)
            }), change.cancelled || (change.start != nil && change.end != nil) { continue }
            guard let start = ScheduleRules.date(day: day, time: selectedPeriods.start.start),
                  let end = ScheduleRules.date(day: day, time: selectedPeriods.end.end) else { continue }
            let editingID = editing.map { "\($0.id):\(Int(day.timeIntervalSince1970))" }
            for other in others where other.id != editingID && other.start < end && other.end > start {
                if let editing, editing.weekday == weekday, editing.weeks.contains(week),
                   let oldStart = ScheduleRules.date(day: day, time: editing.startTime),
                   let oldEnd = ScheduleRules.date(day: day, time: editing.endTime),
                   oldStart <= max(start, other.start), oldEnd >= min(end, other.end) {
                    continue
                }
                return "第 \(week) 周与「\(other.title)」\(ScheduleRules.time(other.start))–\(ScheduleRules.time(other.end)) 重叠，请调整时间或周次。"
            }
        }
        return nil
    }

    private var selectedPeriods: (start: DemoPeriod, end: DemoPeriod)? {
        guard periods.indices.contains(startPeriod - 1),
              periods.indices.contains(endPeriod - 1), startPeriod <= endPeriod else { return nil }
        return (periods[startPeriod - 1], periods[endPeriod - 1])
    }

    var body: some View {
        let overlap = conflict
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        InkBadge(symbol: .course(title), size: 32)
                        TextField("课程名称", text: $title).font(.title3.weight(.semibold))
                    }
                    TextField("上课地点，例如 A 楼 302", text: $room)
                    TextField("任课教师（选填）", text: $teacher)
                } header: { Text("课程信息") }

                Section {
                    if template != nil, let term {
                        let date = Binding(get: { min(term.endDate, max(term.startDate, makeupDate)) },
                                           set: { makeupDate = $0 })
                        DatePicker("补课日期", selection: date, in: term.startDate...term.endDate,
                                   displayedComponents: .date)
                    } else {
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
                    if let selectedPeriods {
                        LabeledContent("对应时间", value: "\(selectedPeriods.start.start)–\(selectedPeriods.end.end)")
                            .foregroundStyle(.secondary)
                    }
                } header: { Text("上课时间") }
                footer: {
                    if let overlap { Label(overlap, systemImage: "exclamationmark.circle").foregroundStyle(.primary) }
                }

                Section {
                    Toggle("课表显示课程颜色", isOn: Binding(
                        get: { draftColorMode ?? usesCourseColors },
                        set: { draftColorMode = $0 }
                    ))
                    .tint(DesignSystem.switchTint)
                    if draftColorMode ?? usesCourseColors { courseColors }
                }
                header: { Text("外观") }

                if template == nil {
                    Section {
                        Picker("重复", selection: $frequency) {
                            ForEach(["每周", "单周", "双周", "指定"], id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if frequency == "指定" {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 8) {
                                ForEach(1...totalWeeks, id: \.self) { week in
                                    Button {
                                        if customWeeks.contains(week) { customWeeks.remove(week) }
                                        else { customWeeks.insert(week) }
                                    } label: {
                                        Text("\(week)").font(.subheadline.monospacedDigit())
                                            .foregroundStyle(customWeeks.contains(week) ? DesignSystem.inverse : Color.primary)
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .background(customWeeks.contains(week) ? DesignSystem.accent : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("第 \(week) 周")
                                    .accessibilityAddTraits(customWeeks.contains(week) ? [.isSelected] : [])
                                }
                            }
                        }
                    } header: { Text("上课周次") }
                    footer: { Text("已选择 \(weeks.count) 个教学周。指定周次适合短学期课程或集中授课。") }
                }

            }
            .navigationTitle(template != nil ? "添加一次补课" : editing == nil ? "添加课程" : "编辑课程").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "添加" : "保存") { addCourse() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || term == nil || store.storageReadOnly || weeks.isEmpty || overlap != nil || selectedPeriods == nil)
                }
            }
            .onChange(of: store.termContents[selectedTermID], initial: true) { _, _ in
                scheduledByDay = Dictionary(grouping: store.occurrences(in: selectedTermID)) {
                    ScheduleRules.calendar.startOfDay(for: $0.start)
                }
            }
            .task {
                guard formTermID == nil else { return }
                formTermID = selectedTermID
                if let template {
                    title = template.title; room = template.room; teacher = template.teacher
                    startPeriod = template.startPeriod; endPeriod = template.endPeriod; color = template.color
                    if let term { makeupDate = min(term.endDate, max(term.startDate, store.now)) }
                }
                if let editing {
                    title = editing.title; room = editing.room; teacher = editing.teacher; weekday = editing.weekday
                    startPeriod = editing.startPeriod; endPeriod = editing.endPeriod; color = editing.color
                    customWeeks = editing.weeks
                    switch WeekPattern.infer(from: editing.weeks, totalWeeks: totalWeeks) {
                    case .everyWeek: frequency = "每周"
                    case .odd: frequency = "单周"
                    case .even: frequency = "双周"
                    case .custom: frequency = "指定"
                    }
                } else if let term {
                    if template == nil, let suggestedDay, term.contains(suggestedDay) {
                        weekday = (ScheduleRules.calendar.component(.weekday, from: suggestedDay) + 5) % 7
                        customWeeks = [ScheduleRules.week(on: suggestedDay, semesterStart: term.startDate)]
                        frequency = "指定"
                    } else {
                        customWeeks = [min(totalWeeks, max(1, ScheduleRules.week(on: store.now, semesterStart: term.startDate)))]
                    }
                }
                #if targetEnvironment(simulator)
                if editing == nil && template == nil && store.isPreview &&
                    ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SHEET"] == "course" {
                    title = "线性代数"; room = "教学楼 A · 206"; teacher = "李老师"; frequency = "双周"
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

    private func addCourse() {
        guard conflict == nil, !weeks.isEmpty, let selectedPeriods else { return }
        let room = room.trimmingCharacters(in: .whitespacesAndNewlines)
        let teacher = teacher.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = DemoCourse(
            id: editing?.id ?? UUID().uuidString, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            room: room.isEmpty ? "地点待定" : room,
            teacher: teacher.isEmpty ? "教师待定" : teacher, weekday: template == nil ? weekday : makeupWeekday,
            startPeriod: startPeriod, endPeriod: endPeriod,
            startTime: selectedPeriods.start.start, endTime: selectedPeriods.end.end,
            color: color, weeks: weeks)
        if store.saveCourse(value, replacingExisting: editing != nil, termID: selectedTermID) {
            if let draftColorMode { usesCourseColors = draftColorMode }
            dismiss()
        }
        else { saveError = store.errorMessage ?? "请检查学期和课程设置后重试。" }
    }
}
