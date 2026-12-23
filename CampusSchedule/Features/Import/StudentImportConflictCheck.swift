import Foundation

/// 固定课表只能说明哪些节次可能相撞。二次确认取决于调停课生效后，实际新增的交集。
struct StudentImportConflictCheck: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let title: String
        let detail: String
        let kind: ScheduleConflict.Kind
        let weeks: Set<Int>
    }

    let entries: [Entry]
    let affectedCourses: Set<ParsedCourse>

    private enum Invalid: Error { case snapshot }

    static func evaluate(_ plan: ImportPlanner.Plan, in before: PreviewStore.TermContent,
                         termID: String) throws -> Self {
        try Task.checkCancellation()
        guard plan.targetTermID == termID,
              let proposed = PreviewStore.proposedStudentImport(plan, in: before) else { throw Invalid.snapshot }
        // 原安排只会改教师和地点。没有新增课时，无需再次确认原有冲突。
        guard plan.addedCount > 0,
              !before.courses.isEmpty || !before.exams.isEmpty || !plan.conflicts.isEmpty else {
            return .init(entries: [], affectedCourses: [])
        }
        let previous = PreviewStore.occurrences(in: before, termID: termID)
        try Task.checkCancellation()
        let after = PreviewStore.occurrences(in: proposed, termID: termID)
        try Task.checkCancellation()
        let hits = ScheduleConflicts.newOverlaps(before: previous, after: after, exams: proposed.exams)
        guard !hits.isEmpty else { return .init(entries: [], affectedCourses: []) }
        try Task.checkCancellation()
        return try describe(hits, plan: plan, before: before, proposed: proposed, after: after)
    }

    /// 同一对普通课程合并列出真正重叠的周次。调课和考试则要让用户看到具体日期。
    private struct Pair: Hashable {
        let row: Int
        let otherID: String
        let kind: ScheduleConflict.Kind
        let moved: Bool
    }

    private struct Detail {
        let title: String
        let slot: String
        let source: String
        let firstDate: Date
        var weeks: Set<Int>
    }

    private static func describe(_ hits: [ScheduleConflict], plan: ImportPlanner.Plan,
                                 before: PreviewStore.TermContent, proposed: PreviewStore.TermContent,
                                 after: [CourseOccurrence]) throws -> Self {
        let allWeeks = Set(1...before.totalWeeks)
        var rows: [ParsedCourse: Int] = [:]
        for (index, course) in plan.courses.enumerated() {
            var normalized = course
            if normalized.weeks.isEmpty { normalized.weeks = allWeeks }
            rows[normalized] = index
        }
        var rowForID: [String: Int] = [:]
        for course in proposed.courses {
            rowForID[course.id] = rows[PreviewStore.parsedCourse(course)]
        }
        let originalIDs = Set(before.courses.map(\.id))
        let originals = Dictionary(uniqueKeysWithValues: before.courses.map { ($0.id, PreviewStore.parsedCourse($0)) })
        let byID = Dictionary(after.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let additions = after.filter { !originalIDs.contains($0.courseID) }.sorted(by: ScheduleRules.chronological)
        var periods: [ParsedCourse: [ParsedCourse: String]] = [:]
        for conflict in plan.conflicts {
            guard let other = conflict.other else { continue }
            periods[conflict.incoming, default: [:]][other] = conflict.detail
            if conflict.fromSameImport { periods[other, default: [:]][conflict.incoming] = conflict.detail }
        }

        // newOverlaps 按实际开始时间排序，且同一场考试只返回一次。用移动的时间窗口
        // 找到每个交集对应的导入行，避免按课程名猜测，也不把旧课之间的重叠算进来。
        var first = 0
        var affected = Set<Int>()
        var weekAtStart: [Date: Int] = [:]
        var groups: [Pair: Detail] = [:]
        for hit in hits {
            try Task.checkCancellation()
            let other = hit.kind == .course ? byID[hit.id] : nil
            guard hit.kind == .exam || other != nil else { throw Invalid.snapshot }
            while first < additions.count, additions[first].end <= hit.start { first += 1 }
            var matched = false
            for lesson in additions[first...] {
                guard lesson.start < hit.end else { break }
                guard lesson.end > hit.start, lesson.id != other?.id else { continue }
                guard var row = rowForID[lesson.courseID] else { throw Invalid.snapshot }
                matched = true
                affected.insert(row)
                var counterpart = other
                if let other, let second = rowForID[other.courseID] {
                    affected.insert(second)
                    // 两门新课都可能作为冲突返回。用原始勾选顺序固定方向，忽略临时 UUID 的排序。
                    if !originalIDs.contains(other.courseID), second < row {
                        row = second
                        counterpart = lesson
                    }
                }
                let start = max(hit.start, lesson.start)
                let end = min(hit.end, lesson.end)
                let week: Int
                if let cached = weekAtStart[start] {
                    week = cached
                } else {
                    week = ScheduleRules.week(on: start, semesterStart: before.startDate)
                    weekAtStart[start] = week
                }
                let moved = counterpart?.wasRescheduled == true
                let key = Pair(row: row, otherID: moved ? hit.id : (counterpart?.courseID ?? hit.id),
                               kind: hit.kind, moved: moved)
                if groups[key] != nil {
                    groups[key]?.weeks.insert(week)
                    continue
                }
                let incoming = plan.courses[row]
                let title = "\(incoming.title) 与 \(counterpart?.title ?? hit.title)"
                let source: String
                var slot: String?
                if let counterpart {
                    let id = counterpart.courseID
                    let otherCourse = originals[id] ?? rowForID[id].map { plan.courses[$0] }
                    source = moved ? "已有调课" : (originalIDs.contains(id) ? "与已有课程" : "本次导入内")
                    if !moved, let otherCourse { slot = periods[incoming]?[otherCourse] }
                } else {
                    source = "考试"
                }
                let when = slot ?? "\(ScheduleRules.lessonDay(start)) \(ScheduleRules.time(start))–\(ScheduleRules.time(end))"
                groups[key] = Detail(title: title, slot: when, source: source, firstDate: start, weeks: [week])
            }
            guard matched else { throw Invalid.snapshot }
        }

        try Task.checkCancellation()
        let summaries = groups.map { pair, value in
            let weeks = CourseSearch.weeksText(value.weeks, totalWeeks: before.totalWeeks)
            let entry = Entry(title: value.title, detail: "\(value.slot) · \(weeks) · \(value.source)",
                              kind: pair.kind, weeks: value.weeks)
            return (date: value.firstDate, row: pair.row, entry: entry)
        }
        let entries = summaries.sorted {
            ($0.date, $0.row, $0.entry.title, $0.entry.detail) < ($1.date, $1.row, $1.entry.title, $1.entry.detail)
        }.map(\.entry)
        return .init(entries: entries, affectedCourses: Set(affected.map { plan.courses[$0] }))
    }
}
