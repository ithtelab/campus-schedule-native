import SwiftUI
import WidgetKit
import AppIntents

/// 智能课间的组件配置。
///
/// 桌面默认开启待办与纪念事件。锁屏仅显示课程和考试，其余由用户单独开启。
struct SmartAgendaConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "智能课间" }
    static var description: IntentDescription {
        IntentDescription("根据课表、考试、待办与纪念事件自动挑出现在最该看的一条。")
    }

    @Parameter(title: "显示待办")
    var allowTasks: Bool?

    @Parameter(title: "显示纪念事件")
    var allowMilestones: Bool?

    @Parameter(title: "纪念事件")
    var milestone: MilestoneEntity?
}

/// 一条主信息 + 至多一条不同类别的补充。
struct SmartAgendaEntry: TimelineEntry {
    var date: Date
    var selection: SmartAgendaSelection
    var appearance = AppearancePreferences()
}

struct SmartAgendaProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SmartAgendaEntry {
        SmartAgendaEntry(date: Date(), selection: .init(primary: nil, secondary: nil, overdueCount: 0))
    }

    func snapshot(for configuration: SmartAgendaConfiguration, in context: Context) async -> SmartAgendaEntry {
        let now = Date()
        let payload = SystemSnapshot.readPayload()
        let options = resolveOptions(configuration, lockScreen: context.family.isInkAccessory)
        return entry(at: now, payload: payload, options: options)
    }

    func timeline(for configuration: SmartAgendaConfiguration, in context: Context) async -> Timeline<SmartAgendaEntry> {
        let now = Date()
        let payload = SystemSnapshot.readPayload()
        let options = resolveOptions(configuration, lockScreen: context.family.isInkAccessory)
        let dates = SmartAgenda.switchDates(
            courses: payload?.courses ?? [], exams: payload?.exams ?? [],
            tasks: payload?.tasks ?? [], milestones: payload?.milestones ?? [],
            now: now, leadMinutes: payload?.reminderLeadMinutes ?? 10,
            options: options, limit: 20)
        // 每次求值都用同一个配置与快照，保证切换点之间状态连续。
        let entries = dates.map { entry(at: $0, payload: payload, options: options) }
        return Timeline(entries: entries, policy: .atEnd)
    }

    private func resolveOptions(_ configuration: SmartAgendaConfiguration, lockScreen: Bool) -> SmartAgendaOptions {
        let defaults = SmartAgendaOptions.defaults(forLockScreen: lockScreen)
        return SmartAgendaOptions(
            allowTasks: configuration.allowTasks ?? defaults.allowTasks,
            allowMilestones: configuration.allowMilestones ?? defaults.allowMilestones,
            milestoneID: configuration.milestone?.id)
    }

    private func entry(at date: Date, payload: SystemSnapshot.Payload?, options: SmartAgendaOptions) -> SmartAgendaEntry {
        let selection = SmartAgenda.select(
            courses: payload?.courses ?? [], exams: payload?.exams ?? [],
            tasks: payload?.tasks ?? [], milestones: payload?.milestones ?? [],
            now: date, leadMinutes: payload?.reminderLeadMinutes ?? 10,
            options: options, courseTermID: payload?.termID)
        return SmartAgendaEntry(date: date, selection: selection, appearance: payload?.appearance ?? .init())
    }
}

private struct SmartAgendaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SmartAgendaEntry

    var body: some View {
        SmartAgendaWidgetContent(family: family, selection: entry.selection, appearance: entry.appearance)
    }
}

struct SmartAgendaWidget: Widget {
    let kind = "SmartAgendaWidget"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SmartAgendaConfiguration.self,
                               provider: SmartAgendaProvider()) { entry in
            SmartAgendaWidgetView(entry: entry)
        }
        .configurationDisplayName("智能课间")
        .description("根据时间展示考试、课程、待办或纪念日。")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
