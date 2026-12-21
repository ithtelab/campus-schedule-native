import SwiftUI
import WidgetKit
@preconcurrency import ActivityKit
import AppIntents

struct ScheduleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScheduleEntry { .init(date: Date(), courses: []) }
    func getSnapshot(in context: Context, completion: @escaping (ScheduleEntry) -> Void) {
        completion(entry(at: Date(), payload: SystemSnapshot.readPayload()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ScheduleEntry>) -> Void) {
        let payload = SystemSnapshot.readPayload()
        let now = Date()
        completion(Timeline(entries: entries(from: now, payload: payload),
                            policy: policy(from: now, hasSnapshot: payload != nil)))
    }

    func entry(at date: Date, payload: SystemSnapshot.Payload?) -> ScheduleEntry {
        ScheduleEntry(date: date, courses: payload?.courses ?? [],
                      leadMinutes: payload?.reminderLeadMinutes ?? 10,
                      interaction: payload.flatMap { CampusWidgetInteractionStore.read(role: $0.role) },
                      termID: payload?.termID, appearance: payload?.appearance ?? .init(),
                      hasSavedCourses: payload?.hasSavedCourses, role: payload?.role)
    }

    func entries(from now: Date, payload: SystemSnapshot.Payload?) -> [ScheduleEntry] {
        let base = entry(at: now, payload: payload)
        return WidgetTimelinePlan.dates(courses: base.courses, now: now, leadMinutes: base.leadMinutes).map {
            var next = base
            next.date = $0
            return next
        }
    }

    func policy(from now: Date, hasSnapshot: Bool) -> TimelineReloadPolicy {
        .after(now.addingTimeInterval(hasSnapshot ? 3600 * 12 : 900))
    }
}
struct ScheduleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ScheduleEntry
    var fixedRole: ScheduleRole? = nil
    var body: some View {
        ScheduleWidgetContent(family: family, entry: entry)
            .containerBackground(for: .widget) {
                InkWidgetBackground(family: family, featured: entry.inkHighlightsChange)
            }
            .widgetURL(destination)
    }

    private var destination: URL? {
        let course = ScheduleRules.next(in: entry.courses, now: entry.date)
        if course == nil, let fixedRole { return WidgetRoleSnapshot.timetableURL(for: fixedRole) }
        return CourseDeepLink.url(courseID: course?.courseID, termID: course?.termID ?? entry.termID,
                                  occurrenceID: course?.id)
    }
}
struct TimetableWidget: Widget {
    let kind = "TimetableWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ScheduleProvider()) { ScheduleWidgetView(entry: $0) }
            .configurationDisplayName("当前与下一节课")
            .description("跟随当前身份，查看上课时间和地点。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular,
                                .accessoryRectangular, .accessoryInline])
    }
}
struct CourseLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CourseActivityAttributes.self) { context in
            let display = CourseLiveDisplay(attributes: context.attributes, state: context.state, stale: context.isStale)
            // 锁屏由系统决定明暗，灵动岛则始终使用深色底。
            CourseLiveCard(display: display)
                .privacySensitive()
                .widgetURL(CourseDeepLink.activityURL(courseID: context.attributes.courseID, termID: context.attributes.termID,
                                                      occurrenceID: context.attributes.occurrenceID))
        } dynamicIsland: { context in
            let display = CourseLiveDisplay(attributes: context.attributes, state: context.state, stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CourseIslandHeading(display: display).privacySensitive()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CourseLiveRelativeTime(display: display)
                        .font(.caption.weight(.semibold)).multilineTextAlignment(.trailing)
                        .frame(width: 84, alignment: .trailing).foregroundStyle(.white).privacySensitive()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    CourseIslandExpanded(display: display).privacySensitive()
                }
            } compactLeading: {
                CourseIslandMark(display: display).privacySensitive()
            } compactTrailing: {
                CourseIslandTrailing(display: display).privacySensitive()
            } minimal: {
                CourseIslandMark(display: display).privacySensitive()
            }
            .widgetURL(CourseDeepLink.activityURL(courseID: context.attributes.courseID, termID: context.attributes.termID,
                                                  occurrenceID: context.attributes.occurrenceID))
        }
    }

}
@main struct CampusWidgetBundle: WidgetBundle {
    var body: some Widget {
        TimetableWidget()
        SmartAgendaWidget()
        RoleTimetableWidget()
        MilestoneWidget()
        UpcomingExamWidget()
        CourseLiveWidget()
    }
}
