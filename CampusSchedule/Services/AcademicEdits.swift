import Foundation

/// Keychain-side link. The school row may have advanced while the user kept
/// their own room. Never try to recover that relationship by title alone.
struct AcademicBinding: Codable, Equatable {
    let courseID: String
    let local: ParsedCourse
    var keptLocal = false
}

struct AcademicReviewState: Codable, Equatable {
    var baseline: Set<ParsedCourse>
    var links: [ParsedCourse: AcademicBinding]
    var overrides: [CourseException]
    var source: AcademicVerifiedSource?
    var periods: [ArchivedPeriod]?
    /// A missing link alone may mean a legacy snapshot or a deleted course.
    /// Only an explicitly declined addition permits a later manual insert.
    var ignoredAdditions: Set<ParsedCourse>?

    func wasIgnoredAddition(_ row: ParsedCourse) -> Bool {
        baseline.contains(row) && links[row] == nil && ignoredAdditions?.contains(row) == true
    }

    func isIgnoredWithdrawal(_ change: AcademicRefreshChange) -> Bool {
        guard let old = change.before, change.after == nil else { return false }
        return wasIgnoredAddition(old)
    }

    @MainActor static func bind(_ rows: Set<ParsedCourse>, to term: PreviewStore.TermContent,
                                source: AcademicVerifiedSource?) -> Self {
        let entries = Dictionary(grouping: term.courses, by: PreviewStore.parsedCourse)
        var links: [ParsedCourse: AcademicBinding] = [:]
        for row in rows {
            var local = row
            if local.weeks.isEmpty { local.weeks = Set(1...term.totalWeeks) }
            if let found = entries[local], found.count == 1, let item = found.first {
                links[row] = AcademicBinding(courseID: item.id, local: local)
            }
        }
        return Self(baseline: rows, links: links, overrides: [], source: source,
                    periods: term.periods.map { ArchivedPeriod(index: $0.id, start: $0.start, end: $0.end) })
    }

    mutating func advance(_ changes: [AcademicRefreshChange], latest: Set<ParsedCourse>,
                          source latestSource: AcademicVerifiedSource?, ignoring: Bool) {
        var ignored = ignoredAdditions ?? []
        for change in changes {
            var binding: AcademicBinding?
            let unaccepted = change.before.map { wasIgnoredAddition($0) } ?? true
            if let old = change.before {
                baseline.remove(old)
                ignored.remove(old)
                binding = links.removeValue(forKey: old)
            }
            if let row = change.after {
                baseline.insert(row)
                if ignoring, var binding {
                    binding.keptLocal = true
                    links[row] = binding
                } else if ignoring && unaccepted {
                    ignored.insert(row)
                }
            }
        }
        ignoredAdditions = ignored.isEmpty ? nil : ignored
        // Only a complete verified snapshot can support a later automatic update.
        source = baseline == latest ? latestSource : nil
    }
}

/// This local record is saved atomically with the term. Login material and
/// account markers never go into the timetable, exports or iCloud.
struct AcademicReceipt: Codable {
    let id: UUID
    let connectionID: UUID
    let termID: String
    let school: String
    let date: Date
    let automatic: Bool
    let roomChanges: [AcademicRoomChange]
    let changes: [AcademicRefreshChange]
    let before: PreviewStore.TermContent
    let after: PreviewStore.TermContent
}

struct AcademicEdit {
    let receipt: AcademicReceipt
    let previousTransactionID: UUID?
    let checkedAt: Date
    let previous: AcademicReviewState
    let next: AcademicReviewState
    let conflicts: [ScheduleConflict]
    var changes: [AcademicRefreshChange] { receipt.changes }
    var termID: String { receipt.termID }
    var before: PreviewStore.TermContent { receipt.before }
    var after: PreviewStore.TermContent { receipt.after }
}

struct AcademicEditFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@MainActor
extension PreviewStore {
    /// Assemble a candidate without mutating the live schedule. The caller
    /// presents conflicts and must commit this exact snapshot or start over.
    func manualAcademicEdit(_ changes: [AcademicRefreshChange], connection: AcademicRefreshService.Connection,
                            previous: AcademicReviewState, now: Date = Date()) throws -> AcademicEdit {
        guard let termID = connection.termID, let before = termContents[termID], before.role == .student,
              !storageReadOnly, pendingCloudConflict == nil, !changes.isEmpty else {
            throw AcademicEditFailure("请先核对本机学期和 iCloud 同步状态。")
        }
        guard !changes.allSatisfy({ previous.isIgnoredWithdrawal($0) }) else {
            throw AcademicEditFailure("这些安排上次已忽略，只需标为已核对。")
        }
        var after = before
        var next = previous
        next.advance(changes, latest: connection.latest, source: connection.latestSource, ignoring: false)
        let calendar = ScheduleRules.calendar
        let periods = Dictionary(uniqueKeysWithValues: before.periods.map { ($0.id, $0) })
        let allWeeks = Set(1...before.totalWeeks)
        var affected = Set<String>()
        for change in changes {
            var index: Int?
            if let old = change.before, previous.wasIgnoredAddition(old) {
                // A withdrawn, never-imported row in a mixed selection advances
                // the review baseline without deleting anything from the device.
                guard let incoming = change.after else { continue }
                guard !before.courses.contains(where: {
                    $0.title.localizedCaseInsensitiveCompare(old.title) == .orderedSame ||
                    $0.title.localizedCaseInsensitiveCompare(incoming.title) == .orderedSame
                }) else {
                    throw AcademicEditFailure("本机已有同名课程「\(old.title)」。请先核对课表，避免重复添加。")
                }
            } else if let old = change.before {
                guard let binding = previous.links[old],
                      previous.links.values.filter({ $0.courseID == binding.courseID }).count == 1,
                      (old.weeks.isEmpty ? allWeeks : old.weeks) == binding.local.weeks,
                      let match = after.courses.firstIndex(where: { $0.id == binding.courseID }),
                      Self.parsedCourse(after.courses[match]) == binding.local,
                      affected.insert(binding.courseID).inserted else {
                    throw AcademicEditFailure("「\(old.title)」在本机已编辑或无法唯一匹配，请在课程详情中核对。")
                }
                index = match
            }
            guard var incoming = change.after else {
                guard let index else { throw AcademicEditFailure("找不到要移除的课程。") }
                let id = after.courses[index].id
                guard !after.courseTasks.contains(where: { $0.courseID == id }),
                      !after.exceptions.contains(where: { $0.courseID == id }),
                      !after.courses.contains(where: { $0.sourceID == id }) else {
                    throw AcademicEditFailure("这门课关联待办、补课或调停课记录，请在课程详情中处理。")
                }
                after.courses.remove(at: index)
                continue
            }
            let row = incoming
            if incoming.weeks.isEmpty { incoming.weeks = allWeeks }
            guard let start = periods[incoming.startPeriod], let end = periods[incoming.endPeriod],
                  incoming.weeks.isSubset(of: allWeeks), incoming.startPeriod <= incoming.endPeriod else {
                throw AcademicEditFailure("教务安排超出本学期的作息或周数。")
            }
            let original = index.map { after.courses[$0] }
            guard !after.courses.enumerated().contains(where: { offset, course in
                offset != index && ImportPlanner.sameIdentity(Self.parsedCourse(course), incoming, totalWeeks: before.totalWeeks)
            }) else { throw AcademicEditFailure("本机已存在对应的课程，请先核对课表。") }
            if let original, after.exceptions.contains(where: { exception in
                exception.courseID == original.id && (
                    (calendar.component(.weekday, from: exception.day) + 5) % 7 != incoming.weekday
                    || !incoming.weeks.contains(ScheduleRules.week(on: exception.day, semesterStart: before.startDate))
                    || (next.overrides.contains(exception) && exception.day >= calendar.startOfDay(for: now))
                )
            }) {
                throw AcademicEditFailure("本次变更会影响本机已有的单次调整，请先核对「\(original.title)」。")
            }
            var course = DemoCourse(id: original?.id ?? "import-\(UUID().uuidString)", title: incoming.title,
                room: incoming.room, teacher: incoming.teacher, weekday: incoming.weekday,
                startPeriod: incoming.startPeriod, endPeriod: incoming.endPeriod, startTime: start.start,
                endTime: end.end, color: original?.color ?? Self.color(for: incoming.title), weeks: incoming.weeks)
            course.sourceID = original?.sourceID
            course.remindersEnabled = original?.remindersEnabled ?? true
            if let index { after.courses[index] = course }
            else { after.courses.append(course) }
            next.links[row] = AcademicBinding(courseID: course.id, local: incoming)
        }
        guard Self.isValid(after) else { throw AcademicEditFailure("变更后的学期数据不完整，已保留原课表。") }
        let conflicts = ScheduleConflicts.newOverlaps(before: Self.occurrences(in: before, termID: termID),
            after: Self.occurrences(in: after, termID: termID), exams: after.exams)
        let receipt = AcademicReceipt(id: UUID(), connectionID: connection.id, termID: termID,
            school: connection.school, date: now, automatic: false, roomChanges: [],
            changes: changes, before: before, after: after)
        return AcademicEdit(receipt: receipt, previousTransactionID: academicTransactionID,
                            checkedAt: connection.checkedAt, previous: previous,
                            next: next, conflicts: conflicts)
    }

    func automaticRoomEdit(connection: AcademicRefreshService.Connection, previous: AcademicReviewState,
                           now: Date = Date()) -> AcademicEdit? {
        guard !storageReadOnly, pendingCloudConflict == nil,
              connection.mode == .classrooms, !connection.scope.usesHTTP,
              connection.expires > now, !connection.needsLogin, connection.warning == nil,
              let termID = connection.termID, let before = termContents[termID], before.role == .student,
              before.startDate == connection.termStart, before.totalWeeks == connection.totalWeeks,
              let old = previous.source, let latest = connection.latestSource,
              Set(old.tasks.keys) == previous.baseline, Set(latest.tasks.keys) == connection.latest,
              previous.ignoredAdditions?.isEmpty != false,
              !previous.links.isEmpty, previous.links.values.allSatisfy({ !$0.keptLocal }) else { return nil }
        let periods = before.periods.map { ArchivedPeriod(index: $0.id, start: $0.start, end: $0.end) }
        guard periods == previous.periods else { return nil }
        let local = Dictionary(uniqueKeysWithValues: before.courses.map { ($0.id, Self.parsedCourse($0)) })
        let ids = Set(previous.links.values.map(\.courseID))
        guard previous.links.values.allSatisfy({ local[$0.courseID] == $0.local }),
              previous.baseline.allSatisfy({ row in
                  previous.links[row] != nil && ids.contains(previous.links[row]?.courseID ?? "")
              }) else { return nil }
        let userAdjustments = before.exceptions.filter { ids.contains($0.courseID) }
        guard userAdjustments.count == previous.overrides.count,
              previous.overrides.allSatisfy({ userAdjustments.contains($0) }) else { return nil }
        var activeRooms: [String: [Int: String]] = [:]
        for adjustment in userAdjustments {
            let week = ScheduleRules.week(on: adjustment.day, semesterStart: before.startDate)
            guard !adjustment.cancelled, adjustment.start == nil, adjustment.end == nil,
                  let room = adjustment.room, activeRooms[adjustment.courseID]?[week] == nil else { return nil }
            activeRooms[adjustment.courseID, default: [:]][week] = room
        }
        guard let moves = AcademicRoomPlan.changes(before: old, after: latest, local: local,
            adjustments: activeRooms, semesterStart: before.startDate, totalWeeks: before.totalWeeks,
            periods: periods, now: now), !moves.isEmpty else { return nil }
        let existing = Self.occurrences(in: before, termID: termID)
        var after = before
        var next = previous
        let calendar = ScheduleRules.calendar
        for move in moves {
            guard ids.contains(move.courseID), let item = before.courses.first(where: { $0.id == move.courseID }),
                  let start = ScheduleRules.date(day: move.day, time: item.startTime),
                  let end = ScheduleRules.date(day: move.day, time: item.endTime), start > now,
                  ScheduleConflicts.overlaps(start: start, end: end,
                    courses: existing.filter { $0.courseID != move.courseID }, exams: before.exams).isEmpty else { return nil }
            let prior = after.exceptions.first { $0.courseID == item.id && calendar.isDate($0.day, inSameDayAs: move.day) }
            if let prior {
                guard next.overrides.contains(prior) else { return nil }
                after.exceptions.removeAll { $0.id == prior.id }
                next.overrides.removeAll { $0.id == prior.id }
            }
            if item.room != move.to {
                let adjustment = CourseException(id: prior?.id ?? UUID(), courseID: item.id, day: move.day, room: move.to)
                after.exceptions.append(adjustment)
                next.overrides.append(adjustment)
            }
        }
        // One local series may now correspond to several school rows.
        var links: [ParsedCourse: AcademicBinding] = [:]
        for row in connection.latest {
            let matches = previous.links.values.filter { binding in
                let item = binding.local
                return item.title == row.title && item.teacher == row.teacher && item.weekday == row.weekday
                    && item.startPeriod == row.startPeriod && item.endPeriod == row.endPeriod
                    && row.weeks.isSubset(of: item.weeks)
            }
            guard let binding = matches.first, matches.allSatisfy({ $0.courseID == binding.courseID }) else { return nil }
            links[row] = binding
        }
        next.links = links
        next.baseline = connection.latest
        next.source = latest
        guard Self.isValid(after) else { return nil }
        let changes = connection.diff.changes(totalWeeks: before.totalWeeks)
        let receipt = AcademicReceipt(id: UUID(), connectionID: connection.id, termID: termID,
            school: connection.school, date: now, automatic: true, roomChanges: moves,
            changes: changes, before: before, after: after)
        return AcademicEdit(receipt: receipt, previousTransactionID: academicTransactionID,
                            checkedAt: connection.checkedAt, previous: previous,
                            next: next, conflicts: [])
    }
}
