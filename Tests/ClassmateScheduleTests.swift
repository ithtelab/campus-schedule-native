import Foundation
import Testing
@testable import ScheduleCore

struct ClassmateScheduleTests {
    private typealias Share = ClassmateSchedule

    private func day(_ offset: Int, hour: Int = 0, minute: Int = 0) -> Date {
        let calendar = ScheduleRules.calendar
        let monday = calendar.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: hour, minute: minute))!
        return calendar.date(byAdding: .day, value: offset, to: monday)!
    }

    private var term: Share.Term {
        .init(startDate: day(0), totalWeeks: 6, periods: [
            .init(start: "08:00", end: "08:45"), .init(start: "08:55", end: "09:40")
        ])
    }

    private func math(_ weeks: Set<Int>) -> ParsedCourse {
        ParsedCourse(title: "微积分 A", teacher: "任老师", room: "理科楼 301",
                     weekday: 0, startPeriod: 1, endPeriod: 2, weeks: weeks)
    }

    private var odd: Share.Source { .init(localID: "local-odd", course: math([1, 3, 5])) }

    private var exceptions: [CourseException] {
        [
            CourseException(courseID: "unselected", day: day(0), room: "未分享课程的教室"),
            CourseException(courseID: odd.localID, day: day(28), cancelled: true, room: "已撤销的旧教室"),
            CourseException(courseID: odd.localID, day: day(14), start: day(24, hour: 14, minute: 10),
                            end: day(24, hour: 15, minute: 50), room: "实验楼 202")
        ]
    }

    // 独立保存一份首版文件，避免读写两端同时变化时漏掉格式或隐私回归。
    private let sample = """
    {
      "format":"com.ithtelab.campustimetable.schedule","schema":1,
      "term":{"firstMonday":"2026-09-07","totalWeeks":6,"periods":[
        {"start":"08:00","end":"08:45"},{"start":"08:55","end":"09:40"}
      ]},
      "lessons":[{"title":"微积分 A","weekday":0,"startPeriod":1,"endPeriod":2,"weeks":[1,3,5],
        "changes":[
          {"originalWeek":3,"cancelled":false,"newDayOffset":24,"start":"14:10","end":"15:50"},
          {"originalWeek":5,"cancelled":true}
        ]
      }]
    }
    """

    @Test func defaultExportContainsOnlyPublicScheduleFields() throws {
        let sent = try Share(term: term, selected: [odd], exceptions: exceptions)
        let bytes = try sent.encoded()
        let actual = try #require(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        let allowed = try #require(JSONSerialization.jsonObject(with: Data(sample.utf8)) as? NSDictionary)
        #expect(actual == allowed)
        let received = try Share.read(Data(sample.utf8))
        #expect(received == sent)
        #expect(received.term.startDate == day(0))
        let course = try #require(received.lessons.first?.course)
        #expect(course.teacher.isEmpty)
        #expect(course.room.isEmpty)
    }

    @Test func roomAndTeacherConsentAreIndependentAndIncludeTemporaryRooms() throws {
        for rooms in [false, true] {
            for teachers in [false, true] {
                let sent = try Share(term: term, selected: [odd], exceptions: exceptions,
                                     includeRooms: rooms, includeTeachers: teachers)
                let bytes = try sent.encoded()
                let received = try Share.read(bytes)
                let lesson = try #require(received.lessons.first)
                #expect(lesson.room == (rooms ? "理科楼 301" : nil))
                #expect(lesson.teacher == (teachers ? "任老师" : nil))
                #expect(lesson.changes.first?.room == (rooms ? "实验楼 202" : nil))
                #expect(lesson.changes.last?.room == nil)
                let text = String(decoding: bytes, as: UTF8.self)
                for privateValue in [odd.localID, "未分享课程的教室", "已撤销的旧教室"] {
                    #expect(!text.contains(privateValue))
                }
            }
        }
    }

    @Test func aPrivateRoomChangeDoesNotFreezeTheOriginalTime() throws {
        let change = CourseException(courseID: odd.localID, day: day(14), room: "临时楼 204")
        let privateCopy = try Share(term: term, selected: [odd], exceptions: [change])
        #expect(privateCopy.lessons[0].changes.isEmpty)
        let fullCopy = try Share(term: term, selected: [odd], exceptions: [change], includeRooms: true)
        #expect(fullCopy.lessons[0].changes.first?.room == "临时楼 204")
        let oldFile = sample.replacingOccurrences(of: #""newDayOffset":24,"start":"14:10","end":"15:50""#,
            with: #""newDayOffset":14,"start":"08:00","end":"09:40""#)
        let read = try Share.read(Data(oldFile.utf8))
        #expect(read.lessons[0].changes.map(\.originalWeek) == [5])
    }

    @Test func roomOnlyChangeUsesTheOriginalRangeAndDoesNotInventPlaceholderDetails() throws {
        var course = math([6])
        course.weekday = 6
        course.teacher = "教师待定"
        course.room = "地点待确认"
        let source = Share.Source(localID: "sunday", course: course)
        let move = CourseException(courseID: source.localID, day: day(41), room: "新楼 105")
        let sent = try Share(term: term, selected: [source], exceptions: [move], includeRooms: true, includeTeachers: true)
        let received = try Share.read(sent.encoded())
        let lesson = try #require(received.lessons.first)
        #expect(lesson.teacher == nil)
        #expect(lesson.room == nil)
        let expected = Share.Change(originalWeek: 6, cancelled: false, newDayOffset: 41,
                                    start: "08:00", end: "09:40", room: "新楼 105")
        #expect(lesson.changes == [expected])
    }

    @Test func legacyWholeTermRowsExpandOnSendAndCoverAllWeeksOnReceipt() throws {
        let legacy = Share.Source(localID: odd.localID, course: math([]))
        let sent = try Share(term: term, selected: [legacy], exceptions: exceptions)
        let received = try Share.read(sent.encoded())
        #expect(received.lessons.first?.weeks == [1, 2, 3, 4, 5, 6])
        let plan = try received.additions(to: term, existing: [legacy.course])
        #expect(plan == [Share.Addition(index: 0, missing: nil, skippedWeeks: Set(1...6))])
    }

    @Test func oddAndEvenRowsFillOnlyMissingOriginalWeeksAndReplayIsEmpty() throws {
        var evenCourse = math([2, 4, 6])
        evenCourse.room = "理科楼 302"
        let even = Share.Source(localID: "local-even", course: evenCourse)
        let sent = try Share(term: term, selected: [odd, even], exceptions: exceptions,
                             includeRooms: true, includeTeachers: true)
        let received = try Share.read(sent.encoded())
        #expect(received.lessons.map(\.course) == [odd.course, evenCourse])

        var local = math([1, 4])
        local.title = "  微积分 a "
        local.teacher = "本地教师"
        local.room = "本地教室"
        let existing = [local, math([5]), ParsedCourse(title: "物理", weekday: 0, startPeriod: 1, endPeriod: 2)]
        let plan = try received.additions(to: term, existing: existing)
        try #require(plan.map(\.index) == [0, 1])
        #expect(plan[0].skippedWeeks == [1, 5])
        #expect(plan[1].skippedWeeks == [4])
        let oddTail = try #require(plan[0].missing)
        let evenTail = try #require(plan[1].missing)
        #expect(oddTail.course == math([3]))
        #expect(evenTail.weeks == [2, 6])
        #expect(evenTail.room == evenCourse.room)
        #expect(evenTail.changes.isEmpty)
        // 第 3 周调到第 4 周，即使本地已有第 4 周也保留这次调整。已有第 5 周不接受对方停课。
        #expect(oddTail.changes.map(\.originalWeek) == [3])
        #expect(oddTail.changes.first?.newDayOffset == 24)
        let replay = try received.additions(to: term, existing: existing + [oddTail.course, evenTail.course])
        #expect(replay == [Share.Addition(index: 0, missing: nil, skippedWeeks: [1, 3, 5]),
                           Share.Addition(index: 1, missing: nil, skippedWeeks: [2, 4, 6])])
    }

    @Test func anotherDayOrPeriodDoesNotHideAnIncomingCancellation() throws {
        let received = try Share.read(Data(sample.utf8))
        var tuesday = math([])
        tuesday.weekday = 1
        var shorter = math([])
        shorter.endPeriod = 1
        let plan = try received.additions(to: term, existing: [tuesday, shorter, math([3])])
        let missing = try #require(plan.first?.missing)
        #expect(missing.weeks == [1, 5])
        #expect(missing.changes.map(\.originalWeek) == [5])
        #expect(missing.changes.first?.cancelled == true)
    }

    @Test func cannotAppendAcrossDifferentStartDatesWeekCountsOrBellTimes() throws {
        let received = try Share.read(Data(sample.utf8))
        let targets = [
            Share.Term(startDate: day(7), totalWeeks: 6, periods: term.periods),
            Share.Term(startDate: day(0), totalWeeks: 7, periods: term.periods),
            Share.Term(startDate: day(0), totalWeeks: 6, periods: [term.periods[0], .init(start: "08:55", end: "09:41")])
        ]
        for target in targets {
            #expect(received.term.mismatch(with: target) != nil)
            #expect(throws: Share.Issue.otherTerm) { try received.additions(to: target, existing: []) }
        }
    }

    @Test func legacyBackupAndSharedScheduleCannotBeOpenedAsEachOther() throws {
        let semester = ArchivedSemester(id: "private", name: "我的学期", startDate: day(0), totalWeeks: 6,
                                        periods: [.init(index: 1, start: "08:00", end: "08:45")],
                                        courses: [], exceptions: [])
        let backup = try ScheduleArchive(schema: 1, exportedAt: day(0), semesters: [semester]).encoded()
        #expect(try ScheduleArchive.decoded(from: backup).semesters == [semester])
        #expect(throws: Share.Issue.invalidFile) { try Share.read(backup) }
        #expect(throws: (any Error).self) { try ScheduleArchive.decoded(from: Data(sample.utf8)) }
        #expect(throws: Share.Issue.invalidFile) { try Share.read(Data(sample.utf8.dropLast())) }
        #expect(throws: Share.Issue.tooLarge) { try Share.read(Data(count: Share.maximumBytes + 1)) }
    }

    @Test func malformedFilesNeverReachTheAdditionPlan() {
        let cases: [(String, String, Share.Issue)] = [
            (Share.identifier, "unrelated", .invalidFile),
            (#""schema":1"#, #""schema":2"#, .unsupported),
            ("2026-09-07", "2026-09-06", .calendar),
            ("2026-09-07", "2026-02-30", .calendar),
            ("08:55", "08:44", .calendar),
            ("08:00", "8:00", .calendar),
            ("08:00", "+8:00", .calendar),
            ("微积分 A", "  ", .invalidLesson),
            ("微积分 A", "微\u{202e}积分", .invalidLesson),
            ("微积分 A", String(repeating: "课", count: 171), .invalidLesson),
            (#""weekday":0"#, #""weekday":7"#, .invalidLesson),
            (#""endPeriod":2"#, #""endPeriod":3"#, .invalidLesson),
            ("[1,3,5]", "[]", .invalidLesson),
            ("[1,3,5]", "[1,3,3,5]", .invalidLesson),
            ("[1,3,5]", "[1,5,3]", .invalidLesson),
            ("[1,3,5]", "[1,3,5,7]", .invalidLesson),
            (#""originalWeek":5"#, #""originalWeek":2"#, .invalidChange),
            (#""originalWeek":5"#, #""originalWeek":3"#, .invalidChange),
            (#""cancelled":true"#, #""cancelled":true,"room":"A101""#, .invalidChange),
            (#""newDayOffset":24"#, #""newDayOffset":42"#, .invalidChange),
            ("15:50", "14:10", .invalidChange),
            ("15:50", "24:00", .invalidChange)
        ]
        for (fragment, replacement, issue) in cases {
            let altered = sample.replacingOccurrences(of: fragment, with: replacement)
            #expect(throws: issue, "替换 \(fragment) 为 \(replacement)") { try Share.read(Data(altered.utf8)) }
        }
    }

    @Test func invalidSelectionOrUnrepresentableExceptionsRejectTheWholeExport() {
        #expect(throws: Share.Issue.empty) { try Share(term: term, selected: [], exceptions: []) }
        #expect(throws: Share.Issue.tooLarge) {
            try Share(term: term, selected: Array(repeating: odd, count: Share.maximumLessons + 1), exceptions: [])
        }
        var duplicate = math([3, 4])
        duplicate.title = " 微积分 a "
        duplicate.room = "另一个教室"
        #expect(throws: Share.Issue.duplicated) {
            try Share(term: term, selected: [odd, .init(localID: "other", course: duplicate)], exceptions: [])
        }
        var corrupt = odd.course
        corrupt.startPeriod = .min
        #expect(throws: Share.Issue.invalidLesson) {
            try Share(term: term, selected: [.init(localID: odd.localID, course: corrupt)], exceptions: exceptions)
        }
        let invalid = [
            CourseException(courseID: odd.localID, day: day(1), cancelled: true),
            CourseException(courseID: odd.localID, day: day(7), cancelled: true),
            CourseException(courseID: odd.localID, day: day(0), start: day(2, hour: 23), end: day(3, hour: 1))
        ]
        for change in invalid {
            #expect(throws: Share.Issue.invalidChange) { try Share(term: term, selected: [odd], exceptions: [change]) }
        }
    }
}
