import Foundation

/// 互换两次实际授课的完整时段。课程、教学班和备课记录始终挂在原课次上。
struct TeachingSwap: Equatable, Codable {
    enum Issue: LocalizedError, Equatable {
        case sameLesson, sameCourse, cancelled, changed, wrongTerm, invalidTime, outsideTerm
        case unchanged, overlap, missingCampus, conflict(ScheduleConflict)

        var errorDescription: String? {
            switch self {
            case .sameLesson: "请选择另一次授课。"
            case .sameCourse: "同一门课不同周次的安排请用单次调课。"
            case .cancelled: "已停课的课次不能互换，请先恢复授课。"
            case .changed: "授课安排已变化，请重新选择两次课。"
            case .wrongTerm: "只能互换同一授课学期内的两次课。"
            case .invalidTime: "请核对授课时间，开始和结束时间须在同一天，且结束晚于开始。"
            case .outsideTerm: "两次课的原定日期和授课日期都须在本学期内。"
            case .unchanged: "两次授课的时间相同，换课后安排没有变化。"
            case .overlap: "这两次课的时段重叠，请先调整其中一次。"
            case .missingCampus: "有一门课缺少校区，无法确认教室位置。请关掉「教室一起换」，或补全校区后再换。"
            case .conflict(let item): "换课会与以下安排重叠，请先调整冲突时段。\n\(item.summary)"
            }
        }
    }

    let first: CourseAdjustment
    let second: CourseAdjustment
    let firstAfter: CourseAdjustment.Slot
    let secondAfter: CourseAdjustment.Slot
    let swapRooms: Bool

    /// 只在已保存的课次仍与换课结果一致时，才使用换课前实际生效的安排。
    func previousSlot(for saved: CourseAdjustment) -> CourseAdjustment.Slot? {
        guard !saved.cancelled else { return nil }
        if saved.id == first.id, saved.courseID == first.courseID, saved.scheduled == firstAfter {
            return first.scheduled
        }
        if saved.id == second.id, saved.courseID == second.courseID, saved.scheduled == secondAfter {
            return second.scheduled
        }
        return nil
    }

    init(first: CourseAdjustment, second: CourseAdjustment, swapRooms: Bool,
         termStart: Date, totalWeeks: Int, occurrences: [CourseOccurrence], exams: [Exam],
         firstCampus: String = "", secondCampus: String = "") throws {
        guard first.id != second.id else { throw Issue.sameLesson }
        guard first.courseID != second.courseID else { throw Issue.sameCourse }
        guard !first.cancelled, !second.cancelled else { throw Issue.cancelled }

        func current(_ lesson: CourseAdjustment) throws -> CourseOccurrence {
            for slot in [lesson.original, lesson.scheduled] {
                guard slot.start < slot.end, ScheduleRules.calendar.isDate(slot.start, inSameDayAs: slot.end)
                else { throw Issue.invalidTime }
                let week = ScheduleRules.week(on: slot.start, semesterStart: termStart)
                guard week > 0, week <= totalWeeks else { throw Issue.outsideTerm }
            }
            let matches = occurrences.filter { $0.id == lesson.id }
            guard matches.count == 1, let item = matches.first, item.courseID == lesson.courseID,
                  item.start == lesson.scheduled.start, item.end == lesson.scheduled.end,
                  item.room == lesson.scheduled.room else { throw Issue.changed }
            return item
        }
        let a = try current(first), b = try current(second)
        guard a.isTeaching == true, b.isTeaching == true, let termID = a.termID, b.termID == termID else {
            throw Issue.wrongTerm
        }
        if a.start == b.start && a.end == b.end && (!swapRooms || a.room == b.room) { throw Issue.unchanged }
        guard a.end <= b.start || b.end <= a.start else { throw Issue.overlap }

        // 两个原时段会同时腾出。排除的仅是这两个课次，不能略过同一课程的其他周。
        let others = occurrences.filter { $0.id != a.id && $0.id != b.id }
        for slot in [a, b].sorted(by: ScheduleRules.chronological) {
            if let hit = ScheduleConflicts.overlaps(start: slot.start, end: slot.end,
                                                     courses: others, exams: exams).first {
                throw Issue.conflict(hit)
            }
        }
        self.first = first
        self.second = second
        self.swapRooms = swapRooms
        let roomA = swapRooms ? try Self.movedRoom(b.room, from: secondCampus, to: firstCampus,
                                                  original: first.original.room) : a.room
        let roomB = swapRooms ? try Self.movedRoom(a.room, from: firstCampus, to: secondCampus,
                                                  original: second.original.room) : b.room
        firstAfter = .init(start: b.start, end: b.end, room: roomA)
        secondAfter = .init(start: a.start, end: a.end, room: roomB)
    }

    /// 校区属于整门课，不能改它。跨校区只在本次地点中保留完整地址，换回时还原原始教室。
    private static func movedRoom(_ room: String, from source: String, to target: String,
                                  original: String) throws -> String {
        func campus(_ value: String) -> String {
            let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty || name.contains("校区") ? name : name + "校区"
        }
        func address(_ location: String, _ name: String) -> String {
            if location.contains("校区") { return location }
            var place = CourseDisplay.room(location) ?? "地点待确认"
            let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty, place.hasPrefix(label + " ") {
                place = String(place.dropFirst(label.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
            }
            return CourseDisplay.details([campus(name), place])
        }
        guard campus(source) != campus(target) else { return room }
        if !campus(target).isEmpty && room == address(original, target) { return original }
        if room.contains("校区") { return room }
        guard !campus(source).isEmpty else { throw Issue.missingCampus }
        return address(room, source)
    }

    /// 一次生成完整的替换结果，调用方核对最新预览后整批保存。复用旧调整 ID，回到原定时不留例外。
    func applying(to exceptions: [CourseException]) throws -> [CourseException] {
        var result = exceptions.filter { $0.occurrenceID != first.id && $0.occurrenceID != second.id }
        var seen = Set(result.map(\.id))
        for (lesson, slot) in [(first, firstAfter), (second, secondAfter)] {
            let history = exceptions.filter { $0.occurrenceID == lesson.id }
            guard history.last == lesson.exception, history.allSatisfy({ seen.insert($0.id).inserted }),
                  let change = lesson.change(cancelling: false, draft: slot) else { throw Issue.changed }
            if !change.deleting { result.append(change.record) }
        }
        return result
    }
}
