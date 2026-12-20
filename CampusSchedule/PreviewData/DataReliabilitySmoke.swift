#if targetEnvironment(simulator)
import Foundation

/// 只由 CI 环境变量触发；实例为纯内存，不加载或写入用户 SwiftData。
@MainActor enum DataReliabilitySmoke {
    static func run() -> String {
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
            check(calendarStore.updateCourseException(same, termID: term)
                  && calendarStore.occurrences.first(where: { $0.id == originalID })?.wasRescheduled == false,
                  "unchanged session keeps normal presentation")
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
        return failures.isEmpty ? "PASS: in-memory store import identities, week sets, target checks, academic commit and read protection" : "FAIL: " + failures.joined(separator: ", ")
    }
}
#endif
