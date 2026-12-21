import Foundation

/// 只改变今日页的取数范围。课次、考试和待办始终保留原学期，编辑时无需切换当前身份。
extension PreviewStore {
    func inkDay(on day: Date, combined: Bool) -> InkDay {
        guard combined && hasBothRoles else { return inkDay(on: day) }
        let current = now
        let today = ScheduleRules.calendar.isDate(day, inSameDayAs: current)
        let lessons = ScheduleRole.allCases.flatMap { role -> [CourseOccurrence] in
            if today { return systemAgendaOccurrences(at: current, role: role) }
            guard let id = systemTermID(at: day, role: role) else { return [] }
            return occurrences(in: id)
        }
        let sessions = termContents.flatMap { id, content in
            content.exams.compactMap { ExamSession(exam: $0, termID: id) }
        }
        return InkDay(now: current, day: day, courses: lessons, tasks: Self.agendaTasks(from: termContents),
                      exams: sessions, leadMinutes: reminderMinutes)
    }

    func lessonInfo(for item: CourseOccurrence, in termID: String, combined: Bool) -> TodayLessonInfo {
        let role = termContents[termID]?.role ?? activeRole
        let assignment = role == .teacher ? course(withID: item.courseID, in: termID)?.teaching : nil
        var preparation: String?
        // 调课后仍按原排教学周找备课记录，不把新日期所在周的备课拿来显示。
        if role == .teacher, let week = originalWeek(for: item, in: termID) {
            let ready = teachingRecord(courseID: item.courseID, week: week, in: termID)?.prepared == true
            if ready || item.end > now { preparation = ready ? "已备课" : "待备课" }
        }
        return TodayLessonInfo(role: role, combined: combined, assignment: assignment, preparation: preparation,
                               location: TodayLessonLocation(room: item.room, teaching: assignment))
    }

    /// 合并时下一节可能来自另一份课表，不能沿用单份课表预先算好的 nextRoom。
    func lessonHandoff(after item: CourseOccurrence, in termID: String, combined: Bool,
                       dayCourses: [CourseOccurrence]? = nil) -> String? {
        let courses: [CourseOccurrence]
        if let dayCourses {
            courses = dayCourses
        } else if combined && hasBothRoles {
            let role = termContents[termID]?.role ?? activeRole
            let other: ScheduleRole = role == .teacher ? .student : .teacher
            let otherCourses = systemTermID(at: item.start, role: other).map { occurrences(in: $0) } ?? []
            courses = (occurrences(in: termID) + otherCourses)
                .filter { ScheduleRules.calendar.isDate($0.start, inSameDayAs: item.start) }
                .sorted(by: ScheduleRules.chronological)
        } else {
            courses = occurrences(in: termID)
        }

        guard let next = ScheduleRules.nextOnSameDay(after: item, in: courses) else { return nil }
        let nextID = next.termID ?? termID
        let current = TodayLessonLocation(room: item.room, teaching: course(withID: item.courseID, in: termID)?.teaching)
        let destination = TodayLessonLocation(room: next.room, teaching: course(withID: next.courseID, in: nextID)?.teaching)
        let roleLabel = combined ? termContents[nextID]?.role.title : nil
        let note = current.needsMove(to: destination) ? "下节去 \(destination.text())" : "下节 \(next.title)"
        return CourseDisplay.details([roleLabel, note])
    }
}

/// 先按本次上课地点决定是否补充校区，再按卡片的宽度缩写教室名。
struct TodayLessonLocation {
    let campus: String?
    let room: String?

    init(room: String, teaching: TeachingAssignment?) {
        campus = CourseDisplay.room(CourseDisplay.weekCampus(teaching, room: room))
        self.room = CourseDisplay.room(room)
    }

    func text(shortened: Bool = false) -> String {
        let label = room.map { shortened ? NowStatus.shorten($0) : $0 }
            ?? (campus == nil ? "地点待确认" : "教室待确认")
        return CourseDisplay.details([campus, label])
    }

    func needsMove(to next: Self) -> Bool {
        if let campus, let nextCampus = next.campus, campus != nextCampus { return true }
        guard let room, let nextRoom = next.room else { return false }
        // “东校区 · A101”与“东校区 A101”可能分别来自补全和直接录入。
        return ScheduleRules.needsMove(from: room, to: nextRoom) == true
            && ScheduleRules.needsMove(from: text(), to: next.text()) == true
    }
}

struct TodayLessonInfo {
    let role: ScheduleRole
    let combined: Bool
    let assignment: TeachingAssignment?
    let preparation: String?
    let location: TodayLessonLocation

    var roleLabel: String? { combined ? role.title : nil }
    var groups: String? {
        guard let assignment, !assignment.groupLabel.isEmpty else { return nil }
        return assignment.groups.count > 1 ? "合班 · \(assignment.groupLabel)" : assignment.groupLabel
    }

    /// 每个身份当天只会有一份生效的课表。首尾相接的课程不算冲突。
    func overlapNotice(for item: CourseOccurrence, in dayCourses: [CourseOccurrence], now: Date) -> String? {
        guard combined, let id = item.termID, dayCourses.contains(where: { other in
            other.termID != nil && other.termID != id && other.end > now
                && other.start < item.end && other.end > item.start
        }) else { return nil }
        return role == .teacher ? "与上课安排时间重叠" : "与授课安排时间重叠"
    }

    func rowNote(for course: CourseOccurrence) -> String {
        let address = location.text(shortened: true)
        let moved = CourseLivePlan.changedFrom(course) != nil
        let whereTo = moved ? "改到 \(address)" : course.wasRescheduled ? "已调课 · \(address)" : address
        return CourseDisplay.details([roleLabel, groups, whereTo, preparation])
    }
}
