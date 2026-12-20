import Foundation

enum CampusSchedulePhase: String, Sendable {
    case freeReading, preparing, moving, inClass, betweenClasses, finished
}

struct CampusScheduleContext: Equatable, Sendable {
    var phase: CampusSchedulePhase
    var occurrenceID: String?
    var room: String?

    var stableState: CampusCharacterState {
        switch phase {
        case .freeReading, .inClass: .seatedReading
        case .preparing: .standingReading
        case .moving: .standingEmpty
        case .betweenClasses, .finished: .seatedEmpty
        }
    }
    var response: CampusCharacterAction {
        switch phase {
        case .freeReading, .inClass: .turnPage
        case .preparing: .prepareCourse
        case .moving: .walk
        case .betweenClasses: .rest
        case .finished: .stretch
        }
    }
    var interactionTitle: String {
        switch phase {
        case .freeReading: "翻一页"
        case .preparing: "准备上课"
        case .moving: "准备换教室"
        case .inClass: "翻一页"
        case .betweenClasses: "歇一歇"
        case .finished: "放松一下"
        }
    }

    static func make(items: [CourseOccurrence], now: Date, leadMinutes: Int) -> Self {
        let calendar = ScheduleRules.calendar
        let today = items.filter { $0.start < $0.end && calendar.isDate($0.start, inSameDayAs: now) }
            .sorted(by: ScheduleRules.chronological)
        if let active = today.first(where: { $0.start <= now && $0.end > now }) {
            return .init(phase: .inClass, occurrenceID: active.id, room: active.room)
        }
        // 有重叠课时，最后开始的课不一定最后结束。转场以刚结束的教室为准。
        let previous = today.filter { $0.end <= now }.max { a, b in
            a.end == b.end ? ScheduleRules.chronological(b, a) : a.end < b.end
        }
        guard let next = today.first(where: { $0.start > now }) else {
            return .init(phase: today.isEmpty ? .freeReading : .finished, occurrenceID: previous?.id, room: previous?.room)
        }
        if now >= CourseLivePlan.earliestStart(for: next, lead: leadMinutes) {
            if let previous, ScheduleRules.needsMove(from: previous.room, to: next.room) == true {
                return .init(phase: .moving, occurrenceID: next.id, room: next.room)
            }
            return .init(phase: .preparing, occurrenceID: next.id, room: next.room)
        }
        return .init(phase: previous == nil ? .freeReading : .betweenClasses, occurrenceID: next.id, room: next.room)
    }
}
