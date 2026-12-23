import SwiftUI
import WidgetKit

struct SmartAgendaWidgetContent: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let family: WidgetFamily
    let selection: SmartAgendaSelection
    let appearance: AppearancePreferences
    var fixedRole: ScheduleRole? = nil
    var displayRole: ScheduleRole? = nil
    var teachingClock: WidgetTeachingClock? = nil

    var featured: Bool {
        guard let item = selection.primary else { return false }
        return (item.changedRoom != nil && item.urgency != .happening) || (item.kind == .exam && item.urgency == .imminent)
    }

    var body: some View {
        Group {
            if let item = selection.primary {
                content(item)
            } else {
                empty
            }
        }
        .inkWidgetContrast(family: family, featured: featured)
        .containerBackground(for: .widget) {
            InkWidgetBackground(family: family, featured: featured)
        }
        .widgetURL(destination)
    }

    private var destination: URL? {
        if let primary = selection.primary { return deepLink(primary.target) }
        if let fixedRole { return WidgetRoleSnapshot.timetableURL(for: fixedRole) }
        return CourseDeepLink.url(courseID: nil, termID: nil)
    }

    @ViewBuilder private func content(_ item: SmartAgendaItem) -> some View {
        switch family {
        case .accessoryInline:
            let title = item.changedRoom.map { "改到 \($0)" } ?? item.title
            Text("\(teachingClock?.compact ?? item.statusWithQuantity) · \(title)").accessibilityLabel(item.accessibilityText)
        case .accessoryCircular:
            let roleLabel = item.kind == .task && displayRole == .teacher ? "授课" : teachingClock?.dialRole
            InkWidgetDial(label: teachingClock?.dialAction ?? dialLabel(item), value: item.quantity,
                          voice: item.accessibilityText, badge: appearance.density.showsCharacter ? dialSymbol(item) : nil,
                          roleLabel: roleLabel)
        case .accessoryRectangular:
            InkWidgetLockRow(story: story(item), appearance: appearance)
        default:
            desktop(story(item))
        }
    }

    private func dialSymbol(_ item: SmartAgendaItem) -> InkSymbol {
        switch item.kind {
        case .course: item.changedRoom == nil ? .course(item.title) : .moved
        case .exam: .exam
        case .task: .task
        case .milestone:
            switch item.milestoneCategory {
            case .relationship: .love
            case .birthday: .birthday
            case .graduation: .graduation
            case .enrollment: .enrollment
            case .exam: .exam
            case .personal, .custom, nil: .milestone
            }
        }
    }

    private func dialLabel(_ item: SmartAgendaItem) -> String {
        switch item.kind {
        case .course: item.urgency == .happening ? "下课" : dayOr("上课", item: item)
        case .exam: item.urgency == .happening ? "结束" : dayOr("开考", item: item)
        case .task: dayOr("截止", item: item)
        case .milestone: item.unit.isEmpty ? (item.milestoneCategory?.title ?? "纪念日") : item.status
        }
    }

    private func dayOr(_ action: String, item: SmartAgendaItem) -> String {
        guard let time = item.status.range(of: item.value) else { return action }
        let label = item.status[..<time.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty || label == "今天" ? action : label
    }

    private func story(_ item: SmartAgendaItem) -> InkWidgetStory {
        switch item.kind {
        case .exam:
            return InkWidgetStory(status: item.status, headline: item.title, detail: NowStatus.shorten(item.detail),
                                  scene: .exam, symbol: "graduationcap", seat: item.examSeat,
                                  spoken: item.accessibilityText, compactStatus: teachingClock?.compact)
        case .course:
            if let room = item.changedRoom, item.urgency != .happening {
                return InkWidgetStory(status: teachingClock?.changedRoomTitle ?? "临时换教室",
                                      headline: "改到 \(room)", detail: item.title,
                                      scene: .stairs, symbol: "arrow.turn.up.right",
                                      time: teachingClock?.when ?? item.status,
                                      spoken: item.accessibilityText, compactStatus: teachingClock?.compact)
            }
            let active = item.urgency == .happening
            return InkWidgetStory(status: item.status, headline: item.title, detail: item.detail,
                                  scene: active ? .desk : (item.urgency == .imminent ? .corridor : .reading),
                                  smallScene: item.urgency == .upcoming ? .sunrise : nil,
                                  spoken: item.accessibilityText, compactStatus: teachingClock?.compact)
        case .task:
            return InkWidgetStory(status: item.status, headline: item.title, detail: item.detail,
                                  scene: .homework, smallScene: .books, symbol: "checklist",
                                  spoken: item.accessibilityText)
        case .milestone:
            return InkWidgetStory.event(title: item.title, date: item.detail, category: item.milestoneCategory,
                                        number: item.quantity, caption: item.unit.isEmpty ? nil : item.status,
                                        spoken: item.accessibilityText)
        }
    }

    @ViewBuilder private var empty: some View {
        let message = selection.overdueCount > 0 ? "有 \(selection.overdueCount) 项待办已逾期" : "暂无紧急安排"
        let teaching = displayRole == .teacher
        let label = teaching ? ScheduleRole.teacher.title : fixedRole?.title ?? "智能课间"
        switch family {
        case .accessoryInline:
            Text(teaching ? "授课 · \(message)" : message)
        case .accessoryCircular:
            if teaching {
                InkWidgetDial(label: "授课", value: selection.overdueCount > 0 ? "逾期" : "暂无",
                              voice: "\(label)，\(message)")
            } else {
                Image(systemName: selection.overdueCount > 0 ? "exclamationmark.circle" : "checkmark.circle")
                    .font(.headline).accessibilityLabel(message)
            }
        case .accessoryRectangular:
            InkWidgetLockRow(story: InkWidgetStory(status: label, headline: message, detail: "", scene: .bench),
                             appearance: appearance)
        default:
            let overdue = selection.overdueCount > 0
            desktop(InkWidgetStory(status: label, headline: message, detail: "",
                                   scene: overdue ? .homework : .bench))
        }
    }

    private func desktop(_ story: InkWidgetStory) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            InkWidgetDesktop(small: family == .systemSmall, story: story, appearance: appearance)
            if family == .systemMedium && !typeSize.isAccessibilitySize {
                footer
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if let item = selection.secondary, let url = deepLink(item.target) {
            Link(destination: url) {
                HStack(spacing: 4) {
                    Image(systemName: symbol(item.kind))
                    Text(item.statusWithQuantity).monospacedDigit().layoutPriority(1)
                    Text(item.changedRoom.map { "改到 \($0)" } ?? item.title)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                }
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.accessibilityText)
            }
            .buttonStyle(.plain)
        } else if selection.primary != nil && selection.overdueCount > 0 {
            Label("还有 \(selection.overdueCount) 项待办已逾期", systemImage: "exclamationmark.circle")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func symbol(_ kind: SmartAgendaItem.Kind) -> String {
        switch kind {
        case .exam: "graduationcap"
        case .course: "book.closed"
        case .task: "checklist"
        case .milestone: "flag"
        }
    }

    private func deepLink(_ target: SmartAgendaItem.Target) -> URL? {
        switch target {
        case .exam(let id, let termID): ExamDeepLink.url(examID: id, termID: termID)
        case .course(let courseID, let termID, let occurrenceID):
            CourseDeepLink.url(courseID: courseID, termID: termID, occurrenceID: occurrenceID)
        case .task(let courseID, let termID): CourseDeepLink.tasksURL(courseID: courseID, termID: termID)
        case .milestone(let id): MilestoneDeepLink.url(milestoneID: id)
        }
    }
}

// MARK: - 独立纪念组件和智能课间使用同一组天数、单位和插画

private extension InkWidgetStory {
    static func event(title: String, date: String, category: Milestone.Category?, number: String,
                      caption: String?, spoken: String, highlight: String? = nil) -> Self {
        let kind: InkSceneKind
        switch category {
        case .relationship: kind = .love
        case .birthday: kind = .birthday
        case .exam: kind = .exam
        case .enrollment: kind = .sunrise
        case .graduation: kind = .celebration
        case .personal, .custom, nil: kind = number == "今天" ? .celebration : .countdown
        }
        return InkWidgetStory(status: title, headline: number, detail: date, scene: kind,
                              symbol: category?.symbol ?? "flag", extra: highlight,
                              counter: true, counterCaption: caption, spoken: spoken)
    }
}

struct InkMilestoneWidgetContent: View {
    let family: WidgetFamily
    let item: Milestone?
    let date: Date
    let wasSelected: Bool
    let appearance: AppearancePreferences

    var body: some View {
        Group {
            if let item {
                content(item, reading: MilestoneCounter.read(item, now: date))
            } else {
                empty
            }
        }
        .inkWidgetContrast(family: family)
        .containerBackground(for: .widget) { InkWidgetBackground(family: family) }
        .widgetURL(MilestoneDeepLink.url(milestoneID: item?.id))
    }

    @ViewBuilder private func content(_ event: Milestone, reading: MilestoneReading) -> some View {
        let title = event.title.isEmpty ? event.category.title : event.title
        let number = MilestoneFormat.number(reading)
        let voice = MilestoneFormat.sentence(event, reading: reading)
        let caption = MilestoneFormat.counterCaption(event, reading: reading)
        let dateText = MilestoneFormat.dateText(reading.effectiveDate, relativeTo: date)
        // 小号和锁屏只显示一行说明，优先显示周年。中号还可显示原始日期。
        let anniversary = reading.anniversary.map(MilestoneFormat.anniversaryText)
        let extra = anniversary == nil ? MilestoneFormat.relationshipHighlight(event, reading: reading) : dateText
        let story = InkWidgetStory.event(title: title, date: anniversary ?? dateText,
                                         category: event.category, number: number, caption: caption, spoken: voice,
                                         highlight: extra)
        switch family {
        case .accessoryInline:
            if let anniversary = reading.anniversary, anniversary.daysUntil == 0 {
                Text("\(title) · \(anniversary.years) 周年 · \(number)").accessibilityLabel(voice)
            } else {
                Text(voice)
            }
        case .accessoryCircular:
            InkWidgetDial(label: caption ?? event.category.title, value: number, voice: voice,
                          badge: appearance.density.showsCharacter ? .milestone(event) : nil)
        case .accessoryRectangular:
            InkWidgetLockRow(story: story, appearance: appearance)
        default:
            InkWidgetDesktop(small: family == .systemSmall, story: story, appearance: appearance)
        }
    }

    @ViewBuilder private var empty: some View {
        let title = wasSelected ? "事件已归档或移除" : "添加纪念事件"
        let info = wasSelected ? "长按组件重新选择" : "记录值得记住的日子"
        let story = InkWidgetStory(status: "纪念日", headline: title, detail: info, scene: .countdown)
        switch family {
        case .accessoryInline:
            Text(title)
        case .accessoryCircular:
            Image(systemName: "calendar.badge.plus").font(.headline).accessibilityLabel(title)
        case .accessoryRectangular:
            InkWidgetLockRow(story: story, appearance: appearance)
        default:
            InkWidgetDesktop(small: family == .systemSmall, story: story, appearance: appearance)
        }
    }
}
