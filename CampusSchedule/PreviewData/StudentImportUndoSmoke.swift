#if targetEnvironment(simulator)
import Foundation

@MainActor enum StudentImportUndoSmoke {
    static func run(_ check: (Bool, String) -> Void) {
        checkImportDates(check)
        let store = PreviewStore(testingInMemory: true)
        let termID = store.activeTermID
        let course = DemoCourse(id: "existing", sourceID: "source", remindersEnabled: false,
            title: "代数", room: "A101", teacher: "林老师", weekday: 0, startPeriod: 1, endPeriod: 2,
            startTime: "08:10", endTime: "09:30", color: .purple, weeks: [1, 3],
            wasRescheduled: true, originalRoom: "A100", weekPattern: .custom)
        let other = DemoCourse(id: "unchanged", remindersEnabled: false,
            title: "阅读", room: "C102", teacher: "周老师", weekday: 2, startPeriod: 1, endPeriod: 1,
            startTime: "08:05", endTime: "08:40", color: .orange)
        let task = CourseTask(courseID: course.id, title: "原有作业", isCompleted: true)
        let cancellation = CourseException(courseID: course.id, day: store.date(week: 1), cancelled: true)
        let before = PreviewStore.TermContent(name: "导入测试", startDate: store.date(week: 1), totalWeeks: 20,
            periods: PreviewStore.defaultPeriods, courses: [course, other],
            exceptions: [cancellation], courseTasks: [task])
        store.termContents[termID] = before
        var same = PreviewStore.parsedCourse(other)
        same.weeks = []
        check(store.applyImport([same]) == 1 && store.termContents[termID] == before && !store.canUndoLastImport,
              "unchanged all-week row preserves local times without creating undo")
        var update = PreviewStore.parsedCourse(course)
        update.room = "B209"
        update.teacher = ""
        let added = ParsedCourse(title: "实验", weekday: 4, startPeriod: 3, endPeriod: 4)
        let plan = store.makeImportPlan(.init(courses: [update, added, same]))
        guard store.applyImport(plan) == 3, let id = store.lastImportUndoID,
              let after = store.termContents[termID], let edited = after.courses.first else {
            check(false, "mixed import is undoable")
            return
        }
        check(edited.id == course.id && edited.room == update.room && edited.teacher == course.teacher
              && edited.sourceID == course.sourceID && !edited.remindersEnabled && edited.color == course.color
              && edited.wasRescheduled && edited.originalRoom == course.originalRoom && edited.weekPattern == .custom
              && edited.startTime == course.startTime && edited.endTime == course.endTime
              && after.courses.contains(other) && after.exceptions == [cancellation] && after.courseTasks == [task],
              "mixed import preserves local details, unchanged rows, tasks and cancellations")
        check(store.applyImport(plan) == 3 && store.lastImportUndoID == id && store.termContents[termID] == after,
              "repeating an import leaves the meaningful undo intact")
        let secondTerm = store.addTerm(select: true)
        let switched = store.termContents
        check(!store.canUndoLastImport && !store.undoLastImport(id: id) && store.termContents == switched,
              "cannot undo against a different semester")
        store.selectTerm(termID)
        check(store.undoLastImport(id: id) && store.termContents[termID] == before
              && store.termContents[secondTerm] == switched[secondTerm] && !store.canUndoLastImport
              && !store.undoLastImport(id: id), "undo restores exactly one semester once")

        guard store.applyImport([update]) == 1, let earlier = store.lastImportUndoID else {
            check(false, "update import creates undo")
            return
        }
        let newer = store.termContents
        check(store.applyImport(plan) == 0 && store.termContents == newer && store.lastImportUndoID == earlier,
              "stale mixed preview cannot overwrite a later change")
        guard store.applyImport([added]) == 1, let latest = store.lastImportUndoID,
              let newCourse = store.courses.first(where: { $0.title == added.title }) else {
            check(false, "second batch creates undo")
            return
        }
        let imported = store.termContents
        check(earlier != latest && !store.undoLastImport(id: earlier) && store.termContents == imported
              && store.lastImportUndoID == latest, "old confirmation cannot undo a newer import")
        if let url = URL(string: "https://registrar.example/table"),
           let scope = AcademicRefreshScope(entrance: url, page: url) {
            let refresh = AcademicRefreshService(testingInMemory: true)
            let now = Date()
            let connection = AcademicRefreshService.Connection(id: UUID(), school: "示例学校",
                term: store.semesterName, termID: termID, termStart: store.semesterStart,
                scope: scope, totalWeeks: store.totalWeeks, numbering: "automatic",
                expires: now.addingTimeInterval(3600), cookies: [], baseline: [added], latest: [added],
                checkedAt: now, attemptedAt: now)
            check(store.availableImportUndo(using: refresh)?.id == latest, "local import before connection")
            refresh.installForTesting(connection, store: store)
            check(store.availableImportUndo(using: refresh) == nil, "new academic connection protects its baseline")
        } else { check(false, "academic scope for import undo") }
        let homework = CourseTask(courseID: newCourse.id, title: "刚布置的作业")
        check(store.updateCourseTask(homework, termID: termID), "attach homework after import")
        let withHomework = store.termContents
        check(!store.canUndoLastImport && !store.undoLastImport(id: latest) && store.termContents == withHomework,
              "undo cannot remove a newly linked task")
    }

    private static func checkImportDates(_ check: (Bool, String) -> Void) {
        let store = PreviewStore(testingInMemory: true)
        let id = store.activeTermID
        let first = store.date(week: 1)
        let movedTo = store.date(week: 3, day: 1)
        let existing = DemoCourse(id: "test-math", title: "线性代数", room: "", teacher: "",
            weekday: 0, startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35",
            color: .blue, weeks: [1, 2, 3, 4])
        let cancelled = CourseException(courseID: existing.id, day: store.date(week: 2), cancelled: true)
        let moved = CourseException(courseID: existing.id, day: store.date(week: 3),
            start: ScheduleRules.date(day: movedTo, time: "10:00"), end: ScheduleRules.date(day: movedTo, time: "11:35"))
        let exam = Exam(courseTitle: "材料学", date: store.date(week: 5, day: 1),
                        startTime: "11:00", endTime: "12:00")
        var local = PreviewStore.TermContent(name: "在校", startDate: first, totalWeeks: 8,
            periods: PreviewStore.defaultPeriods, courses: [existing], exceptions: [cancelled, moved], exams: [exam])
        local.calendarConfirmed = true
        store.termContents[id] = local
        let odd = ParsedCourse(title: "工程制图", room: "东楼 103", weekday: 1, startPeriod: 3, endPeriod: 4,
                               weeks: [1, 3, 5, 7])
        let even = ParsedCourse(title: "工程制图", room: "东楼 105", weekday: 1, startPeriod: 3, endPeriod: 4,
                                weeks: [2, 4, 6, 8])
        let freed = ParsedCourse(title: "设计", weekday: 0, startPeriod: 1, endPeriod: 2, weeks: [2, 3])
        let plan = store.makeImportPlan(ParseOutcome(courses: [odd, even, freed]))
        do {
            let preview = try StudentImportConflictCheck.evaluate(plan, in: local, termID: id)
            check(preview.entries.count == 2, "only the actual moved class and exam overlap")
            check(preview.entries.contains { $0.kind == .course && $0.weeks == [3] },
                  "Tuesday preview catches a moved Monday lesson")
            check(preview.entries.contains { $0.kind == .exam && $0.weeks == [5] },
                  "partial exam overlap uses the actual week")
            check(preview.affectedCourses == [odd], "even weeks and freed Monday slots are clear")
            let noConflicts = store.makeImportPlan(ParseOutcome(courses: [freed, even]))
            let clean = try StudentImportConflictCheck.evaluate(noConflicts, in: local, termID: id)
            check(clean.entries.isEmpty, "cancelled or moved-away lessons leave the original slots free")
            check(store.termContents[id] == local && !store.canUndoLastImport, "preview does not save or create an undo")
        } catch {
            check(false, "student actual-time preview failed \(error.localizedDescription)")
        }
    }
}
#endif
