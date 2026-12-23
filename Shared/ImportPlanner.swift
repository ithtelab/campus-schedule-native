import Foundation

/// 把解析出的课程落到学期模型上。
///
/// 导入前必须让用户看到将要发生什么，因此这里只做纯转换与冲突检测，
/// 不直接改状态。
public enum ImportPlanner {

    /// 一次导入将产生的结果。
    public struct Plan: Equatable, Sendable {
        public var courses: [ParsedCourse]
        /// 同一安排有多种教师或教室信息。按输入顺序供用户单选，默认不参与写入。
        public fileprivate(set) var alternativeCourses: [ParsedCourse] = []
        /// 与 courses 一一对应。重算时先按传入的勾选行编号，待补节行排在其后。
        public fileprivate(set) var sourceIndices: [Int]
        public var deferredCourses: [ParsedCourse] { deferred.courses }
        /// 与现有课程时间冲突的条目（导入后会重叠）。
        public var conflicts: [Conflict]
        /// 匹配到已有安排的数量，沿用原有计数口径，包含完全相同的安排。
        public var replacedCount: Int
        public fileprivate(set) var unchangedCount = 0
        public var updatedCount: Int { replacedCount - unchangedCount }
        public var addedCount: Int { courses.count - replacedCount }
        /// 只补周次的新增行及其对应的原有周次，供预览对照并单独确认。
        public fileprivate(set) var coveredWeeks: [ParsedCourse: Set<Int>] = [:]
        /// 预览经用户编辑、筛选或自动修正后，不能再拿原始教务页面直接建立连接。
        public var wasEdited = false
        /// 解析阶段的提示。
        public var warnings: [String]
        public var targetTermID: String? = nil
        /// 从生成方案到预览出现之间，网页登录仍可能在等待 Cookie。
        /// 课程、周数或作息数量已变时，这份方案不能再确认或补节。
        fileprivate(set) var basis: Basis?

        struct Basis: Equatable, Sendable {
            let existing: [ParsedCourse]
            let totalWeeks: Int
            let periodCount: Int
        }

        /// 重算时保留暂缺节次的课程、原始提示及已修正行的来源。
        /// 这样勾选其他行不会把「保留旧教师」等提示抹掉，也不会恢复已取消的行。
        fileprivate var deferred = ParseOutcome.empty
        fileprivate var originals: [ParsedCourse: ParsedCourse] = [:]
        fileprivate var warningCount = 0
        private(set) var periodRecovery: PeriodRecovery?

        struct PeriodRecovery: Equatable, Sendable {
            let requiredCount: Int
            let source: ParseOutcome
        }

        public init(courses: [ParsedCourse], conflicts: [Conflict],
                    replacedCount: Int, warnings: [String]) {
            self.courses = courses
            self.sourceIndices = Array(courses.indices)
            self.conflicts = conflicts
            self.replacedCount = replacedCount
            self.warnings = warnings
        }

        public var summary: String {
            var parts = ["\(courses.count) 门课程"]
            if updatedCount > 0 { parts.append("更新 \(updatedCount) 门") }
            if unchangedCount > 0 { parts.append("无变化 \(unchangedCount) 门") }
            if !conflicts.isEmpty { parts.append("\(conflicts.count) 处时间重叠") }
            return parts.joined(separator: " · ")
        }

        public var isApplicable: Bool { !courses.isEmpty }

        public func previousCourse(for course: ParsedCourse) -> ParsedCourse? {
            guard let basis else { return nil }
            let matches = basis.existing.filter { ImportPlanner.sameIdentity(course, $0, totalWeeks: basis.totalWeeks) }
            return matches.count == 1 ? matches.first : nil
        }

        /// 仅接受当前预览中仍选中的行（含编辑结果和手选的备选安排），按同一份学期快照重新校验。
        /// 未勾选的备选项由预览保留。补节后只会返回本次输入中仍需选择的安排。
        public func replanned(with courses: [ParsedCourse], periodCount: Int? = nil) -> Plan {
            guard let basis else {
                var invalid = Plan(courses: [], conflicts: [], replacedCount: 0,
                                   warnings: ["缺少原学期信息，请重新解析课表。"])
                invalid.wasEdited = true
                return invalid
            }
            var source = deferred
            source.courses = courses.map { originals[$0] ?? $0 } + deferred.courses
            source.warnings.append(contentsOf: warnings.dropFirst(warningCount))
            var result = ImportPlanner.plan(source, existing: basis.existing,
                                            totalWeeks: basis.totalWeeks, periodCount: periodCount ?? basis.periodCount)
            // 补节时旧备选不会再次传入。仅保留它们的来源映射，之后手选仍能核对裁剪前的周次。
            if let periodCount, periodCount > basis.periodCount {
                result.originals.merge(originals) { current, _ in current }
            }
            result.targetTermID = targetTermID
            result.wasEdited = true
            return result
        }

        fileprivate mutating func retainSource(_ parsed: ParseOutcome, through period: Int) {
            periodRecovery = .init(requiredCount: period, source: parsed)
        }

        var recoverySource: ParseOutcome? {
            guard let periodRecovery else { return nil }
            var copy = periodRecovery.source
            copy.warnings.append(contentsOf: warnings.dropFirst(warningCount))
            return copy
        }
    }

    /// 两条课程在时间上重叠。
    public struct Conflict: Equatable, Sendable {
        public var incoming: ParsedCourse
        public var existingTitle: String
        public var weekday: Int
        public var detail: String
        public var fromSameImport = false
        public var other: ParsedCourse? = nil
    }

    /// 生成导入方案。
    ///
    /// - Parameters:
    ///   - parsed: 解析结果。
    ///   - existing: 当前学期的课程，用于冲突检测与替换计数。
    ///   - totalWeeks: 学期总周数，用于校验周次。
    /// - Parameter periodCount: 当前学期配置的节次数。超过它的课程无法落到课表上，
    ///   必须在这里就排除并告知用户，而不是等到写入时静默丢弃。
    public static func plan(_ parsed: ParseOutcome, existing: [ParsedCourse],
                            totalWeeks: Int, periodCount: Int = 10) -> Plan {
        let allWeeks = Set(1...max(1, totalWeeks))
        var normalized: [(index: Int, course: ParsedCourse)] = []
        var seen: Set<ParsedCourse> = []
        var deferred: [ParsedCourse] = []
        var warnings = parsed.warnings
        var dropped = 0
        var requiredPeriodCount = periodCount
        var clippedWeeks = WeekClippingNotice()

        for (index, course) in parsed.courses.enumerated() {
            // 周次为空表示整学期；超出学期范围的周次裁剪掉。
            var weeks = course.weeks
            if !weeks.isEmpty {
                let clamped = weeks.filter { $0 >= 1 && $0 <= totalWeeks }
                if clamped.isEmpty {
                    // 所有周次都超出范围，说明这门课不属于当前学期。
                    dropped += 1
                    continue
                }
                weeks = clamped
            }
            guard course.weekday >= 0, course.weekday <= 6,
                  course.startPeriod >= 1, course.endPeriod >= course.startPeriod else {
                dropped += 1
                continue
            }
            // 节次超出本学期作息表的课程无法排进网格，先在预览阶段剔除。
            guard course.endPeriod <= periodCount else {
                if course.endPeriod <= 20 {
                    requiredPeriodCount = max(requiredPeriodCount, course.endPeriod)
                    deferred.append(course)
                } else {
                    dropped += 1
                }
                continue
            }
            if weeks != course.weeks { clippedWeeks.record(course.title) }
            var fixed = course
            fixed.weeks = weeks
            // 只为去重展开整学期，仍把用户原有的空周次传给后续预览和教务核对。
            var comparable = fixed
            if comparable.weeks.isEmpty { comparable.weeks = allWeeks }
            if seen.insert(comparable).inserted { normalized.append((index, fixed)) }
        }
        if dropped > 0 { warnings.append("有 \(dropped) 门课程的时间或周次不在本学期内，已忽略。") }

        // 同一身份但信息矛盾时，不以数组顺序偷偷决定保留哪一份。
        let grouped = Dictionary(grouping: normalized) { row in
            var identity = row.course
            identity.teacher = ""
            identity.room = ""
            if identity.weeks.isEmpty { identity.weeks = allWeeks }
            return identity
        }
        let ambiguous = Set(grouped.values.filter { $0.count > 1 }.flatMap { $0.map { $0.index } })
        var plan = Plan(courses: [], conflicts: [], replacedCount: 0, warnings: [])
        if !ambiguous.isEmpty {
            let notice = "同一课程在相同周次和时段有不同的教师或教室。每组备选安排最多勾选一条，未勾选的不会导入。本次导入不会建立教务自动检查。"
            if !warnings.contains(notice) { warnings.append(notice) }
            for (index, course) in normalized where ambiguous.contains(index) {
                plan.alternativeCourses.append(course)
                if course != parsed.courses[index] { plan.originals[course] = parsed.courses[index] }
            }
            normalized.removeAll { ambiguous.contains($0.index) }
        }

        let local = Dictionary(grouping: existing, by: key)
        let batch = Dictionary(grouping: normalized.map { $0.course }, by: key)
        var comparisons: [String] = []
        for (index, course) in normalized {
            let slot = key(course)
            let existingRows = local[slot] ?? []
            let matches = existingRows.filter { sameIdentity(course, $0, totalWeeks: totalWeeks) }
            guard matches.count <= 1 else {
                warnings.append("「\(course.title)」在同一时段有多条相同周次的已有安排，无法确定要更新哪条，已跳过。")
                continue
            }
            var result = course
            if let previous = matches.first {
                result = preservingDetails(of: previous, in: course, warnings: &comparisons)
                plan.replacedCount += 1
                if result.teacher == previous.teacher && result.room == previous.room {
                    plan.unchangedCount += 1
                }
            } else if !existingRows.isEmpty {
                switch coverage(of: course, existing: existingRows, batch: batch[slot] ?? [], allWeeks: allWeeks) {
                case .independent:
                    break
                case .alreadyCovered:
                    warnings.append("「\(course.title)」的这些周次已有相同安排，无需重复导入。")
                    continue
                case .ambiguous:
                    warnings.append("「\(course.title)」扩周时与同一时段的安排不一致，已跳过。请核对周次、教师和教室。")
                    continue
                case .extensionOnly(let covered, let added):
                    result.weeks = added
                    plan.coveredWeeks[result] = covered
                    let before = CourseSearch.weeksText(covered, totalWeeks: totalWeeks)
                    let after = CourseSearch.weeksText(added, totalWeeks: totalWeeks)
                    comparisons.append("「\(course.title)」保留已有的 \(before) 及关联待办和调停课记录，仅新增 \(after)。")
                }
            }
            plan.courses.append(result)
            plan.sourceIndices.append(index)
            if result != parsed.courses[index] { plan.originals[result] = parsed.courses[index] }
        }
        plan.deferred = ParseOutcome(courses: deferred, warnings: warnings)
        clippedWeeks.appendWarning(to: &warnings, totalWeeks: totalWeeks)
        if !deferred.isEmpty {
            warnings.append("有 \(deferred.count) 条安排超出当前每天 \(periodCount) 节的作息，暂未列入。请核对「学期与作息」。")
        }
        plan.warnings = warnings + comparisons
        plan.warningCount = plan.warnings.count
        plan.wasEdited = !plan.alternativeCourses.isEmpty || plan.courses != parsed.courses

        // Evaluate the same batch as well as the existing schedule, listing each pair once.
        for (index, incoming) in plan.courses.enumerated() {
            for other in existing {
                if let conflict = conflict(between: incoming, and: other, totalWeeks: totalWeeks, fromSameImport: false) {
                    plan.conflicts.append(conflict)
                }
            }
            for other in plan.courses.dropFirst(index + 1) {
                if let conflict = conflict(between: incoming, and: other, totalWeeks: totalWeeks, fromSameImport: true) {
                    plan.conflicts.append(conflict)
                }
            }
        }
        plan.basis = .init(existing: existing, totalWeeks: totalWeeks, periodCount: periodCount)
        if requiredPeriodCount > periodCount { plan.retainSource(parsed, through: requiredPeriodCount) }
        return plan
    }

    private static func preservingDetails(of previous: ParsedCourse, in course: ParsedCourse,
                                          warnings: inout [String]) -> ParsedCourse {
        var result = course
        var retained: [String] = []
        if CourseDisplay.teacher(course.teacher) == nil, !previous.teacher.isEmpty, course.teacher != previous.teacher {
            result.teacher = previous.teacher
            retained.append("教师「\(previous.teacher)」")
        }
        if CourseDisplay.room(course.room) == nil, !previous.room.isEmpty, course.room != previous.room {
            result.room = previous.room
            retained.append("教室「\(previous.room)」")
        }
        if !retained.isEmpty {
            warnings.append("「\(course.title)」缺少资料，保留原有\(retained.joined(separator: "和"))。")
        }
        if let before = CourseDisplay.teacher(previous.teacher), let after = CourseDisplay.teacher(result.teacher),
           before != after {
            warnings.append("「\(course.title)」教师由「\(before)」改为「\(after)」。确认更新后，关联待办和调停课记录将继续保留。")
        }
        return result
    }

    private enum Coverage {
        case independent
        case alreadyCovered
        case ambiguous
        case extensionOnly(covered: Set<Int>, added: Set<Int>)
    }

    /// 仅处理同名、同星期、同节次且周次不同的记录。旧安排各自保留身份，
    /// 再次导入时把先前新增的那一段也算入覆盖范围。
    private static func coverage(of course: ParsedCourse, existing: [ParsedCourse],
                                 batch: [ParsedCourse], allWeeks: Set<Int>) -> Coverage {
        func weeks(_ row: ParsedCourse) -> Set<Int> { row.weeks.isEmpty ? allWeeks : row.weeks }
        func sameDetails(_ row: ParsedCourse) -> Bool {
            row.teacher == course.teacher && row.room == course.room
        }
        let requested = weeks(course)
        let intersecting = existing.filter { !weeks($0).isDisjoint(with: requested) }
        if intersecting.count == 1, let row = intersecting.first,
           sameDetails(row), requested.isSubset(of: weeks(row)) {
            return .alreadyCovered
        }
        // 仅部分重叠（如 1–3 周与 2–4 周）仍按一般时间冲突展示。
        guard intersecting.contains(where: { weeks($0).isStrictSubset(of: requested) }) else {
            return .independent
        }
        var covered: Set<Int> = []
        for row in intersecting {
            let old = weeks(row)
            guard sameDetails(row), old.isSubset(of: requested), old.isDisjoint(with: covered) else {
                return .ambiguous
            }
            covered.formUnion(old)
        }
        let added = requested.subtracting(covered)
        guard !added.isEmpty else { return .alreadyCovered }
        // 同批原样列出的旧安排可以保留。两条新安排同时涉及新增周次时，不能按输入顺序取舍。
        guard batch.allSatisfy({ row in
            row == course || weeks(row).isDisjoint(with: requested) || intersecting.contains(row)
        }) else {
            return .ambiguous
        }
        return .extensionOnly(covered: covered, added: added)
    }

    private static func conflict(between incoming: ParsedCourse, and other: ParsedCourse,
                                 totalWeeks: Int, fromSameImport: Bool) -> Conflict? {
        guard incoming.weekday == other.weekday, overlaps(incoming, other),
              !sameIdentity(incoming, other, totalWeeks: totalWeeks),
              incoming.weeks.isEmpty || other.weeks.isEmpty || !incoming.weeks.isDisjoint(with: other.weeks) else { return nil }
        let first = max(incoming.startPeriod, other.startPeriod)
        let last = min(incoming.endPeriod, other.endPeriod)
        return Conflict(incoming: incoming, existingTitle: other.title, weekday: incoming.weekday,
                        detail: "周\(weekdayName(incoming.weekday)) 第\(first)-\(last)节",
                        fromSameImport: fromSameImport, other: other)
    }

    static func key(_ course: ParsedCourse) -> String {
        "\(course.title)|\(course.weekday)|\(course.startPeriod)|\(course.endPeriod)"
    }

    /// 周次不同的记录不自动覆盖；避免单双周后写的条目吃掉先写的条目。
    public static func sameIdentity(_ lhs: ParsedCourse, _ rhs: ParsedCourse, totalWeeks: Int) -> Bool {
        func weeks(_ value: ParsedCourse) -> Set<Int> {
            value.weeks.isEmpty ? Set(1...max(1, totalWeeks)) : value.weeks
        }
        return key(lhs) == key(rhs) && weeks(lhs) == weeks(rhs)
    }

    public static func replacementIndex(for course: ParsedCourse, in existing: [ParsedCourse], totalWeeks: Int) -> Int? {
        existing.firstIndex { sameIdentity(course, $0, totalWeeks: totalWeeks) }
    }

    static func overlaps(_ lhs: ParsedCourse, _ rhs: ParsedCourse) -> Bool {
        lhs.startPeriod <= rhs.endPeriod && rhs.startPeriod <= lhs.endPeriod
    }

    public static func weekdayName(_ weekday: Int) -> String {
        ["一", "二", "三", "四", "五", "六", "日"][safe: weekday] ?? "?"
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// 首次设置、学期编辑和导入预览使用相同的建议作息，不自动压缩晚课或跨到次日。
enum PeriodSuggestion {
    static func next(after end: String?) -> (start: String, end: String)? {
        guard let end else { return ("08:00", "08:45") }
        guard ScheduleArchive.isClockTime(end),
              let hour = Int(end.prefix(2)), let minute = Int(end.suffix(2)) else { return nil }
        let next = hour * 60 + minute + 5
        guard next + 45 < 24 * 60 else { return nil }
        func formatted(_ minutes: Int) -> String {
            String(format: "%02d:%02d", minutes / 60, minutes % 60)
        }
        return (formatted(next), formatted(next + 45))
    }
}
