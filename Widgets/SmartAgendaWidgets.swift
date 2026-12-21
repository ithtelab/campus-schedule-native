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

    @Parameter(title: "课表身份", default: .current)
    var timetableRole: WidgetRoleChoice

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
    var fixedRole: ScheduleRole? = nil
    var displayRole: ScheduleRole? = nil
    var teachingClock: WidgetTeachingClock? = nil
    var unavailable = false
}

struct SmartAgendaProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SmartAgendaEntry {
        SmartAgendaEntry(date: Date(), selection: .init(primary: nil, secondary: nil, overdueCount: 0))
    }

    func snapshot(for configuration: SmartAgendaConfiguration, in context: Context) async -> SmartAgendaEntry {
        let now = Date()
        let role = configuration.timetableRole.role
        let payload = SystemSnapshot.readPayload(role: role)
        let options = resolveOptions(configuration, lockScreen: context.family.isInkAccessory)
        return entry(at: now, payload: payload, role: role, options: options)
    }

    func timeline(for configuration: SmartAgendaConfiguration, in context: Context) async -> Timeline<SmartAgendaEntry> {
        let now = Date()
        let role = configuration.timetableRole.role
        let payload = SystemSnapshot.readPayload(role: role)
        let options = resolveOptions(configuration, lockScreen: context.family.isInkAccessory)
        guard let payload else {
            return Timeline(entries: [entry(at: now, payload: nil, role: role, options: options)],
                            policy: .after(now.addingTimeInterval(900)))
        }
        let dates = SmartAgenda.switchDates(
            courses: payload.courses, exams: payload.exams,
            tasks: payload.tasks, milestones: payload.milestones,
            now: now, leadMinutes: payload.reminderLeadMinutes ?? 10,
            options: options, limit: 20)
        // 每次求值都用同一个配置与快照，保证切换点之间状态连续。
        let entries = dates.map { entry(at: $0, payload: payload, role: role, options: options) }
        return Timeline(entries: entries, policy: .atEnd)
    }

    private func resolveOptions(_ configuration: SmartAgendaConfiguration, lockScreen: Bool) -> SmartAgendaOptions {
        let defaults = SmartAgendaOptions.defaults(forLockScreen: lockScreen)
        return SmartAgendaOptions(
            allowTasks: configuration.allowTasks ?? defaults.allowTasks,
            allowMilestones: configuration.allowMilestones ?? defaults.allowMilestones,
            milestoneID: configuration.milestone?.id)
    }

    private func entry(at date: Date, payload: SystemSnapshot.Payload?, role: ScheduleRole?,
                       options: SmartAgendaOptions) -> SmartAgendaEntry {
        let presentation = payload?.agendaPresentation(at: date, options: options)
        let selection = presentation?.selection
            ?? SmartAgendaSelection(primary: nil, secondary: nil, overdueCount: 0)
        return SmartAgendaEntry(date: date, selection: selection,
                                appearance: payload?.appearance ?? SystemSnapshot.readAppearance() ?? .init(),
                                fixedRole: role, displayRole: payload?.role,
                                teachingClock: presentation?.clock, unavailable: payload == nil)
    }
}

private struct SmartAgendaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SmartAgendaEntry

    var body: some View {
        if let role = entry.fixedRole, entry.unavailable {
            WidgetRoleEmpty(role: role, appearance: entry.appearance)
        } else {
            SmartAgendaWidgetContent(family: family, selection: entry.selection,
                                     appearance: entry.appearance, fixedRole: entry.fixedRole,
                                     displayRole: entry.displayRole, teachingClock: entry.teachingClock)
        }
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
        .description("可固定课表身份，根据时间展示考试、课程、待办或纪念日。")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
