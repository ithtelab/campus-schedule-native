#if targetEnvironment(simulator)
import Foundation

/// 只由 CI 环境变量触发；实例为纯内存，不加载或写入用户 SwiftData。
@MainActor enum DataReliabilitySmoke {
    static func run() async -> String {
        var failures: [String] = []
        func check(_ condition: Bool, _ name: String) { if !condition { failures.append(name) } }
        let store = PreviewStore(testingInMemory: true)
        guard let course = store.courses.first else { return "FAIL: missing in-memory fixture" }
        let exception = CourseException(courseID: course.id, day: store.date(week: 1, day: course.weekday), cancelled: true)
        store.exceptions = [exception]
        let parsed = ParsedCourse(title: course.title, teacher: course.teacher, room: "新教室",
            weekday: course.weekday, startPeriod: course.startPeriod, endPeriod: course.endPeriod, weeks: course.weeks)
        let plan = store.makeImportPlan(.init(courses: [parsed]))
        check(store.applyImport(plan) == 1 && store.applyImport(plan) == 1, "repeat import count")
        check(store.courses.filter { $0.id == course.id }.count == 1, "stable course identity")
        check(store.exceptions.contains { $0.id == exception.id && $0.courseID == course.id }, "exception association")
        let odd = ParsedCourse(title: "单双周用例", weekday: 2, startPeriod: 3, endPeriod: 4, weeks: [1, 3])
        var even = odd; even.weeks = [2, 4]
        check(store.applyImport([odd, even]) == 2, "separate week sets")
        check(store.courses.filter { $0.title == odd.title }.count == 2, "odd and even retained")
        let sourceTerm = store.activeTermID
        if let start = ScheduleRules.date(day: exception.day, time: course.startTime),
           let end = ScheduleRules.date(day: exception.day, time: course.endTime) {
            let replacement = CourseException(courseID: course.id, day: exception.day, start: start, end: end, room: "B309")
            check(store.updateCourseException(replacement, termID: sourceTerm), "replace adjustment in one write")
            let instanceID = course.id + ":" + String(Int(exception.day.timeIntervalSince1970))
            check(store.occurrences.first(where: { $0.id == instanceID })?.room == "B309", "adjusted occurrence keeps identity")
            let invalid = CourseException(courseID: course.id, day: exception.day, start: start,
                                          end: end.addingTimeInterval(86_400), room: "错误教室")
            check(!store.updateCourseException(invalid, termID: sourceTerm) && store.exceptions.contains { $0.id == replacement.id },
                  "invalid change keeps existing adjustment")
        } else { check(false, "adjustable occurrence exists") }
        let pending = CourseTask(courseID: course.id, title: "待完成")
        var completed = CourseTask(courseID: course.id, title: "已完成")
        completed.isCompleted = true
        check(store.updateCourseTask(pending, termID: sourceTerm) && store.updateCourseTask(completed, termID: sourceTerm),
              "save course tasks")
        if let saved = store.course(withID: course.id, in: sourceTerm) {
            let edited = DemoCourse(id: saved.id, title: saved.title, room: "再次换教室", teacher: saved.teacher,
                weekday: saved.weekday, startPeriod: saved.startPeriod, endPeriod: saved.endPeriod,
                startTime: saved.startTime, endTime: saved.endTime, color: saved.color, weeks: saved.weeks)
            check(store.saveCourse(edited, replacingExisting: true), "edit course")
            check(Set(store.courseTasks.map(\.id)) == [pending.id, completed.id], "edit preserves pending and completed tasks")
            check(store.exceptions.contains { $0.courseID == course.id && $0.room == "B309" }, "edit preserves exception")
        } else { check(false, "editable course exists") }
        // Preview stores deliberately cannot export an archive. Compare the actual in-memory data instead.
        let navigationEncoder = JSONEncoder()
        navigationEncoder.outputFormatting = [.sortedKeys]
        let beforeOpening = try? navigationEncoder.encode(store.termContents)
        let linked = store.resolveCourseLink(.init(courseID: course.id, termID: sourceTerm))
        check(linked?.course.id == course.id && linked?.termID == sourceTerm, "course link resolves existing course")
        check(store.resolveCourseLink(.init(courseID: course.id, termID: "missing-term")) == nil,
              "stale semester link rejected")
        check(store.activeTermID == sourceTerm, "invalid link preserves semester")
        if let beforeOpening, let afterOpening = try? navigationEncoder.encode(store.termContents) {
            check(beforeOpening == afterOpening,
                  "opening course does not edit data")
        } else { check(false, "navigation memory comparison") }
        let stalePlan = store.makeImportPlan(.init(courses: [parsed]))
        let newTerm = store.addTerm()
        store.selectTerm(newTerm)
        check(store.applyImport(stalePlan) == 0 && store.courses.isEmpty, "stale import target")
        store.selectTerm(sourceTerm)
        let late = DemoCourse(id: "late", title: "晚间课程", room: "A302", teacher: "",
            weekday: 1, startPeriod: 9, endPeriod: 10, startTime: "19:00", endTime: "20:35", color: .blue)
        store.courses.append(late)
        store.exceptions.append(CourseException(courseID: late.id, day: store.date(week: 1, day: 1), cancelled: true))
        check(store.applyAcademicSettings(termID: sourceTerm, name: store.semesterName, start: store.semesterStart,
            weeks: 16, periods: Array(store.periods.prefix(8))), "atomic academic update")
        check(!store.courses.contains { $0.id == late.id }, "new period boundary")
        check(!store.exceptions.contains { $0.courseID == late.id }, "removed course exceptions")
        check(store.courses.allSatisfy { $0.weeks.allSatisfy { (1...16).contains($0) } }, "clamped weeks")
        // A completion alert may outlive a later edit or delete on another screen.
        check(store.setTaskCompletion(true, matching: pending, termID: sourceTerm), "mark task complete")
        var checked = pending
        checked.isCompleted = true
        var renamed = checked
        renamed.title = "修订后再提交"
        check(store.updateCourseTask(renamed, termID: sourceTerm), "update completed task")
        check(!store.setTaskCompletion(false, matching: checked, termID: sourceTerm)
              && store.courseTasks.contains(renamed), "stale undo cannot overwrite a later edit")
        check(store.updateCourseTask(renamed, termID: sourceTerm, deleting: true)
              && !store.setTaskCompletion(false, matching: renamed, termID: sourceTerm)
              && !store.courseTasks.contains(where: { $0.id == renamed.id }), "undo cannot restore a deleted task")

        let calendarStore = PreviewStore(testingInMemory: true)
        let term = calendarStore.activeTermID
        let day = calendarStore.date(week: 15, day: course.weekday)
        let target = calendarStore.date(week: 18, day: 5)
        let originalID = "\(course.id):\(Int(day.timeIntervalSince1970))"
        if let item = calendarStore.occurrences.first(where: { $0.id == originalID }),
           let movedStart = ScheduleRules.date(day: target, time: "08:15"),
           let movedEnd = ScheduleRules.date(day: target, time: "09:50") {
            let same = CourseException(courseID: course.id, day: day, start: item.start, end: item.end, room: item.room)
            let prior = calendarStore.exceptions
            check(calendarStore.updateCourseException(same, termID: term)
                  && calendarStore.exceptions == prior
                  && calendarStore.occurrences.first(where: { $0.id == originalID })?.wasRescheduled == false,
                  "unchanged session keeps normal presentation and creates no false local edit")
            let move = CourseException(courseID: course.id, day: day, start: movedStart, end: movedEnd, room: "C406")
            check(calendarStore.updateCourseException(move, termID: term), "move session to a later week")
            let projection = calendarStore.occurrences.first(where: { $0.id == originalID })
                .flatMap { calendarStore.displayCourse($0, in: term) }
            check(projection?.sourceID == course.id && projection?.wasRescheduled == true
                  && projection?.room == "C406" && projection?.originalRoom == item.room
                  && projection?.weekday == 5 && projection?.startTime == "08:15",
                  "new room, time and original session link agree")
            var shortened = course
            shortened.weeks.remove(15)
            check(!calendarStore.saveCourse(shortened, replacingExisting: true, termID: term),
                  "editing source weeks preserves adjustment")
            check(!calendarStore.applyAcademicSettings(termID: term, name: calendarStore.semesterName,
                  start: calendarStore.semesterStart, weeks: 16, periods: calendarStore.periods)
                  && calendarStore.totalWeeks == 20 && calendarStore.exceptions.contains(move),
                  "shorter term must not silently drop a moved session")
        } else { check(false, "session for rescheduling exists") }
        let overlap = calendarStore.date(week: 8)
        let placeholder = calendarStore.addTerm(name: "我的学期", start: overlap)
        check(placeholder != term && calendarStore.systemTermID(at: overlap) == term
              && calendarStore.systemReminderOccurrences(at: overlap).contains { $0.termID == term },
              "empty initial term cannot shadow the real timetable")
        let oldTarget = CourseDeepLink.Target(courseID: course.id, termID: nil, occurrenceID: originalID)
        calendarStore.selectTerm(placeholder)
        check(calendarStore.resolveCourseLink(oldTarget)?.termID == term, "legacy activity resolves by original date")
        check(calendarStore.saveCourse(course, replacingExisting: false, termID: placeholder)
              && calendarStore.resolveCourseLink(oldTarget) == nil, "ambiguous old activity never opens a different semester")
        do {
            let finishedTerm = SystemSnapshot.Payload(courses: [], hasSavedCourses: true)
            let encoded = try JSONEncoder().encode(finishedTerm)
            let current = try JSONDecoder().decode(SystemSnapshot.Payload.self, from: encoded)
            let previous = try JSONDecoder().decode(SystemSnapshot.Payload.self, from: Data(#"{"courses":[]}"#.utf8))
            check(current.hasSavedCourses && !previous.hasSavedCourses, "distinguish finished term from old empty snapshot")
        } catch { check(false, "widget snapshot migration") }
        let original = Data("unreadable-original".utf8)
        let damaged = PreviewStore(testingInMemory: true, recoveryTestData: original)
        damaged.courses.append(course)
        check(damaged.storageReadOnly && damaged.courses.isEmpty && !damaged.save(), "failed read blocks edits and saves")
        check((try? damaged.recoveryDataForExport()) == original, "original bytes preserved")
        checkExceptionRestoration(check)
        StudentImportUndoSmoke.run(check)
        ClassmateSharingSmoke.run(check)
        checkWeekTimetable(check)
        checkInitialCalendar(check)
        await AcademicReliabilitySmoke.run(check)
        TeachingReliabilitySmoke.run(check)
        checkAssistant(check)
        TodayAgendaSmoke.run(check)
        return failures.isEmpty ? "PASS: import identities, calendar drafts, role isolation, restore, WebKit extraction, academic replay, room updates, undo, expired sessions and read protection" : "FAIL: " + failures.joined(separator: ", ")
    }

    private static func checkAssistant(_ check: (Bool, String) -> Void) {
        let assistant = MCPAssistant()
        let store = PreviewStore(testingInMemory: true)
        defer { assistant.stop() }
        do {
            store.reminderPreview = false
            store.endReminder = false
            store.reminderMinutes = 10
            store.endLead = 0
            let originalContent = store.termContents
            let base: MCPPreferences = ["reminderMinutes": .number(10), "endReminderMinutes": .number(0)]
            assistant.start(.desktop, current: base, display: false, reminders: true, writable: true)
            guard let grant = assistant.session?.grant else { return check(false, "assistant did not start") }
            check(assistant.port == nil && grant.settings == base, "desktop has no listener or additional preferences")
            let request: [String: Any] = ["format": "kejiance.mcp.proposal.v1", "sessionID": grant.sessionID,
                                         "changes": ["reminderMinutes": 15, "endReminderMinutes": 3]]
            let file = try JSONSerialization.data(withJSONObject: request)
            assistant.updateActivity(active: false, inBackground: true)
            assistant.updateActivity(active: true, inBackground: false)
            assistant.review(file)
            check(assistant.pending.count == 2 && store.reminderMinutes == 10 && store.endLead == 0, "preview has no edits")
            let approved = try assistant.approve(current: base)
            try MCPSettingsChange.commit(approved, current: base, saveReminders: store.saveAssistantReminderTimes) { _ in
                check(false, "unauthorized display update")
            }
            check(store.reminderMinutes == 15 && store.endLead == 3 && !store.reminderPreview && !store.endReminder,
                  "assistant edits only reminder times")
            assistant.review(file)
            check(assistant.session == nil && assistant.pending.isEmpty, "assistant approval is single use")
            let edited: MCPPreferences = ["reminderMinutes": .number(15), "endReminderMinutes": .number(3)]
            try MCPSettingsChange.commit(approved.map(\.reversed), current: edited,
                                         saveReminders: store.saveAssistantReminderTimes) { _ in check(false, "undo scope") }
            check(store.reminderMinutes == 10 && store.endLead == 0 && store.termContents == originalContent,
                  "undo assistant without changing timetable")
        } catch { check(false, "desktop assistant verification failed") }
    }

    private static func checkInitialCalendar(_ check: (Bool, String) -> Void) {
        let store = PreviewStore(testingInMemory: true)
        store.courses = []
        let previous = LocalRestoreSnapshot(store)
        let id = store.activeTermID
        let monday = store.date(week: 2)
        guard let initial = store.termContents[id] else { check(false, "missing empty term"); return }
        do {
            let encoded = try JSONEncoder().encode(initial)
            var object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
            object.removeValue(forKey: "calendarConfirmed")
            let legacy = try JSONDecoder().decode(PreviewStore.TermContent.self,
                                                    from: JSONSerialization.data(withJSONObject: object))
            check(legacy.calendarConfirmed && legacy.startDate == initial.startDate, "preserve older date-only semesters")
        } catch { check(false, "older calendar migration") }
        check(!store.applyAcademicSettings(termID: id, name: initial.name, start: store.date(week: 2, day: 3),
                                           weeks: 16, periods: initial.periods)
              && LocalRestoreSnapshot(store) == previous, "invalid weekday must not change the term")
        check(store.applyAcademicSettings(termID: id, name: initial.name, start: monday,
                                          weeks: initial.totalWeeks, periods: initial.periods)
              && store.termContents[id]?.calendarConfirmed == true && store.semesterStart == monday
              && store.courses.isEmpty && LocalRestoreSnapshot(store) != previous, "calendar confirmation is a meaningful change")
        check(store.addTerm(name: "春季", start: store.date(week: 21)) != id
              && store.termContents.values.allSatisfy(\.calendarConfirmed), "new term setup counts as calendar confirmation")
    }

    private static func checkWeekTimetable(_ check: (Bool, String) -> Void) {
        let store = PreviewStore(testingInMemory: true)
        let day = store.date(week: 1)
        let overlap = store.date(week: 8)
        let periods = PreviewStore.defaultPeriods.map { ArchivedPeriod(index: $0.id, start: $0.start, end: $0.end) }
        let course = ArchivedCourse(id: "first", title: "数学", room: "A205", teacher: "", weekday: 0,
                                    startPeriod: 1, endPeriod: 2, color: "blue", weeks: [8])
        let real = ArchivedSemester(id: "term", name: "秋季", startDate: day.addingTimeInterval(7200),
                                    totalWeeks: 20, periods: periods, courses: [course], exceptions: [])
        let placeholder = ArchivedSemester(id: "empty", name: "我的学期", startDate: overlap, totalWeeks: 20,
                                           periods: periods, courses: [], exceptions: [])
        do {
            try store.restore(from: ScheduleArchive(semesters: [placeholder, real]), now: overlap)
            check(store.activeTermID == real.id && store.selectedWeek == 8 && store.semesterStart == day,
                  "restored schedule and reminder choose the populated term at midnight")
        } catch { check(false, "restore to populated semester") }
        let grid = WeekGrid(periods: store.periods, available: 430)
        guard let meeting = store.courses(in: 8).first else {
            check(false, "restored week has a visible class")
            return
        }
        check(grid.contains(meeting) && grid.bounds(meeting).height >= 44, "tappable regular lesson")
        check(!grid.contains(meeting.replacingTimes(start: "12:30", end: "14:45")),
              "a lunch-time change must not be drawn as an afternoon period")
    }

    private static func checkExceptionRestoration(_ check: (Bool, String) -> Void) {
        let store = PreviewStore(testingInMemory: true)
        let term = store.activeTermID
        let day = store.date(week: 1)
        let base = DemoCourse(id: "original", title: "原课程", room: "A101", teacher: "", weekday: 0,
            startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35", color: .blue, weeks: [1, 2])
        let added = DemoCourse(id: "added", title: "临时实验", room: "B102", teacher: "", weekday: 0,
            startPeriod: 2, endPeriod: 2, startTime: "08:50", endTime: "09:35", color: .green, weeks: [1])
        store.termContents[term] = .init(name: "恢复测试", startDate: day, totalWeeks: 2,
                                        periods: PreviewStore.defaultPeriods, courses: [base])
        guard let start = ScheduleRules.date(day: day, time: base.startTime),
              let end = ScheduleRules.date(day: day, time: base.endTime),
              let later = ScheduleRules.date(day: day, time: "10:00"),
              let finish = ScheduleRules.date(day: day, time: "11:35") else {
            check(false, "restore test times")
            return
        }
        @MainActor func restore(_ item: CourseException) -> Bool {
            store.updateCourseException(item, termID: term, deleting: true)
        }
        let moved = CourseException(courseID: base.id, day: day, start: later, end: finish, room: "C201")
        check(store.updateCourseException(moved, termID: term), "move before filling the old slot")
        store.courses.append(added)
        let before = store.termContents[term]
        check(!restore(moved) && store.errorMessage?.contains(added.title) == true && store.termContents[term] == before,
              "new class prevents restoring moved slot and names conflict")

        store.courses = [base, added.replacingTimes(start: "09:35", end: "10:00")]
        var changed = moved
        changed.room = "C202"
        check(store.updateCourseException(changed, termID: term) && !restore(moved) && store.exceptions == [changed],
              "stale adjustment with same ID cannot remove a newer room")
        check(restore(changed) && !restore(changed) && store.exceptions.isEmpty,
              "adjacent slot is safe, already restored adjustment is stale")

        let cancelled = CourseException(courseID: base.id, day: day, cancelled: true)
        let otherWeek = CourseException(courseID: base.id, day: store.date(week: 2), start: start, end: end)
        check(store.updateCourseException(cancelled, termID: term)
              && store.updateCourseException(otherWeek, termID: term), "another session occupies cancelled slot")
        check(!restore(cancelled) && store.errorMessage?.contains(base.title) == true
              && store.exceptions == [cancelled, otherWeek], "same course in a different week can block restoration")
        check(restore(otherWeek) && restore(cancelled), "restore cancellation once its slot is free")

        let roomOnly = CourseException(courseID: base.id, day: day, start: start, end: end, room: "D301")
        check(store.updateCourseException(roomOnly, termID: term), "change room before importing conflict")
        store.courses = [base, added]
        check(restore(roomOnly) && store.exceptions.isEmpty, "restore room without enlarging imported conflict")
        check(store.updateCourseException(roomOnly, termID: term)
              && store.occurrences(in: term).first { $0.courseID == base.id }?.room == "D301",
              "a retained import conflict must still allow a one-time room change")
        var shorter = roomOnly
        shorter.end = end.addingTimeInterval(-600)
        check(store.updateCourseException(shorter, termID: term), "existing overlap can shrink")
        check(!store.updateCourseException(roomOnly, termID: term) && store.exceptions == [shorter]
              && store.errorMessage?.contains(added.title) == true, "editing cannot expand overlap")
        check(!restore(shorter) && store.errorMessage?.contains(added.title) == true && store.exceptions == [shorter],
              "restoration cannot enlarge an existing overlap")
    }
}
#endif
