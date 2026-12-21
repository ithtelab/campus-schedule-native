import SwiftUI

enum FirstRunRoute: Hashable {
    enum Entry: Hashable {
        case manual, manualForDay(Date), school
    }
    case welcome, review, calendar, newRole(ScheduleRole)
    case firstCourse(termID: String, role: ScheduleRole, entry: Entry)

    var showsWelcome: Bool { self == .welcome || self == .review }

    var targetTermID: String? {
        if case let .firstCourse(id, _, _) = self { return id }
        return nil
    }

    var preferredAction: FirstRunView.Action? {
        guard case let .firstCourse(_, _, entry) = self else { return nil }
        switch entry {
        case .manual, .manualForDay: return .addManually
        case .school: return .importSchedule
        }
    }

    var suggestedDay: Date? {
        if case let .firstCourse(_, _, .manualForDay(date)) = self { return date }
        return nil
    }
}

extension PreviewStore.TermContent {
    // An exam has a date independent of the teaching week. Entering it first
    // should not silently confirm the default school calendar.
    var canCalibrateInIntroduction: Bool {
        courses.isEmpty && exceptions.isEmpty && courseTasks.isEmpty && teachingRecords.isEmpty
            && (!calendarConfirmed || exams.isEmpty)
    }
}

extension PreviewStore {
    /// Skipping the introduction should not silently assume the first day
    /// of the current week is the start of school.
    var needsFirstCalendar: Bool {
        firstCalendarRoute(.manual, in: activeTermID) != nil
    }

    /// Today may refer to a different semester from the one being browsed in Week.
    /// Pin the intended semester without switching the user's selection on cancel.
    func firstCalendarRoute(_ entry: FirstRunRoute.Entry, in id: String) -> FirstRunRoute? {
        guard !storageReadOnly, let term = termContents[id], term.role == activeRole,
              !term.calendarConfirmed, term.canCalibrateInIntroduction else { return nil }
        return .firstCourse(termID: id, role: term.role, entry: entry)
    }

    func beginCalendarIfNeeded(_ entry: FirstRunRoute.Entry, in termID: String? = nil) -> Bool {
        guard let route = firstCalendarRoute(entry, in: termID ?? activeTermID) else { return false }
        introduction = route
        return true
    }
}

/// Present the same editors used by the rest of the app. Dismissing an editor
/// without writing any courses must leave the user's calibration in place.
struct FirstRunFlow: View {
    @Environment(PreviewStore.self) private var store
    let route: FirstRunRoute
    let onFinish: (Bool) -> Void

    private enum Destination: Hashable, Identifiable {
        case manual(termID: String, day: Date?), school, restore
        var id: Self { self }
    }

    @State private var destination: Destination?
    @State private var saved = false
    @State private var restored = false
    @State private var completed = false

    var body: some View {
        Group {
            if completed {
                FirstScheduleReady(restored: restored) { onFinish(true) }
            } else {
                FirstRunView(route: route, onAction: handle)
            }
        }
        .sheet(item: $destination, onDismiss: didDismiss) { item in
            switch item {
            case .manual(let termID, let day):
                // The sheet must receive the same semester as the tap that presented it.
                CourseEditorView(targetTermID: termID, suggestedDay: day, onSaved: { saved = true })
            case .school:
                ImportView { result in
                    switch result {
                    case .restored: restored = true
                    case .imported: saved = true
                    }
                }
            case .restore:
                FirstRestoreView {
                    restored = true
                    destination = nil
                }
            }
        }
    }

    private func handle(_ action: FirstRunView.Action) {
        switch action {
        case .skip:
            onFinish(false)
        case .restore:
            destination = .restore
        case .importSchedule:
            destination = .school
        case .addManually:
            destination = .manual(termID: store.activeTermID, day: nil)
        case .addOnDay(let date):
            destination = .manual(termID: store.activeTermID, day: date)
        }
    }

    private func didDismiss() {
        completed = restored || saved
    }
}

private struct FirstScheduleReady: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.scenePhase) private var phase
    let restored: Bool
    let finish: () -> Void
    @State private var asking = false
    @State private var feedback: String?
    @State private var status: CourseNotifications.Status?

    private var next: CourseOccurrence? {
        store.systemAgendaOccurrences(at: store.now).filter { $0.end > store.now }.min {
            if $0.start == $1.start { return $0.id < $1.id }
            return $0.start < $1.start
        }
    }

    private var plannedReminder: CourseReminder? {
        NotificationPlan.make(courses: store.systemReminderOccurrences(at: store.now), now: store.now, enabled: true,
                              lead: store.reminderMinutes, endEnabled: false, endLead: 0, limit: 1).first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label(restored ? "课表已恢复" : "课表准备好了", systemImage: "checkmark.circle.fill")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    nextLesson
                    if plannedReminder != nil || store.reminderPreview {
                        reminders
                    }
                    HStack(spacing: 20) {
                        NavigationLink { WidgetGuideView() } label: {
                            Label("添加小组件", systemImage: "rectangle.grid.2x2")
                        }.accessibilityIdentifier("firstRun.widgets")
                        Spacer(minLength: 0)
                        NavigationLink("提醒设置") { ReminderSettingsView() }
                            .accessibilityIdentifier("firstRun.reminders")
                    }
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
                }
                .foregroundStyle(DesignSystem.inkTitle)
                .padding(20).frame(maxWidth: 530)
                .frame(maxWidth: .infinity)
            }
            .background(DesignSystem.inkCanvas)
            .safeAreaInset(edge: .bottom) {
                Button(action: finish) {
                    Text("查看课表").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(DesignSystem.inkCanvas)
                        .background(DesignSystem.inkTitle, in: Capsule())
                }
                .accessibilityIdentifier("firstRun.complete")
                .buttonStyle(CampusPressStyle())
                .disabled(asking)
                .frame(maxWidth: 490).padding(.horizontal, 20).padding(.vertical, 12)
            }
            .navigationTitle("课间册")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: phase) {
                guard phase == .active, !store.isPreview else { return }
                for await _ in await CourseNotifications.shared.statusChanges() {
                    if Task.isCancelled { return }
                    status = await CourseNotifications.shared.status()
                }
            }
        }
    }

    private var nextLesson: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let next {
                if let termID = next.termID, termID != store.activeTermID,
                   let title = store.termContents[termID]?.name {
                    Text(title).font(.footnote).foregroundStyle(DesignSystem.inkNote)
                }
                Text(store.activeRole == .teacher
                     ? (next.start <= store.now ? "正在授课" : "下一次授课")
                     : (next.start <= store.now ? "正在上课" : "下一节课"))
                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                Text(next.title).font(.title.bold()).fixedSize(horizontal: false, vertical: true)
                if store.activeRole == .teacher,
                   let teaching = store.course(withID: next.courseID, in: next.termID ?? store.activeTermID)?.teaching {
                    Text(CourseDisplay.details([teaching.groupLabel, CourseDisplay.weekCampus(teaching, room: next.room)]))
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(DesignSystem.inkNote)
                }
                Text("\(stamp(next.start)) – \(store.time(next.end))").font(.headline)
                if let room = CourseDisplay.room(next.room) {
                    Label(room, systemImage: "mappin.and.ellipse").font(.body)
                }
            } else {
                Text(store.semesterName).font(.title2.bold())
                Text(store.courses.isEmpty ? "当前学期还没有课程。" : "这个学期没有待上的课，请核对开学日期和上课周次。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !store.isPreview, store.activeRole == .student, let connection = AcademicRefreshService.shared.connection,
               connection.termID == store.activeTermID {
                Divider()
                Text(connection.needsLogin || AcademicRefreshService.shared.requiresReconnect(connection)
                     ? "教务检查需要重新连接" : "上次教务检查  \(stamp(connection.checkedAt))")
                    .font(.footnote).foregroundStyle(DesignSystem.inkNote)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }

    private var reminders: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.reminderPreview {
                Label("已选择上课提醒", systemImage: "bell")
                    .font(.headline)
                NotificationPermissionPrompt()
                if let status, let error = status.scheduleError {
                    Text(error).font(.footnote)
                } else if let status, status.permission == .allowed || status.permission == .quiet,
                          let scheduled = status.nextCourseReminder, scheduled > store.now {
                    Text(store.hasBothRoles ? "两份课表下次提醒  \(stamp(scheduled))" : "下次课程提醒  \(stamp(scheduled))")
                        .font(.subheadline)
                } else if status?.permission == .allowed {
                    Text(plannedReminder == nil ? "还没有需要提醒的课程。" : "系统还没有排入课程提醒，可在提醒设置查看。")
                        .font(.subheadline)
                }
            } else if let plannedReminder {
                Text(store.hasBothRoles ? "两份课表都提醒我" : (store.activeRole == .teacher ? "授课前提醒我" : "上课前提醒我")).font(.headline)
                Text("计划提醒  \(stamp(plannedReminder.date))\n\(plannedReminder.title)")
                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                    .fixedSize(horizontal: false, vertical: true)
                Button(store.reminderMinutes == 0 ? "上课时提醒" : "提前 \(store.reminderMinutes) 分钟提醒", action: requestPermission)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("firstRun.enableReminder")
                    .disabled(asking || store.storageReadOnly)
            }
            if let feedback { Text(feedback).font(.footnote) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 20))
    }

    private func requestPermission() {
        guard !asking, !store.storageReadOnly else { return }
        asking = true
        feedback = nil
        Task { @MainActor in
            defer { asking = false }
            do {
                if !store.isPreview { _ = try await CourseNotifications.shared.authorize() }
                store.reminderPreview = true
                if !store.isPreview { status = await CourseNotifications.shared.status() }
                if let problem = store.errorMessage { feedback = problem }
            } catch { feedback = error.localizedDescription }
        }
    }

    private func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = ScheduleRules.calendar
        formatter.timeZone = ScheduleRules.calendar.timeZone
        formatter.dateFormat = "yyyy年M月d日 E HH:mm"
        return formatter.string(from: date)
    }
}
