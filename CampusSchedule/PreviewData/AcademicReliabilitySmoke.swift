#if targetEnvironment(simulator)
import Foundation
import SwiftUI
import WebKit

/// Use the same change resolution, course projections and transaction guards
/// as the app. No network, files, notifications or keychain are involved.
@MainActor enum AcademicReliabilitySmoke {
    typealias Check = (Bool, String) -> Void
    private typealias Connection = AcademicRefreshService.Connection
    private enum Missing: Error { case fixture, connection, review, candidate }

    /// Simulator UI automation drives the real consent, confirmation, undo
    /// and ignore views without access to a school's page or any device data.
    struct ReviewScenario: View {
        let connectionOnly: Bool
        @State private var appearance: AppAppearance = .system
        @State private var fixture: Fixture?
        @State private var consent: AcademicConsent?

        var body: some View {
            Group {
                if let fixture {
                    if connectionOnly {
                        SettingsView(appearance: $appearance, academicConnection: fixture.refresh)
                            .environment(fixture.store)
                    } else {
                        AcademicChangesView(refresh: fixture.refresh)
                            .environment(fixture.store)
                    }
                } else {
                    ProgressView()
                }
            }
            .sheet(item: $consent) { choice in
                AcademicConsentView(request: choice) { accepted in
                    guard let fixture, var settings = fixture.refresh.connection else { return }
                    settings.chosenMode = accepted.mode
                    settings.chosenDays = accepted.days
                    settings.notifyChanges = accepted.notify
                    fixture.refresh.installForTesting(settings, store: fixture.store)
                }
            }
            .tint(DesignSystem.accent)
            .environment(\.timeZone, ScheduleRules.calendar.timeZone)
            .task {
                guard fixture == nil, let value = try? Fixture(), let term = value.store.terms.first,
                      let page = try? value.receive([AcademicReliabilitySmoke.row("A302", weeks: [7, 9]),
                                                    AcademicReliabilitySmoke.row("B205", weeks: [8])]) else { return }
                if connectionOnly {
                    // The original student semester was replaced by a teaching backup.
                    value.store.termContents[term.id]?.role = .teacher
                    value.refresh.installForTesting(page, store: value.store)
                    fixture = value
                    return
                }
                fixture = value
                consent = AcademicConsent(scope: page.scope, pageRevision: UUID(), term: term,
                    previousID: nil, previousSchool: nil, reconnecting: false, mode: .importOnly,
                    days: 30, notify: false)
            }
        }
    }

    static func run(_ check: Check) async {
        do { try await checkPageRoundTrip(check) } catch { check(false, "academic web collector and re-read") }
        do { try checkReview(check) } catch { check(false, "academic review setup or commit") }
        do { try checkDisconnect(check) } catch { check(false, "clear academic connection and undo setup") }
        do { try checkIgnoredAdditions(check) } catch { check(false, "academic ignored addition setup or commit") }
        do { try checkIgnoredTaskIdentity(check) } catch { check(false, "academic ignored split and merge identity") }
        do { try checkConflicts(check) } catch { check(false, "academic conflict setup") }
        do { try checkRooms(check) } catch { check(false, "academic room adjustment setup or commit") }
        do { try checkConfirmedRooms(check) } catch { check(false, "academic confirmed room adjustment setup or commit") }
        do { try checkProtections(check) } catch { check(false, "academic local protections setup") }
        do { try checkRecovery(check) } catch { check(false, "academic transaction recovery setup") }
        do { try checkSourceAndRestoration(check) } catch { check(false, "academic source and restore setup") }
        do { try await checkRestoredRoomReview(check) } catch { check(false, "restored room reconnect, prepare and apply") }
    }

    private static func row(_ room: String, weeks: Set<Int> = [7, 8, 9]) -> ParsedCourse {
        ParsedCourse(title: "数学", teacher: "陈老师", room: room, weekday: 0,
                     startPeriod: 1, endPeriod: 2, weeks: weeks)
    }

    private static let originalPage = #"{"studentId":"S42","termId":"2026-1","courses":[{"teachingTaskId":"Task-A","kcmc":"数学","xqj":1,"jcs":1,"jce":2,"zcd":"7-9","xm":"陈老师","cdmc":"A302"}]}"#

    /// Read a real WebKit DOM, then exercise the user-facing consent, replay,
    /// update, undo and renewal paths. Only the independent server reply is stubbed.
    private static func checkPageRoundTrip(_ check: Check) async throws {
        let fixture = try Fixture()
        let store = fixture.store, service = fixture.refresh
        let saved = try fixture.connection()
        service.disconnect()
        guard let term = store.terms.first else { throw Missing.fixture }
        let json = originalPage
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let browser = WKWebView(frame: .zero, configuration: configuration)
        browser.loadHTMLString("<html><body><pre>\(json)</pre></body></html>", baseURL: nil)
        var document: String?
        for _ in 0..<140 {
            if !browser.isLoading, let html = try? await WebContentCollector.collect(from: browser),
               html.contains("Task-A") { document = html; break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let document else { return check(false, "could not collect the offline WKWebView fixture") }
        let parsed = AcademicSystemProfile.parsePage(document, totalWeeks: term.totalWeeks)
        let baseline = Set(parsed.courses)
        guard parsed.warnings.isEmpty, baseline == [row("A302")] else {
            return check(false, "rendered JSON document must parse to the complete known course")
        }
        let changed = json.replacingOccurrences(of: "A302", with: "B205")
        let before = store.termContents
        func connect(_ mode: AcademicCheckMode, renew: Bool = false) async -> Bool {
            await service.connect(school: saved.school, term: term, scope: saved.scope, numbering: .automatic,
                cookies: saved.cookies, baseline: baseline, mode: mode, retentionDays: 90, notificationsEnabled: false,
                pageHTML: document, reconnecting: renew, store: store)
        }
        service.responseForTesting = changed
        let acceptedMismatch = await connect(.classrooms)
        check(!acceptedMismatch && service.connection == nil && store.termContents == before,
              "reject a second read that differs from what the user just saw")
        service.responseForTesting = json
        let connected = await connect(.classrooms)
        guard connected, let initial = service.connection, initial.mode == .classrooms else {
            return check(false, "a verified WebKit page agrees with the raw JSON repeat read")
        }
        check(initial.retentionDays == 90 && !initial.notificationsEnabled && initial.diff.isEmpty,
              "remember explicit retention and notification choices independently")
        service.responseForTesting = changed
        await service.check(store: store)
        check(store.termContents == before, "no unsolicited second check before the interval")
        await service.check(force: true, store: store)
        check(fixture.rooms().suffix(2) == ["B205", "B205"] && service.canUndo(in: store)
              && service.connection?.diff.isEmpty == true && store.courseTasks.first?.title == "交报告",
              "refresh applies only a verified future room and preserves the local task")
        let reopened = try store.restartedForTesting()
        let restoredService = AcademicRefreshService(testingInMemory: true)
        let serialized = try JSONEncoder().encode(fixture.connection())
        restoredService.installForTesting(try JSONDecoder().decode(Connection.self, from: serialized), store: reopened)
        check(!reopened.storageReadOnly && restoredService.canUndo(in: reopened)
              && restoredService.undo(in: reopened) && reopened.termContents == before,
              "a fresh process can reverse an automatic change using only persisted models")
        check(service.undo(in: store) && store.termContents == before,
              "undo restores the exact local semester after an automatic update")
        await service.check(force: true, store: store)
        check(store.termContents == before && service.connection?.diff.isEmpty == false,
              "a repeated response cannot silently redo the user's undo")
        service.responseForTesting = #"<form><input type="password" name="password"></form>"#
        await service.check(force: true, store: store)
        check(service.connection?.needsLogin == true && service.connection?.cookies.isEmpty == true
              && store.termContents == before, "login expiry clears the session and keeps the timetable")
        service.responseForTesting = json
        let reconnected = await connect(.review, renew: true)
        check(reconnected && service.connection?.id == initial.id && service.connection?.mode == .review
              && service.connection?.needsLogin == false && store.termContents == before,
              "renew the same account and term without importing another copy")
        service.responseForTesting = changed
        await service.check(force: true, store: store)
        check(service.connection?.diff.isEmpty == false && store.termContents == before,
              "manual review must never write a verified room without confirmation")
        service.responseForTesting = changed.replacingOccurrences(of: "S42", with: "S43")
        await service.check(force: true, store: store)
        check(service.connection?.needsLogin == true && service.connection?.cookies.isEmpty == true
              && store.termContents == before, "refuse a different account even with identical course labels")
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

    private static func checkDisconnect(_ check: Check) throws {
        let f = try Fixture()
        try f.receive([row("C406")])
        let edit = try f.prepare()
        guard f.refresh.apply(edit, in: f.store), f.refresh.canUndo(in: f.store) else {
            return check(false, "persist a review before clearing the academic session")
        }
        let retained = f.store.termContents
        f.refresh.disconnect(in: f.store)
        let clean = try f.store.restartedForTesting()
        check(f.refresh.connection == nil && clean.academicTransactionID == nil
              && clean.academicReceipt == nil && clean.termContents == retained,
              "disconnect wipes the undo copy without changing imported lessons or user tasks")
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

    private static func checkIgnoredAdditions(_ check: Check) throws {
        let f = try Fixture(automatic: true)
        let original = f.store.termContents
        let math = row("A302")
        var new = row("B101")
        new.title = "统计学"
        new.weekday = 1
        let first = try f.receive([math, new])
        check(f.refresh.markReviewed(id: first.id, latest: first.latest,
              changes: first.diff.changes(totalWeeks: first.totalWeeks)), "decline a newly added class")
        var later = new
        later.room = "B102"
        let second = try f.receive([math, later])
        check(f.refresh.markReviewed(id: second.id, latest: second.latest,
              changes: second.diff.changes(totalWeeks: second.totalWeeks)), "decline its next change")
        let saved = try JSONEncoder().encode(f.connection())
        let restored = try JSONDecoder().decode(Connection.self, from: saved)
        f.refresh.installForTesting(restored, store: f.store)
        check(restored.review?.ignoredAdditions == Set([later]) && f.store.termContents == original,
              "retain only the most recent declined row across restart")
        var latest = later
        latest.room = "B103"
        try f.receive([math, latest])
        let automatic = try f.candidate()
        let insert = try f.prepare()
        check(automatic == nil && insert.after.courses.count == 2 && insert.after.courses.last?.room == "B103"
              && insert.next.ignoredAdditions == nil && f.store.termContents == original,
              "a later update can be explicitly previewed as an addition but never auto-applied")
        check(f.refresh.apply(insert, in: f.store) && f.store.courses.count == 2
              && f.refresh.connection?.review?.links[latest]?.courseID == f.store.courses.last?.id
              && !f.refresh.apply(insert, in: f.store), "accept a declined addition once and bind its new local ID")
        check(f.refresh.undo(in: f.store) && f.store.termContents == original
              && f.refresh.connection?.review?.wasIgnoredAddition(later) == true,
              "undo an accepted addition and recover its declined state")

        let pending = try f.connection()
        var legacy = pending
        legacy.review?.ignoredAdditions = nil
        f.refresh.installForTesting(try JSONDecoder().decode(Connection.self, from: JSONEncoder().encode(legacy)), store: f.store)
        check((try? f.prepare()) == nil, "an unlinked legacy course is not evidence that its addition was declined")
        f.refresh.installForTesting(pending, store: f.store)
        let personal = DemoCourse(id: "personal-stats", title: new.title, room: "L102", teacher: "", weekday: 2,
                                  startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35",
                                  color: .green, weeks: [8])
        f.store.courses.append(personal)
        let local = f.store.termContents
        check((try? f.prepare()) == nil && f.store.termContents == local,
              "a local namesake prevents inserting a declined class")
        try f.receive([row("C406")])
        let mixed = try f.prepare()
        check(mixed.after.courses.count == 2 && mixed.after.courses.last == personal
              && mixed.after.courses.first?.room == "C406" && mixed.next.ignoredAdditions == nil,
              "review a withdrawal with a real change without deleting the local namesake")
        let withdrawn = try f.receive([math])
        check((try? f.prepare()) == nil && f.refresh.markReviewed(id: withdrawn.id, latest: withdrawn.latest,
              changes: withdrawn.diff.changes(totalWeeks: withdrawn.totalWeeks))
              && f.refresh.connection?.review?.ignoredAdditions == nil && f.store.termContents == local,
              "acknowledge a withdrawn addition without mutating the schedule")
    }

    private static func checkIgnoredTaskIdentity(_ check: Check) throws {
        let original = "fixture-math", other = "another-task"
        let first = row("B205", weeks: [7, 9]), second = row("C406", weeks: [8])
        let merged = row("D507"), later = row("E608")

        func receive(_ tasks: [ParsedCourse: String], in f: Fixture) throws -> Connection {
            var snapshot = try f.connection()
            let source = AcademicVerifiedSource(studentTag: "fixture-student", termTag: "fixture-term", tasks: tasks)
            let checkedAt = snapshot.checkedAt.addingTimeInterval(1)
            AcademicRefreshService.updateEvidence(&snapshot, rows: Set(tasks.keys), source: source, checkedAt: checkedAt)
            f.refresh.installForTesting(snapshot, store: f.store)
            return snapshot
        }
        func ignore(_ snapshot: Connection, in f: Fixture) throws {
            let changes = snapshot.diff.changes(totalWeeks: snapshot.totalWeeks)
            guard f.refresh.markReviewed(id: snapshot.id, latest: snapshot.latest, changes: changes)
            else { throw Missing.review }
        }

        for (firstTask, secondTask, combined) in [(original, original, original), (other, other, other),
                                                 (original, original, other), (original, other, original)] {
            let f = try Fixture(automatic: true)
            let before = f.store.termContents
            try ignore(receive([first: firstTask, second: secondTask], in: f), in: f)
            let data = try JSONEncoder().encode(f.connection())
            f.refresh.installForTesting(try JSONDecoder().decode(Connection.self, from: data), store: f.store)
            try ignore(receive([merged: combined], in: f), in: f)
            let pending = try receive([later: combined], in: f)
            guard let state = pending.review else { throw Missing.review }
            let automatic = try f.candidate()
            check(automatic == nil && f.store.termContents == before,
                  "ignoring a split and merge leaves all local records intact")
            if firstTask == original && secondTask == original && combined == original {
                let edit = try f.prepare()
                check(state.links[merged]?.courseID == "local-math" && state.links[merged]?.keptLocal == true
                      && f.refresh.apply(edit, in: f.store) && f.store.courses.first?.room == later.room
                      && f.store.courseTasks == edit.before.courseTasks && f.refresh.undo(in: f.store)
                      && f.store.termContents == before && f.refresh.connection?.review == state,
                      "the same verified task can still be confirmed and undone after regrouping")
            } else {
                check(state.links[merged] == nil && !state.wasIgnoredAddition(merged)
                      && (try? f.prepare()) == nil && f.store.termContents == before,
                      "a different task at split or merge cannot inherit the original assignment")
            }
        }

        let f = try Fixture()
        let before = f.store.termContents
        var legacy = try f.connection()
        legacy.review?.source = nil
        legacy.latestSource = nil
        f.refresh.installForTesting(legacy, store: f.store)
        let pending = try receive([merged: original], in: f)
        check((try? f.prepare()) == nil, "a legacy binding cannot transfer an assignment without an original task")
        try ignore(pending, in: f)
        let next = try receive([later: original], in: f)
        check(next.review?.tag(for: merged) == nil && (try? f.prepare()) == nil && f.store.termContents == before,
              "ignoring a newer verified row cannot confer its task on an unverified binding")

        legacy.latest = [merged]
        f.refresh.installForTesting(legacy, store: f.store)
        f.store.termContents[f.termID]?.courseTasks = []
        f.store.exceptions = [CourseException(courseID: "local-math", day: f.day, cancelled: true)]
        let adjusted = f.store.termContents
        check((try? f.prepare()) == nil && f.store.termContents == adjusted,
              "unverified replacements also protect local adjustments without assignments")
        f.store.exceptions = []
        let plain = try f.prepare()
        check(plain.after.courses.first?.room == merged.room && !plain.receipt.automatic,
              "a plain unverified course can still be reviewed manually")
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

    private static func checkConfirmedRooms(_ check: Check) throws {
        let f = try Fixture()
        let original = f.store.termContents
        let remaining = row("A302", weeks: [7, 9])
        let moved = row("B205", weeks: [8])
        let pending = try f.receive([remaining, moved])
        guard let review = pending.review else { throw Missing.review }
        let raw = pending.diff.changes(totalWeeks: pending.totalWeeks)
        let automatic = try f.candidate()
        check(automatic == nil && raw.count == 3 && raw.allSatisfy { change in
            (try? f.refresh.prepare([change], in: f.store)) == nil
        }, "reject a single school row in a split series, including a week-specific addition")
        let edit = try f.prepare()
        check(!edit.receipt.automatic && edit.receipt.roomChanges.map(\.week) == [8]
              && edit.before.courses == edit.after.courses && edit.before.courseTasks == edit.after.courseTasks
              && Set(edit.next.links.values.map(\.courseID)) == ["local-math"] && edit.next.links.count == 2
              && f.store.termContents == original,
              "one manually confirmed lesson moves without replacing the course, tasks or local IDs")
        check(f.refresh.apply(edit, in: f.store) && f.rooms() == ["A302", "B205", "A302"]
              && f.refresh.connection?.mode == .review && f.refresh.connection?.diff.isEmpty == true,
              "manual approval of the split batch never enables automatic updates")
        check(f.refresh.undo(in: f.store) && f.store.termContents == original
              && f.refresh.connection?.review == review,
              "undo restores the confirmed adjustment, bindings and checked rows")

        var otherTask = pending
        otherTask.latestSource = AcademicVerifiedSource(studentTag: "fixture-student", termTag: "fixture-term",
            tasks: [remaining: "fixture-math", moved: "another-task"])
        check(f.store.confirmedRoomEdit(connection: otherTask, previous: review, changes: raw, now: f.day) == nil,
              "a task substitution cannot be accepted as a room change")
        guard let start = ScheduleRules.date(day: f.day, time: "08:00") else { throw Missing.fixture }
        check(f.store.confirmedRoomEdit(connection: pending, previous: review, changes: raw, now: start) == nil,
              "a split row cannot rewrite the lesson once it starts")
        let all = try f.receive([row("C406")])
        let changes = all.diff.changes(totalWeeks: all.totalWeeks)
        guard let future = f.store.confirmedRoomEdit(connection: all, previous: review, changes: changes, now: start)
        else { throw Missing.candidate }
        check(future.receipt.roomChanges.map(\.week) == [9] && future.before.courses == future.after.courses
              && future.after.exceptions.count == 1 && f.store.termContents == original,
              "a confirmed full-series move excludes past lessons and the one in progress")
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

    private static func checkSourceAndRestoration(_ check: Check) throws {
        let f = try Fixture(automatic: true)
        let initial = try f.connection()
        var changed = initial
        let rowA = row("A302")
        let rebound = AcademicVerifiedSource(studentTag: "fixture-student", termTag: "fixture-term",
                                             tasks: [rowA: "another-task"])
        AcademicRefreshService.updateEvidence(&changed, rows: [rowA], source: rebound, checkedAt: Date())
        check(changed.mode == .review && changed.warning != nil && changed.review?.source == initial.review?.source,
              "unchanged visible rows with a new school task revoke automatic authority")
        let next = row("B205")
        let different = AcademicVerifiedSource(studentTag: "fixture-student", termTag: "fixture-term",
                                               tasks: [next: "another-task"])
        AcademicRefreshService.updateEvidence(&changed, rows: [next], source: different, checkedAt: Date())
        f.refresh.installForTesting(changed, store: f.store)
        check((try? f.prepare()) == nil && f.store.courseTasks.count == 1 && f.store.courses.first?.room == "A302",
              "same name but different school task cannot inherit local assignments")

        f.refresh.installForTesting(initial, store: f.store)
        let backup = try f.store.archiveForTesting()
        try f.store.restore(from: backup, now: f.day)
        f.refresh.localDataReplaced(in: f.store)
        check(f.refresh.connection?.mode == .classrooms && f.refresh.connection?.needsLogin == false,
              "restoring the same timetable keeps the verified session")
        try f.receive([row("A302", weeks: [7, 9]), row("B205", weeks: [8])])
        guard let change = try f.candidate(), f.refresh.apply(change, in: f.store),
              let archivedTerm = backup.semesters.first else { throw Missing.candidate }
        let last = try f.connection()
        try f.store.restoreSemester(archivedTerm)
        // Even if the app exits between the local save and clearing Keychain, a
        // new reader detects the persistent local revision before doing any work.
        let restart = AcademicRefreshService(testingInMemory: true)
        restart.installForTesting(last, store: f.store)
        check(restart.connection?.needsLogin == true && restart.connection?.cookies.isEmpty == true
              && restart.connection?.mode == .review && restart.connection?.lastCommit == nil
              && restart.connection?.baseline == [rowA] && restart.connection?.diff.isEmpty == false
              && !restart.apply(change, in: f.store) && !restart.canUndo(in: f.store)
              && f.rooms() == ["A302", "A302", "A302"],
              "restoring the pre-change semester invalidates stale writes and preserves its original baseline")
    }

    private static func checkRestoredRoomReview(_ check: Check) async throws {
        let f = try Fixture()
        let store = f.store, service = f.refresh
        let saved = try f.connection()
        guard let term = store.terms.first, let backup = try store.archiveForTesting().semesters.first else {
            throw Missing.fixture
        }
        let split = #"""
        {"studentId":"S42","termId":"2026-1","courses":[
          {"teachingTaskId":"Task-A","kcmc":"数学","xqj":1,"jcs":1,"jce":2,"zcd":"7,9","xm":"陈老师","cdmc":"A302"},
          {"teachingTaskId":"Task-A","kcmc":"数学","xqj":1,"jcs":1,"jce":2,"zcd":"8","xm":"陈老师","cdmc":"B205"}]}
        """#
        func connect(_ page: String, renew: Bool = true) async -> Bool {
            let parsed = AcademicSystemProfile.parsePage(page, totalWeeks: term.totalWeeks)
            guard parsed.warnings.isEmpty, !parsed.courses.isEmpty else { return false }
            service.responseForTesting = page
            return await service.connect(school: saved.school, term: term, scope: saved.scope, numbering: .automatic,
                cookies: saved.cookies, baseline: Set(parsed.courses), mode: .classrooms, retentionDays: 30,
                notificationsEnabled: false, pageHTML: page, reconnecting: renew, store: store)
        }

        service.disconnect()
        guard await connect(originalPage, renew: false) else { throw Missing.connection }
        service.responseForTesting = split
        await service.check(force: true, store: store)
        guard service.receipt(in: store)?.automatic == true, f.rooms() == ["A302", "B205", "A302"] else {
            throw Missing.candidate
        }
        let updated = try f.connection()
        try store.restoreSemester(backup)
        service.localDataReplaced(in: store)
        let restored = try f.connection()
        let local = store.termContents
        check(restored.needsLogin && restored.cookies.isEmpty && restored.mode == .review
              && restored.lastCommit == nil && !service.canUndo(in: store) && f.rooms() == ["A302", "A302", "A302"],
              "restoring the original backup revokes the session and the old undo")

        var incomplete = updated
        incomplete.lastCommit = nil
        service.installForTesting(incomplete, store: store)
        let missingProof = await connect(split)
        check(missingProof && (try? f.prepare()) == nil && store.termContents == local,
              "reconnect cannot recreate missing pre-write evidence from a matching school page")

        let encoded = try JSONEncoder().encode(restored)
        service.installForTesting(try JSONDecoder().decode(Connection.self, from: encoded), store: store)
        for (old, new) in [("S42", "S43"), ("2026-1", "2026-2")] {
            let accepted = await connect(split.replacingOccurrences(of: old, with: new))
            check(!accepted && service.connection?.needsLogin == true && store.termContents == local,
                  "reject a restored room reconnect for another \(old == "S42" ? "account" : "term")")
        }
        guard let changedTask = split.range(of: "Task-A", options: .backwards) else { throw Missing.fixture }
        var otherPage = split
        otherPage.replaceSubrange(changedTask, with: "Task-B")
        let otherTask = await connect(otherPage)
        check(otherTask && (try? f.prepare()) == nil && store.termContents == local,
              "a different teaching task for the split week cannot reuse the restored course")

        let connected = await connect(split)
        await service.check(force: true, store: store)
        let current = try f.connection()
        guard connected, let previous = current.review else { throw Missing.connection }
        var forced = current
        forced.chosenMode = .classrooms
        check(current.mode == .review && !current.needsLogin && !current.diff.isEmpty && store.termContents == local
              && store.automaticRoomEdit(connection: forced, previous: previous) == nil,
              "reconnect leaves the restored difference for manual review even when classrooms was requested")
        guard let slot = store.occurrences.first(where: {
            ScheduleRules.calendar.isDate($0.start, inSameDayAs: f.day)
        }) else { throw Missing.fixture }
        let changes = current.diff.changes(totalWeeks: current.totalWeeks)
        check(store.confirmedRoomEdit(connection: current, previous: previous, changes: changes, now: slot.start) == nil,
              "restored evidence cannot move a lesson that already started")
        let adjustment = CourseException(courseID: slot.courseID, day: f.day, start: slot.start, end: slot.end, room: "D507")
        guard store.updateCourseException(adjustment, termID: f.termID) else { throw Missing.fixture }
        check((try? f.prepare()) == nil && f.rooms() == ["A302", "D507", "A302"],
              "a local adjustment after reconnect blocks an overlapping restored change")
        guard store.updateCourseException(adjustment, termID: f.termID, deleting: true) else { throw Missing.fixture }
        let edit = try f.prepare()
        check(!edit.receipt.automatic && edit.receipt.roomChanges.map(\.week) == [8]
              && service.apply(edit, in: store) && f.rooms() == ["A302", "B205", "A302"]
              && store.courses == edit.before.courses && store.courseTasks == edit.before.courseTasks
              && service.connection?.mode == .review && service.connection?.diff.isEmpty == true,
              "restore then reconnect, prepare and apply only the verified future week without changing tasks")
        check(service.undo(in: store) && store.termContents == local && service.connection?.review == previous
              && (try? f.prepare())?.receipt.roomChanges.map(\.week) == [8],
              "undo restores the manual comparison so the same lesson can be reviewed again")

        var different = backup
        guard different.courses.count == 1 else { throw Missing.fixture }
        different.courses[0].room = "D507"
        try store.restoreSemester(different)
        service.installForTesting(updated, store: store)
        let mismatched = await connect(split)
        check(mismatched && (try? f.prepare()) == nil && f.rooms() == ["D507", "D507", "D507"],
              "the same course ID in a different backup is insufficient for a room comparison")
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
