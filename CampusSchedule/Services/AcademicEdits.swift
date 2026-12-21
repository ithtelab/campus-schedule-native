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
    /// During a partial review there is no single source for every row. Keep
    /// the already validated task IDs so a later same-name row cannot inherit
    /// the original notes and assignments from another class.
    var reviewedTaskTags: [ParsedCourse: String]?
    /// A verified pre-write snapshot recovered from this device can support
    /// a manual comparison after sign-in. It never authorizes automatic edits.
    fileprivate(set) var restoredRoomSource: AcademicVerifiedSource?

    var comparisonSource: AcademicVerifiedSource? { source ?? restoredRoomSource }

    func tag(for row: ParsedCourse) -> String? { reviewedTaskTags?[row] ?? comparisonSource?.tasks[row] }

    func changedTask(in incoming: AcademicVerifiedSource?) -> Bool {
        guard let incoming else { return false }
        return baseline.contains { row in
            guard let old = tag(for: row), let new = incoming.tasks[row] else { return false }
            return old != new
        }
    }

    @MainActor func allowsRoomUpdates(for local: PreviewStore.TermContent) -> Bool {
        guard local.role == .student, let source, Set(source.tasks.keys) == baseline,
              !baseline.isEmpty, ignoredAdditions?.isEmpty != false, Set(links.keys) == baseline,
              !links.values.contains(where: { $0.keptLocal }),
              periods == local.periods.map({ ArchivedPeriod(index: $0.id, start: $0.start, end: $0.end) }) else { return false }
        let courses = Dictionary(uniqueKeysWithValues: local.courses.map { ($0.id, PreviewStore.parsedCourse($0)) })
        guard links.values.allSatisfy({ courses[$0.courseID] == $0.local }) else { return false }
        let ids = Set(links.values.map(\.courseID))
        let adjustments = local.exceptions.filter { ids.contains($0.courseID) }
        return overrides.count == adjustments.count && overrides.allSatisfy { adjustments.contains($0) }
    }

    /// If a backup predates a room change, use the restored local room as
    /// the comparison baseline. Never match an unrelated class by its name.
    @MainActor func afterRestoring(_ term: PreviewStore.TermContent, beforeLastWrite: Self?) -> Self {
        var safe = self
        safe.source = nil
        safe.restoredRoomSource = nil
        safe.reviewedTaskTags = reviewedTaskTags ?? comparisonSource?.tasks
        safe.overrides = []
        safe.links = [:]
        safe.periods = term.periods.map { ArchivedPeriod(index: $0.id, start: $0.start, end: $0.end) }
        guard term.role == .student else { return safe }
        let local = Dictionary(uniqueKeysWithValues: term.courses.map { ($0.id, PreviewStore.parsedCourse($0)) })
        let prior = Dictionary(grouping: links.keys, by: { links[$0]?.courseID })
        for (key, rows) in prior {
            guard let id = key, let row = local[id], let first = rows.first, let binding = links[first],
                  rows.allSatisfy({ links[$0]?.keptLocal == false }),
                  !term.exceptions.contains(where: { $0.courseID == id }),
                  row.title == binding.local.title, row.teacher == binding.local.teacher,
                  row.weekday == binding.local.weekday, row.startPeriod == binding.local.startPeriod,
                  row.endPeriod == binding.local.endPeriod, row.weeks == binding.local.weeks,
                  !baseline.subtracting(rows).contains(row) else { continue }
            let knownTags = Set(rows.compactMap { tag(for: $0) })
            guard knownTags.count <= 1, safe.links[row] == nil else { continue }
            for old in rows {
                safe.baseline.remove(old)
                safe.reviewedTaskTags?.removeValue(forKey: old)
            }
            safe.baseline.insert(row)
            safe.links[row] = AcademicBinding(courseID: id, local: row)
            safe.reviewedTaskTags?[row] = knownTags.first
        }
        // A single room change can split one local series into several school
        // rows. Reuse only the actual complete snapshot from before that write.
        // Neither the backup nor the next login can supply missing task IDs.
        if let prior = beforeLastWrite, let original = prior.comparisonSource,
           let source, source.sameAccountAndTerm(as: original), Set(source.tasks.keys) == baseline,
           reviewedTaskTags == nil, ignoredAdditions?.isEmpty != false,
           prior.reviewedTaskTags == nil, prior.ignoredAdditions?.isEmpty != false,
           prior.baseline == safe.baseline, prior.links == safe.links, Set(safe.links.keys) == safe.baseline,
           prior.periods == safe.periods, prior.overrides.isEmpty, safe.reviewedTaskTags == original.tasks {
            safe.restoredRoomSource = original
            safe.reviewedTaskTags = nil
        }
        return safe
    }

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
        let previousTags = reviewedTaskTags ?? comparisonSource?.tasks ?? [:]
        restoredRoomSource = nil
        var tags = previousTags
        let existing = links
        let outgoing = changes.compactMap(\.before)
        for change in changes {
            var binding: AcademicBinding?
            let unaccepted = change.before.map { wasIgnoredAddition($0) } ?? true
            if let old = change.before {
                baseline.remove(old)
                tags.removeValue(forKey: old)
                ignored.remove(old)
                binding = links.removeValue(forKey: old)
            }
            if let row = change.after {
                baseline.insert(row)
                tags[row] = latestSource?.tasks[row]
                guard ignoring else { continue }
                if let old = change.before {
                    if var binding {
                        // Ignoring an edit must never give an unverified local
                        // course the incoming task's authority over its records.
                        tags[row] = previousTags[old]
                        binding.keptLocal = true
                        links[row] = binding
                    } else if unaccepted {
                        ignored.insert(row)
                    }
                    continue
                }
                // Split and merged rows arrive as independent additions and
                // withdrawals. Inspect every contributor before reusing an ID.
                let candidates = outgoing.filter { old in
                    old.title == row.title && old.teacher == row.teacher
                        && old.weekday == row.weekday && old.startPeriod == row.startPeriod
                        && old.endPeriod == row.endPeriod
                        && (old.weeks.isEmpty || row.weeks.isEmpty || !old.weeks.isDisjoint(with: row.weeks))
                }
                if candidates.allSatisfy({ existing[$0] == nil && ignoredAdditions?.contains($0) == true }) {
                    ignored.insert(row)
                } else if let first = candidates.first {
                    guard var inherited = existing[first], let task = previousTags[first], !task.isEmpty,
                          latestSource?.tasks[row] == task,
                          candidates.allSatisfy({ existing[$0]?.courseID == inherited.courseID && previousTags[$0] == task }) else {
                        // This may still be a local class. Leave it unlinked
                        // without treating it as a never-imported addition.
                        tags[row] = nil
                        continue
                    }
                    inherited.keptLocal = true
                    links[row] = inherited
                }
            }
        }
        ignoredAdditions = ignored.isEmpty ? nil : ignored
        // Only a complete verified snapshot can support a later automatic update.
        source = baseline == latest && latestSource?.tasks == tags ? latestSource : nil
        reviewedTaskTags = source == nil && !tags.isEmpty ? tags : nil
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
        if connection.diff.affectedByReshaping(changes, totalWeeks: before.totalWeeks) {
            throw AcademicEditFailure("教务拆分或合并了这门课的周次。请整组核对上课地点，或在课程详情里单独调整。")
        }
        var after = before
        var next = previous
        next.advance(changes, latest: connection.latest, source: connection.latestSource, ignoring: false)
        let calendar = ScheduleRules.calendar
        let periods = Dictionary(uniqueKeysWithValues: before.periods.map { ($0.id, $0) })
        let allWeeks = Set(1...before.totalWeeks)
        var affected = Set<String>()
        func hasLinkedRecords(_ id: String) -> Bool {
            before.courseTasks.contains { $0.courseID == id }
                || before.exceptions.contains { $0.courseID == id }
                || before.courses.contains { $0.sourceID == id || ($0.id == id && $0.sourceID != nil) }
        }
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
                if let row = change.after {
                    let oldTask = previous.tag(for: old)
                    let newTask = connection.latestSource?.tasks[row]
                    if let oldTask, let newTask, oldTask != newTask {
                        throw AcademicEditFailure("「\(old.title)」的教学任务已更换。为保留原课的待办和调课，请分别核对两门课。")
                    }
                    if (oldTask?.isEmpty != false || newTask?.isEmpty != false) && hasLinkedRecords(binding.courseID) {
                        throw AcademicEditFailure("无法核实「\(old.title)」的教学任务。为保留关联记录，请在课程详情中核对。")
                    }
                }
                index = match
            }
            guard var incoming = change.after else {
                guard let index else { throw AcademicEditFailure("找不到要移除的课程。") }
                guard !hasLinkedRecords(after.courses[index].id) else {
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
        guard connection.mode == .classrooms else { return nil }
        return roomEdit(connection: connection, previous: previous, automatic: true, now: now)
    }

    /// A school may split one class into several rows for a single new room.
    /// Only explicit confirmation of the entire verified difference can take
    /// the per-occurrence path. Keep this separate from automatic permission.
    func confirmedRoomEdit(connection: AcademicRefreshService.Connection, previous: AcademicReviewState,
                           changes: [AcademicRefreshChange], now: Date = Date()) -> AcademicEdit? {
        guard connection.mode != .importOnly, connection.pending == nil,
              connection.review == previous, previous.baseline == connection.baseline,
              !changes.isEmpty else { return nil }
        let expected = connection.diff.changes(totalWeeks: connection.totalWeeks)
        guard expected.count == changes.count, Set(expected) == Set(changes) else { return nil }
        return roomEdit(connection: connection, previous: previous, automatic: false, now: now)
    }

    private func roomEdit(connection: AcademicRefreshService.Connection, previous: AcademicReviewState,
                          automatic: Bool, now: Date) -> AcademicEdit? {
        guard !storageReadOnly, pendingCloudConflict == nil,
              !connection.scope.usesHTTP,
              connection.expires > now, !connection.needsLogin, connection.warning == nil,
              let termID = connection.termID, let before = termContents[termID], before.role == .student,
              before.startDate == connection.termStart, before.totalWeeks == connection.totalWeeks,
              let old = automatic ? previous.source : previous.comparisonSource, let latest = connection.latestSource,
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
        next.restoredRoomSource = nil
        guard Self.isValid(after) else { return nil }
        let changes = connection.diff.changes(totalWeeks: before.totalWeeks)
        let receipt = AcademicReceipt(id: UUID(), connectionID: connection.id, termID: termID,
            school: connection.school, date: now, automatic: automatic, roomChanges: moves,
            changes: changes, before: before, after: after)
        return AcademicEdit(receipt: receipt, previousTransactionID: academicTransactionID,
                            checkedAt: connection.checkedAt, previous: previous,
                            next: next, conflicts: [])
    }
}
