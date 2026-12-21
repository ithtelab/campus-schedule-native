import Foundation

struct ScheduleConflict: Hashable, Sendable {
    enum Kind: String, Sendable { case course = "课程", exam = "考试" }
    let kind: Kind
    let id: String
    let title: String
    let start: Date
    let end: Date

    var summary: String {
        let calendar = ScheduleRules.calendar
        let day = "\(calendar.component(.month, from: start))月\(calendar.component(.day, from: start))日"
        return "\(day) \(ScheduleRules.time(start))–\(ScheduleRules.time(end)) · \(title)（\(kind.rawValue)）"
    }
}

/// 每次传入同一学期、已应用调停课记录的课次。首尾相接的两个区间不算冲突。
enum ScheduleConflicts {
    static func overlaps(start: Date, end: Date, courses: [CourseOccurrence], exams: [Exam],
                         excludingOccurrenceID: String? = nil, excludingExamID: String? = nil) -> [ScheduleConflict] {
        guard start < end else { return [] }
        let lessons = courses.compactMap { item -> ScheduleConflict? in
            guard item.id != excludingOccurrenceID, item.start < item.end, item.start < end, start < item.end else { return nil }
            return lesson(item)
        }
        let tests = exams.compactMap { item -> ScheduleConflict? in
            guard item.id != excludingExamID, let session = exam(item),
                  session.start < end, start < session.end else { return nil }
            return session
        }
        return (lessons + tests).sorted(by: chronological)
    }

    /// 修改一条安排时，保留行内提示，只让新增加的交集触发二次确认。
    static func newOverlaps(_ conflicts: [ScheduleConflict], start: Date, end: Date,
                            previousStart: Date?, previousEnd: Date?) -> [ScheduleConflict] {
        guard start < end else { return [] }
        return conflicts.filter { other in
            let lower = max(start, other.start)
            let upper = min(end, other.end)
            guard lower < upper else { return false }
            guard let previousStart, let previousEnd else { return true }
            return lower < previousStart || upper > previousEnd
        }
    }

    /// 编辑、导入或批量调整课程时，只报告新增占用的时间段。原样保留或缩短
    /// 已知交集不必再次确认。同一场考试被多条课次撞上时，结果只列一次。
    static func newOverlaps(before: [CourseOccurrence], after: [CourseOccurrence],
                            exams: [Exam]) -> [ScheduleConflict] {
        let previous = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lessons = after.filter { $0.start < $0.end }.map(lesson)
        let items = (lessons + exams.compactMap(exam)).sorted(by: chronological)
        var found = Set<ScheduleConflict>()

        func addsTime(_ item: ScheduleConflict, from lower: Date, to upper: Date) -> Bool {
            guard item.kind == .course else { return false }
            guard let old = previous[item.id] else { return true }
            return lower < old.start || upper > old.end
        }

        for (index, first) in items.enumerated() {
            for second in items[(index + 1)...] {
                guard second.start < first.end else { break }
                guard first.kind != second.kind || first.id != second.id else { continue }
                let end = min(first.end, second.end)
                if addsTime(first, from: second.start, to: end) {
                    found.insert(second)
                } else if addsTime(second, from: second.start, to: end) {
                    found.insert(first)
                }
            }
        }
        return found.sorted(by: chronological)
    }

    private static func chronological(_ a: ScheduleConflict, _ b: ScheduleConflict) -> Bool {
        if a.start != b.start { return a.start < b.start }
        if a.kind != b.kind { return a.kind == .exam }
        return a.id < b.id
    }

    private static func lesson(_ item: CourseOccurrence) -> ScheduleConflict {
        .init(kind: .course, id: item.id, title: item.title, start: item.start, end: item.end)
    }

    private static func exam(_ item: Exam) -> ScheduleConflict? {
        guard let start = ExamPlan.startDate(item), let end = ExamPlan.endDate(item), start < end else { return nil }
        return .init(kind: .exam, id: item.id, title: item.courseTitle, start: start, end: end)
    }
}
