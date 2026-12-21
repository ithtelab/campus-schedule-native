import Foundation
import Testing
@testable import ScheduleCore

struct AcademicCheckPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func next(success: TimeInterval, attempt: TimeInterval, failures: Int = 0,
                      expiry: TimeInterval = 90_000, needsLogin: Bool = false) -> Date? {
        AcademicCheckPolicy.nextAttempt(checkedAt: now.addingTimeInterval(success),
                                        attemptedAt: now.addingTimeInterval(attempt),
                                        failures: failures, expires: now.addingTimeInterval(expiry),
                                        needsLogin: needsLogin, now: now)
    }

    @Test func explicitDurationsAndLegacyConsent() {
        for days in [7, 30, 90] {
            #expect(AcademicCheckPolicy.retentionDays(requested: days, usesHTTP: false) == days)
            #expect(AcademicCheckPolicy.retentionDays(requested: days, usesHTTP: true) == 7)
        }
        for invalid in [-1, 0, 31, 91, Int.max] {
            #expect(AcademicCheckPolicy.retentionDays(requested: invalid, usesHTTP: false) == 7)
        }
    }

    @Test func modeValuesRoundTrip() throws {
        let modes = AcademicCheckMode.allCases
        #expect(modes == [.importOnly, .review, .classrooms])
        let data = try JSONEncoder().encode(modes)
        let restored = try JSONDecoder().decode([AcademicCheckMode].self, from: data)
        #expect(restored == modes)
    }

    @Test func successUsesCompletionRatherThanStart() throws {
        #expect(next(success: 0, attempt: -22) == now.addingTimeInterval(21_600))
        #expect(next(success: -21_600, attempt: -21_600) == now)
        let due = try #require(next(success: -30_000, attempt: -30_030))
        #expect(due < now)
    }

    @Test func failedRequestsFollowBoundedBackoff() {
        for (failures, delay) in [(1, 900), (2, 3_600), (3, 10_800), (4, 21_600), (Int.max, 21_600)] {
            #expect(next(success: -30_000, attempt: -45, failures: failures) == now.addingTimeInterval(Double(delay - 45)))
        }
        // The last attempt was interrupted before a result could be saved.
        #expect(next(success: -30_000, attempt: 0) == now.addingTimeInterval(900))
        #expect(next(success: -30_000, attempt: -900) == now)
    }

    @Test func loginAndExpiryStopNetworkRetries() {
        #expect(next(success: 0, attempt: 0, needsLogin: true) == nil)
        #expect(next(success: -100, attempt: 0, failures: 1, expiry: 0) == nil)
        #expect(next(success: 0, attempt: 0, expiry: -1) == nil)
        #expect(next(success: 0, attempt: 0, expiry: 120) == now.addingTimeInterval(120))
        #expect(next(success: -21_600, attempt: 0, failures: 2, expiry: 59) == now.addingTimeInterval(59))
    }

    @Test func backwardsClockDoesNotPostponeUntilOldTimestamp() {
        #expect(next(success: 3_600, attempt: 3_580) == now)
        #expect(next(success: -5_000, attempt: 60, failures: 1) == now)
        #expect(next(success: 3_600, attempt: 3_580, expiry: -1) == nil)
    }

    private func course(_ title: String = "数学", day: Int = 0, room: String = "A308",
                        weeks: Set<Int> = []) -> ParsedCourse {
        ParsedCourse(title: title, room: room, weekday: day, startPeriod: 1, endPeriod: 2, weeks: weeks)
    }

    private func suspicious(_ old: Set<ParsedCourse>, _ new: Set<ParsedCourse>, weeks: Int = 18) -> Bool {
        AcademicCheckPolicy.suspiciousDrop(previous: old, next: new, totalWeeks: weeks)
    }

    @Test func missingThirdIsSuspiciousEvenWhenNewLessonsHideTheDrop() {
        let old: Set<ParsedCourse> = [course(), course("物理"), course("艺术")]
        #expect(suspicious(old, [course(), course("物理")]))
        #expect(suspicious(old, [course(), course("物理"), course("英语")]))
        #expect(!suspicious(old, [course(), course("物理"), course("艺术", weeks: [2])]))
        #expect(suspicious([course()], [course(weeks: Set(1...12))]))
        #expect(!suspicious([course()], [course(weeks: Set(1...13))]))
    }

    @Test func distinctMeetingsOfOneCourseCountSeparately() {
        let old: Set<ParsedCourse> = [course(), course(day: 3)]
        #expect(suspicious(old, [course()]))
        #expect(!suspicious(old, [course(day: 2), course(day: 4)]))
    }

    @Test func oneYearlongCourseCannotHideMissingShortCourses() {
        let old: Set<ParsedCourse> = [course(), course("实验", weeks: [1]), course("实践", weeks: [2]),
                                      course("实训", weeks: [3])]
        #expect(suspicious(old, [course()]))
        #expect(!suspicious(old, [course(), course("实验", weeks: [1]), course("实践", weeks: [2])]))
    }

    @Test func splitRowsAndRoomChangesAreNotLosses() {
        let oneRoom = course()
        let split: Set<ParsedCourse> = [
            course(weeks: Set(1...18).subtracting([8])),
            course(room: "B205", weeks: [8])
        ]
        #expect(!suspicious([oneRoom], split))
        #expect(!suspicious(split, [oneRoom]))
        #expect(!suspicious([oneRoom], [course(day: 3, room: "C302")]))
    }

    @Test func malformedSchedulesCannotBeTrusted() {
        #expect(suspicious([], [course()]))
        #expect(suspicious([course()], []))
        #expect(suspicious([course()], [course("体育")]))
        #expect(suspicious([course()], [course(weeks: [1, 19])]))
        #expect(suspicious([course()], [course()], weeks: 0))
        #expect(suspicious([course()], [course()], weeks: Int.max))
        #expect(suspicious([course()], [course(day: 7)]))
        #expect(suspicious([course()], [course("  ")]))
    }

    @Test func loginDetectionLooksForFormStructure() {
        for page in [
            "<INPUT class='input' TYPE = 'PASSWORD' />", "<input\ntype=password>",
            #"<input type="password" autocomplete="current-password">"#,
            #"<form id="loginForm">"#, "<form action='/authserver/login?service=table'>",
            "<form method=post name=casLoginForm>", "<form action=/signin>",
            "<!-- old --> <script>init();</script><input type=password>"
        ] {
            #expect(AcademicCheckPolicy.looksLikeLogin(page))
        }
        for page in [
            "登录后可以查询课表", "<a href='/login'>登录</a>", "<form action='/logout'>",
            #"<input data-type="password" type="text">"#, "<input type='passwordHint'>",
            "<div class='loginForm'>", "<form name='loginHistory'>", "",
            "<!-- <input type=password> -->", "<template><form name=login></form></template>",
            "<script>const field = '<input type=password>';</script>"
        ] {
            #expect(!AcademicCheckPolicy.looksLikeLogin(page))
        }
    }
}
