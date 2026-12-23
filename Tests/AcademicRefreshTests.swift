import Foundation
import Testing
@testable import ScheduleCore

struct AcademicRefreshTests {
    @Test func reviewQueueShowsTheNextAffectedLessonFirstIncludingWithdrawals() throws {
        let calendar = ScheduleRules.calendar
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 7)))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 9, hour: 10)))
        let periods = [ArchivedPeriod(index: 1, start: "08:00", end: "08:45"),
                       ArchivedPeriod(index: 2, start: "10:00", end: "10:45")]
        let past = ParsedCourse(title: "已过", weekday: 2, startPeriod: 1, endPeriod: 1, weeks: [1])
        let nextMonday = ParsedCourse(title: "下周", weekday: 0, startPeriod: 1, endPeriod: 1)
        let today = ParsedCourse(title: "高数", room: "A302", weekday: 2, startPeriod: 2, endPeriod: 2)
        let friday = ParsedCourse(title: "周五停开", weekday: 4, startPeriod: 1, endPeriod: 1, weeks: [1])
        var moved = today
        moved.room = "B205"
        let diff = AcademicRefreshDiff(baseline: [today, friday], latest: [moved, nextMonday, past])
        let changes = diff.reviewQueue(totalWeeks: 3, firstMonday: monday, periods: periods, now: now)
        let descriptions = changes.compactMap { $0.shortDescription(periods: periods) }
        #expect(changes.compactMap { ($0.after ?? $0.before)?.title } == ["高数", "周五停开", "下周", "已过"])
        #expect(descriptions.first == "周三 10:00 高数 · A302 → B205")
        #expect(descriptions.dropFirst().first?.hasPrefix("教务页未列出") == true)
        #expect(Set(changes) == Set(diff.changes(totalWeeks: 3)))
    }

    @Test func cosmeticRoomChangesRequireUnambiguousMatchingAndTheSameTasks() {
        let original = ParsedCourse(title: "数学", teacher: "林老师", room: "A302",
                                    weekday: 0, startPeriod: 1, endPeriod: 2, weeks: [1, 3])
        var spaced = original
        spaced.room = "a · 302"
        #expect(AcademicRefreshDiff(baseline: [original], latest: [spaced]).isEmpty)
        #expect(AcademicRefreshDiff(baseline: [original], latest: [spaced],
                                    baselineTags: [original: "t"], latestTags: [spaced: "t"]).isEmpty)
        for newTag in ["other", ""] {
            let diff = AcademicRefreshDiff(baseline: [original], latest: [spaced],
                                           baselineTags: [original: "t"], latestTags: [spaced: newTag])
            #expect(!diff.isEmpty)
        }
        #expect(!AcademicRefreshDiff(baseline: [original], latest: [spaced], baselineTags: [original: "t"]).isEmpty)
        var missing = spaced
        missing.room = "待定"
        #expect(!AcademicRefreshDiff(baseline: [original], latest: [missing]).isEmpty)
        var another = spaced
        another.room = "A 302"
        #expect(!AcademicRefreshDiff(baseline: [original, another], latest: [spaced, another]).isEmpty)
        var changed = spaced
        changed.teacher = "陈老师"
        #expect(!AcademicRefreshDiff(baseline: [original], latest: [changed]).isEmpty)
        changed = spaced
        changed.weeks = [1, 2, 3]
        #expect(!AcademicRefreshDiff(baseline: [original], latest: [changed]).isEmpty)
    }

    @Test func scopeRejectsInsecureAndDifferentOrigins() throws {
        let entrance = try #require(URL(string: "https://jw.example.edu/login"))
        let page = try #require(URL(string: "https://jw.example.edu/portal/table?term=2026#current"))
        let scope = try #require(AcademicRefreshScope(entrance: entrance, page: page))
        #expect(scope.page.fragment == nil)
        #expect(scope.page.query == "term=2026")

        for address in ["http://jw.example.edu/table", "https://login.example.edu/table",
                        "https://jw.example.edu:8443/table", "https://user@jw.example.edu/table"] {
            let untrusted = try #require(URL(string: address))
            #expect(AcademicRefreshScope(entrance: entrance, page: untrusted) == nil)
        }
    }

    @Test func filtersCookiesBeforeReplay() throws {
        let address = try #require(URL(string: "https://jw.example.edu/portal/table"))
        let scope = try #require(AcademicRefreshScope(entrance: address, page: address))
        let now = Date(timeIntervalSince1970: 1000)
        func cookie(_ domain: String, path: String = "/portal", name: String = "session",
                    value: String = "session-token", expires: Date? = nil) -> AcademicRefreshCookie {
            .init(name: name, value: value, domain: domain, path: path, expires: expires)
        }

        #expect(cookie("jw.example.edu").isUsable(in: scope, now: now))
        #expect(cookie(".example.edu", path: "/").isUsable(in: scope, now: now))
        #expect(!cookie("example.edu").isUsable(in: scope, now: now))
        #expect(!cookie("login.example.edu").isUsable(in: scope, now: now))
        #expect(!cookie("jw.example.edu", path: "/port").isUsable(in: scope, now: now))
        #expect(!cookie("jw.example.edu", expires: now).isUsable(in: scope, now: now))
        #expect(!cookie("jw.example.edu", name: "extra=cookie").isUsable(in: scope, now: now))
        #expect(!cookie("jw.example.edu", value: "x; other=secret").isUsable(in: scope, now: now))
    }

    @Test func legacyHTTPAllowsOnlyQITAndNeverSendsSecureCookies() throws {
        let entrance = try #require(URL(string: "http://jw.qit.edu.cn/jwglxt/xtgl/login_slogin.html"))
        let page = try #require(URL(string: "http://jw.qit.edu.cn/jwglxt/kbcx/table.html"))
        let scope = try #require(AcademicRefreshScope(entrance: entrance, page: page))
        #expect(scope.usesHTTP)

        var cookie = AcademicRefreshCookie(name: "JSESSIONID", value: "sample", domain: "jw.qit.edu.cn",
                                            path: "/jwglxt", expires: nil, secure: false)
        let now = Date()
        #expect(cookie.isUsable(in: scope, now: now))
        cookie.secure = true
        #expect(!cookie.isUsable(in: scope, now: now))
        cookie.secure = nil
        #expect(!cookie.isUsable(in: scope, now: now))

        for address in ["http://jw.qit.edu.cn:8080/table", "http://other.qit.edu.cn/table",
                        "http://jw.qit.edu.cn.example.edu/table", "https://jw.qit.edu.cn/table"] {
            let other = try #require(URL(string: address))
            #expect(AcademicRefreshScope(entrance: entrance, page: other) == nil)
            #expect(AcademicRefreshScope(entrance: other, page: other)?.usesHTTP != true)
        }
    }

    @Test func comparesScheduleWithoutGuessingMovesOrCancellations() {
        let math = ParsedCourse(title: "数学", room: "302", weekday: 1, startPeriod: 3, endPeriod: 4, weeks: [1, 2])
        let english = ParsedCourse(title: "英语", weekday: 2, startPeriod: 1, endPeriod: 2)
        var moved = math
        moved.weekday = 3
        moved.room = "205"

        #expect(AcademicRefreshDiff(baseline: [math, english], latest: [english, math]).isEmpty)
        let change = AcademicRefreshDiff(baseline: [math, english], latest: [english, moved])
        #expect(change.appeared == [moved])
        #expect(change.missing == [math])
        #expect(change.changes(totalWeeks: 20) == [AcademicRefreshChange(before: math, after: moved)])
    }

    @Test func pairsAnUnchangedSlotBeforeConsideringSameNameMoves() {
        let first = ParsedCourse(title: "实验", room: "302", weekday: 0, startPeriod: 1, endPeriod: 2)
        let second = ParsedCourse(title: "实验", room: "503", weekday: 2, startPeriod: 5, endPeriod: 6)
        var firstWithNewRoom = first
        firstWithNewRoom.room = "404"
        var secondMoved = second
        secondMoved.weekday = 3
        let changes = AcademicRefreshDiff(baseline: [first, second], latest: [firstWithNewRoom, secondMoved])
            .changes(totalWeeks: 20)
        #expect(changes == [AcademicRefreshChange(before: first, after: firstWithNewRoom),
                            AcademicRefreshChange(before: second, after: secondMoved)])
    }

    @Test func keepsAmbiguousSameNameMovesSeparate() {
        let first = ParsedCourse(title: "实验", weekday: 0, startPeriod: 1, endPeriod: 2)
        let second = ParsedCourse(title: "实验", weekday: 1, startPeriod: 1, endPeriod: 2)
        let moved = ParsedCourse(title: "实验", weekday: 2, startPeriod: 1, endPeriod: 2)
        let changes = AcademicRefreshDiff(baseline: [first, second], latest: [moved]).changes(totalWeeks: 20)
        #expect(changes.count == 3)
        #expect(changes.allSatisfy { $0.before == nil || $0.after == nil })
    }

    @Test func rejectsAReplacementPageWithoutAnyPreviouslySeenCourse() {
        let math = ParsedCourse(title: "数学", weekday: 0, startPeriod: 1, endPeriod: 2)
        let biology = ParsedCourse(title: "生物", weekday: 1, startPeriod: 3, endPeriod: 4)
        var mathMoved = math
        mathMoved.weekday = 4
        #expect(AcademicRefreshDiff.hasContinuity(baseline: [math], latest: [mathMoved, biology]))
        #expect(!AcademicRefreshDiff.hasContinuity(baseline: [math], latest: [biology]))
    }
}
