import SwiftUI

extension CourseAdjustment {
    @MainActor init?(course: DemoCourse, occurrenceID: String, termID: String, store: PreviewStore) {
        guard let term = store.termContents[termID], store.course(withID: course.id, in: termID) == course else {
            return nil
        }
        self.init(courseID: course.id, occurrenceID: occurrenceID,
                  startTime: course.startTime, endTime: course.endTime, room: course.room,
                  occurrences: store.occurrences(in: termID), exceptions: term.exceptions)
        let week = ScheduleRules.week(on: original.start, semesterStart: term.startDate)
        guard week > 0, week <= term.totalWeeks, course.weeks.contains(week),
              (ScheduleRules.calendar.component(.weekday, from: original.start) + 5) % 7 == course.weekday else {
            return nil
        }
    }
}

struct CourseExceptionView: View {
    let course: DemoCourse
    let termID: String
    let initialOccurrenceID: String?
    let swapFirst: Bool
    let isTeaching: Bool
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let initialOccurrenceID {
                    editor(for: initialOccurrenceID)
                } else {
                    selection.navigationTitle("选择课次")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(swapFirst ? "关闭" : "取消") { dismiss() } }
            }
        }
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
        .tint(DesignSystem.toolbarTint)
    }

    @ViewBuilder private func editor(for id: String) -> some View {
        if let lesson = CourseAdjustment(course: course, occurrenceID: id, termID: termID, store: store) {
            if !swapFirst {
                CourseAdjustmentForm(course: course, termID: termID, lesson: lesson, isTeaching: isTeaching) { dismiss() }
                    .id(id)
                    .navigationTitle("单次调整")
            } else if isTeaching && !lesson.cancelled && store.activeTermID == termID {
                TeachingSwapView(course: course, termID: termID, lesson: lesson) { dismiss() }
                    .id(id)
            } else {
                ContentUnavailableView("无法换课", systemImage: "calendar.badge.exclamationmark",
                                       description: Text("请在当前授课学期选择一次未停课的安排。"))
                    .navigationTitle("换课")
            }
        } else {
            ContentUnavailableView("本次安排已更新", systemImage: "calendar.badge.exclamationmark",
                                   description: Text("请返回课表核对这一次课的最新安排。"))
                .navigationTitle(swapFirst ? "换课" : "单次调整")
        }
    }

    /// 只有从整门课或记录入口进入时才显示选择列表。停课不在课表中，须单独列出。
    private var selection: some View {
        let changes = CourseAdjustment.effectiveExceptions(store.termContents[termID]?.exceptions ?? [])
            .filter { $0.courseID == course.id }
            .compactMap { CourseAdjustment(course: course, occurrenceID: $0.occurrenceID, termID: termID, store: store) }
            .filter { !swapFirst || (!$0.cancelled && $0.scheduled.end > store.now) }
            .sorted { $0.scheduled.start < $1.scheduled.start }
        let adjusted = Set(changes.map(\.id))
        let upcoming = store.occurrences(in: termID).filter {
            $0.courseID == course.id && $0.end > store.now && !adjusted.contains($0.id)
        }
        return List {
            if !changes.isEmpty {
                Section(swapFirst ? "已调课的课次" : "调课与停课记录") {
                    ForEach(changes) { lesson in
                        NavigationLink(value: lesson.occurrenceID) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(lesson.cancelled ? "已停课" : "已调课").font(.headline)
                                Text(lesson.scheduled.summary(for: course.teaching)).monospacedDigit()
                                if lesson.scheduled != lesson.original {
                                    Text("原定 \(lesson.original.summary(for: course.teaching))")
                                        .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityHint(swapFirst ? "选择要互换的另一节课" : "查看恢复和改期选项")
                    }
                }
            }
            if !upcoming.isEmpty {
                Section("按原计划上课") {
                    ForEach(upcoming) { item in
                        NavigationLink(value: item.id) {
                            Text(CourseAdjustment.Slot(start: item.start, end: item.end, room: item.room).summary(for: course.teaching))
                                .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .overlay {
            if changes.isEmpty && upcoming.isEmpty {
                ContentUnavailableView("没有可调整的课次", systemImage: "calendar")
            }
        }
        .navigationDestination(for: String.self) { id in
            editor(for: id).navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct CourseAdjustmentForm: View {
    let termID: String
    let lesson: CourseAdjustment
    let onSaved: () -> Void
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var course: DemoCourse
    @State private var loaded: CourseAdjustment
    @State private var isTeaching: Bool
    @State private var mode: Mode
    @State private var start: Date
    @State private var end: Date
    @State private var room: String
    @State private var saveError: String?
    @State private var pending: Review?

    private enum Mode: String, Identifiable {
        case reschedule = "调课"
        case cancel = "停课"
        case resume = "撤销停课"
        case restore = "恢复原课"
        var id: Self { self }
    }

    private struct Review {
        let term: PreviewStore.TermContent
        let change: CourseAdjustment.Change
        let conflicts: [CourseAdjustment.Conflict]
        var title: String {
            if change.action == .cancel { return "确认本次停课？" }
            if !conflicts.isEmpty { return "与考试时间重叠" }
            return change.action == .reschedule ? "确认本次调课？" : "确认恢复这次课？"
        }
    }

    init(course: DemoCourse, termID: String, lesson: CourseAdjustment, isTeaching: Bool,
         onSaved: @escaping () -> Void) {
        _course = State(initialValue: course)
        _isTeaching = State(initialValue: isTeaching)
        self.termID = termID
        self.lesson = lesson
        self.onSaved = onSaved
        _loaded = State(initialValue: lesson)
        _mode = State(initialValue: lesson.cancelled
                      ? (lesson.scheduled == lesson.original ? .restore : .resume) : .reschedule)
        _start = State(initialValue: lesson.scheduled.start)
        _end = State(initialValue: lesson.scheduled.end)
        _room = State(initialValue: CourseDisplay.room(lesson.scheduled.room) ?? "")
    }

    private var teachingGroup: String {
        course.teaching?.groupLabel ?? ""
    }

    private var teachingWarning: String? {
        guard isTeaching else { return nil }
        if store.storageReadOnly { return "本机数据已受保护，请先到「数据与同步」查看。" }
        if store.pendingCloudConflict != nil || store.needsCloudRestoreUploadConfirmation {
            return "请先到「数据与同步」核对 iCloud 中的课表，再调整授课安排。"
        }
        return nil
    }

    private var modes: [Mode] {
        if lesson.cancelled {
            return lesson.scheduled == lesson.original ? [.restore, .reschedule] : [.resume, .restore, .reschedule]
        }
        return lesson.exception == nil ? [.reschedule, .cancel] : [.reschedule, .cancel, .restore]
    }

    private var destination: CourseAdjustment.Slot {
        switch mode {
        case .cancel, .resume: return lesson.scheduled
        case .restore: return lesson.original
        case .reschedule:
            return .init(start: start, end: end, room: CourseDisplay.room(room) ?? course.room)
        }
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

    private func validationMessage(_ change: CourseAdjustment.Change?) -> String? {
        if let teachingWarning { return teachingWarning }
        guard lesson == loaded, store.course(withID: course.id, in: termID) == course,
              (store.termContents[termID]?.role == .teacher) == isTeaching,
              let term = store.allTerms.first(where: { $0.id == termID }) else {
            return "这次课的安排已变化，请重新打开后核对。"
        }
        guard let change else { return "请修改上课时间或教室。" }
        guard change.action != .cancel else { return nil }
        let slot = change.slot
        guard slot.end > slot.start else { return "结束时间需要晚于开始时间。" }
        guard term.contains(slot.start), term.contains(slot.end) else { return "请选择这个学期内的日期。" }
        guard ScheduleRules.calendar.isDate(slot.start, inSameDayAs: slot.end) else {
            return "开始和结束时间需要在同一天。"
        }
        return nil
    }

    var body: some View {
        let change = lesson.change(cancelling: mode == .cancel, draft: destination)
        let warning = validationMessage(change)
        let conflicts = warning == nil && mode != .cancel
            ? lesson.conflicts(for: destination, courses: store.occurrences(in: termID), exams: store.exams(in: termID))
            : []
        let blocked = conflicts.contains { $0.item.kind == .course }
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(course.title).font(.headline)
                    if isTeaching && !teachingGroup.isEmpty {
                        Text(teachingGroup).font(.subheadline.weight(.medium))
                            .accessibilityIdentifier("teacher.adjustment.group")
                    }
                    Text(lesson.cancelled ? "本次已停课" : (mode == .cancel ? "将停课的时间和地点" : "本次安排"))
                        .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                    Text(lesson.scheduled.summary(for: course.teaching)).monospacedDigit().fontWeight(.medium)
                        .accessibilityIdentifier("course.adjustment.actual")
                    if lesson.scheduled != lesson.original && mode != .restore {
                        Text("原定 \(lesson.original.summary(for: course.teaching))").font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                    }
                    if isTeaching, mode == .reschedule, warning == nil, let change {
                        Divider().padding(.vertical, 3)
                        Text("调整后").font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                        Text(change.slot.summary(for: course.teaching)).monospacedDigit().fontWeight(.semibold)
                            .accessibilityIdentifier("teacher.adjustment.preview")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                if typeSize >= .xxLarge {
                    modePicker.pickerStyle(.inline)
                } else {
                    modePicker.pickerStyle(.segmented)
                }
                switch mode {
                case .reschedule:
                    dateField("开始时间", selection: newStart)
                    dateField("结束时间", selection: $end)
                    if isTeaching && !store.periods(in: termID).isEmpty {
                        periodOptions(store.periods(in: termID))
                    }
                    TextField("新的教室", text: $room)
                        .accessibilityLabel("新的教室")
                        .accessibilityIdentifier("course.adjustment.room")
                case .restore:
                    Text("恢复至 \(lesson.original.summary(for: course.teaching))").monospacedDigit()
                        .accessibilityIdentifier("course.adjustment.restore")
                case .resume:
                    Text("恢复至 \(lesson.scheduled.summary(for: course.teaching))").monospacedDigit()
                        .accessibilityIdentifier("course.adjustment.resume")
                case .cancel:
                    Text("只停这一次课，其他周照常。可在课程详情的「调课与停课记录」中恢复。")
                }
            } footer: {
                if let warning {
                    Text(warning)
                } else if mode == .reschedule {
                    Text("只调整这一次课。教室留空时，沿用整门课的地点。")
                }
            }
            if !conflicts.isEmpty {
                conflictSection(conflicts, blocked: blocked)
            }
            if isTeaching && lesson == loaded && lesson.cancelled,
               let notice = TeachingChangeNotice(title: course.title, campus: course.teaching?.campus, saved: lesson) {
                Section { TeachingChangeNoticeRow(notice: notice) } footer: {
                    Text("通知使用已保存的停课安排。")
                }
            }
            if isTeaching && !lesson.cancelled && termID == store.activeTermID {
                Section {
                    NavigationLink {
                        TeachingSwapView(course: course, termID: termID, lesson: loaded, finish: onSaved)
                    } label: {
                        Label("换课", systemImage: "arrow.left.arrow.right")
                    }
                    .disabled(teachingWarning != nil || loaded != lesson)
                    .accessibilityIdentifier("teacher.adjustment.swap")
                } footer: {
                    Text("用已保存的时段与另一节课互换。这里未保存的修改不会参与换课。")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(change?.action.rawValue ?? "保存") {
                    if let change { save(change) }
                }
                .disabled(warning != nil || blocked || store.storageReadOnly)
            }
        }
        .alert(pending?.title ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { review in
            if review.change.action == .cancel {
                Button("确认停课", role: .destructive) { confirm(review) }
            } else if review.conflicts.isEmpty {
                Button(review.change.action == .reschedule ? "确认调课" : "确认恢复") { confirm(review) }
            } else {
                Button(review.change.deleting || lesson.cancelled ? "仍然恢复" : "仍然保存") { confirm(review) }
            }
            Button("返回修改", role: .cancel) {}
        } message: { review in
            let name = isTeaching ? CourseDisplay.details(["「\(course.title)」", teachingGroup]) : "「\(course.title)」"
            if review.change.action == .cancel {
                Text("\(name)\n\(review.change.slot.summary(for: course.teaching))\n只停这一次课，其他周照常。")
            } else if review.conflicts.isEmpty {
                Text("\(name)\n原安排 \(lesson.scheduled.summary(for: course.teaching))\n调整后 \(review.change.slot.summary(for: course.teaching))\n只改这一次，保留备课记录。")
            } else {
                let names = review.conflicts.map(\.summary).joined(separator: "\n")
                Text("\(name)\n\(review.change.slot.summary(for: course.teaching))\n与以下考试重叠。继续后，课程和考试都会保留。\n\(names)")
            }
        }
        .alert("未能更新课程", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: { Text(saveError ?? "") }
    }

    private var modePicker: some View {
        Picker("操作", selection: $mode) {
            ForEach(modes) { mode in Text(mode.rawValue).tag(mode) }
        }
    }

    /// 节次是本学期作息的快捷方式。选择后仍可直接微调日期和分钟。
    private func periodOptions(_ periods: [DemoPeriod]) -> some View {
        let startTime = ScheduleRules.time(start), endTime = ScheduleRules.time(end)
        let first = periods.first { $0.start == startTime }
        let last = ScheduleRules.calendar.isDate(start, inSameDayAs: end)
            ? periods.first { $0.end == endTime } : nil
        let possibleEnds = periods.filter { $0.end > startTime }
        return DisclosureGroup {
            Menu {
                ForEach(periods) { period in
                    Button("第 \(period.id) 节 · \(period.start)") {
                        let span = if let first, let last {
                            max(0, last.id - first.id)
                        } else {
                            max(0, course.endPeriod - course.startPeriod)
                        }
                        let endPeriod = periods.last { $0.id <= period.id + span } ?? period
                        guard let newStart = ScheduleRules.date(day: start, time: period.start),
                              let newEnd = ScheduleRules.date(day: start, time: endPeriod.end) else { return }
                        start = newStart
                        end = newEnd
                    }
                }
            } label: {
                LabeledContent("开始节次", value: first.map { "第 \($0.id) 节" } ?? "自定时间")
            }
            .accessibilityLabel("开始节次")
            .accessibilityValue(first.map { "第 \($0.id) 节" } ?? "自定时间")
            .accessibilityIdentifier("teacher.adjustment.start")
            Menu {
                ForEach(possibleEnds) { period in
                    Button("第 \(period.id) 节 · \(period.end)") {
                        if let newEnd = ScheduleRules.date(day: start, time: period.end) { end = newEnd }
                    }
                }
            } label: {
                LabeledContent("结束节次", value: last.map { "第 \($0.id) 节" } ?? "自定时间")
            }
            .disabled(possibleEnds.isEmpty)
            .accessibilityLabel("结束节次")
            .accessibilityValue(last.map { "第 \($0.id) 节" } ?? "自定时间")
            .accessibilityIdentifier("teacher.adjustment.end")
        } label: {
            Label("按节次选择", systemImage: "clock")
                .accessibilityIdentifier("teacher.adjustment.periods")
        }
    }

    @ViewBuilder private func dateField(_ title: String, selection: Binding<Date>) -> some View {
        if typeSize >= .xxLarge {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                DatePicker("\(title)的日期", selection: selection, displayedComponents: .date).labelsHidden()
                DatePicker("\(title)的时刻", selection: selection, displayedComponents: .hourAndMinute).labelsHidden()
            }
        } else {
            DatePicker(title, selection: selection)
        }
    }

    private func conflictSection(_ conflicts: [CourseAdjustment.Conflict], blocked: Bool) -> some View {
        Section {
            ForEach(conflicts, id: \.self) { conflict in
                Text(conflict.summary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            if isTeaching && mode == .restore && blocked {
                Text("如果两次课互换过，请从「换课」一起换回，避免两门课占用同一时段。")
                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
            }
            if mode != .reschedule {
                Button("改到其他时段", systemImage: "calendar.badge.clock") {
                    let slot = destination
                    start = slot.start
                    end = slot.end
                    room = CourseDisplay.room(slot.room) ?? ""
                    mode = .reschedule
                }
                .accessibilityIdentifier("course.adjustment.alternative")
            }
        } header: {
            Label(blocked ? "与课程重叠，请另选时段" : "与考试重叠，可同时保留", systemImage: "exclamationmark.triangle")
                .font(.headline).foregroundStyle(DesignSystem.inkTitle)
        }
    }

    private func save(_ change: CourseAdjustment.Change) {
        guard let term = store.termContents[termID],
              CourseAdjustment(course: course, occurrenceID: lesson.occurrenceID, termID: termID, store: store) == loaded,
              validationMessage(change) == nil else {
            saveError = "这次课的安排已变化，请重新打开后核对。"
            return
        }
        let conflicts = change.action == .cancel ? []
            : lesson.conflicts(for: change.slot, courses: store.occurrences(in: termID), exams: term.exams)
        guard !conflicts.contains(where: { $0.item.kind == .course }) else {
            saveError = conflicts.map(\.summary).joined(separator: "\n")
            return
        }
        let review = Review(term: term, change: change, conflicts: conflicts)
        if isTeaching || change.action == .cancel || !conflicts.isEmpty { pending = review }
        else { confirm(review) }
    }

    private func confirm(_ review: Review) {
        if let teachingWarning { saveError = teachingWarning; return }
        guard review.term == store.termContents[termID] else {
            saveError = "本学期的安排已更新，请重新确认。"
            return
        }
        guard store.updateCourseException(review.change.record, termID: termID, deleting: review.change.deleting) else {
            saveError = store.errorMessage ?? "请检查这门课程是否仍在该学期。"
            return
        }
        onSaved()
    }
}
