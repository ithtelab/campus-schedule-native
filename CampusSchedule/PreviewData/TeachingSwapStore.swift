import Foundation

/// 核对页只锁定本次换课用到的安排。编辑备课或新增待办不应使核对失效。
struct TeachingSwapReview: Equatable, Codable {
    let termID: String
    let swap: TeachingSwap
    let firstCourse: DemoCourse
    let secondCourse: DemoCourse
    fileprivate let start: Date
    fileprivate let weeks: Int
    fileprivate let periods: [DemoPeriod]
    fileprivate let previous: [CourseException]

    fileprivate func includes(_ change: CourseException) -> Bool {
        change.occurrenceID == swap.first.id || change.occurrenceID == swap.second.id
    }
}

/// 每对课次保存一份本机撤销记录。只保留这两次课的调整，不回滚整份学期。
struct TeachingSwapUndo: Equatable, Codable {
    let review: TeachingSwapReview
    fileprivate let applied: [CourseException]
    fileprivate let priorIndices: [Int]

    func includes(_ id: String) -> Bool {
        review.swap.first.id == id || review.swap.second.id == id
    }

    @MainActor func matches(_ terms: [String: PreviewStore.TermContent]) -> Bool {
        // 提醒开关和课程颜色都与授课安排无关，撤销也不会写回这些偏好。
        func sameSchedule(_ current: DemoCourse, _ saved: DemoCourse) -> Bool {
            current.id == saved.id && current.title == saved.title && current.teaching == saved.teaching
            && current.weekday == saved.weekday && saved.weeks.isSubset(of: current.weeks) && current.room == saved.room
            && current.startPeriod == saved.startPeriod && current.endPeriod == saved.endPeriod
            && current.startTime == saved.startTime && current.endTime == saved.endTime
        }
        guard let term = terms[review.termID], term.role == .teacher, term.startDate == review.start,
              term.totalWeeks == review.weeks, term.periods == review.periods,
              review.firstCourse.id == review.swap.first.courseID,
              review.secondCourse.id == review.swap.second.courseID,
              review.firstCourse.id != review.secondCourse.id,
              term.courses.contains(where: { sameSchedule($0, review.firstCourse) }),
              term.courses.contains(where: { sameSchedule($0, review.secondCourse) }),
              priorIndices.count == review.previous.count, priorIndices.allSatisfy({ $0 >= 0 }),
              review.previous.allSatisfy(review.includes),
              term.exceptions.filter(review.includes) == applied else { return false }
        return true
    }
}

@MainActor
extension PreviewStore {
    private func teachingSwapTerm(_ id: String) throws -> TermContent {
        guard !storageReadOnly else { throw AcademicEditFailure(storageIssue ?? "当前课表受保护，无法换课。") }
        guard pendingCloudConflict == nil, !needsCloudRestoreUploadConfirmation else {
            throw AcademicEditFailure("请先在「数据与同步」里核对本机与 iCloud 的课表。")
        }
        guard activeTermID == id, let term = termContents[id], term.role == .teacher else {
            throw AcademicEditFailure("请切换到这两次课所在的授课学期，再重新核对。")
        }
        return term
    }

    func reviewTeachingSwap(termID: String, first: CourseAdjustment, second: CourseAdjustment,
                            swapRooms: Bool) throws -> TeachingSwapReview {
        let term = try teachingSwapTerm(termID)
        func course(_ lesson: CourseAdjustment) throws -> DemoCourse {
            guard let current = self.course(withID: lesson.courseID, in: termID),
                  CourseAdjustment(course: current, occurrenceID: lesson.id,
                                   termID: termID, store: self) == lesson else { throw TeachingSwap.Issue.changed }
            return current
        }
        let a = try course(first), b = try course(second)
        let swap = try TeachingSwap(first: first, second: second, swapRooms: swapRooms,
                                    termStart: term.startDate, totalWeeks: term.totalWeeks,
                                    occurrences: occurrences(in: termID), exams: term.exams,
                                    firstCampus: a.teaching?.campus ?? "", secondCampus: b.teaching?.campus ?? "")
        let previous = term.exceptions.filter { $0.occurrenceID == first.id || $0.occurrenceID == second.id }
        return TeachingSwapReview(termID: termID, swap: swap, firstCourse: a, secondCourse: b,
                                  start: term.startDate, weeks: term.totalWeeks, periods: term.periods,
                                  previous: previous)
    }

    func commitTeachingSwap(_ review: TeachingSwapReview) throws -> TeachingSwapUndo {
        let pair = review.swap
        guard try reviewTeachingSwap(termID: review.termID, first: pair.first, second: pair.second,
                                     swapRooms: pair.swapRooms) == review else { throw TeachingSwap.Issue.changed }
        var term = try teachingSwapTerm(review.termID)
        let indices = term.exceptions.indices.filter { review.includes(term.exceptions[$0]) }
        term.exceptions = try pair.applying(to: term.exceptions)
        let undo = TeachingSwapUndo(review: review, applied: term.exceptions.filter(review.includes),
                                    priorIndices: indices)
        try persistTeachingSwap(term, replacing: undo, savingUndo: true)
        return undo
    }

    func teachingSwapUndo(termID: String, occurrenceID: String) -> TeachingSwapUndo? {
        guard activeTermID == termID else { return nil }
        return teachingSwapUndos.last {
            $0.review.termID == termID && $0.includes(occurrenceID) && $0.matches(termContents)
        }
    }

    func undoTeachingSwap(_ undo: TeachingSwapUndo) throws {
        let review = undo.review
        var term = try teachingSwapTerm(review.termID)
        guard teachingSwapUndos.contains(undo), undo.matches(termContents) else {
            throw AcademicEditFailure("这两次课的安排已有变化，不能撤销之前的换课。")
        }
        // 保留其他课次后来的修改。重复的旧记录也按原顺序放回，最后一条仍然生效。
        term.exceptions.removeAll(where: review.includes)
        var ids = Set(term.exceptions.map(\.id))
        for (index, record) in zip(undo.priorIndices, review.previous) {
            guard ids.insert(record.id).inserted else { throw TeachingSwap.Issue.changed }
            term.exceptions.insert(record, at: min(index, term.exceptions.count))
        }
        // 不反向生成两条新调整。原课次可能本来已经调过，必须恢复换课前的原始例外。
        let previous = Self.occurrences(in: term, termID: review.termID)
        let restored = try TeachingSwap(first: review.swap.first, second: review.swap.second,
                                        swapRooms: review.swap.swapRooms,
                                        termStart: term.startDate, totalWeeks: term.totalWeeks,
                                        occurrences: previous, exams: term.exams,
                                        firstCampus: review.firstCourse.teaching?.campus ?? "",
                                        secondCampus: review.secondCourse.teaching?.campus ?? "")
        // 持久化的记录重新核对换课两端，避免读取到不完整或与当前课表不一致的撤销信息。
        let current = occurrences(in: review.termID)
        guard restored == review.swap else { throw TeachingSwap.Issue.changed }
        for (id, after) in [(restored.first.id, restored.firstAfter), (restored.second.id, restored.secondAfter)] {
            guard let lesson = current.first(where: { $0.id == id }),
                  lesson.start == after.start, lesson.end == after.end, lesson.room == after.room else {
                throw TeachingSwap.Issue.changed
            }
        }
        try persistTeachingSwap(term, replacing: undo, savingUndo: false)
    }

    private func persistTeachingSwap(_ term: TermContent, replacing undo: TeachingSwapUndo, savingUndo: Bool) throws {
        guard Self.isValid(term) else { throw TeachingSwap.Issue.changed }
        let id = undo.review.termID
        // 两边同时生效。只在整份课表写入成功后触发通知、组件和实时活动刷新。
        guard commitBatch({
            teachingSwapUndos.removeAll {
                $0.review.termID == id && ($0.includes(undo.review.swap.first.id) || $0.includes(undo.review.swap.second.id))
            }
            if savingUndo { teachingSwapUndos.append(undo) }
            termContents[id] = term
        }) else {
            throw AcademicEditFailure(errorMessage ?? "保存失败，原安排已保留。")
        }
        errorMessage = nil
    }
}
