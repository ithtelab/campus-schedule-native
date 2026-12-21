#if targetEnvironment(simulator)
import Foundation

/// Use the real term/exception projection and agenda, with no disk or network access.
@MainActor enum TodayAgendaSmoke {
    static func run(_ check: (Bool, String) -> Void) {
        let store = PreviewStore(testingInMemory: true)
        let studentID = store.activeTermID
        let teacherID = "teaching-term"
        let weekday = (ScheduleRules.calendar.component(.weekday, from: store.now) + 5) % 7
        let day = store.date(week: 10, day: weekday)
        let original = store.date(week: 9, day: weekday)
        guard let start = ScheduleRules.date(day: day, time: "10:00"),
              let end = ScheduleRules.date(day: day, time: "11:35"),
              let due = ScheduleRules.date(day: day, time: "18:00") else {
            check(false, "agenda dates")
            return
        }

        // Identical item IDs across terms must never collapse or pick up another role's records.
        let shared = DemoCourse(id: "same", title: "设计", room: "A101", teacher: "", weekday: weekday,
                                startPeriod: 5, endPeriod: 6, startTime: "14:00", endTime: "15:35",
                                color: .blue, weeks: [8, 10])
        let morning = DemoCourse(id: "early", title: "读书", room: "B103", teacher: "", weekday: weekday,
                                 startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35",
                                 color: .blue, weeks: [10])
        var moved = DemoCourse(id: "moved", title: "写作", room: "D205", teacher: "", weekday: weekday,
                               startPeriod: 3, endPeriod: 4, startTime: "10:00", endTime: "11:35",
                               color: .blue, weeks: [9])
        moved.teaching = TeachingAssignment(groups: ["一班", "三班"], campus: "东校区")
        let exam = Exam(id: "shared-exam", courseTitle: "设计", date: day, startTime: "16:00", endTime: "17:00")
        let task = CourseTask(courseID: shared.id, title: "整理资料", due: due)
        let student = PreviewStore.TermContent(name: "学习", startDate: store.semesterStart, totalWeeks: 20,
            periods: PreviewStore.defaultPeriods, courses: [morning, shared], exams: [exam], courseTasks: [task])
        var teacher = student
        teacher.role = .teacher
        teacher.name = "授课"
        teacher.courses = [moved, shared]
        teacher.exceptions = [CourseException(courseID: moved.id, day: original, start: start, end: end, room: "C301")]
        teacher.teachingRecords = [TeachingRecord(courseID: moved.id, week: 9, prepared: true)]
        store.termContents = [studentID: student, teacherID: teacher]
        let initial = store.termContents

        let single = store.inkDay(on: day, combined: false)
        check(single.remaining.count == 4 && single.courses.allSatisfy { $0.termID == studentID },
              "student agenda omits teaching schedule, exams and tasks")
        let today = store.inkDay(on: store.now, combined: true)
        check(today.courses.count == 2 && Set(today.courses.map(\.occurrenceKey)).count == 2,
              "both roles survive equal-time courses and identical course IDs")
        let combined = store.inkDay(on: day, combined: true)
        check(combined.remaining.count == 8 && Set(combined.remaining.map(\.id)).count == 8,
              "combined agenda keeps equal exam and task IDs per term")
        check(combined.remaining.map(\.time) == combined.remaining.map(\.time).sorted(), "mixed agenda order")
        if let sharedItem = combined.courses.first(where: { $0.courseID == shared.id && $0.termID == studentID }) {
            let projection = store.lessonInfo(for: sharedItem, in: studentID, combined: true)
            check(projection.overlapNotice(for: sharedItem, in: combined.courses, now: store.now) != nil,
                  "same time conflict is visible in combined mode")
        } else {
            check(false, "missing coincident course")
        }
        guard let first = combined.courses.first, let second = combined.courses.first(where: { $0.courseID == moved.id }) else {
            check(false, "combined agenda occurrences")
            return
        }
        let handoff = store.lessonHandoff(after: first, in: studentID, combined: true, dayCourses: combined.courses)
        check(handoff == "我授课 · 下节去 东校区 · C301"
              && handoff == store.lessonHandoff(after: first, in: studentID, combined: true),
              "mixed handoff in focus and occurrence details")
        let info = store.lessonInfo(for: second, in: teacherID, combined: true)
        check(info.overlapNotice(for: second, in: combined.courses, now: store.now) == nil,
              "consecutive roles are not a conflict")
        check(info.preparation == "已备课" && info.groups == "合班 · 一班 / 三班"
              && info.rowNote(for: second).contains("东校区 · C301"),
              "rescheduled lesson keeps original preparation, campus and groups")
        check(store.displayCourse(second, in: teacherID)?.teaching == moved.teaching
              && store.activeTermID == studentID && store.termContents == initial,
              "opening a teaching occurrence is read only")
        store.activeTermID = teacherID
        let teachingOnly = store.inkDay(on: day, combined: false)
        check(teachingOnly.remaining.count == 4 && teachingOnly.courses.allSatisfy { $0.termID == teacherID },
              "teacher agenda omits student schedule, exams and tasks")
        check(store.inkDay(on: day, combined: true).remaining == combined.remaining,
              "switching identity preserves the combined timeline")

        let west = "西校区 B203"
        teacher.exceptions = [CourseException(courseID: moved.id, day: original, start: start, end: end, room: west)]
        store.termContents[teacherID] = teacher
        let changed = store.inkDay(on: day, combined: true)
        guard let relocated = changed.courses.first(where: { $0.courseID == moved.id }) else {
            check(false, "relocated teaching occurrence")
            return
        }
        let updated = store.lessonInfo(for: relocated, in: teacherID, combined: true)
        check(updated.location.campus == nil && updated.location.text() == west
              && updated.location.text(shortened: true) == west
              && !updated.rowNote(for: relocated).contains("东校区")
              && updated.rowNote(for: relocated).contains("改到 \(west)"),
              "new campus in a one-off room takes precedence in cards and details")
        let transfer = store.lessonHandoff(after: first, in: studentID, combined: true, dayCourses: changed.courses)
        check(transfer == "我授课 · 下节去 \(west)"
              && transfer == store.lessonHandoff(after: first, in: studentID, combined: true),
              "handoff uses the next occurrence's campus rather than its original teaching assignment")
        let implicitEast = TodayLessonLocation(room: "B203", teaching: moved.teaching)
        let explicitEast = TodayLessonLocation(room: "东校区 B203", teaching: moved.teaching)
        check(implicitEast.needsMove(to: updated.location) && !implicitEast.needsMove(to: explicitEast),
              "same room number across campuses requires moving but equivalent labels do not")
    }
}
#endif
