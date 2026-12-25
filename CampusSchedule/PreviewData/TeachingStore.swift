import Foundation

struct TeachingImportPlan {
    let termID: String
    let before: PreviewStore.TermContent
    let after: PreviewStore.TermContent
    let changes: TeachingImport.Changes
    let conflicts: [ScheduleConflict]
    var additions: [TeachingImportRow] { changes.additions }
    var skipped: Int { changes.skipped }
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

    /// Only an explicit save can change a user's active role or create a semester.
    /// Replaying the welcome screen or going back simply drops this value.
    struct CalendarDraft: Equatable {
        let previousID: String
        let id: String
        let creating: Bool
        let mayReusePlaceholder: Bool
        var content: TermContent
        var targetTermID: String? = nil
    }

    func calendarDraft(for role: ScheduleRole, replacingFirstPlaceholder: Bool = false,
                       newID: String = "term-" + UUID().uuidString, targetTermID: String? = nil) -> CalendarDraft? {
        guard let active = termContents[activeTermID] else { return nil }
        if let id = targetTermID {
            guard let content = termContents[id], active.role == role, content.role == role else { return nil }
            return CalendarDraft(previousID: activeTermID, id: id, creating: false,
                                 mayReusePlaceholder: false, content: content, targetTermID: id)
        }
        let existing = active.role == role ? activeTermID
            : lastRoleTerms[role.rawValue].flatMap { termContents[$0]?.role == role ? $0 : nil }
                ?? systemTermID(at: now, role: role)
        if let existing, let content = termContents[existing] {
            return CalendarDraft(previousID: activeTermID, id: existing, creating: false,
                                 mayReusePlaceholder: replacingFirstPlaceholder, content: content)
        }
        let reuse = replacingFirstPlaceholder && termContents.count == 1 && !active.calendarConfirmed
            && active.courses.isEmpty && active.exams.isEmpty && active.courseTasks.isEmpty
            && active.exceptions.isEmpty && active.teachingRecords.isEmpty
        let id = reuse ? activeTermID : newID
        guard reuse || termContents[id] == nil else { return nil }
        var term = TermContent(name: role == .teacher ? "我的授课学期" : "我的学期",
            startDate: active.startDate, totalWeeks: active.totalWeeks, periods: active.periods, courses: [])
        term.role = role
        return CalendarDraft(previousID: activeTermID, id: id, creating: true,
                             mayReusePlaceholder: replacingFirstPlaceholder, content: term)
    }

    func draftIssue(_ draft: CalendarDraft) -> String? {
        guard !storageReadOnly, pendingCloudConflict == nil else {
            return storageIssue ?? "请先在「数据与同步」里核对课表。"
        }
        guard calendarDraft(for: draft.content.role, replacingFirstPlaceholder: draft.mayReusePlaceholder,
                            newID: draft.id, targetTermID: draft.targetTermID) == draft else {
            return "课表刚有变动，请返回再打开，以免覆盖新内容。"
        }
        if draft.creating, draft.id != activeTermID, termContents.count >= ScheduleArchive.maximumSemesters {
            return "学期数量已达到上限，请先整理旧学期。"
        }
        return nil
    }

    /// Selection, creation and calibration are written in a single transaction.
    @discardableResult
    func commitCalendar(_ draft: CalendarDraft, start: Date? = nil, weeks: Int? = nil,
                        periods: [DemoPeriod]? = nil) -> Bool {
        if let problem = draftIssue(draft) { errorMessage = problem; return false }
        var term = draft.content
        if let start, let weeks, let periods {
            guard term.canCalibrateInIntroduction,
                  let validated = Self.academicCandidate(term, name: term.name, start: start,
                                                         weeks: weeks, periods: periods) else {
                errorMessage = "没有改动课表。请核对学期和作息时间。"
                return false
            }
            term = validated
        }
        if !draft.creating && term != draft.content {
            do { try backupBeforeReplacing() }
            catch { errorMessage = "暂时无法保留修改前的副本，已取消保存。"; return false }
        }
        let switching = activeRole != term.role
        guard commitBatch({
            termContents[draft.id] = term
            activeTermID = draft.id
            selectedWeek = min(totalWeeks, max(1, currentWeek))
        }) else { return false }
        if switching { roleNavigationRevision += 1 }
        errorMessage = nil
        return true
    }

    @discardableResult
    func createRole(_ role: ScheduleRole, replacingFirstPlaceholder: Bool = false) -> Bool {
        guard let draft = calendarDraft(for: role, replacingFirstPlaceholder: replacingFirstPlaceholder) else { return false }
        return draft.creating ? commitCalendar(draft) : switchRole(role)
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
            errorMessage = "这个学期仍有学生教务连接。请先在「设置 → 课表管理」里关闭检查并清除会话。"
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
        guard !storageReadOnly, pendingCloudConflict == nil, termID == activeTermID,
              let before = termContents[termID], before.role == .teacher,
              !rows.isEmpty, Self.isValid(before) else {
            throw AcademicEditFailure("当前授课学期已变化，请重新打开导入。")
        }
        let clock = Dictionary(uniqueKeysWithValues: before.periods.map { ($0.id, $0) })
        let weeks = Set(1...before.totalWeeks)
        for row in rows {
            let entry = row.course
            guard (0...6).contains(entry.weekday), !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !entry.room.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  clock[entry.startPeriod] != nil, clock[entry.endPeriod] != nil,
                  entry.startPeriod <= entry.endPeriod, !entry.weeks.isEmpty, entry.weeks.isSubset(of: weeks),
                  row.teaching.isValid, !row.teaching.groups.isEmpty else {
                throw TeachingImport.Issue("请核对课程、教学班、地点、星期、节次和周次。", line: row.line)
            }
        }
        let existing = before.courses.map { course in
            TeachingImportRow(course: ParsedCourse(title: course.title, teacher: course.teacher, room: course.room,
                weekday: course.weekday, startPeriod: course.startPeriod, endPeriod: course.endPeriod, weeks: course.weeks),
                teaching: course.teaching ?? TeachingAssignment(groups: []))
        }
        let current = occurrences(in: termID)
        let adjusted = TeachingImport.AdjustedLessons(
            termID: termID, start: before.startDate,
            periods: before.periods.map { (id: $0.id, start: $0.start, end: $0.end) },
            assignments: Dictionary(uniqueKeysWithValues: before.courses.compactMap { course in
                course.teaching.map { (course.id, $0) }
            }), occurrences: current)
        let changes = try TeachingImport.changes(for: rows, existing: existing, adjusted: adjusted)
        var after = before
        for change in changes.extensions {
            // Keep the original course ID, teaching assignment, reminders and all linked records.
            after.courses[change.index].weeks = change.row.course.weeks
        }
        for row in changes.additions {
            let entry = row.course
            guard let start = clock[entry.startPeriod], let end = clock[entry.endPeriod] else {
                throw TeachingImport.Issue("请核对开始节和结束节。", line: row.line)
            }
            let course = DemoCourse(id: "teaching-" + UUID().uuidString, title: entry.title, room: entry.room,
                teacher: "", weekday: entry.weekday, startPeriod: entry.startPeriod, endPeriod: entry.endPeriod,
                startTime: start.start, endTime: end.end, color: Self.color(for: entry.title),
                weeks: entry.weeks, teaching: row.teaching)
            after.courses.append(course)
        }
        guard Self.isValid(after) else { throw AcademicEditFailure("部分授课安排不完整，请核对后再导入。") }
        let conflicts: [ScheduleConflict] = changes.isEmpty ? [] : ScheduleConflicts.newOverlaps(
            before: current,
            after: Self.occurrences(in: after, termID: termID), exams: after.exams)
        return TeachingImportPlan(termID: termID, before: before, after: after, changes: changes, conflicts: conflicts)
    }

    @discardableResult
    func applyTeachingImport(_ plan: TeachingImportPlan) -> Bool {
        guard !storageReadOnly, pendingCloudConflict == nil, activeTermID == plan.termID,
              !plan.changes.isEmpty, termContents[plan.termID] == plan.before, plan.after.role == .teacher,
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
