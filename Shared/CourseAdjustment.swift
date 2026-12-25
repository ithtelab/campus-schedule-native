import Foundation

extension CourseException {
    /// 调到别的日期后仍用原课次的键。课程 ID 自身也可能含冒号。
    var occurrenceID: String {
        let original = ScheduleRules.calendar.startOfDay(for: day)
        return "\(courseID):\(Int(original.timeIntervalSince1970))"
    }
}

/// 单次操作始终用原日期定位，展示和停课则以实际生效的安排为准。
struct CourseAdjustment: Equatable, Identifiable, Codable {
    /// 旧版本允许同一课次累积多条不同 ID 的调整。课表按写入顺序取末条，
    /// 因此须按学期分别调用，并且在任何按 ID 的排序之前处理。
    static func effectiveExceptions(_ records: [CourseException]) -> [CourseException] {
        effectiveExceptions(records, courseID: \.courseID, day: \.day)
    }

    static func effectiveExceptions(_ records: [ArchivedException]) -> [ArchivedException] {
        effectiveExceptions(records, courseID: \.courseID, day: \.day)
    }

    private struct OriginalLesson: Hashable {
        let courseID: String
        let day: Date
    }

    private static func effectiveExceptions<Record>(_ records: [Record], courseID: KeyPath<Record, String>,
                                                    day: KeyPath<Record, Date>) -> [Record] {
        guard records.count > 1 else { return records }
        let calendar = ScheduleRules.calendar
        var seen = Set<OriginalLesson>()
        var kept: [Record] = []
        for record in records.reversed() {
            let key = OriginalLesson(courseID: record[keyPath: courseID],
                                     day: calendar.startOfDay(for: record[keyPath: day]))
            if seen.insert(key).inserted { kept.append(record) }
        }
        guard kept.count != records.count else { return records }
        kept.reverse()
        return kept
    }

    struct Slot: Equatable, Codable {
        let start: Date
        let end: Date
        let room: String

        var summary: String {
            summary(for: nil)
        }

        func summary(for teaching: TeachingAssignment?) -> String {
            let date = ScheduleRules.lessonDay(start, includeYear: true)
            let time = "\(ScheduleRules.time(start))–\(ScheduleRules.time(end))"
            let location = CourseDisplay.weekLocation(CourseDisplay.room(room) ?? "地点待确认", teaching: teaching)
            return "\(date) \(time) · \(location)"
        }
    }

    enum Action: String {
        case reschedule = "保存"
        case cancel = "确认停课"
        case resume = "撤销停课"
        case restore = "恢复原课"
        case replaceCancellation = "恢复并调课"
    }

    struct Change {
        let action: Action
        let slot: Slot
        let record: CourseException
        var deleting: Bool { action == .restore }
    }

    struct Conflict: Hashable {
        let item: ScheduleConflict
        let room: String
        var summary: String {
            let slot = Slot(start: item.start, end: item.end, room: room)
            return "\(item.kind.rawValue)「\(item.title)」\n\(slot.summary)"
        }
    }

    let occurrenceID: String
    var id: String { occurrenceID }
    let courseID: String
    let original: Slot
    /// 已停课时，保留停课前的最后一次安排。旧记录仅有原定日期。
    let scheduled: Slot
    let exception: CourseException?
    var cancelled: Bool { exception?.cancelled == true }

    init?(courseID: String, occurrenceID: String, startTime: String, endTime: String, room: String,
          occurrences: [CourseOccurrence], exceptions: [CourseException]) {
        let changes = exceptions.filter { $0.courseID == courseID && $0.occurrenceID == occurrenceID }
        let matches = occurrences.filter { $0.courseID == courseID && $0.id == occurrenceID }
        // 旧本地数据可能尚未经过备份导入。不同 ID 按最后一次调整处理，同一 ID 重复则拒绝编辑。
        let change = changes.last
        guard Set(changes.map(\.id)).count == changes.count,
              matches.count == (change?.cancelled == true ? 0 : 1),
              let day = change?.day ?? matches.first?.start else { return nil }
        let date = ScheduleRules.calendar.startOfDay(for: day)
        guard occurrenceID == "\(courseID):\(Int(date.timeIntervalSince1970))",
              let start = ScheduleRules.date(day: date, time: startTime),
              let end = ScheduleRules.date(day: date, time: endTime), start < end else { return nil }
        self.occurrenceID = occurrenceID
        self.courseID = courseID
        original = Slot(start: start, end: end, room: room)
        exception = change
        if let current = matches.first {
            scheduled = Slot(start: current.start, end: current.end, room: current.room)
        } else {
            scheduled = Slot(start: change?.start ?? start, end: change?.end ?? end,
                             room: change?.room ?? room)
        }
    }

    func change(cancelling: Bool, draft: Slot) -> Change? {
        // 用户可先试选新时段，再切到停课。未保存的草稿不能成为被停的那节课。
        if cancelling && cancelled { return nil }
        let slot = cancelling ? scheduled : draft
        if !cancelling, slot == original, let exception {
            return Change(action: .restore, slot: original, record: exception)
        }
        if !cancelling && !cancelled && slot == scheduled { return nil }
        let action: Action = cancelling ? .cancel
            : cancelled ? (slot == scheduled ? .resume : .replaceCancellation) : .reschedule
        let day = ScheduleRules.calendar.startOfDay(for: original.start)
        // 停课后若整门课程再换教室，撤销停课仍应显示当时的地点。
        let room = cancelling || slot.room != original.room ? slot.room : nil
        let record = CourseException(id: exception?.id ?? UUID(), courseID: courseID, day: day,
                                     cancelled: cancelling, start: slot.start, end: slot.end,
                                     room: room)
        return Change(action: action, slot: slot, record: record)
    }

    func conflicts(for slot: Slot, courses: [CourseOccurrence], exams: [Exam]) -> [Conflict] {
        let hits = ScheduleConflicts.overlaps(start: slot.start, end: slot.end, courses: courses,
                                             exams: exams, excludingOccurrenceID: occurrenceID)
        // 已停课的时段不再占位，恢复时须重新检查完整时段。
        let previous = cancelled ? nil : scheduled
        let added = ScheduleConflicts.newOverlaps(hits, start: slot.start, end: slot.end,
                                                   previousStart: previous?.start, previousEnd: previous?.end)
        return added.map { hit in
            let room = hit.kind == .course
                ? courses.first(where: { $0.id == hit.id })?.room
                : exams.first(where: { $0.id == hit.id })?.room
            return Conflict(item: hit, room: room ?? "")
        }
    }
}
