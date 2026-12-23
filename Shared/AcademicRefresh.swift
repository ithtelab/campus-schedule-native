import Foundation

/// A reusable session can read only the selected origin, with one legacy HTTP exception.
struct AcademicRefreshScope: Codable, Equatable, Sendable {
    private static let legacyHTTPHost = "jw.qit.edu.cn"
    let entrance: URL
    let page: URL

    init?(entrance: URL, page: URL) {
        guard let scheme = entrance.scheme?.lowercased(), scheme == page.scheme?.lowercased(),
              let host = entrance.host?.lowercased(), !host.isEmpty, host == page.host?.lowercased(),
              entrance.user == nil, entrance.password == nil, page.user == nil, page.password == nil,
              var components = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return nil }
        switch scheme {
        case "https":
            guard (entrance.port ?? 443) == (page.port ?? 443) else { return nil }
        case "http":
            guard host == Self.legacyHTTPHost, (entrance.port ?? 80) == 80, (page.port ?? 80) == 80 else { return nil }
        default:
            return nil
        }
        components.fragment = nil
        guard let cleanPage = components.url else { return nil }
        self.entrance = entrance
        self.page = cleanPage
    }

    var usesHTTP: Bool { page.scheme?.lowercased() == "http" }

    var cookiePath: String {
        let path = URLComponents(url: page, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        return path.isEmpty ? "/" : path
    }
}

struct AcademicRefreshCookie: Codable, Equatable, Sendable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let expires: Date?
    var secure: Bool? = nil

    func isUsable(in scope: AcademicRefreshScope, now: Date) -> Bool {
        guard !scope.usesHTTP || secure == false,
              expires.map({ $0 > now }) ?? true, !name.isEmpty, path.hasPrefix("/"),
              name.utf8.allSatisfy({ $0 >= 33 && $0 <= 126 && !Self.nameSeparators.contains($0) }),
              value.utf8.allSatisfy({ $0 >= 33 && $0 <= 126 && $0 != 59 }),
              let host = scope.page.host?.lowercased() else { return false }
        let lowerDomain = domain.lowercased()
        let domainName = lowerDomain.hasPrefix(".") ? String(lowerDomain.dropFirst()) : lowerDomain
        guard !domainName.isEmpty, host == domainName || (lowerDomain.hasPrefix(".") && host.hasSuffix("." + domainName)) else {
            return false
        }
        let requestPath = scope.cookiePath
        return requestPath == path || requestPath.hasPrefix(path.hasSuffix("/") ? path : path + "/")
    }

    private static let nameSeparators = Set("()<>@,;:\\\"/[]?={}".utf8)
}

struct AcademicRefreshChange: Hashable, Identifiable, Codable, Sendable {
    let before: ParsedCourse?
    let after: ParsedCourse?

    var id: Self { self }
}

struct AcademicRefreshDiff: Equatable, Sendable {
    let appeared: [ParsedCourse]
    let missing: [ParsedCourse]

    init(baseline: Set<ParsedCourse>, latest: Set<ParsedCourse>,
         baselineTags: [ParsedCourse: String]? = nil, latestTags: [ParsedCourse: String]? = nil) {
        let additions = latest.subtracting(baseline)
        let removals = baseline.subtracting(latest)
        // 只在整张表能完全一一对应、任务归属也未变时忽略排版差异。
        // 若还有真正调课，保留两侧原始行供局部核对、回滚和自动更新授权校验。
        if !removals.isEmpty, additions.count == removals.count,
           Self.onlyRoomSpellingChanged(baseline, latest, oldTags: baselineTags, newTags: latestTags) {
            appeared = []
            missing = []
        } else {
            appeared = additions.sorted(by: Self.earlier)
            missing = removals.sorted(by: Self.earlier)
        }
    }

    private static func onlyRoomSpellingChanged(_ before: Set<ParsedCourse>, _ after: Set<ParsedCourse>,
                                                oldTags: [ParsedCourse: String]?, newTags: [ParsedCourse: String]?) -> Bool {
        func key(_ row: ParsedCourse) -> ParsedCourse {
            var copy = row
            copy.room = ScheduleRules.roomComparisonKey(row.room) ?? row.room
            return copy
        }
        let old = Dictionary(grouping: before, by: key)
        let new = Dictionary(grouping: after, by: key)
        guard old.count == before.count, new.count == after.count else { return false }
        return old.allSatisfy { pair in
            guard let a = pair.value.first, let b = new[pair.key]?.first else { return false }
            if a == b { return true }
            guard ScheduleRules.needsMove(from: a.room, to: b.room) == false else { return false }
            if oldTags == nil && newTags == nil { return true }
            guard let tag = oldTags?[a], !tag.isEmpty else { return false }
            return newTags?[b] == tag
        }
    }

    var isEmpty: Bool { appeared.isEmpty && missing.isEmpty }

    /// Only pair a replacement if the match is unique in both directions.
    func changes(totalWeeks: Int) -> [AcademicRefreshChange] {
        var removed = missing
        var added = appeared
        var changes: [AcademicRefreshChange] = []
        func pair(_ matches: (ParsedCourse, ParsedCourse) -> Bool) {
            for before in removed {
                let candidates = added.filter { matches(before, $0) }
                guard candidates.count == 1, let after = candidates.first,
                      removed.filter({ matches($0, after) }).count == 1 else { continue }
                changes.append(AcademicRefreshChange(before: before, after: after))
            }
            let pairedBefore = Set(changes.compactMap(\.before))
            let pairedAfter = Set(changes.compactMap(\.after))
            removed.removeAll { pairedBefore.contains($0) }
            added.removeAll { pairedAfter.contains($0) }
        }
        pair { ImportPlanner.sameIdentity($0, $1, totalWeeks: totalWeeks) }
        pair { $0.title == $1.title }
        return changes + added.map { AcademicRefreshChange(before: nil, after: $0) }
            + removed.map { AcademicRefreshChange(before: $0, after: nil) }
    }

    static func hasContinuity(baseline: Set<ParsedCourse>, latest: Set<ParsedCourse>) -> Bool {
        !Set(baseline.map(\.title)).isDisjoint(with: latest.map(\.title))
    }

    /// A school may rename the only subject. Verifying the same task in the
    /// same account and term permits a comparison, never an automatic rename.
    static func hasContinuity(baseline: Set<ParsedCourse>, latest: Set<ParsedCourse>,
                              previous: AcademicVerifiedSource?, incoming: AcademicVerifiedSource?) -> Bool {
        guard let previous else { return hasContinuity(baseline: baseline, latest: latest) }
        guard let incoming, previous.sameAccountAndTerm(as: incoming) else { return false }
        if hasContinuity(baseline: baseline, latest: latest) { return true }
        guard Set(previous.tasks.keys) == baseline, Set(incoming.tasks.keys) == latest else { return false }
        return !Set(previous.tasks.values.filter { !$0.isEmpty }).isDisjoint(with: incoming.tasks.values)
    }

    /// Replacing part of a recurring course with a second row can otherwise
    /// appear as a harmless addition and hide the original row's dependents.
    func affectedByReshaping(_ selection: [AcademicRefreshChange], totalWeeks: Int) -> Bool {
        guard !appeared.isEmpty, !missing.isEmpty, totalWeeks > 0 else { return false }
        let all = Set(1...totalWeeks)
        func intersects(_ a: ParsedCourse, _ b: ParsedCourse) -> Bool {
            guard a.weekday == b.weekday, a.startPeriod == b.startPeriod, a.endPeriod == b.endPeriod,
                  a.title == b.title, a.teacher == b.teacher else { return false }
            return !(a.weeks.isEmpty ? all : a.weeks).isDisjoint(with: b.weeks.isEmpty ? all : b.weeks)
        }
        let selected = Set(selection.flatMap { [$0.before, $0.after].compactMap { $0 } })
        func touched(_ rows: [ParsedCourse], _ other: [ParsedCourse]) -> Bool {
            rows.contains { row in
                let matches = other.filter { intersects(row, $0) }
                return matches.count > 1 && (selected.contains(row) || !selected.isDisjoint(with: matches))
            }
        }
        return touched(missing, appeared) || touched(appeared, missing)
    }

    private static func earlier(_ lhs: ParsedCourse, _ rhs: ParsedCourse) -> Bool {
        let lhsSlot = (lhs.weekday, lhs.startPeriod, lhs.endPeriod)
        let rhsSlot = (rhs.weekday, rhs.startPeriod, rhs.endPeriod)
        if lhsSlot != rhsSlot { return lhsSlot < rhsSlot }
        let lhsFields = (lhs.title, lhs.teacher, lhs.room)
        let rhsFields = (rhs.title, rhs.teacher, rhs.room)
        if lhsFields != rhsFields { return lhsFields < rhsFields }
        return lhs.weeks.sorted().lexicographicallyPrecedes(rhs.weeks.sorted())
    }
}
