#if targetEnvironment(simulator)
import Foundation

/// Exercise the app's actual term transactions and system projections in memory.
/// No files, App Group writes, Keychain operations or notification requests.
@MainActor enum TeachingReliabilitySmoke {
    typealias Check = (Bool, String) -> Void

    static func run(_ check: Check) {
        do { try checkCalendarDraft(check) } catch { check(false, "calendar draft and first restore") }
        checkPendingCalendar(check)
        checkRoles(check)
        checkRemovingRole(check)
        do { try checkRoleRestoration(check) } catch { check(false, "restore a former student timetable") }
        do { try checkRestoreConfirmation(check) } catch { check(false, "settings backup confirmation") }
        do { try checkImport(check) } catch { check(false, "teaching template preview or commit") }
        checkJournal(check)
        do { try checkTeachingSwap(check) } catch { check(false, "teaching swap or undo: \(error.localizedDescription)") }
        do { try checkProjections(check) } catch { check(false, "teaching widget projection") }
    }

    private static func checkCalendarDraft(_ check: Check) throws {
        let store = PreviewStore(testingInMemory: true)
        let start = store.semesterStart, id = store.activeTermID
        let blank = PreviewStore.TermContent(name: "我的学期", startDate: start, totalWeeks: 16,
                                             periods: PreviewStore.defaultPeriods, courses: [])
        store.termContents = [id: blank]
        let revision = store.roleNavigationRevision
        guard let tentative = store.calendarDraft(for: .teacher, replacingFirstPlaceholder: true) else {
            return check(false, "first role draft setup")
        }
        check(tentative.id == id && tentative.content.role == .teacher && store.termContents == [id: blank]
              && store.activeRole == .student && store.roleNavigationRevision == revision,
              "previewing a teacher calendar must leave the first launch untouched")
        let exam = Exam(id: "before-setup", courseTitle: "技能考试", date: store.date(week: 10),
                        startTime: "10:00", endTime: "11:00")
        store.termContents[id]?.exams = [exam]
        check(!store.commitCalendar(tentative) && store.activeRole == .student && store.exams == [exam],
              "an exam added during setup protects the student calendar from a stale draft")
        guard let settings = store.calendarDraft(for: .student) else {
            return check(false, "calendar with an exam")
        }
        let newStart = store.date(week: 2)
        check(settings.content.canCalibrateInIntroduction && store.commitCalendar(settings, start: newStart,
              weeks: 21, periods: blank.periods) && store.semesterStart == newStart && store.exams == [exam]
              && store.termContents[id]?.calendarConfirmed == true,
              "first calendar change keeps the absolute date of an exam entered first")
        guard let other = store.calendarDraft(for: .teacher) else {
            return check(false, "second role preview")
        }
        let original = store.termContents
        check(other.id != id && store.activeTermID == id && store.terms(for: .teacher).isEmpty
              && !store.commitCalendar(other, start: newStart, weeks: 0, periods: blank.periods)
              && store.termContents == original && store.roleNavigationRevision == revision,
              "an invalid calendar or a cancelled second role never commits an empty timetable")

        let both = fixture()
        guard let emptyID = both.terms(for: .student).first?.id else {
            return check(false, "restoration role fixture")
        }
        both.termContents[emptyID] = blank
        let backup = try both.archiveForTesting()
        let fresh = PreviewStore(testingInMemory: true)
        fresh.termContents = [fresh.activeTermID: blank]
        try fresh.restore(from: backup, now: both.date(week: 8))
        check(fresh.hasBothRoles && fresh.activeRole == .teacher && fresh.activeTermID == both.activeTermID
              && fresh.courses == both.courses && fresh.terms(for: .student).count == 1,
              "an empty student placeholder must not hide recovered teaching data")
        let reopened = try fresh.restartedForTesting()
        check(!reopened.storageReadOnly && reopened.activeRole == .teacher && reopened.termContents == fresh.termContents
              && reopened.lastRoleTerms == fresh.lastRoleTerms && reopened.introduction == nil,
              "local serialization preserves recovered identities, records and selection")
        let afterCalibration = try store.restartedForTesting()
        check(!afterCalibration.storageReadOnly && afterCalibration.semesterStart == newStart
              && afterCalibration.totalWeeks == 21 && afterCalibration.exams == [exam]
              && afterCalibration.termContents[id]?.calendarConfirmed == true,
              "a calibrated exam-only term survives reopening with the confirmed week")
    }

    private static func checkPendingCalendar(_ check: Check) {
        let store = PreviewStore(testingInMemory: true)
        let present = store.activeTermID
        let today = store.date(week: 8, day: 2)
        let current = PreviewStore.TermContent(name: "当前学期", startDate: store.semesterStart,
            totalWeeks: 20, periods: PreviewStore.defaultPeriods, courses: [])
        var future = current
        future.name = "下学期"
        future.startDate = store.date(week: 25)
        future.calendarConfirmed = true
        store.termContents = [present: current, "later": future]
        store.selectTerm("later", now: today)
        let target = store.systemTermID(at: today)
        check(target == present && !store.needsFirstCalendar, "today and the selected future term are distinct")
        for entry in [FirstRunRoute.Entry.manualForDay(today), .manual, .school] {
            check(store.beginCalendarIfNeeded(entry, in: target)
                  && store.introduction == .firstCourse(termID: present, role: .student, entry: entry),
                  "direct, task and school entry must calibrate today's actual semester")
            store.finishIntroduction()
            check(store.activeTermID == "later" && store.termContents[present] == current,
                  "cancelling first-course calibration keeps the browsed semester")
        }
        guard let draft = store.calendarDraft(for: .student, targetTermID: target) else {
            return check(false, "missing pinned first-course calendar")
        }
        store.termContents[present]?.name = "修改后的学期"
        check(!store.commitCalendar(draft) && store.activeTermID == "later"
              && store.calendarDraft(for: .teacher, targetTermID: target) == nil,
              "do not silently switch roles or write back a stale pinned semester")
        store.termContents[present] = current
        check(store.commitCalendar(draft, start: current.startDate, weeks: 21, periods: current.periods)
              && store.activeTermID == present && store.totalWeeks == 21 && !store.needsFirstCalendar
              && store.termContents["later"] == future, "confirmed calibration targets the original day only")
    }

    // Both calendars deliberately have the same dates, course ID, title and times.
    // The semester ID must disambiguate both reminders and course links.
    private static func fixture(teaching: Bool = true) -> PreviewStore {
        let store = PreviewStore(testingInMemory: true)
        let start = store.semesterStart
        let lesson = DemoCourse(id: "shared:math", title: "数学", room: "A302", teacher: "陈老师",
            weekday: 0, startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35",
            color: .green, weeks: [8, 9])
        let task = CourseTask(courseID: lesson.id, title: "学生作业", due: store.date(week: 9))
        let exam = Exam(id: "student-exam", courseTitle: lesson.title, date: store.date(week: 10),
                        startTime: "10:00", endTime: "11:00")
        var student = PreviewStore.TermContent(name: "学生学期", startDate: start, totalWeeks: 16,
            periods: PreviewStore.defaultPeriods, courses: [lesson], exams: [exam], courseTasks: [task])
        student.calendarConfirmed = true
        store.termContents = [store.activeTermID: student]
        if teaching {
            var assigned = lesson
            assigned.teaching = TeachingAssignment(groups: ["private-class"], campus: "private-campus",
                                                    taskCode: "private-code")
            var teacher = PreviewStore.TermContent(name: "授课学期", startDate: start, totalWeeks: 16,
                periods: PreviewStore.defaultPeriods, courses: [assigned])
            teacher.role = .teacher
            store.termContents["teaching-term"] = teacher
            store.selectTerm("teaching-term", now: start)
        }
        return store
    }

    private static func checkRoles(_ check: Check) {
        let fresh = PreviewStore(testingInMemory: true)
        let placeholder = fresh.activeTermID
        fresh.termContents = [placeholder: .init(name: "空白学期", startDate: fresh.semesterStart,
            totalWeeks: 16, periods: PreviewStore.defaultPeriods, courses: [])]
        check(fresh.createRole(.teacher, replacingFirstPlaceholder: true) && fresh.activeRole == .teacher
              && fresh.activeTermID == placeholder && fresh.terms(for: .student).isEmpty,
              "first-time teacher reuses the blank calendar without a phantom student")
        check(fresh.createRole(.student, replacingFirstPlaceholder: true) && fresh.activeRole == .student
              && fresh.activeTermID == placeholder && fresh.allTerms.count == 1,
              "backing up and changing the first choice does not leave an unused teacher role")
        fresh.termContents[placeholder]?.calendarConfirmed = true
        check(fresh.createRole(.teacher, replacingFirstPlaceholder: true) && fresh.activeTermID != placeholder
              && fresh.termContents[placeholder]?.role == .student && fresh.hasBothRoles,
              "a student calendar already confirmed by the user is not a disposable placeholder")

        let store = fixture(teaching: false)
        let first = store.activeTermID
        guard let student = store.termContents[first] else { return check(false, "student fixture") }
        check(!store.switchRole(.teacher) && store.activeTermID == first, "switch does not create a role")
        check(store.createRole(.teacher, replacingFirstPlaceholder: true) && store.hasBothRoles
              && store.termContents[first] == student && store.courses.isEmpty && store.courseTasks.isEmpty
              && store.exams.isEmpty && store.terms.count == 1, "adding teacher preserves a populated student term")
        let teaching = store.activeTermID
        let next = store.addTerm(name: "下个授课学期", start: store.date(week: 17), select: true)
        check(next != teaching && store.terms.count == 2 && store.activeRole == .teacher
              && store.switchRole(.student) && store.activeTermID == first
              && store.switchRole(.teacher) && store.activeTermID == next,
              "remember each role's selected semester independently")
        check(store.deleteTerm(next, now: student.startDate) && store.activeTermID == teaching
              && store.switchRole(.student) && store.termContents[first] == student,
              "removing a semester prefers another term in the same role")
        store.renameTerm(first, to: "已改名")
        check(!store.assignCurrentSemester(to: .teacher, expectedID: first, expected: student)
              && store.activeRole == .student, "reject stale semester migration")
        guard var renamed = store.termContents[first] else { return check(false, "renamed term") }
        check(store.assignCurrentSemester(to: .teacher, expectedID: first, expected: renamed),
              "explicitly reclassify a legacy semester")
        renamed.role = .teacher
        check(store.termContents[first] == renamed && store.occurrences.allSatisfy { $0.teacher.isEmpty },
              "migration preserves local instructor, tasks and exams but hides instructor on teaching projections")
        let day = store.date(week: 8)
        guard var empty = store.termContents.removeValue(forKey: teaching) else {
            return check(false, "missing blank teaching calendar")
        }
        for confirmed in [false, true] {
            empty.calendarConfirmed = confirmed
            store.termContents["000-earlier-sorting-blank"] = empty
            check(store.systemTermID(at: day, role: .teacher) == first
                  && store.systemReminderOccurrences(at: day).first?.termID == first
                  && store.widgetPayloads(at: day)[.teacher]?.courses.first?.termID == first,
                  "an empty second calendar with the same date never masks the migrated timetable")
        }
    }

    private static func checkRemovingRole(_ check: Check) {
        let store = fixture(teaching: false)
        let first = store.activeTermID
        let today = store.date(week: 8)
        let future = store.addTerm(name: "下个学生学期", start: store.date(week: 17), select: true)
        let students = store.termContents
        guard future != first, store.createRole(.teacher) else { return check(false, "second role setup") }
        let empty = store.activeTermID
        let revision = store.roleNavigationRevision
        check(store.createRole(.teacher) && store.terms.count == 1 && store.activeTermID == empty,
              "selecting the new role twice does not create extra calendars")
        check(store.deleteTerm(empty, now: today) && store.roleNavigationRevision == revision + 1
              && store.activeTermID == future && store.selectedWeek == 1 && store.termContents == students,
              "removing the final teacher term returns to the student's last viewed semester")
        check(!store.hasBothRoles && !store.switchRole(.teacher) && store.widgetPayloads(at: today)[.teacher] == nil
              && store.systemReminderOccurrences(at: today).map(\.termID) == [first, first],
              "a removed role cannot be reopened and the current student term still sends reminders")
        check(store.createRole(.teacher) && store.activeTermID != empty && store.courses.isEmpty,
              "explicit recreation allocates an independent empty teaching calendar")
        let replacement = store.activeTermID
        check(store.switchRole(.student) && store.deleteTerm(future, now: today)
              && store.deleteTerm(first, now: today) && store.activeTermID == replacement
              && !store.deleteTerm(replacement, now: today) && store.allTerms.count == 1,
              "the last student role may be removed but never the only remaining semester")
    }

    private static func checkRoleRestoration(_ check: Check) throws {
        // A is moved from student to teacher, then restored from a student-only
        // backup. B was the last student selection before the restore. Returning
        // from teaching must show A, even though its semester ID never changed.
        for restoreAll in [false, true] {
            let store = fixture(teaching: false)
            let first = store.activeTermID
            let day = store.date(week: 8)
            let second = store.addTerm(name: "下个学生学期", start: store.date(week: 17))
            let backup = try store.archiveForTesting()
            guard backup.schema == 2, let archived = backup.semesters.first(where: { $0.id == first }),
                  let original = store.termContents[first], store.createRole(.teacher) else {
                return check(false, "legacy student archive setup")
            }
            let otherTeacher = store.activeTermID
            store.selectTerm(first, now: day)
            guard store.assignCurrentSemester(to: .teacher, expectedID: first, expected: original),
                  store.switchRole(.student), store.activeTermID == second,
                  store.switchRole(.teacher), store.activeTermID == first else {
                return check(false, "cross-role restore setup")
            }
            let revision = store.roleNavigationRevision
            if restoreAll {
                try store.restore(from: backup, now: day)
                check(!store.hasBothRoles && store.termContents[otherTeacher] == nil,
                      "a full student-only restore removes absent teacher terms")
            } else {
                try store.restoreSemester(archived)
                check(store.hasBothRoles && store.termContents[otherTeacher]?.role == .teacher,
                      "a one-term restore preserves unrelated teacher calendars")
            }
            check(store.activeTermID == first && store.activeRole == .student
                  && store.roleNavigationRevision == revision + 1 && store.courses == original.courses
                  && store.exams == original.exams && store.courseTasks == original.courseTasks,
                  "restoring the same ID into a different role refreshes the visible school data")
            check(store.createRole(.teacher) && store.switchRole(.student) && store.activeTermID == first,
                  restoreAll ? "full restore remembers the restored role selection"
                             : "semester restore remembers the restored role selection")
        }
    }

    private static func checkRestoreConfirmation(_ check: Check) throws {
        let store = fixture(teaching: false)
        let first = store.activeTermID
        let second = store.addTerm(name: "下个学生学期", start: store.date(week: 17), select: true)
        // Reproduce a 117.1 backup, before semesters carried a role or teaching records.
        let data = try store.archiveForTesting().encoded()
        guard var legacy = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var terms = legacy["semesters"] as? [[String: Any]] else {
            return check(false, "legacy backup fixture")
        }
        for i in terms.indices {
            terms[i].removeValue(forKey: "role")
            terms[i].removeValue(forKey: "teachingRecords")
        }
        legacy["semesters"] = terms
        let backup = try PreviewStore.inspectArchive(JSONSerialization.data(withJSONObject: legacy))
        guard first != second, let index = backup.semesters.firstIndex(where: { $0.id == first }),
              let lesson = backup.semesters[index].courses.first else {
            return check(false, "restore confirmation setup")
        }
        let term = backup.semesters[index]
        let full = try FullBackupReview(backup, in: store)
        let single = try SemesterBackupReview(term, in: store)

        // A remote update can change an inactive term without dismissing the settings screen.
        var remote = backup
        remote.semesters[index].role = .teacher
        remote.semesters[index].teachingRecords = [TeachingRecord(courseID: lesson.id, week: 8, prepared: true)]
        remote.schema = remote.requiredSchema
        try store.restore(from: remote)
        let received = LocalRestoreSnapshot(store)
        guard store.activeTermID == second, store.termContents[first]?.teachingRecords.count == 1 else {
            return check(false, "remote teacher data while viewing the student calendar")
        }
        do { try full.restore(in: store); check(false, "stale full restore accepted") }
        catch SettingsRestoreFailure.changed {}
        do { try single.restore(in: store); check(false, "stale single restore accepted") }
        catch SettingsRestoreFailure.changed {}
        check(received == LocalRestoreSnapshot(store), "stale confirmations preserve new teaching records")

        guard store.deleteTerm(first) else { return check(false, "remove the inactive term before recovery") }
        let missing = try SemesterBackupReview(term, in: store)
        try store.restoreSemester(remote.semesters[index])
        do { try missing.restore(in: store); check(false, "an insertion became an unconfirmed replacement") }
        catch SettingsRestoreFailure.changed {}
        let confirmed = try SemesterBackupReview(term, in: store)
        store.renameTerm(second, to: "另一个学期")
        try confirmed.restore(in: store)
        check(store.termContents[first]?.role == .student && store.termContents[second]?.name == "另一个学期",
              "reconfirmed single restore preserves unrelated changes")

        let damaged = PreviewStore(testingInMemory: true, recoveryTestData: Data("invalid".utf8))
        check(damaged.storageReadOnly && (try? SemesterBackupReview(term, in: damaged)) == nil,
              "read protection blocks partial restore")
        try FullBackupReview(backup, in: damaged).restore(in: damaged)
        check(!damaged.storageReadOnly && damaged.termContents[first]?.courses.first?.id == lesson.id
              && damaged.termContents[second] != nil, "a confirmed full backup can recover an unreadable document")
    }

    private static func checkImport(_ check: Check) throws {
        let store = fixture(teaching: false)
        let student = store.activeTermID
        let before = store.termContents[student]
        let template = try TeachingImport.decoded(TeachingImport.template(tabSeparated: false))
        let source = template + "数学,一班/二班,周一,1,2,8-9,B203,东区,M1\r\n数学,二班/一班,周一,1,2,8-9,B203,东区,M1"
        let rows = try TeachingImport.parse(source, totalWeeks: store.totalWeeks, periodCount: store.periods.count)
        check((try? store.prepareTeachingImport(rows, termID: student)) == nil, "student rejects teaching import")
        guard store.createRole(.teacher), let row = rows.first else { return check(false, "teacher setup") }
        let id = store.activeTermID
        let plan = try store.prepareTeachingImport(rows, termID: id)
        check(plan.additions == [row] && plan.skipped == 1 && plan.conflicts.isEmpty && store.courses.isEmpty,
              "preview deduplicates reordered groups, ignores the other role's classes and does not write")
        store.renameTerm(id, to: "已改名")
        check(!store.applyTeachingImport(plan) && store.courses.isEmpty, "reject changed term after preview")
        let current = try store.prepareTeachingImport(rows, termID: id)
        check(store.switchRole(.student) && !store.applyTeachingImport(current) && store.switchRole(.teacher),
              "teacher preview cannot write while viewing the student calendar")
        check(store.applyTeachingImport(current) && store.courses.count == 1
              && store.courses.first?.teaching == row.teaching && store.occurrences.count == 2,
              "one merged class import produces exactly two dated lessons")
        let saved = store.termContents
        let repeated = try store.prepareTeachingImport(rows, termID: id)
        check(repeated.additions.isEmpty && repeated.skipped == 2 && !store.applyTeachingImport(repeated),
              "a repeated template is a no-op")
        var changed = row.course
        changed.weeks = [9, 10]
        let overlap = TeachingImportRow(course: changed, teaching: row.teaching)
        var extra = row.course
        extra.weekday = 2
        let otherDay = TeachingImportRow(course: extra, teaching: row.teaching)
        let valid = try store.prepareTeachingImport([otherDay], termID: id)
        check(valid.additions.count == 1 && valid.conflicts.isEmpty, "a teaching task may meet more than once")
        check((try? store.prepareTeachingImport([otherDay, overlap], termID: id)) == nil
              && store.applyImport([row.course]) == 0 && store.termContents == saved
              && store.termContents[student] == before, "partial overlaps and student imports leave both roles intact")
    }

    private static func checkJournal(_ check: Check) {
        let store = fixture()
        let id = store.activeTermID
        guard let course = store.courses.first, let student = store.terms(for: .student).first?.id,
              let first = store.occurrences.first else { return check(false, "teaching journal fixture") }
        store.refreshCourseTimes()
        check(store.courses.first == course, "refreshing lesson times preserves the class and teaching assignment")
        let original = TeachingRecord(courseID: course.id, week: 8, topic: "函数", materials: "讲义")
        var updated = original
        updated.progress = "第三页"
        check(!store.saveTeachingRecord(original, replacing: nil, in: student)
              && store.saveTeachingRecord(original, replacing: nil, in: id)
              && store.saveTeachingRecord(updated, replacing: original, in: id)
              && !store.saveTeachingRecord(original, replacing: original, in: id)
              && store.teachingRecord(courseID: course.id, week: 8, in: id) == updated,
              "only an up-to-date teaching journal can overwrite the same lesson")
        guard let term = store.termContents[id] else { return check(false, "term with notes") }
        var shorter = course
        shorter.weeks = [9]
        check(!store.saveCourse(shorter, replacingExisting: true)
              && !store.applyAcademicSettings(termID: id, name: term.name, start: term.startDate,
                                              weeks: 7, periods: term.periods)
              && !store.assignCurrentSemester(to: .student, expectedID: id, expected: term)
              && store.termContents[id] == term, "protect notes from week edits, shorter terms and role changes")
        let originalDay = store.date(week: 8)
        let movedDay = store.date(week: 9, day: 1)
        let moved = CourseException(courseID: course.id, day: originalDay,
            start: ScheduleRules.date(day: movedDay, time: "13:00"),
            end: ScheduleRules.date(day: movedDay, time: "14:00"), room: "B309")
        check(store.updateCourseException(moved, termID: id), "move teaching lesson across weeks")
        guard let lesson = store.occurrences.first(where: { $0.id == first.id }) else {
            return check(false, "moved lesson has its original key")
        }
        check(lesson.start == moved.start && store.originalWeek(for: lesson, in: id) == 8
              && store.originalWeek(for: lesson, in: student) == nil && store.occurrences.count == 2,
              "cross-week reschedule keeps the original journal anchor separate from the next lesson")
        let cancelled = CourseException(courseID: course.id, day: originalDay, cancelled: true)
        check(store.updateCourseException(cancelled, termID: id) && store.occurrences.count == 1
              && store.teachingRecord(courseID: course.id, week: 8, in: id) == updated
              && store.updateCourseException(cancelled, termID: id, deleting: true)
              && store.occurrences.first?.id == first.id, "cancel and restore leave teaching notes intact")
        check(store.applyAcademicSettings(termID: id, name: term.name, start: store.date(week: 2),
                                          weeks: term.totalWeeks, periods: term.periods)
              && store.courses.first?.teaching == course.teaching && store.termContents[id]?.teachingRecords == [updated],
              "calendar shifts preserve groups and notes")
        let blank = TeachingRecord(courseID: course.id, week: 8)
        check(!store.saveTeachingRecord(blank, replacing: original, in: id)
              && store.saveTeachingRecord(blank, replacing: updated, in: id)
              && store.termContents[id]?.teachingRecords.isEmpty == true && store.saveCourse(shorter, replacingExisting: true),
              "explicitly clearing the current note releases only that week")
        let last = TeachingRecord(courseID: course.id, week: 9, prepared: true)
        check(store.saveTeachingRecord(last, replacing: nil, in: id) && store.deleteCourse(course.id, termID: id)
              && store.termContents[id]?.teachingRecords.isEmpty == true && store.courses(in: student).count == 1,
              "deleting a teaching course clears its notes without deleting the student course")
    }

    private static func checkTeachingSwap(_ check: Check) throws {
        let store = fixture(), id = store.activeTermID
        guard let a = store.courses.first, let studentID = store.terms(for: .student).first?.id,
              let student = store.termContents[studentID] else { return check(false, "teaching swap fixture") }
        var b = DemoCourse(id: "other:math", title: a.title, room: "B205", teacher: a.teacher, weekday: 2,
                           startPeriod: 3, endPeriod: 4, startTime: "10:00", endTime: "11:35",
                           color: .blue, weeks: [8, 9])
        b.teaching = TeachingAssignment(groups: ["另一班"], campus: "西校区")
        store.courses.append(b)
        let prior = CourseException(courseID: a.id, day: store.date(week: 8), room: "A308")
        store.exceptions = [prior]
        let secondDay = store.date(week: 9, day: 2)
        let other = CourseException(courseID: b.id, day: secondDay)
        guard let first = CourseAdjustment(course: a, occurrenceID: prior.occurrenceID, termID: id, store: store),
              let second = CourseAdjustment(course: b, occurrenceID: other.occurrenceID, termID: id, store: store) else {
            return check(false, "teaching swap dated lessons")
        }
        let initial = store.termContents
        let review = try store.reviewTeachingSwap(termID: id, first: first, second: second, swapRooms: true)
        check(store.termContents == initial && review.firstCourse.teaching != review.secondCourse.teaching,
              "review is nonmutating and distinguishes classes with identical subject names")
        store.termContents[id]?.courses[1].teaching = TeachingAssignment(groups: ["新班"])
        check((try? store.commitTeachingSwap(review)) == nil && store.exceptions == [prior],
              "stale teaching group cannot silently replace an approved swap")
        store.termContents = initial
        store.exams = [Exam(id: "late-exam", courseTitle: "统考", date: secondDay,
                            startTime: "10:15", endTime: "11:00")]
        check((try? store.commitTeachingSwap(review)) == nil && store.exceptions == [prior],
              "exam inserted after review blocks both sides")
        store.exams = []
        check(store.switchRole(.student) && (try? store.commitTeachingSwap(review)) == nil
              && store.termContents == initial && store.switchRole(.teacher), "student cannot apply teaching swap")
        let note = TeachingRecord(courseID: a.id, week: 8, topic: "函数", grading: "已批改")
        check(store.saveTeachingRecord(note, replacing: nil, in: id), "record teaching notes before saving")
        let undo = try store.commitTeachingSwap(review)
        guard let moved = store.occurrences.first(where: { $0.id == first.id }),
              let partner = store.occurrences.first(where: { $0.id == second.id }) else {
            return check(false, "both swapped lessons visible")
        }
        check(moved.start == second.scheduled.start && moved.room == "西校区 · B205"
              && partner.start == first.scheduled.start && partner.room == "private-campus校区 · A308"
              && store.originalWeek(for: moved, in: id) == 8 && store.originalWeek(for: partner, in: id) == 9
              && store.teachingRecord(courseID: a.id, week: 8, in: id) == note && store.termContents[studentID] == student
              && store.occurrences.count == 4 && store.exceptions.count == 2,
              "both directions saved, with original notes, groups, other weeks and student term intact")
        let reopened = try store.restartedForTesting()
        check(!reopened.storageReadOnly && reopened.termContents == store.termContents
              && reopened.occurrences == store.occurrences, "swapped times and rooms survive reopening")
        reopened.courses[0].remindersEnabled = false
        let changedPreferences = try reopened.restartedForTesting()
        guard let recovered = changedPreferences.teachingSwapUndo(termID: id, occurrenceID: second.id) else {
            return check(false, "open either lesson after relaunch to undo a swap")
        }
        check(recovered == undo && changedPreferences.teachingSwapUndo(termID: id, occurrenceID: first.id) == recovered,
              "the same pair is available from both sides after relaunch")
        try changedPreferences.undoTeachingSwap(recovered)
        let restored = try changedPreferences.restartedForTesting()
        check(restored.exceptions == [prior] && restored.teachingSwapUndos.isEmpty && !restored.courses[0].remindersEnabled
              && restored.teachingRecord(courseID: a.id, week: 8, in: id) == note,
              "undo after relaunch restores both original schedules and the earlier classroom change")
        reopened.exceptions[0].room = "后来更换的教室"
        let edited = reopened.termContents
        check((try? reopened.undoTeachingSwap(undo)) == nil && reopened.termContents == edited
              && reopened.teachingSwapUndo(termID: id, occurrenceID: second.id) == nil,
              "undo must not overwrite a later classroom change")
        let unrelated = CourseException(courseID: b.id, day: store.date(week: 8, day: 2), cancelled: true)
        store.exceptions.append(unrelated)
        let task = CourseTask(courseID: b.id, title: "准备课堂材料", due: secondDay)
        check(store.updateCourseTask(task, termID: id), "create a task after swapping")
        try store.undoTeachingSwap(undo)
        check(store.exceptions == [prior, unrelated] && store.courseTasks == [task]
              && store.teachingRecord(courseID: a.id, week: 8, in: id) == note
              && store.termContents[studentID] == student && (try? store.undoTeachingSwap(undo)) == nil,
              "undo only the selected lessons, preserve prior changes, later tasks and other exceptions")
    }

    private static func checkProjections(_ check: Check) throws {
        let store = fixture()
        let id = store.activeTermID
        let day = store.date(week: 8)
        guard let course = store.courses.first, let student = store.terms(for: .student).first?.id else {
            return check(false, "teaching system fixture")
        }
        let task = CourseTask(courseID: course.id, title: "private-task", due: store.date(week: 9))
        let note = TeachingRecord(courseID: course.id, week: 8, topic: "private-topic", grading: "private-score")
        check(store.updateCourseTask(task, termID: id) && store.saveTeachingRecord(note, replacing: nil, in: id),
              "save private teacher data")
        let paired = store.systemReminderOccurrences(at: day)
        let events = NotificationPlan.make(courses: paired, now: day, enabled: true, lead: 10, endEnabled: false, endLead: 0)
        let targets = events.compactMap { $0.destination.flatMap { CourseDeepLink.target($0) } }
        check(events.count == 4 && Set(events.map(\.id)).count == 4
              && events.filter { $0.title.contains("授课") }.count == 2
              && Set(targets.compactMap(\.termID)) == [id, student]
              && targets.allSatisfy { store.resolveCourseLink($0)?.termID == $0.termID },
              "same-time reminders have separate IDs and route to the right semester")
        let snapshot = try WidgetRoleSnapshot(activeRole: store.activeRole, payloads: store.widgetPayloads(at: day))
        let bytes = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(WidgetRoleSnapshot.self, from: bytes)
        check(!String(decoding: bytes, as: UTF8.self).contains("private-")
              && decoded.payload()?.termID == id && decoded.payload()?.tasks.first?.title == "授课待办"
              && decoded.payload()?.courses.allSatisfy { $0.teacher.isEmpty && $0.isTeaching == true } == true
              && decoded.payload()?.exams.isEmpty == true && decoded.payload(for: .student)?.exams.count == 1
              && decoded.payload(for: .student)?.tasks.first?.title == "学生作业",
              "teacher projections hide classes, notes and task text while preserving student data")
        check(store.switchRole(.student) && store.systemReminderOccurrences(at: day) == paired
              && store.systemAgendaOccurrences(at: day).allSatisfy { $0.termID == student },
              "changing the visible role does not turn off reminders for the other role")
        check(!store.liveBothRoles && store.liveAgendaOccurrences(at: day).allSatisfy { $0.termID == student },
              "live activities follow only the active role by default")
        store.liveBothRoles = true
        let reopened = try store.restartedForTesting()
        check(reopened.liveBothRoles && reopened.liveAgendaOccurrences(at: day).map(\.termID) == [student, student],
              "remember the device's live role choice and prefer the visible role in ties")
        reopened.termContents[student]?.courseTasks.removeAll()
        reopened.termContents[student]?.courses.removeAll()
        check(reopened.liveAgendaOccurrences(at: day).map(\.termID) == [id, id],
              "a second role on the lock screen survives switching to an empty timetable")
        reopened.liveBothRoles = false
        check(reopened.liveAgendaOccurrences(at: day).isEmpty,
              "an empty role does not disclose another role after turning off combined live activities")
        _ = store.setCourseReminders(false, courseID: course.id, termID: id)
        let remaining = NotificationPlan.make(courses: store.systemReminderOccurrences(at: day), now: day,
            enabled: true, lead: 10, endEnabled: false, endLead: 0)
        check(remaining.count == 2 && remaining.allSatisfy { $0.title.contains("上课") },
              "muting the teaching course keeps the student reminders")
    }
}
#endif
