import Foundation
import Testing
@testable import ScheduleCore

struct CourseDisplayTests {
    @Test func onlyExactPlaceholdersAreSuppressed() {
        #expect(CourseDisplay.teacher(nil) == nil)
        for value in ["", " \n", " 教师待定 ", "教师　待确认", "任课教师待定", "未设置", "待定"] {
            #expect(CourseDisplay.teacher(value) == nil)
        }
        #expect(CourseDisplay.teacher("  王老师、李老师  ") == "王老师、李老师")
        #expect(CourseDisplay.teacher("Ana de la Cruz") == "Ana de la Cruz")
        #expect(CourseDisplay.teacher("张老师（助教待定）") == "张老师（助教待定）")
        #expect(CourseDisplay.teacher("教师待定组") == "教师待定组")
        #expect(CourseDisplay.room("教学楼 B · 205") == "教学楼 B · 205")
    }

    @Test func optionalDetailsDoNotLeaveSeparators() {
        #expect(CourseDisplay.details([nil, "", " ", "\n"]) == "")
        #expect(CourseDisplay.details(["第 1 节", CourseDisplay.teacher("教师待定")]) == "第 1 节")
        #expect(CourseDisplay.details(["周一", " 08:00 ", CourseDisplay.room("地点待定"), "陈老师"]) == "周一 · 08:00 · 陈老师")
        #expect(CourseDisplay.details(["大学英语", nil, "B205", ""], separator: "，") == "大学英语，B205")
    }

    @Test func unknownRoomsDoNotCauseMovePrompts() {
        for value in ["教室待确认", "教室待定", "地点 待定", " · ", "未填写"] {
            #expect(CourseLivePlan.knownRoom(value) == nil)
            #expect(ScheduleRules.needsMove(from: value, to: "A302") == nil)
            #expect(ScheduleRules.needsMove(from: "A302", to: value) == nil)
        }
    }

    @Test func missingRoomsLeaveOnlyTheUsefulTimingAndNextCourse() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let course = CourseOccurrence(id: "a", courseID: "a", title: "大学英语", room: "地点待定",
                                      start: start, end: start.addingTimeInterval(3600),
                                      nextTitle: " 数学 ", nextRoom: " ")
        let events = NotificationPlan.make(courses: [course], now: start.addingTimeInterval(-3600),
                                           enabled: true, lead: 10, endEnabled: true, endLead: 0)
        #expect(events.map(\.body) == ["\(ScheduleRules.time(start)) 上课", "下一节：数学"])
        #expect(NowStatus.detail(.inClass(title: course.title, room: course.room, minutesLeft: 8)) == "还有 8 分钟下课")
        #expect(NowStatus.detail(.upcoming(title: course.title, room: course.room, minutesUntil: 5, startsAt: "08:00")) == "5 分钟后")
    }

    @Test func lockScreenAndIslandSpeechRespectPhaseAndPreserveRawFields() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var course = CourseOccurrence(id: "a", courseID: "a", title: "大学英语", room: "B205",
                                      teacher: " 教师待定 ", start: start, end: start.addingTimeInterval(3600))
        let upcoming = CourseLivePresentation(course: course, now: start.addingTimeInterval(-30))
        #expect(upcoming.course.teacher == " 教师待定 ")
        #expect(upcoming.teacher == nil)
        #expect(upcoming.accessibilitySummary == "大学英语，B205，\(upcoming.timeRange)")
        course.teacher = "  陈老师 "
        let active = CourseLivePresentation(course: course, now: start)
        #expect(active.teacher == "陈老师")
        #expect(active.accessibilitySummary == "大学英语，B205，陈老师，\(active.timeRange)")
        for state in [CourseLivePresentation(course: course, now: start, isStale: true),
                      CourseLivePresentation(course: course, now: course.end)] {
            #expect(state.teacher == nil)
            #expect(!state.accessibilitySummary.contains("陈老师"))
        }
    }

    @Test func legacyEntriesAndBlankFieldsShareOneSearchHeading() {
        let old = SearchableCourse(id: "a", title: "大学英语", teacher: "教师待定", room: "地点待定",
                                   weekday: 0, startPeriod: 3, endPeriod: 4, weeks: [1])
        let next = SearchableCourse(id: "b", title: old.title, teacher: "", room: "",
                                    weekday: 1, startPeriod: 1, endPeriod: 2, weeks: [1])
        let hits = CourseSearch.search([old, next], query: "英语", totalWeeks: 20)
        #expect(hits.count == 1)
        #expect(hits.first?.teacher == "")
        #expect(hits.first?.room == "")
        #expect(hits.first?.variants.map(\.id) == ["a", "b"])
        #expect(CourseSearch.search([old, next], query: "待定", totalWeeks: 20).isEmpty)
    }
}
