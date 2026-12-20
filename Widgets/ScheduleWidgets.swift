import SwiftUI
import WidgetKit
@preconcurrency import ActivityKit
import AppIntents

struct ScheduleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScheduleEntry { .init(date: Date(), courses: []) }
    func getSnapshot(in context: Context, completion: @escaping (ScheduleEntry) -> Void) {
        let payload = SystemSnapshot.readPayload()
        completion(.init(date: Date(), courses: payload?.courses ?? [],
                         leadMinutes: payload?.reminderLeadMinutes ?? 10, interaction: CampusWidgetInteractionStore.read(),
                         termID: payload?.termID, appearance: payload?.appearance ?? .init(),
                         hasSavedCourses: payload?.hasSavedCourses))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ScheduleEntry>) -> Void) {
        let payload = SystemSnapshot.readPayload()
        let courses = payload?.courses ?? []
        let lead = payload?.reminderLeadMinutes ?? 10
        let interaction = CampusWidgetInteractionStore.read()
        let now = Date()
        let entries = WidgetTimelinePlan.dates(courses: courses, now: now, leadMinutes: lead).map {
            ScheduleEntry(date: $0, courses: courses, leadMinutes: lead, interaction: interaction,
                          termID: payload?.termID, appearance: payload?.appearance ?? .init(),
                          hasSavedCourses: payload?.hasSavedCourses)
        }
        let refreshInterval: TimeInterval = payload == nil ? 900 : 3600 * 12
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(refreshInterval))))
    }
}
struct ScheduleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ScheduleEntry
    var body: some View {
        ScheduleWidgetContent(family: family, entry: entry)
            .containerBackground(for: .widget) {
                InkWidgetBackground(family: family, featured: entry.inkHighlightsChange)
            }
            .widgetURL(CourseDeepLink.url(courseID: displayedCourse?.courseID,
                                         termID: displayedCourse?.termID ?? entry.termID,
                                         occurrenceID: displayedCourse?.id))
    }

    private var displayedCourse: CourseOccurrence? { ScheduleRules.next(in: entry.courses, now: entry.date) }
}
struct TimetableWidget: Widget {
    let kind = "TimetableWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ScheduleProvider()) { ScheduleWidgetView(entry: $0) }
            .configurationDisplayName("当前与下一节课")
            .description("查看上课时间和地点")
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
        TimetableWidget(); SmartAgendaWidget(); MilestoneWidget(); UpcomingExamWidget(); CourseLiveWidget()
    }
}
