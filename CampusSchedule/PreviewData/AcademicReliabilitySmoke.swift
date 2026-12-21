#if targetEnvironment(simulator)
import Foundation

/// Use the same change resolution, course projections and transaction guards
/// as the app. No network, files, notifications or keychain are involved.
@MainActor enum AcademicReliabilitySmoke {
    typealias Check = (Bool, String) -> Void
    private typealias Connection = AcademicRefreshService.Connection
    private enum Missing: Error { case fixture, connection, review, candidate }

    static func run(_ check: Check) {
        do { try checkReview(check) } catch { check(false, "academic review setup or commit") }
        do { try checkConflicts(check) } catch { check(false, "academic conflict setup") }
        do { try checkRooms(check) } catch { check(false, "academic room adjustment setup or commit") }
        do { try checkProtections(check) } catch { check(false, "academic local protections setup") }
        do { try checkRecovery(check) } catch { check(false, "academic transaction recovery setup") }
    }

    private static func row(_ room: String, weeks: Set<Int> = [7, 8, 9]) -> ParsedCourse {
        ParsedCourse(title: "数学", teacher: "陈老师", room: room, weekday: 0,
                     startPeriod: 1, endPeriod: 2, weeks: weeks)
    }

    private static func verified(_ rows: Set<ParsedCourse>) -> AcademicVerifiedSource {
        AcademicVerifiedSource(studentTag: "fixture-student", termTag: "fixture-term",
            tasks: Dictionary(uniqueKeysWithValues: rows.map { ($0, "fixture-math") }))
    }

    @MainActor private struct Fixture {
        let store: PreviewStore
        let refresh: AcademicRefreshService
        let termID: String
        let day: Date

        init(automatic: Bool = false) throws {
            let store = PreviewStore(testingInMemory: true)
            let refresh = AcademicRefreshService(testingInMemory: true)
            let calendar = ScheduleRules.calendar
            let today = calendar.startOfDay(for: Date())
            let offset = (calendar.component(.weekday, from: today) + 5) % 7
            // Week 8 starts next Monday. Dates remain valid regardless of the simulator's clock.
            guard let start = calendar.date(byAdding: .day, value: -42 - offset, to: today),
                  let entrance = URL(string: "https://registrar.example/login"),
                  let page = URL(string: "https://registrar.example/table"),
                  let scope = AcademicRefreshScope(entrance: entrance, page: page) else { throw Missing.fixture }
            var course = DemoCourse(id: "local-math", title: "数学", room: "A302", teacher: "陈老师",
                weekday: 0, startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35",
                color: .green, weeks: [7, 8, 9])
            course.remindersEnabled = false
            let task = CourseTask(courseID: course.id, title: "交报告")
            var term = PreviewStore.TermContent(name: "学期", startDate: start, totalWeeks: 16,
                periods: PreviewStore.defaultPeriods, courses: [course], courseTasks: [task])
            term.calendarConfirmed = true
            store.termContents = [store.activeTermID: term]
            let original: Set<ParsedCourse> = [AcademicReliabilitySmoke.row("A302")]
            let source = AcademicReliabilitySmoke.verified(original)
            let cookie = AcademicRefreshCookie(name: "fixture", value: "in-memory", domain: "registrar.example",
                                                path: "/", expires: nil, secure: true)
            var snapshot = Connection(id: UUID(), school: "示例学校", term: term.name, termID: store.activeTermID,
                termStart: start, scope: scope, totalWeeks: term.totalWeeks,
                numbering: AcademicSystemProfile.WeekdayNumbering.automatic.rawValue,
                expires: Date().addingTimeInterval(30 * 86_400), cookies: [cookie],
                baseline: original, latest: original, checkedAt: today, attemptedAt: today)
            snapshot.chosenMode = automatic ? .classrooms : .review
            snapshot.latestSource = source
            snapshot.review = AcademicReviewState.bind(original, to: term, source: source)
            refresh.installForTesting(snapshot, store: store)
            self.store = store
            self.refresh = refresh
            self.termID = store.activeTermID
            self.day = store.date(week: 8)
        }

        func connection() throws -> Connection {
            guard let snapshot = refresh.connection else { throw Missing.connection }
            return snapshot
        }

        @discardableResult
        func receive(_ rows: Set<ParsedCourse>) throws -> Connection {
            var snapshot = try connection()
            snapshot.latest = rows
            snapshot.latestSource = AcademicReliabilitySmoke.verified(rows)
            snapshot.checkedAt = snapshot.checkedAt.addingTimeInterval(1)
            snapshot.attemptedAt = snapshot.checkedAt
            refresh.installForTesting(snapshot, store: store)
            return try connection()
        }

        func prepare() throws -> AcademicEdit {
            let current = try connection()
            return try refresh.prepare(current.diff.changes(totalWeeks: current.totalWeeks), in: store)
        }

        func candidate() throws -> AcademicEdit? {
            let current = try connection()
            guard let review = current.review else { throw Missing.review }
            return store.automaticRoomEdit(connection: current, previous: review, now: day)
        }

        func rooms() -> [String] {
            store.occurrences.sorted { $0.start < $1.start }.map(\.room)
        }
    }

    private static func checkReview(_ check: Check) throws {
        let f = try Fixture()
        let initial = f.store.termContents
        let ignored = try f.receive([row("B205")])
        let changes = ignored.diff.changes(totalWeeks: ignored.totalWeeks)
        check(f.refresh.markReviewed(id: ignored.id, latest: ignored.latest, changes: changes),
              "ignore a school change without applying it")
        let kept = try f.connection()
        check(kept.diff.isEmpty && f.store.termContents == initial
              && kept.review?.links[row("B205")]?.local == row("A302"), "ignore keeps original local identity")
        try f.receive([row("C406")])
        let edit = try f.prepare()
        check(edit.changes.first?.before?.room == "B205" && edit.before.courses.first?.room == "A302"
              && edit.after.courses.first?.room == "C406" && f.store.termContents == initial,
              "reconcile the next school change with the retained local value")
        check(f.refresh.apply(edit, in: f.store), "apply after an ignored change")
        let applied = try f.connection()
        check(f.store.courses.count == 1 && f.store.courses.first?.id == "local-math"
              && f.store.courses.first?.remindersEnabled == false
              && f.store.courseTasks == edit.before.courseTasks && applied.diff.isEmpty
              && f.rooms() == ["C406", "C406", "C406"], "manual changes retain the course, tasks and preferences")
        check(!f.refresh.apply(edit, in: f.store), "reject a previously committed review")
        check(f.refresh.canUndo(in: f.store) && f.refresh.undo(in: f.store), "undo a committed review")
        let reopened = try f.connection()
        check(f.store.termContents == initial && reopened.baseline == kept.baseline
              && reopened.latest == applied.latest && !reopened.diff.isEmpty && !f.refresh.canUndo(in: f.store),
              "undo restores the exact local data and previous school baseline")
        check(!f.refresh.apply(edit, in: f.store) && f.store.termContents == initial,
              "undo invalidates the old confirmation even when the timetable looks identical")

        let pending = try f.prepare()
        _ = f.store.setCourseReminders(true, courseID: "local-math", termID: f.termID)
        check(!f.refresh.apply(pending, in: f.store) && f.store.courses.first?.remindersEnabled == true
              && f.store.courses.first?.room == "A302", "a stale preview cannot overwrite a local edit")
        let changed = DemoCourse(id: "local-math", title: "数学", room: "D507", teacher: "陈老师", weekday: 0,
            startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35", color: .green, weeks: [7, 8, 9])
        check(f.store.saveCourse(changed, replacingExisting: true, termID: f.termID)
              && (try? f.prepare()) == nil, "manually edited course requires a fresh match")
    }

    private static func checkConflicts(_ check: Check) throws {
        let f = try Fixture()
        let personal = DemoCourse(id: "personal", title: "阅读", room: "D111", teacher: "李老师",
            weekday: 1, startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35",
            color: .green, weeks: [7])
        f.store.courses.append(personal)
        f.store.exams = [Exam(id: "assessment", courseTitle: "测验", date: f.store.date(week: 8, day: 1),
                              startTime: "08:45", endTime: "09:15")]
        var moved = row("A302")
        moved.weekday = 1
        try f.receive([moved])
        let snapshot = f.store.termContents
        let edit = try f.prepare()
        check(edit.conflicts.contains { $0.kind == .exam && $0.id == "assessment" }
              && edit.conflicts.contains { $0.kind == .course && $0.title == "阅读" }
              && f.store.termContents == snapshot, "reschedule preview detects both exam and course conflict")
        try f.receive([row("C406")])
        check(!f.refresh.apply(edit, in: f.store) && f.store.termContents == snapshot,
              "newer school data invalidates an old confirmation")
        try f.receive([])
        check((try? f.prepare()) == nil && f.store.termContents == snapshot,
              "even a confirmed school removal cannot orphan existing tasks")
    }

    private static func checkRooms(_ check: Check) throws {
        let f = try Fixture(automatic: true)
        let original = f.store.occurrences
        _ = f.store.systemReminderOccurrences(at: f.day)
        let remaining = row("A302", weeks: [7, 9])
        try f.receive([remaining, row("B205", weeks: [8])])
        guard let first = try f.candidate() else { throw Missing.candidate }
        check(first.receipt.roomChanges.map(\.week) == [8] && f.refresh.apply(first, in: f.store),
              "only the split week can move automatically")
        let firstID = f.store.exceptions.first?.id
        check(f.store.courses.first?.room == "A302" && f.store.exceptions.count == 1 && firstID != nil
              && f.rooms() == ["A302", "B205", "A302"] && Set(original.map(\.id)) == Set(f.store.occurrences.map(\.id)),
              "room-only exception preserves series, stable links, history and future unaffected weeks")
        let agenda = f.store.systemReminderOccurrences(at: f.day)
        check(agenda.contains { $0.room == "B205" && $0.originalRoom == "A302" && $0.wasRescheduled },
              "system projections use the new room without stale cached lessons")
        try f.receive([remaining, row("C406", weeks: [8])])
        guard let again = try f.candidate() else { throw Missing.candidate }
        check(again.receipt.roomChanges.first?.from == "B205" && f.refresh.apply(again, in: f.store)
              && f.store.exceptions.count == 1 && f.store.exceptions.first?.id == firstID
              && f.rooms() == ["A302", "C406", "A302"], "a second move updates only the managed adjustment")
        try f.receive([row("A302")])
        guard let reverted = try f.candidate() else { throw Missing.candidate }
        check(f.refresh.apply(reverted, in: f.store) && f.store.exceptions.isEmpty
              && f.rooms() == ["A302", "A302", "A302"], "regrouping the school rows restores the base room")
        try f.receive([row("E608")])
        guard let future = try f.candidate() else { throw Missing.candidate }
        check(f.refresh.apply(future, in: f.store) && f.rooms() == ["A302", "E608", "E608"],
              "a full series move never changes past classrooms")
        check(f.refresh.undo(in: f.store) && f.store.exceptions.isEmpty && f.rooms() == ["A302", "A302", "A302"],
              "automatic room changes can be undone together")
    }

    private static func checkProtections(_ check: Check) throws {
        let f = try Fixture(automatic: true)
        let incoming = try f.receive([row("B205")])
        var changedAccount = incoming
        changedAccount.latestSource = AcademicVerifiedSource(studentTag: "different", termTag: "fixture-term",
            tasks: [row("B205"): "fixture-math"])
        f.refresh.installForTesting(changedAccount, store: f.store)
        let blockedByIdentity = try f.candidate()
        check(blockedByIdentity == nil, "identical course details cannot substitute for a verified account")
        f.refresh.installForTesting(incoming, store: f.store)
        f.store.exams = [Exam(courseTitle: "测验", date: f.day, startTime: "09:00", endTime: "10:00")]
        let blockedByExam = try f.candidate()
        check(blockedByExam == nil && f.store.exceptions.isEmpty, "one exam blocks the entire automatic batch")
        f.store.exams = []
        let cancelled = CourseException(courseID: "local-math", day: f.day, cancelled: true)
        _ = f.store.updateCourseException(cancelled, termID: f.termID)
        let blockedByUser = try f.candidate()
        check(blockedByUser == nil && f.store.exceptions == [cancelled], "automatic updates preserve manual cancellations")
        _ = f.store.updateCourseException(cancelled, termID: f.termID, deleting: true)
        guard let move = try f.candidate() else { throw Missing.candidate }
        check(f.refresh.apply(move, in: f.store), "room update after removing conflicting changes")
        guard var adjusted = f.store.exceptions.first else { throw Missing.candidate }
        adjusted.room = "F709"
        f.store.exceptions[0] = adjusted
        try f.receive([row("C406")])
        let edited = try f.candidate()
        check(edited == nil && f.store.exceptions.first?.room == "F709" && !f.refresh.canUndo(in: f.store),
              "a user-edited room exception cannot be replaced by automatic updates or undo")
    }

    private static func checkRecovery(_ check: Check) throws {
        let f = try Fixture()
        var staged = try f.receive([row("B205")])
        let edit = try f.prepare()
        staged.pending = .init(id: edit.receipt.id, target: edit.next, undo: false)
        let encoded = try JSONEncoder().encode(staged)
        let saved = try JSONDecoder().decode(Connection.self, from: encoded)

        // Simulate a restart either side of the atomic timetable write.
        let interrupted = AcademicRefreshService(testingInMemory: true)
        interrupted.installForTesting(saved, store: f.store)
        check(interrupted.connection?.pending == nil && interrupted.connection?.review == edit.previous
              && interrupted.connection?.diff.isEmpty == false && f.store.termContents[f.termID] == edit.before,
              "discard staged review if local write never happened")

        try f.store.commitAcademicEdit(edit)
        let recovered = AcademicRefreshService(testingInMemory: true)
        recovered.installForTesting(saved, store: f.store)
        try recovered.recoverInterruptedWrite(in: f.store)
        check(recovered.connection?.pending == nil && recovered.connection?.review == edit.next
              && recovered.connection?.diff.isEmpty == true && recovered.canUndo(in: f.store)
              && !recovered.apply(edit, in: f.store), "recover locally committed review exactly once")

        guard var undo = recovered.connection else { throw Missing.connection }
        let undoID = UUID()
        undo.pending = .init(id: undoID, target: edit.previous, undo: true)
        try f.store.undoAcademicChanges(termID: f.termID, transactionID: undoID)
        let restored = AcademicRefreshService(testingInMemory: true)
        restored.installForTesting(undo, store: f.store)
        check(restored.connection?.pending == nil && restored.connection?.review == edit.previous
              && restored.connection?.diff.isEmpty == false && !restored.canUndo(in: f.store)
              && f.store.termContents[f.termID] == edit.before, "recover an interrupted undo without a second rollback")
    }
}
#endif
