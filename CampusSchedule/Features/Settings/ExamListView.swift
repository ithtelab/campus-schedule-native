import SwiftUI
import UIKit

/// 只突出最近一场，已结束的考试留在最后，由近到远排列。
struct ExamListView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing: Selection?
    @State private var pendingDeletion: Selection?
    @State private var actionError: String?

    /// 打开表单时记下学期和原记录，避免同步或切换学期后改错考试。
    private struct Selection: Identifiable {
        let exam: Exam
        let termID: String
        let role: ScheduleRole
        var isNew = false
        var id: String { exam.id }
    }

    var body: some View {
        let ordered = ExamPlan.chronological(store.exams)
        let current = ordered.filter { !ExamPlan.isFinished($0, now: store.now) }
        let past = ordered.filter { ExamPlan.isFinished($0, now: store.now) }
        List {
            if store.hasBothRoles {
                Text(CourseDisplay.details([store.activeRole.title, store.semesterName]))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
            if ordered.isEmpty {
                ContentUnavailableView {
                    if store.showsCharacter {
                        CampusPaperScene(kind: .exam, appearance: store.appearance)
                            .frame(maxWidth: 320).frame(height: 100)
                    }
                    Text("还没有考试安排")
                } description: {
                    Text(store.activeRole == .teacher ? "记下考试时间和考场，提前安排提醒。" : "记下考试时间、考场和座位，提前安排提醒。")
                } actions: {
                    Button("添加考试") { add() }.buttonStyle(.bordered)
                        .disabled(store.storageReadOnly)
                }
                .listRowBackground(Color.clear)
            }
            if let first = current.first {
                Section { examButton(first, featured: true) }
            }
            if current.count > 1 {
                Section("接下来的考试") {
                    ForEach(current.dropFirst()) { exam in examButton(exam) }
                }
            }
            if !past.isEmpty {
                Section("已结束") {
                    ForEach(past.reversed()) { exam in examButton(exam) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .navigationTitle("考试安排")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("添加", systemImage: "plus") { add() }
                    .accessibilityIdentifier("exam.add")
                    .disabled(store.storageReadOnly)
            }
        }
        .sheet(item: $editing) { selection in
            ExamEditorView(exam: selection.exam, termID: selection.termID, isNew: selection.isNew) { exam in
                guard isCurrent(selection) else { return "考试或学期已更新，请重新打开。" }
                guard store.updateExam(exam, termID: selection.termID) else {
                    return store.errorMessage ?? "无法保存这场考试。"
                }
                editing = nil
                return nil
            } onCancel: { editing = nil }
            .id(selection.id)
            .environment(store)
        }
        .alert("删除这场考试？", isPresented: .init(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { selection in
            Button("删除", role: .destructive) {
                if !isCurrent(selection) {
                    actionError = "考试或学期已更新，请重新确认。"
                } else if !store.updateExam(selection.exam, termID: selection.termID, deleting: true) {
                    actionError = store.errorMessage ?? "无法删除这场考试。"
                }
            }
            Button("取消", role: .cancel) {}
        } message: { selection in
            Text("「\(selection.exam.courseTitle)」和相关提醒会一起移除。")
        }
        .alert("未能删除考试", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("好") { actionError = nil }
        } message: { Text(actionError ?? "") }
        .task {
            if store.isPreview && ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SHEET"] == "exam-editor" {
                add()
            }
        }
    }

    private func isCurrent(_ selection: Selection) -> Bool {
        store.activeRole == selection.role && store.activeTermID == selection.termID &&
            (selection.isNew || store.exams.first(where: { $0.id == selection.id }) == selection.exam)
    }

    private func add() {
        let calendar = ScheduleRules.calendar
        let today = calendar.startOfDay(for: store.now)
        let date = calendar.component(.hour, from: store.now) < 9 ? today :
            (calendar.date(byAdding: .day, value: 1, to: today) ?? today)
        let exam = Exam(courseTitle: "", date: date, startTime: "09:00", endTime: "11:00")
        editing = Selection(exam: exam, termID: store.activeTermID, role: store.activeRole, isNew: true)
    }

    private func examButton(_ exam: Exam, featured: Bool = false) -> some View {
        let selection = Selection(exam: exam, termID: store.activeTermID, role: store.activeRole)
        return Button { editing = selection } label: {
            Group {
                if featured, let session = ExamSession(exam: exam, termID: selection.termID) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(examStatus(session, now: store.now))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Image(systemName: "pencil").accessibilityHidden(true)
                        }
                        .foregroundStyle(.secondary)
                        Text(session.title).font(.title2.weight(.semibold))
                        Text(examDateAndTime(exam, now: store.now)).font(.subheadline.monospacedDigit())
                        Label(examLocation(session), systemImage: "mappin")
                            .font(.headline)
                        if store.showsCharacter && !typeSize.isAccessibilitySize {
                            CampusPaperScene(kind: .exam, appearance: store.appearance)
                                .frame(maxWidth: 400).frame(height: 98).frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 8)
                } else {
                    compactRow(exam)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("exam.row.\(exam.id)")
        .accessibilityHint("编辑考试")
        .listRowBackground(DesignSystem.inkCard)
        .swipeActions(allowsFullSwipe: false) {
            if !store.storageReadOnly {
                Button("删除", systemImage: "trash", role: .destructive) { pendingDeletion = selection }
            }
        }
    }

    private func compactRow(_ exam: Exam) -> some View {
        let finished = ExamPlan.isFinished(exam, now: store.now)
        let session = ExamSession(exam: exam, termID: store.activeTermID)
        return HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                InkBadge(symbol: .course(exam.courseTitle), size: 32)
                    .opacity(finished ? 0.5 : 1).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(exam.courseTitle).font(.headline).foregroundStyle(finished ? .secondary : .primary)
                Text(examDateAndTime(exam, now: store.now)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                if let session, !session.location.isEmpty {
                    Text(examLocation(session)).font(.subheadline).foregroundStyle(.secondary)
                }
                if let session, !finished && typeSize.isAccessibilitySize {
                    Text(examStatus(session, now: store.now)).font(.subheadline.weight(.medium))
                }
            }
            Spacer(minLength: 0)
            if let session, !finished && !typeSize.isAccessibilitySize {
                Text(examStatus(session, now: store.now, compact: true))
                    .font(.caption.weight(.medium)).monospacedDigit()
                    .fixedSize()
            }
        }
        .padding(.vertical, 3)
    }
}

private func examLocation(_ session: ExamSession) -> String {
    guard session.room.isEmpty else { return session.location }
    return session.seat.isEmpty ? "考场待确认" : "考场待确认 · 座位 \(session.seat)"
}

private func examStatus(_ session: ExamSession, now: Date, compact: Bool = false) -> String {
    if session.end <= now { return "已结束" }
    if session.start <= now { return "考试中" }
    let calendar = ScheduleRules.calendar
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: session.start)).day ?? 0
    if days == 0 { return compact ? "今天" : "今天开考" }
    if days == 1 { return compact ? "明天" : "明天开考" }
    return compact ? "\(days) 天" : "还有 \(days) 天开考"
}

private func examDateAndTime(_ exam: Exam, now: Date) -> String {
    "\(MilestoneFormat.dateText(exam.date, relativeTo: now)) · \(exam.startTime)–\(exam.endTime)"
}

private struct ExamEditorView: View {
    @Environment(PreviewStore.self) private var store
    @State private var draft: Exam
    @State private var reminders: ExamReminders
    let original: Exam
    let termID: String
    let isNew: Bool
    let onSave: (Exam) -> String?
    let onCancel: () -> Void

    init(exam: Exam, termID: String, isNew: Bool, onSave: @escaping (Exam) -> String?, onCancel: @escaping () -> Void) {
        _draft = State(initialValue: exam)
        _reminders = State(initialValue: exam.reminders ?? ExamReminders())
        self.original = exam
        self.termID = termID
        self.isNew = isNew
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        let alerts = ExamPlan.reminders(for: cleanedExam, termID: termID, now: store.now)
        let previous = isNew ? [] : ExamPlan.reminders(for: original, termID: termID, now: store.now)
        let askOnSave = alerts.contains { alert in !previous.contains { $0.id == alert.id } }
        let overlaps = timeConflicts
        let needsReview = newConflicts(in: overlaps)
        EventEditorForm(title: isNew ? "添加考试" : "编辑考试",
                        validationError: ExamPlan.validate(draft).errorDescription,
                        requestsNotification: askOnSave,
                        timeConflicts: needsReview,
                        onSave: {
                            guard needsReview == newConflicts(in: timeConflicts) else {
                                return "课表或考试安排已更新，请重新确认重叠时间。"
                            }
                            return onSave(cleanedExam)
                        }, onCancel: onCancel) {
            Section {
                TextField("考试科目", text: $draft.courseTitle).accessibilityIdentifier("exam.title")
                DatePicker("日期", selection: $draft.date, displayedComponents: .date)
                DatePicker("开始", selection: clock($draft.startTime), displayedComponents: .hourAndMinute)
                DatePicker("结束", selection: clock($draft.endTime), displayedComponents: .hourAndMinute)
            } header: { Text("基本信息") } footer: {
                if let a = ExamPlan.startDate(draft), let b = ExamPlan.endDate(draft), a >= b {
                    Text("结束时间必须晚于开始时间。").foregroundStyle(.red)
                } else {
                    ScheduleConflictWarning(conflicts: overlaps)
                }
            }
            Section("考场") {
                TextField("考场", text: $draft.room)
                if store.termContents[termID]?.role != .teacher || !original.seatNumber.isEmpty {
                    TextField("座位号", text: $draft.seatNumber).keyboardType(.numbersAndPunctuation)
                }
                TextField("备注", text: $draft.notes, axis: .vertical).lineLimit(2...4)
            }
            Section {
                Toggle("前一天同一时间", isOn: $reminders.dayBefore)
                    .tint(DesignSystem.switchTint).accessibilityIdentifier("exam.reminder.day-before")
                Toggle("开考前 30 分钟", isOn: $reminders.beforeStart)
                    .tint(DesignSystem.switchTint).accessibilityIdentifier("exam.reminder.before-start")
            } header: { Text("考试提醒") } footer: {
                if reminders.isEnabled {
                    Text(eventReminderSummary(alerts.map(\.date), now: store.now))
                    if !alerts.isEmpty && !store.isPreview {
                        NotificationPermissionPrompt(askOnSave: askOnSave)
                    }
                }
            }
        }
    }

    private var cleanedExam: Exam {
        var exam = draft
        exam.courseTitle = exam.courseTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        exam.seatNumber = exam.seatNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        exam.room = exam.room.trimmingCharacters(in: .whitespacesAndNewlines)
        exam.notes = exam.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        exam.reminders = reminders.isEnabled ? reminders : nil
        return exam
    }

    private func clock(_ time: Binding<String>) -> Binding<Date> {
        let day = draft.date
        return Binding(get: { ScheduleRules.date(day: day, time: time.wrappedValue) ?? day },
                       set: { time.wrappedValue = ScheduleRules.time($0) })
    }

    private var timeConflicts: [ScheduleConflict] {
        guard let start = ExamPlan.startDate(draft), let end = ExamPlan.endDate(draft) else { return [] }
        return ScheduleConflicts.overlaps(start: start, end: end, courses: store.occurrences(in: termID),
                                          exams: store.exams(in: termID), excludingExamID: draft.id)
    }

    private func newConflicts(in overlaps: [ScheduleConflict]) -> [ScheduleConflict] {
        guard !isNew, let start = ExamPlan.startDate(draft), let end = ExamPlan.endDate(draft) else { return overlaps }
        return ScheduleConflicts.newOverlaps(overlaps, start: start, end: end,
            previousStart: ExamPlan.startDate(original), previousEnd: ExamPlan.endDate(original))
    }
}

/// 今日页和系统入口只读展示，始终按原学期查找，考试备注不写入组件快照。
struct ExamSessionView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let session: ExamSession

    var body: some View {
        Group {
            if let exam = store.exams(in: session.termID).first(where: { $0.id == session.id }),
               let current = ExamSession(exam: exam, termID: session.termID) {
                details(exam, current: current)
            } else {
                ContentUnavailableView("这场考试已移除", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .navigationTitle("考试详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func details(_ exam: Exam, current: ExamSession) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 8) {
                    if store.hasBothRoles, let term = store.termContents[current.termID] {
                        Text(CourseDisplay.details([term.role.title, term.name]))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(examStatus(current, now: store.now)).font(.subheadline).foregroundStyle(.secondary)
                    Text(current.title).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(examDateAndTime(exam, now: store.now)).font(.body.monospacedDigit())
                }
                .multilineTextAlignment(.center)
                VStack(spacing: 14) {
                    locationField("考场", value: current.room, identifier: "exam.detail.room")
                    if store.termContents[current.termID]?.role != .teacher || !current.seat.isEmpty {
                        Divider()
                        locationField("座位", value: current.seat, identifier: "exam.detail.seat")
                    }
                    if store.showsCharacter && !typeSize.isAccessibilitySize {
                        CampusPaperScene(kind: .exam, appearance: store.appearance)
                            .frame(maxWidth: 400).frame(height: 116)
                    }
                }
                .padding(20)
                .background(DesignSystem.inkCard, in: .rect(cornerRadius: 22))
                if !exam.notes.isEmpty {
                    Text(exam.notes)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 20))
                        .textSelection(.enabled)
                }
                let alerts = ExamPlan.reminders(for: exam, termID: current.termID, now: store.now)
                if !alerts.isEmpty {
                    Label(eventReminderSummary(alerts.map(\.date), now: store.now), systemImage: "bell")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: 600)
            .padding(18)
            .frame(maxWidth: .infinity)
        }
        .background(DesignSystem.inkCanvas)
    }

    private func locationField(_ label: String, value: String, identifier: String) -> some View {
        let text = value.isEmpty ? "待确认" : value
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(label).font(.subheadline).foregroundStyle(.secondary).fixedSize()
            Text(text).font(.title3.weight(.semibold))
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
        .accessibilityIdentifier(identifier)
    }
}

/// 考试和纪念事件都用实际排程计算预告，只在有未过期提醒时请求系统权限。
func eventReminderSummary(_ dates: [Date], now: Date) -> String {
    guard !dates.isEmpty else { return "本次提醒时间已过，将跳过提醒。" }
    let times = dates.sorted().map { "\(MilestoneFormat.dateText($0, relativeTo: now)) \(ScheduleRules.time($0))" }
    return "计划提醒 · " + times.joined(separator: "、")
}

/// 申请通知权限期间锁定草稿，保存失败时仍保留输入内容。
struct EventEditorForm<Content: View>: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var checking = false
    @State private var permissionDenied = false
    @State private var errorText: String?
    @State private var pendingConflicts: [ScheduleConflict]?
    @State private var approvedConflicts: [ScheduleConflict] = []

    let title: String
    let validationError: String?
    let requestsNotification: Bool
    var timeConflicts: [ScheduleConflict] = []
    var saveDisabled = false
    let onSave: () -> String?
    let onCancel: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            Form { content() }
                .environment(\.calendar, ScheduleRules.calendar)
                .environment(\.timeZone, ScheduleRules.calendar.timeZone)
                .scrollDismissesKeyboard(.interactively)
                .disabled(checking || store.storageReadOnly)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("取消", action: onCancel).disabled(checking)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("保存", action: save).fontWeight(.semibold)
                            .disabled(checking || store.storageReadOnly || saveDisabled)
                    }
                }
                .confirmingScheduleConflicts($pendingConflicts) { approved in save(approved: approved) }
                .alert("通知权限未开启", isPresented: $permissionDenied) {
                    Button("仍然保存", action: persist)
                    Button("打开设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    Button("返回修改", role: .cancel) {}
                } message: {
                    Text("允许「课间册」发送通知后才能收到提醒，保存不会丢失当前设置。")
                }
                .alert("未能保存", isPresented: .init(
                    get: { errorText != nil }, set: { if !$0 { errorText = nil } }
                )) { Button("好") { errorText = nil } } message: { Text(errorText ?? "") }
        }
        .interactiveDismissDisabled(checking)
    }

    private func save() {
        save(approved: [])
    }

    private func save(approved: [ScheduleConflict]) {
        guard !checking, !saveDisabled, !store.storageReadOnly else { return }
        if let validationError { errorText = validationError; return }
        if !timeConflicts.isEmpty && approved != timeConflicts { pendingConflicts = timeConflicts; return }
        approvedConflicts = timeConflicts
        guard requestsNotification && !store.isPreview else { persist(); return }
        checking = true
        Task { @MainActor in
            defer { checking = false }
            do {
                if try await CourseNotifications.shared.authorize() { persist() }
                else { permissionDenied = true }
            } catch {
                permissionDenied = true
            }
        }
    }

    private func persist() {
        guard !saveDisabled, !store.storageReadOnly else { return }
        guard approvedConflicts == timeConflicts else {
            errorText = "安排已更新，请重新确认后保存。"
            return
        }
        errorText = onSave()
    }
}
