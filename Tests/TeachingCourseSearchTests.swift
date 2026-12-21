import Foundation
import Testing
@testable import ScheduleCore

struct TeachingCourseSearchTests {
    private func course(_ id: String, groups: [String] = ["软件 1 班"], campus: String = "东校区",
                        task: String = "CS-401", weekday: Int = 0) -> SearchableCourse {
        SearchableCourse(id: id, title: "数据结构", teacher: "", room: "教学楼 B · 205",
                         weekday: weekday, startPeriod: 1, endPeriod: 2, weeks: [1, 2],
                         teaching: TeachingAssignment(groups: groups, campus: campus, taskCode: task))
    }

    @Test func matchesBothGroupsAndLocationAndCode() {
        let item = course("a", groups: ["软件 1 班", "计算机 2 班"])
        for query in ["软件1班", "计算机 2", "东校区", "cs-401", " B205 "] {
            let hits = CourseSearch.search([item], query: query, totalWeeks: 18)
            #expect(hits.first?.teaching == item.teaching)
        }
        #expect(CourseSearch.search([item], query: "西校区", totalWeeks: 18).isEmpty)
    }

    @Test func sameCourseNameAndRoomKeepDistinctTeachingAssignments() {
        let items = [course("b", groups: ["软件 2 班"]), course("a"),
                     course("c", campus: "西校区"), course("d", task: "CS-402")]
        let hits = CourseSearch.search(items, query: "数据结构", totalWeeks: 18)
        #expect(hits.count == 4)
        #expect(CourseSearch.search(Array(items.reversed()), query: "", totalWeeks: 18) == hits)
        #expect(CourseSearch.search(items, query: "软件2班", totalWeeks: 18).map(\.id) == ["b"])
        #expect(CourseSearch.search(items, query: "CS-402", totalWeeks: 18).map(\.id) == ["d"])
        #expect(CourseSearch.search(items, query: "西", totalWeeks: 18).map(\.id) == ["c"])
    }

    @Test func combinedGroupsKeepOriginalDisplayOrderAndAllSlots() {
        let first = course("a", groups: ["软件 2 班", "软件 1 班"])
        let second = course("b", groups: ["软件 1 班", "软件 2 班"], weekday: 2)
        let hits = CourseSearch.search([second, first], query: "软件1班", totalWeeks: 18)
        #expect(hits.count == 1)
        #expect(hits.first?.variants.map(\.id) == ["a", "b"])
        #expect(hits.first?.teaching?.groupLabel == "软件 2 班 / 软件 1 班")
    }

    @Test func ordinaryCoursesKeepTheirOriginalSearchRules() {
        let student = SearchableCourse(id: "s", title: "数据结构", teacher: "任课教师待定",
                                       room: "B · 205", weekday: 1, startPeriod: 3, endPeriod: 4, weeks: [])
        #expect(CourseSearch.search([student], query: "待定", totalWeeks: 18).isEmpty)
        #expect(CourseSearch.search([student], query: "CS-401", totalWeeks: 18).isEmpty)
        let hits = CourseSearch.search([student], query: "b205", totalWeeks: 18)
        #expect(hits.first?.id == student.id)
        #expect(hits.first?.teaching == nil)
    }
}
