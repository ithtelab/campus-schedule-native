import SwiftUI
import WidgetKit
import AppIntents

/// 组件配置里可选的一个事件。
///
/// 用实体而不是裸标识符：长按配置时能直接看到事件名，而不是手输一个 UUID。
/// 候选从 App Group 快照里读，与 App 内的顺序保持一致。
struct MilestoneEntity: AppEntity, Identifiable, Codable, Hashable, Sendable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "纪念事件" }
    /// 计算属性而不是存储属性：`defaultQuery` 是协议要求的静态属性，
    /// 存成 `static var` 会成为非 Sendable 的全局可变状态，在 Swift 6 下编译不过。
    static var defaultQuery: MilestoneEntityQuery { MilestoneEntityQuery() }

    var id: String
    var title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: LocalizedStringResource(stringLiteral: title))
    }
}

struct MilestoneEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [MilestoneEntity] {
        let all = SystemSnapshot.readMilestones()
        return identifiers.compactMap { id in
            all.first { $0.id == id }.map { MilestoneEntity(id: $0.id, title: $0.title) }
        }
    }

    func suggestedEntities() async throws -> [MilestoneEntity] {
        let now = Date()
        return MilestoneCounter.sorted(SystemSnapshot.readMilestones(), now: now)
            .filter { !MilestoneCounter.read($0, now: now).isHidden(expiry: $0.expiry) }
            .map { MilestoneEntity(id: $0.id, title: $0.title) }
    }
}

/// 纪念事件组件的配置。每个组件可以单独选一个事件，
/// 不必先置顶到今日页，也不必和课程组件绑在一起。
struct MilestoneWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "纪念事件" }
    static var description: IntentDescription { IntentDescription("选择一个纪念日或倒数日。") }

    @Parameter(title: "事件")
    var milestone: MilestoneEntity?
}

/// 组件展示的单个事件投影。
enum MilestoneWidgetSelection {
    /// 未指定事件时取最近的一个；指定的事件已被删除时返回 nil，
    /// 让组件显示空状态，而不是继续展示一个打不开的旧链接。
    static func pick(from milestones: [Milestone], id: String?, now: Date) -> Milestone? {
        if let id {
            guard let event = milestones.first(where: { $0.id == id }),
                  !MilestoneCounter.read(event, now: now).isHidden(expiry: event.expiry) else { return nil }
            return event
        }
        return MilestoneCounter.sorted(milestones, now: now)
            .first { !MilestoneCounter.read($0, now: now).isHidden(expiry: $0.expiry) }
    }
}

struct MilestoneEntry: TimelineEntry {
    var date: Date
    var milestone: Milestone?
    /// 用户配置过事件，但那条事件已被删除或归档。
    var configuredID: String?
    var appearance = AppearancePreferences()
}

struct MilestoneProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MilestoneEntry {
        MilestoneEntry(date: Date(), milestone: nil, configuredID: nil)
    }

    func snapshot(for configuration: MilestoneWidgetConfiguration, in context: Context) async -> MilestoneEntry {
        entry(at: Date(), id: configuration.milestone?.id, payload: SystemSnapshot.readPayload())
    }

    func timeline(for configuration: MilestoneWidgetConfiguration, in context: Context) async -> Timeline<MilestoneEntry> {
        let now = Date()
        let payload = SystemSnapshot.readPayload()
        let calendar = MilestoneCounter.calendar
        let today = calendar.startOfDay(for: now)
        // 预排七天，日期翻转和到期归档都按切换后的当天重新选取。
        let dates = [now] + (1...7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let entries = dates.map { entry(at: $0, id: configuration.milestone?.id, payload: payload) }
        return Timeline(entries: entries, policy: .atEnd)
    }

    private func entry(at date: Date, id: String?, payload: SystemSnapshot.Payload?) -> MilestoneEntry {
        let event = MilestoneWidgetSelection.pick(from: payload?.milestones ?? [], id: id, now: date)
        return MilestoneEntry(date: date, milestone: event, configuredID: id,
                              appearance: payload?.appearance ?? .init())
    }
}

struct MilestoneWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: MilestoneEntry

    var body: some View {
        InkMilestoneWidgetContent(family: family, item: entry.milestone, date: entry.date,
                                  wasSelected: entry.configuredID != nil, appearance: entry.appearance)
    }
}

struct MilestoneWidget: Widget {
    let kind = "MilestoneWidget"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: MilestoneWidgetConfiguration.self,
                               provider: MilestoneProvider()) { entry in
            MilestoneWidgetView(entry: entry)
        }
        .configurationDisplayName("纪念事件")
        .description("倒数日或累计日，独立于课程组件")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
