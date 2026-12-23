import Foundation

extension PreviewStore.TermContent {
    var sharedCalendar: ClassmateSchedule.Term {
        .init(startDate: startDate, totalWeeks: totalWeeks, periods: periods.map { .init(start: $0.start, end: $0.end) })
    }

    var emptyStudentPlaceholder: Bool {
        role == .student && !calendarConfirmed && courses.isEmpty && exams.isEmpty && courseTasks.isEmpty
            && exceptions.isEmpty && teachingRecords.isEmpty && schoolRevision == nil
    }

    @MainActor
    func sharing(ids: Set<String>, rooms: Bool, teachers: Bool) throws -> ClassmateSchedule {
        guard role == .student else { throw AcademicEditFailure("请切换到学生课表后再分享课程。") }
        guard calendarConfirmed else { throw AcademicEditFailure("请先在「学期与作息」确认开学日期，再分享课程。") }
        let selected = courses.filter { ids.contains($0.id) && $0.teaching == nil }
        guard selected.count == ids.count else { throw AcademicEditFailure("课程已变化，请重新选择。") }
        for course in selected {
            guard course.startPeriod >= 1, course.endPeriod >= course.startPeriod, course.endPeriod <= periods.count,
                  course.startTime == periods[course.startPeriod - 1].start,
                  course.endTime == periods[course.endPeriod - 1].end else {
                throw AcademicEditFailure("「\(course.title)」的时间与学期作息不符，请核对课程节次或先取消勾选。")
            }
        }
        return try ClassmateSchedule(term: sharedCalendar, selected: selected.map {
            .init(localID: $0.id, course: PreviewStore.parsedCourse($0))
        }, exceptions: CourseAdjustment.effectiveExceptions(exceptions), includeRooms: rooms, includeTeachers: teachers)
    }
}

/// 收件时不创建学期。先计算缺少的周次，用户选好后再检查实际课次冲突，最后一次落盘。
@MainActor
struct ClassmateImportDraft {
    let document: ClassmateSchedule
    let originalID: String
    let original: PreviewStore.TermContent
    let newID: String
    let suggestedName: String
    let mismatch: String?
    let compatibleRows: [ClassmateSchedule.Addition]
    let separateRows: [ClassmateSchedule.Addition]

    init(document: ClassmateSchedule, store: PreviewStore) throws {
        guard let original = store.termContents[store.activeTermID] else {
            throw AcademicEditFailure("未找到当前学期，请返回课表后重试。")
        }
        self.document = document
        self.original = original
        originalID = store.activeTermID
        newID = "term-" + UUID().uuidString
        suggestedName = TermSelection.uniqueName("同学的课表", existing: store.allTerms)
        let mismatch: String?
        if original.role != .student {
            mismatch = "这是学生课表，不能合入授课学期"
        } else if original.emptyStudentPlaceholder {
            mismatch = nil
        } else if !original.calendarConfirmed {
            mismatch = "本机学期的开学日期尚未确认"
        } else {
            mismatch = document.term.mismatch(with: original.sharedCalendar)
        }
        self.mismatch = mismatch
        separateRows = try document.additions(to: document.term, existing: [])
        if mismatch == nil {
            compatibleRows = try document.additions(to: document.term, existing: original.courses.map(PreviewStore.parsedCourse))
        } else {
            compatibleRows = []
        }
    }

    func isCurrent(in store: PreviewStore) -> Bool {
        !store.storageReadOnly && store.pendingCloudConflict == nil && originalID == store.activeTermID
            && original == store.termContents[originalID] && store.termContents[newID] == nil
    }

    struct Review: Identifiable, Sendable {
        let id = UUID()
        let previousID: String
        let previous: PreviewStore.TermContent
        let targetID: String
        let proposed: PreviewStore.TermContent
        let conflicts: [ScheduleConflict]
        let count: Int
        var isNew: Bool { targetID != previousID }
    }

    /// 主线程只拍下目标与选择。展开整学期的课次和检查考试冲突都在后台完成。
    struct Request: Sendable, Identifiable {
        let id: String
        let previousID: String
        let previous: PreviewStore.TermContent
        let base: PreviewStore.TermContent
        let lessons: [ClassmateSchedule.Lesson]
    }

    func request(in store: PreviewStore, separate: Bool, name: String, indices: Set<Int>) throws -> Request {
        guard isCurrent(in: store) else { throw AcademicEditFailure("本机课表或同步状态已变化，请重新打开课表文件。") }
        let id = separate ? newID : originalID
        guard separate || mismatch == nil else { throw ClassmateSchedule.Issue.otherTerm }
        let rows = separate ? separateRows : compatibleRows
        let lessons = rows.filter { indices.contains($0.index) }.compactMap(\.missing)
        guard !lessons.isEmpty, lessons.count == indices.count else { throw ClassmateSchedule.Issue.empty }
        guard let start = document.term.startDate else { throw ClassmateSchedule.Issue.calendar }
        var term = original
        if separate || original.emptyStudentPlaceholder {
            let title = separate ? name.trimmingCharacters(in: .whitespacesAndNewlines) : original.name
            if separate {
                if let issue = Self.newTermIssue(in: store, name: title) { throw issue }
            }
            let periods = document.term.periods.enumerated().map {
                DemoPeriod(id: $0.offset + 1, start: $0.element.start, end: $0.element.end)
            }
            term = PreviewStore.TermContent(name: title, startDate: start,
                totalWeeks: document.term.totalWeeks, periods: periods, courses: [])
            term.calendarConfirmed = true
        }
        return Request(id: id, previousID: originalID, previous: original, base: term, lessons: lessons)
    }

    #if targetEnvironment(simulator)
    func prepare(in store: PreviewStore, separate: Bool, name: String, indices: Set<Int>) throws -> Review {
        try Self.check(request(in: store, separate: separate, name: name, indices: indices))
    }
    #endif

    nonisolated static func check(_ request: Request) throws -> Review {
        var term = request.base
        let id = request.id
        let start = term.startDate
        let cal = ScheduleRules.calendar
        for item in request.lessons {
            try Task.checkCancellation()
            let course = DemoCourse(id: "shared-" + UUID().uuidString, title: item.title, room: item.room ?? "",
                teacher: item.teacher ?? "", weekday: item.weekday, startPeriod: item.startPeriod,
                endPeriod: item.endPeriod, startTime: term.periods[item.startPeriod - 1].start,
                endTime: term.periods[item.endPeriod - 1].end, color: PreviewStore.color(for: item.title),
                weeks: Set(item.weeks))
            term.courses.append(course)
            for change in item.changes {
                let offset = (change.originalWeek - 1) * 7 + item.weekday
                guard let day = cal.date(byAdding: .day, value: offset, to: start) else { throw ClassmateSchedule.Issue.invalidChange }
                var record = CourseException(courseID: course.id, day: day, cancelled: change.cancelled)
                if !change.cancelled {
                    guard let target = change.newDayOffset, let day = cal.date(byAdding: .day, value: target, to: start),
                          let from = change.start, let until = change.end,
                          let first = ScheduleRules.date(day: day, time: from),
                          let last = ScheduleRules.date(day: day, time: until), first < last else {
                        throw ClassmateSchedule.Issue.invalidChange
                    }
                    // 只换地点的课仍应跟随接收方日后的作息更改。
                    if target != offset || from != course.startTime || until != course.endTime {
                        record.start = first
                        record.end = last
                    }
                    record.room = change.room
                }
                term.exceptions.append(record)
            }
        }
        guard PreviewStore.isValid(term) else { throw ClassmateSchedule.Issue.invalidLesson }
        let before = PreviewStore.occurrences(in: request.base, termID: id)
        try Task.checkCancellation()
        let after = PreviewStore.occurrences(in: term, termID: id)
        try Task.checkCancellation()
        let overlaps = ScheduleConflicts.newOverlaps(before: before, after: after, exams: term.exams)
        return .init(previousID: request.previousID, previous: request.previous, targetID: id, proposed: term,
                     conflicts: overlaps, count: request.lessons.count)
    }

    static func newTermIssue(in store: PreviewStore, name: String) -> AcademicEditFailure? {
        if store.termContents.count >= ScheduleArchive.maximumSemesters {
            return AcademicEditFailure("学期数量已达到上限，请先整理旧学期。")
        }
        if name.isEmpty || name.count > 60 {
            return AcademicEditFailure("请为新学期填写 1 到 60 个字的名称。")
        }
        if store.allTerms.contains(where: { $0.name == name }) {
            return AcademicEditFailure("已有同名学期，请换一个名称。")
        }
        return nil
    }
}

extension PreviewStore {
    func acceptClassmateSchedule(_ review: ClassmateImportDraft.Review) throws {
        let term = review.proposed
        guard !storageReadOnly, pendingCloudConflict == nil, activeTermID == review.previousID,
              termContents[activeTermID] == review.previous, review.count > 0,
              term.role == .student, Self.isValid(term) else {
            throw AcademicEditFailure("本机课表或同步状态已变化，请重新打开课表文件。")
        }
        if review.isNew {
            guard termContents[review.targetID] == nil else { throw AcademicEditFailure("此课表已保存。") }
            if let issue = ClassmateImportDraft.newTermIssue(in: self, name: term.name) { throw issue }
        }
        do { try backupBeforeReplacing() }
        catch { throw AcademicEditFailure("没有完成导入前的备份，原课表已保留。") }
        let previousWeek = selectedWeek
        guard commitBatch({
            termContents[review.targetID] = term
            if review.isNew { activeTermID = review.targetID }
            if review.isNew || review.previous.emptyStudentPlaceholder {
                selectedWeek = min(term.totalWeeks, max(1, ScheduleRules.week(on: now, semesterStart: term.startDate)))
            }
        }) else { throw AcademicEditFailure(errorMessage ?? "未能保存课表，请稍后再试。") }
        if !review.isNew {
            studentImportUndo = StudentImportUndo(termID: review.targetID, before: review.previous, after: term,
                academicTransactionID: academicTransactionID, previousWeek: previousWeek)
        }
        if review.previous.role != term.role { roleNavigationRevision += 1 }
        errorMessage = nil
    }
}
