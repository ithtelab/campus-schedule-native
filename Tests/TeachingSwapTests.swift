import Foundation
import Testing
@testable import ScheduleCore

struct TeachingSwapTests {
    private typealias Issue = TeachingSwap.Issue
    private let monday = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!

    private func at(_ offset: Int, _ time: String = "00:00") -> Date {
        let day = ScheduleRules.calendar.date(byAdding: .day, value: offset, to: monday)!
        return ScheduleRules.date(day: day, time: time)!
    }

    private func item(_ course: String, day: Int, start: String, end: String, room: String) -> CourseOccurrence {
        var row = CourseOccurrence(id: "\(course):\(Int(at(day).timeIntervalSince1970))", courseID: course,
                                   title: "物理", room: room, start: at(day, start), end: at(day, end))
        row.isTeaching = true
        row.termID = "autumn-teacher"
        return row
    }

    private var a: CourseOccurrence { item("physics:A", day: 0, start: "08:00", end: "09:35", room: "A 105") }
    private var b: CourseOccurrence { item("physics:B", day: 9, start: "14:00", end: "14:45", room: "B 205") }

    /// 与课表相同，原始课次 ID 保持不变，展示最后一条调整后的时间、地点。
    private func resolve(_ original: CourseOccurrence, _ records: [CourseException]) -> CourseOccurrence? {
        guard let change = records.last(where: { $0.occurrenceID == original.id }) else { return original }
        if change.cancelled { return nil }
        var row = original
        row.start = change.start ?? row.start
        row.end = change.end ?? row.end
        row.room = change.room ?? row.room
        return row
    }

    private func adjustment(_ original: CourseOccurrence, records: [CourseException] = []) throws -> CourseAdjustment {
        let items = [resolve(original, records)].compactMap { $0 }
        return try #require(CourseAdjustment(courseID: original.courseID, occurrenceID: original.id,
                                              startTime: ScheduleRules.time(original.start),
                                              endTime: ScheduleRules.time(original.end), room: original.room,
                                              occurrences: items, exceptions: records))
    }

    private func preview(_ first: CourseOccurrence, _ second: CourseOccurrence, swapRooms: Bool = false,
                         records: [CourseException] = [], others: [CourseOccurrence] = [], exams: [Exam] = [],
                         weeks: Int = 2, campuses: (String, String) = ("", "")) throws -> TeachingSwap {
        try TeachingSwap(first: adjustment(first, records: records), second: adjustment(second, records: records),
                         swapRooms: swapRooms, termStart: monday, totalWeeks: weeks,
                         occurrences: [first, second].compactMap { resolve($0, records) } + others, exams: exams,
                         firstCampus: campuses.0, secondCampus: campuses.1)
    }

    @Test func swappingAcrossCampusesUsesTheWholeLocationAndSwapsBackCleanly() throws {
        let campuses = ("东校区", "西")
        let times = try preview(a, b, campuses: campuses)
        #expect(times.firstAfter.room == a.room && times.secondAfter.room == b.room)
        let plan = try preview(a, b, swapRooms: true, campuses: campuses)
        #expect(plan.firstAfter.room == "西校区 · B 205")
        #expect(plan.secondAfter.room == "东校区 · A 105")
        let moved = try plan.applying(to: [])
        let reverse = try preview(b, a, swapRooms: true, records: moved, campuses: ("西", "东校区"))
        #expect(try reverse.applying(to: moved).isEmpty)
        let same = try preview(a, b, swapRooms: true, campuses: ("西", "西校区"))
        #expect(same.firstAfter.room == b.room && same.secondAfter.room == a.room)
    }

    @Test func eachNoticeContainsOnlyItsOwnCourseAndChecksTheActualRoom() throws {
        let plan = try preview(a, b, swapRooms: true, campuses: ("东校区", "西校区"))
        let one = try #require(TeachingChangeNotice(title: "物理", campus: "东校区",
                                                    before: plan.first.scheduled, after: plan.firstAfter))
        let two = try #require(TeachingChangeNotice(title: "英语", campus: "西校区",
                                                    before: plan.second.scheduled, after: plan.secondAfter))
        #expect(one.heading == "调课通知")
        #expect(one.text.contains("物理") && !one.text.contains("英语"))
        #expect(two.text.contains("英语") && !two.text.contains("物理"))
        #expect(one.text.contains("东校区 · A 105") && one.text.contains("西校区 · B 205"))
        #expect(!one.text.contains("东校区 · 西校区") && !two.text.contains("西校区 · 东校区"))
        #expect(one.text.contains("08:00–09:35") && one.text.contains("14:00–14:45"))
        #expect(!one.text.contains(a.courseID) && !two.text.contains(b.courseID))
        let records = try plan.applying(to: [])
        #expect(try TeachingChangeNotice(title: "物理", campus: "东校区", saved: adjustment(a, records: records)) == one)
        #expect(try TeachingChangeNotice(title: "物理", campus: "东校区", saved: adjustment(a)) == nil)
    }

    @Test func reopenedNoticeUsesTheActualSlotBeforeTheSwapEvenAfterAReschedule() throws {
        let changed = CourseException(courseID: a.courseID, day: at(0), start: at(3, "10:00"),
                                      end: at(3, "11:35"), room: "C 401")
        let swap = try preview(b, a, swapRooms: true, records: [changed])
        let records = try swap.applying(to: [changed])
        let saved = try adjustment(a, records: records)
        let reopened = try #require(TeachingChangeNotice(title: "物理", campus: nil, saved: saved,
                                                         beforeSwap: swap.previousSlot(for: saved)))
        #expect(reopened == TeachingChangeNotice(title: "物理", campus: nil, before: swap.second.scheduled,
                                                 after: swap.secondAfter))
        #expect(reopened.text.contains("C 401") && !reopened.text.contains("A 105"))
        #expect(try swap.previousSlot(for: adjustment(a, records: [changed])) == nil)
        #expect(try swap.previousSlot(for: adjustment(b, records: records)) == swap.first.scheduled)
    }

    @Test func swappingBackToTheSemesterPlanStillHasANoticeForTheLastChange() throws {
        let moved = try preview(a, b).applying(to: [])
        let swapBack = try preview(a, b, records: moved)
        let saved = try adjustment(a, records: swapBack.applying(to: moved))
        #expect(saved.exception == nil)
        let notice = try #require(TeachingChangeNotice(title: "物理", campus: nil, saved: saved,
                                                       beforeSwap: swapBack.previousSlot(for: saved)))
        #expect(notice.text.contains("14:00–14:45") && notice.text.contains("08:00–09:35"))
        #expect(TeachingChangeNotice(title: "物理", campus: nil, saved: saved) == nil)
    }

    @Test func aCancellationNoticeUsesTheFinalScheduledSlotAndDoesNotInventAMakeUpLesson() throws {
        let record = CourseException(courseID: a.courseID, day: at(0), cancelled: true,
                                     start: at(3, "10:00"), end: at(3, "11:35"), room: "C 401")
        let occasion = try adjustment(a, records: [record])
        let notice = try #require(TeachingChangeNotice(title: "设计", campus: "西校区", saved: occasion))
        #expect(notice.heading == "停课通知" && notice.text.contains("本次课取消"))
        #expect(notice.text.contains("10:00–11:35 · 西校区 · C 401"))
        #expect(!notice.text.contains("08:00") && !notice.text.contains("现改为"))
        #expect(TeachingChangeNotice(title: "  ", campus: nil, saved: occasion) == nil)
        #expect(TeachingChangeNotice(title: "设计", campus: nil, before: occasion.original, after: occasion.original) == nil)
    }

    @Test func missingOrAlreadyQualifiedCampusNeverBorrowsTheWrongCampus() throws {
        let known = ("东校区", "")
        #expect(throws: Issue.missingCampus) { try preview(a, b, swapRooms: true, campuses: known) }
        #expect(try preview(a, b, campuses: known).secondAfter.room == b.room)
        let previous = CourseException(courseID: b.courseID, day: at(9), room: "北校区 图书馆")
        let plan = try preview(a, b, swapRooms: true, records: [previous], campuses: known)
        #expect(plan.firstAfter.room == "北校区 图书馆")
        #expect(plan.secondAfter.room == "东校区 · A 105")
        let moved = try plan.applying(to: [previous])
        let reverse = try preview(a, b, swapRooms: true, records: moved, campuses: known)
        let undone = try reverse.applying(to: moved)
        #expect(resolve(a, undone) == a)
        #expect(resolve(b, undone) == resolve(b, [previous]))
    }

    @Test func sameTitleDifferentGroupsKeepOriginalWeekIdentityAndReceiveWholeSlots() throws {
        let journal = [TeachingRecord(courseID: a.courseID, week: 1, topic: "受力分析"),
                       TeachingRecord(courseID: b.courseID, week: 2, topic: "光学实验")]
        for moveRooms in [true, false] {
            let plan = try preview(a, b, swapRooms: moveRooms)
            #expect(try preview(a, b, swapRooms: moveRooms) == plan)
            #expect(plan.firstAfter == .init(start: b.start, end: b.end, room: moveRooms ? b.room : a.room))
            #expect(plan.secondAfter == .init(start: a.start, end: a.end, room: moveRooms ? a.room : b.room))
            let records = try plan.applying(to: [])
            let persisted = try JSONDecoder().decode([CourseException].self, from: JSONEncoder().encode(records))
            #expect(persisted.map(\.occurrenceID) == [a.id, b.id])
            #expect(persisted.map(\.day) == [at(0), at(9)])
            #expect(persisted.map(\.room) == (moveRooms ? [b.room, a.room] : [nil, nil]))
            for (change, note) in zip(persisted, journal) {
                #expect(change.courseID == note.courseID)
                #expect(ScheduleRules.week(on: change.day, semesterStart: monday) == note.week)
            }
            let reverse = try preview(a, b, swapRooms: moveRooms, records: persisted)
            #expect(reverse.first.scheduled == plan.firstAfter)
            #expect(reverse.second.scheduled == plan.secondAfter)
            #expect(try reverse.applying(to: persisted).isEmpty)
        }
    }

    @Test func usesLatestMoveAndRoomOnlyEditKeepingUnrelatedRecordsIntact() throws {
        let oldA = CourseException(courseID: a.courseID, day: at(0), cancelled: true)
        let unrelated = CourseException(courseID: a.courseID, day: at(7), cancelled: true)
        let newA = CourseException(courseID: a.courseID, day: at(0, "23:55"),
                                   start: at(4, "16:00"), end: at(4, "17:35"), room: "实验室")
        let newB = CourseException(courseID: b.courseID, day: at(9), room: "备用教室")
        let records = [oldA, unrelated, newA, newB]
        let plan = try preview(a, b, swapRooms: true, records: records)
        #expect(plan.secondAfter == .init(start: at(4, "16:00"), end: at(4, "17:35"), room: "实验室"))
        #expect(plan.firstAfter == .init(start: b.start, end: b.end, room: "备用教室"))
        let result = try plan.applying(to: records)
        #expect(result.map(\.id) == [unrelated.id, newA.id, newB.id])
        #expect(result.first == unrelated)
        let reverse = try preview(a, b, swapRooms: true, records: result)
        let restored = try reverse.applying(to: result)
        #expect(resolve(a, restored) == resolve(a, records))
        #expect(resolve(b, restored) == resolve(b, records))
        #expect(restored.map(\.id) == [unrelated.id, newA.id, newB.id])
    }

    @Test func returningOneLessonToOriginalRemovesOnlyItsOverride() throws {
        let movedA = CourseException(courseID: a.courseID, day: at(0), start: at(1, "11:00"), end: at(1, "11:45"))
        let movedB = CourseException(courseID: b.courseID, day: at(9), start: a.start, end: a.end)
        let records = [movedA, movedB]
        let plan = try preview(a, b, records: records)
        #expect(plan.firstAfter == plan.first.original)
        let result = try plan.applying(to: records)
        #expect(result.map(\.id) == [movedB.id])
        #expect(resolve(a, result) == a)
        #expect(resolve(b, result)?.start == movedA.start)
    }

    @Test func rejectsSameLessonSameSeriesCancelledAndCrossRoleTargets() throws {
        #expect(throws: Issue.sameLesson) { try preview(a, a) }
        let nextWeek = item(a.courseID, day: 7, start: "08:00", end: "09:35", room: a.room)
        #expect(throws: Issue.sameCourse) { try preview(a, nextWeek) }
        let cancelled = CourseException(courseID: b.courseID, day: at(9), cancelled: true)
        #expect(throws: Issue.cancelled) { try preview(a, b, records: [cancelled]) }
        #expect(throws: Issue.cancelled) { try preview(b, a, records: [cancelled]) }
        var other = b
        other.termID = "different-term"
        #expect(throws: Issue.wrongTerm) { try preview(a, other) }
        other = b
        other.isTeaching = false
        #expect(throws: Issue.wrongTerm) { try preview(a, other) }
        other.isTeaching = nil
        #expect(throws: Issue.wrongTerm) { try preview(a, other) }
    }

    @Test func sameTimeAndPartialOverlapBlockedButAdjacentSlotsAllowed() throws {
        let exact = item(b.courseID, day: 0, start: "08:00", end: "09:35", room: b.room)
        #expect(throws: Issue.unchanged) { try preview(a, exact) }
        #expect(throws: Issue.overlap) { try preview(a, exact, swapRooms: true) }
        let collision = item(b.courseID, day: 0, start: "09:34", end: "11:00", room: b.room)
        #expect(throws: Issue.overlap) { try preview(a, collision) }
        let adjacent = item(b.courseID, day: 0, start: "09:35", end: "11:00", room: b.room)
        let exam = Exam(courseTitle: "数学", date: at(0), startTime: "11:00", endTime: "11:45")
        let before = item("morning", day: 0, start: "07:15", end: "08:00", room: a.room)
        let swap = try preview(a, adjacent, others: [before], exams: [exam])
        #expect(swap.firstAfter.start == swap.secondAfter.end)
    }

    @Test func originalAndActualDatesMustBeValidWithinTermEvenAfterOlderMoves() throws {
        #expect(throws: Issue.outsideTerm) { try preview(a, b, weeks: 1) }
        #expect(throws: Issue.outsideTerm) { try preview(a, b, weeks: 0) }
        for day in [-1, 14] {
            let record = CourseException(courseID: b.courseID, day: at(9),
                                         start: at(day, "08:00"), end: at(day, "08:45"))
            #expect(throws: Issue.outsideTerm) { try preview(a, b, records: [record]) }
        }
        for end in [at(3, "07:59"), at(3, "08:00"), at(4)] {
            let record = CourseException(courseID: b.courseID, day: at(9), start: at(3, "08:00"), end: end)
            #expect(throws: Issue.invalidTime) { try preview(a, b, records: [record]) }
        }
        let lastDay = item("final", day: 13, start: "22:30", end: "23:59", room: "")
        let swap = try preview(a, lastDay, swapRooms: true)
        let result = try swap.applying(to: [])
        #expect(resolve(a, result)?.room == "")
        #expect(resolve(a, result)?.end == at(13, "23:59"))
    }

    @Test func conflictsInspectBothSlotsWithoutExcludingOtherWeeksOfSameCourseOrExamWithMatchingID() throws {
        for item in [a, b] {
            var other = self.item(item.courseID, day: 5, start: "08:00", end: "08:45", room: "")
            other.start = item.start
            other.end = item.end
            let courseHit = ScheduleConflict(kind: .course, id: other.id, title: other.title, start: other.start, end: other.end)
            #expect(throws: Issue.conflict(courseHit)) { try preview(a, b, others: [other]) }
            let exam = Exam(id: item.id, courseTitle: "期中考试", date: item.start,
                            startTime: ScheduleRules.time(item.start), endTime: ScheduleRules.time(item.end))
            let examHit = ScheduleConflict(kind: .exam, id: item.id, title: exam.courseTitle, start: item.start, end: item.end)
            #expect(throws: Issue.conflict(examHit)) { try preview(a, b, exams: [exam]) }
            #expect(Issue.conflict(examHit).localizedDescription.contains("期中考试"))
        }
    }

    @Test func changedOrRepeatedExceptionsCannotPartiallyApplyEitherHalf() throws {
        let existing = CourseException(courseID: b.courseID, day: at(9), room: "C 103")
        let plan = try preview(a, b, records: [existing])
        var changed = existing
        changed.room = "D 402"
        let reusedID = CourseException(id: existing.id, courseID: a.courseID, day: at(7), cancelled: true)
        let extra = CourseException(courseID: a.courseID, day: at(0), cancelled: true)
        for records in [[], [changed], [existing, existing], [existing, reusedID], [existing, extra]] {
            #expect(throws: Issue.changed) { try plan.applying(to: records) }
        }
        let applied = try plan.applying(to: [existing])
        #expect(throws: Issue.changed) { try plan.applying(to: applied) }
    }

    @Test func occurrenceListMustStillMatchBothSelectionsExactly() throws {
        let first = try adjustment(a), second = try adjustment(b)
        var changed = b
        changed.room = "已更换"
        for occurrences in [[a], [a, changed], [a, b, b]] {
            #expect(throws: Issue.changed) {
                try TeachingSwap(first: first, second: second, swapRooms: false,
                                 termStart: monday, totalWeeks: 2, occurrences: occurrences, exams: [])
            }
        }
    }
}
