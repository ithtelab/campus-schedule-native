import Foundation

struct TeachingImportPlan {
    let termID: String
    let before: PreviewStore.TermContent
    let after: PreviewStore.TermContent
    let additions: [TeachingImportRow]
    let skipped: Int
    let conflicts: [ScheduleConflict]
}

@MainActor
extension PreviewStore {
    /// A calendar has exactly one owner. Remember the last edited semester per
    /// role without adding a second shell or touching the other role's lessons.
    @discardableResult
    func switchRole(_ role: ScheduleRole) -> Bool {
        guard !storageReadOnly else { return false }
        if activeRole == role { return true }
        let remembered = lastRoleTerms[role.rawValue].flatMap { termContents[$0]?.role == role ? $0 : nil }
        guard let target = remembered ?? systemTermID(at: now, role: role) else { return false }
        selectTerm(target, now: now)
        guard activeTermID == target else { return false }
        roleNavigationRevision += 1
        return true
    }

    /// On a blank first launch the placeholder has never belonged to a
    /// person. Explicitly adding a second role never converts an existing term.
    @discardableResult
    func createRole(_ role: ScheduleRole, replacingFirstPlaceholder: Bool = false) -> Bool {
        guard !storageReadOnly, pendingCloudConflict == nil, let active = termContents[activeTermID] else {
            errorMessage = storageIssue ?? "请先在「数据与同步」里核对课表，再添加身份。"
            return false
        }
        if !terms(for: role).isEmpty { return switchRole(role) }
        let canReuse = replacingFirstPlaceholder && termContents.count == 1 && !active.calendarConfirmed
            && active.courses.isEmpty && active.exams.isEmpty && active.courseTasks.isEmpty
            && active.exceptions.isEmpty && active.teachingRecords.isEmpty
        guard canReuse || termContents.count < ScheduleArchive.maximumSemesters else {
            errorMessage = "学期数量已达到上限，请先整理旧学期。"
            return false
        }
        let id = canReuse ? activeTermID : "term-" + UUID().uuidString
        var newTerm = TermContent(name: role == .teacher ? "我的授课学期" : "我的学期",
            startDate: active.startDate, totalWeeks: active.totalWeeks, periods: active.periods, courses: [])
        newTerm.role = role
        guard commitBatch({
            termContents[id] = newTerm
            activeTermID = id
            lastRoleTerms[role.rawValue] = id
            selectedWeek = min(totalWeeks, max(1, currentWeek))
        }) else { return false }
        errorMessage = nil
        return true
    }

    /// Reclassify only after a separate confirmation. Keep the same course
    /// and exception identifiers, tasks, exams and the original instructor names.
    func assignCurrentSemester(to role: ScheduleRole, expectedID: String, expected: TermContent) -> Bool {
        guard !storageReadOnly, pendingCloudConflict == nil, activeTermID == expectedID,
              let original = termContents[expectedID], original == expected, role != original.role else {
            errorMessage = "课表或同步状态已变，请重新核对学期。"
            return false
        }
        if !isPreview, AcademicRefreshService.shared.connection?.termID == expectedID {
            errorMessage = "这个学期正在使用学生教务连接。请先在「导入课表」里关闭检查并清除会话。"
            return false
        }
        if role == .student && (!original.teachingRecords.isEmpty || original.courses.contains(where: { $0.teaching != nil })) {
            errorMessage = "这个学期已有教学班或备课资料。可以另建学生课表，保留原有记录。"
            return false
        }
        var revised = original
        revised.role = role
        guard Self.isValid(revised) else { errorMessage = "学期记录不完整，已保留原课表。"; return false }
        do { try backupBeforeReplacing() }
        catch { errorMessage = "无法保留原课表副本，已取消移动。"; return false }
        guard commitBatch({
            termContents[expectedID] = revised
            lastRoleTerms[role.rawValue] = expectedID
        }) else { return false }
        errorMessage = nil
        roleNavigationRevision += 1
        return true
    }

    /// The occurrence ID stores the original teaching day, even after a move.
    func originalWeek(for occurrence: CourseOccurrence, in termID: String) -> Int? {
        guard let term = termContents[termID], occurrence.termID == nil || occurrence.termID == termID,
              let course = term.courses.first(where: { $0.id == occurrence.courseID }),
              occurrence.id.hasPrefix(course.id + ":"),
              let stamp = Int(occurrence.id.dropFirst(course.id.count + 1)) else { return nil }
        let day = Date(timeIntervalSince1970: TimeInterval(stamp))
        let week = ScheduleRules.week(on: day, semesterStart: term.startDate)
        return course.weeks.contains(week) ? week : nil
    }

    func teachingRecord(courseID: String, week: Int, in termID: String) -> TeachingRecord? {
        guard let term = termContents[termID], term.role == .teacher else { return nil }
        return term.teachingRecords.first { $0.courseID == courseID && $0.week == week }
    }

    func saveTeachingRecord(_ record: TeachingRecord, replacing original: TeachingRecord?, in termID: String) -> Bool {
        guard !storageReadOnly, var term = termContents[termID], term.role == .teacher,
              let course = term.courses.first(where: { $0.id == record.courseID }),
              course.weeks.contains(record.week),
              teachingRecord(courseID: record.courseID, week: record.week, in: termID) == original else {
            errorMessage = "课程或备课记录已经变化，请关闭后重新核对。"
            return false
        }
        term.teachingRecords.removeAll { $0.id == record.id }
        if !record.isEmpty { term.teachingRecords.append(record) }
        guard Self.isValid(term) else { errorMessage = "请检查备课内容和原上课周次。"; return false }
        let saved = commitBatch { termContents[termID] = term }
        if saved { errorMessage = nil }
        return saved
    }

    func prepareTeachingImport(_ rows: [TeachingImportRow], termID: String) throws -> TeachingImportPlan {
        guard !storageReadOnly, termID == activeTermID, let before = termContents[termID],
              before.role == .teacher, !rows.isEmpty else {
            throw AcademicEditFailure("当前授课学期已变化，请重新打开导入。")
        }
        var after = before
        var additions: [TeachingImportRow] = []
        let clock = Dictionary(uniqueKeysWithValues: before.periods.map { ($0.id, $0) })
        for row in rows {
            let entry = row.course
            let info = row.teaching
            guard let start = clock[entry.startPeriod], let end = clock[entry.endPeriod],
                  entry.startPeriod <= entry.endPeriod, !entry.weeks.isEmpty,
                  entry.weeks.isSubset(of: Set(1...before.totalWeeks)),
                  info.isValid, !info.groups.isEmpty else {
                throw AcademicEditFailure("请核对「\(entry.title)」的教学班、节次和周次。")
            }
            let peers = after.courses.filter { old in
                let sameTask = !info.taskCode.isEmpty && old.teaching?.taskCode == info.taskCode
                let sameGroup = old.title == entry.title && Set(old.teaching?.groups ?? []) == Set(info.groups)
                return (sameTask || sameGroup) && old.weekday == entry.weekday
                    && old.startPeriod == entry.startPeriod && old.endPeriod == entry.endPeriod
                    && !old.weeks.isDisjoint(with: entry.weeks)
            }
            if let prior = peers.first {
                if peers.count == 1, prior.title == entry.title, prior.room == entry.room,
                   prior.weeks == entry.weeks, prior.teaching?.taskCode == info.taskCode,
                   prior.teaching?.campus == info.campus, Set(prior.teaching?.groups ?? []) == Set(info.groups) {
                    continue
                }
                throw AcademicEditFailure("「\(entry.title)」与已有教学任务部分重复。请核对教学班、地点和周次，原记录未改动。")
            }
            let course = DemoCourse(id: "teaching-" + UUID().uuidString, title: entry.title, room: entry.room,
                teacher: "", weekday: entry.weekday, startPeriod: entry.startPeriod, endPeriod: entry.endPeriod,
                startTime: start.start, endTime: end.end, color: Self.color(for: entry.title),
                weeks: entry.weeks, teaching: info)
            after.courses.append(course)
            additions.append(row)
        }
        guard Self.isValid(after) else { throw AcademicEditFailure("部分授课安排不完整，请核对后再导入。") }
        let conflicts = ScheduleConflicts.newOverlaps(before: Self.occurrences(in: before, termID: termID),
            after: Self.occurrences(in: after, termID: termID), exams: after.exams)
        return TeachingImportPlan(termID: termID, before: before, after: after, additions: additions,
                                  skipped: rows.count - additions.count, conflicts: conflicts)
    }

    @discardableResult
    func applyTeachingImport(_ plan: TeachingImportPlan) -> Bool {
        guard !storageReadOnly, pendingCloudConflict == nil, activeTermID == plan.termID,
              !plan.additions.isEmpty, termContents[plan.termID] == plan.before, plan.after.role == .teacher,
              Self.isValid(plan.after) else {
            errorMessage = "没有可以安全添加的安排，或课表已改变。请返回后重新核对。"
            return false
        }
        do { try backupBeforeReplacing() }
        catch { errorMessage = "无法备份原课表，已取消导入。"; return false }
        let saved = commitBatch { termContents[plan.termID] = plan.after }
        if saved { errorMessage = nil }
        return saved
    }
}
