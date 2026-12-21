import SwiftUI
import WidgetKit
import AppIntents

private struct ExamEntry: TimelineEntry {
    let date: Date
    var session: ExamSession? = nil
    var appearance = AppearancePreferences()
    var role: ScheduleRole? = nil
    var termID: String? = nil
}

private struct ExamProvider: TimelineProvider {
    func placeholder(in context: Context) -> ExamEntry { .init(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (ExamEntry) -> Void) {
        completion(entry(at: Date(), payload: SystemSnapshot.readPayload()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ExamEntry>) -> Void) {
        completion(Timeline(entries: entries(from: Date(), payload: SystemSnapshot.readPayload()), policy: .atEnd))
    }

    func entries(from now: Date, payload: SystemSnapshot.Payload?) -> [ExamEntry] {
        let calendar = ScheduleRules.calendar
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        let horizon = calendar.date(byAdding: .day, value: 1, to: midnight) ?? midnight
        // 提前排入考前一小时、开考、交卷和次日边界，午夜无需依赖准点联网或重载。
        let examDates = (payload?.exams ?? []).flatMap {
            [$0.start.addingTimeInterval(-SmartAgenda.examLead), $0.start, $0.end]
        }
        let dates = Set([now, midnight, horizon] + examDates.filter { $0 > now && $0 < horizon }).sorted().prefix(24)
        return dates.map { entry(at: $0, payload: payload) }
    }

    func entry(at date: Date, payload: SystemSnapshot.Payload?) -> ExamEntry {
        ExamEntry(date: date, session: ExamPlan.nextSession(payload?.exams ?? [], now: date),
                  appearance: payload?.appearance ?? .init(), role: payload?.role, termID: payload?.termID)
    }
}

struct UpcomingExamWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpcomingExamWidget", provider: ExamProvider()) {
            ExamWidgetView(entry: $0)
        }
        .configurationDisplayName("最近考试")
        .description("跟随当前身份，查看最近一场考试的时间、考场与座位。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

private struct ExamWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ExamEntry

    var body: some View {
        ExamWidgetContent(family: family, session: entry.session, date: entry.date,
                          appearance: entry.appearance, role: entry.role, termID: entry.termID)
    }
}

// MARK: - 可固定身份的课表与考试

enum WidgetRoleChoice: String, AppEnum {
    case current, student, teacher

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "课表身份" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.current: "跟随当前身份", .student: "我上课", .teacher: "我授课"]
    }

    var role: ScheduleRole? {
        switch self {
        case .current: nil
        case .student: .student
        case .teacher: .teacher
        }
    }
}

enum WidgetRoleContent: String, AppEnum {
    case courses, exams

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "显示内容" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.courses: "当前与下一节课", .exams: "最近考试"]
    }
}

struct RoleTimetableConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "指定身份课表" }
    static var description: IntentDescription { IntentDescription("为这个小组件单独选择课表身份和显示内容。") }

    @Parameter(title: "课表身份", default: .current) var timetableRole: WidgetRoleChoice
    @Parameter(title: "显示内容", default: .courses) var content: WidgetRoleContent
}

private enum RoleTimetableEntry: TimelineEntry {
    case schedule(ScheduleEntry, ScheduleRole?)
    case exam(ExamEntry)
    case unavailable(Date, ScheduleRole, AppearancePreferences)

    var date: Date {
        switch self {
        case .schedule(let entry, _): entry.date
        case .exam(let entry): entry.date
        case .unavailable(let date, _, _): date
        }
    }
}

private struct RoleTimetableProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> RoleTimetableEntry {
        .schedule(ScheduleEntry(date: Date(), courses: []), nil)
    }

    func snapshot(for configuration: RoleTimetableConfiguration, in context: Context) async -> RoleTimetableEntry {
        let role = configuration.timetableRole.role
        let payload = SystemSnapshot.readPayload(role: role)
        let now = Date()
        if let role, payload == nil { return .unavailable(now, role, SystemSnapshot.readAppearance() ?? .init()) }
        switch configuration.content {
        case .courses: return .schedule(ScheduleProvider().entry(at: now, payload: payload), role)
        case .exams: return .exam(ExamProvider().entry(at: now, payload: payload))
        }
    }

    func timeline(for configuration: RoleTimetableConfiguration, in context: Context) async -> Timeline<RoleTimetableEntry> {
        // 一次读取，一份身份。不可用时只展示入口，不能用另一份课表兜底。
        let role = configuration.timetableRole.role
        let payload = SystemSnapshot.readPayload(role: role)
        let now = Date()
        if let role, payload == nil {
            return Timeline(entries: [.unavailable(now, role, SystemSnapshot.readAppearance() ?? .init())],
                            policy: .after(now.addingTimeInterval(900)))
        }
        switch configuration.content {
        case .courses:
            let provider = ScheduleProvider()
            let entries = provider.entries(from: now, payload: payload).map { RoleTimetableEntry.schedule($0, role) }
            return Timeline(entries: entries, policy: provider.policy(from: now, hasSnapshot: payload != nil))
        case .exams:
            let entries = ExamProvider().entries(from: now, payload: payload).map(RoleTimetableEntry.exam)
            return Timeline(entries: entries, policy: .atEnd)
        }
    }
}

struct WidgetRoleEmpty: View {
    @Environment(\.widgetFamily) private var family
    let role: ScheduleRole
    let appearance: AppearancePreferences
    var body: some View {
        let story = InkWidgetStory(status: role.title, headline: "课表暂不可用",
                                   detail: "轻点查看课表设置", scene: .empty)
        Group {
            switch family {
            case .accessoryInline:
                Text("\(role.title) · \(story.headline)")
            case .accessoryCircular:
                Image(systemName: "calendar.badge.plus")
                    .font(.headline).accessibilityLabel(story.voice)
            case .accessoryRectangular:
                InkWidgetLockRow(story: story, appearance: appearance)
            default:
                InkWidgetDesktop(small: family == .systemSmall, story: story, appearance: appearance)
            }
        }
        .inkWidgetContrast(family: family)
        .containerBackground(for: .widget) { InkWidgetBackground(family: family) }
        .widgetURL(WidgetRoleSnapshot.timetableURL(for: role))
    }
}

private struct RoleTimetableView: View {
    let entry: RoleTimetableEntry

    var body: some View {
        switch entry {
        case .schedule(let schedule, let role):
            ScheduleWidgetView(entry: schedule, fixedRole: role)
        case .exam(let exam):
            ExamWidgetView(entry: exam)
        case .unavailable(_, let role, let appearance):
            WidgetRoleEmpty(role: role, appearance: appearance)
        }
    }
}

/// 旧版两个静态组件继续跟随 App，已摆放的组件无需重新添加。
struct RoleTimetableWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "RoleTimetableWidget", intent: RoleTimetableConfiguration.self,
                               provider: RoleTimetableProvider()) { entry in
            RoleTimetableView(entry: entry)
        }
        .configurationDisplayName("指定身份课表")
        .description("查看课程或考试。可固定「我上课」「我授课」，也可跟随当前身份。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryInline, .accessoryRectangular, .accessoryCircular])
    }
}
