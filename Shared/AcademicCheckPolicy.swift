import Foundation

enum AcademicCheckMode: String, Codable, CaseIterable, Sendable {
    case importOnly, review, classrooms
}

enum AcademicCheckPolicy {
    /// Never extend an old or unrecognized consent to a longer session.
    static func retentionDays(requested: Int, usesHTTP: Bool) -> Int {
        guard !usesHTTP, requested == 30 || requested == 90 else { return 7 }
        return requested
    }

    /// A due date is an opportunity for a check, not a promise that iOS will wake the app.
    /// An earlier expiry schedules local cleanup instead of another network request.
    static func nextAttempt(checkedAt: Date, attemptedAt: Date, failures: Int, expires: Date,
                            needsLogin: Bool, now: Date) -> Date? {
        guard !needsLogin, now < expires else { return nil }
        // A clock correction must not postpone all checks until a future timestamp.
        guard checkedAt <= now, attemptedAt <= now else { return now }
        let delay: TimeInterval
        let base: Date
        if failures > 0 || attemptedAt > checkedAt {
            // An interrupted fetch may have written its start but no failure count.
            base = max(checkedAt, attemptedAt)
            switch failures {
            case ...1: delay = 15 * 60
            case 2: delay = 60 * 60
            case 3: delay = 3 * 60 * 60
            default: delay = 6 * 60 * 60
            }
        } else {
            base = checkedAt
            delay = 6 * 60 * 60
        }
        return min(expires, base.addingTimeInterval(delay))
    }

    /// Count actual lessons, not rows. A room change can split a row without
    /// dropping any lesson. New courses must not hide loss of existing ones.
    static func suspiciousDrop(previous: Set<ParsedCourse>, next: Set<ParsedCourse>, totalWeeks: Int) -> Bool {
        guard (1...53).contains(totalWeeks), !previous.isEmpty, !next.isEmpty else { return true }
        struct Lesson: Hashable {
            let title: String
            let week: Int
        }
        let term = Set(1...totalWeeks)
        func counts(_ courses: Set<ParsedCourse>) -> [Lesson: Int]? {
            var result: [Lesson: Int] = [:]
            for course in courses {
                let name = course.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, (0...6).contains(course.weekday), course.startPeriod > 0,
                      course.endPeriod >= course.startPeriod, course.weeks.isSubset(of: term) else { return nil }
                for week in course.weeks.isEmpty ? term : course.weeks {
                    result[Lesson(title: name, week: week), default: 0] += 1
                }
            }
            return result
        }
        guard let old = counts(previous), let new = counts(next) else { return true }
        // Retaining one long-running class should not hide a missing table of
        // shorter labs. Count distinct names so merging split rows is harmless.
        let oldTitles = Set(old.keys.map(\.title))
        let newTitles = Set(new.keys.map(\.title))
        if oldTitles.count >= 3, oldTitles.subtracting(newTitles).count * 2 >= oldTitles.count { return true }
        let missing = old.reduce(0) { count, pair in
            count + max(0, pair.value - new[pair.key, default: 0])
        }
        return missing * 3 >= old.values.reduce(0, +)
    }

    /// Look for structural login markers only. Never extract or retain form values.
    static func looksLikeLogin(_ html: String) -> Bool {
        // A site can include inactive login examples or templates on its schedule page.
        let inactive = #"<!--.*?(?:-->|\z)|<(script|style|template)\b[^>]*>.*?(?:</\1\s*>|\z)"#
        let password = #"<input(?=\s)[^<>]*\stype\s*=\s*(?:"password"|'password'|password(?=[\s/>]))"#
        let loginForm = #"<form(?=\s)[^<>]*\s(?:id|name|action)\s*=\s*["']?(?:[^\s"'<>]*/)?(?:cas[-_]?)?(?:login|sign[-_]?in)(?:[-_]?form|[-_]slogin)?(?=[\s/?"'#.>])"#
        let pattern = "(?is)" + inactive + "|(?<login>" + password + "|" + loginForm + ")"
        guard let scanner = try? NSRegularExpression(pattern: pattern) else { return true }
        let all = NSRange(html.startIndex..., in: html)
        for marker in scanner.matches(in: html, range: all) {
            if marker.range(withName: "login").location != NSNotFound { return true }
        }
        return false
    }
}
