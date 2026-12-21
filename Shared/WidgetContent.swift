import SwiftUI
import WidgetKit
import AppIntents

struct ScheduleEntry: TimelineEntry {
    var date: Date
    var courses: [CourseOccurrence]
    var leadMinutes: Int = 10
    var interaction: CampusWidgetInteraction? = nil
    var termID: String? = nil
    var appearance = AppearancePreferences()
    // nil means the shared snapshot has not been written or is temporarily unreadable.
    var hasSavedCourses: Bool? = false
    var role: ScheduleRole? = nil

    var inkHighlightsChange: Bool {
        guard let next = ScheduleRules.next(in: courses, now: date) else { return false }
        return next.start > date && CourseLivePlan.changedFrom(next) != nil
    }
}

// MARK: - 桌面与锁屏共用的排版

extension WidgetFamily {
    var isInkAccessory: Bool {
        switch self {
        case .accessoryInline, .accessoryCircular, .accessoryRectangular: true
        default: false
        }
    }
}

/// 无边框桌面用白纸，临时换教室与即将开考用反白。锁屏、待机及着色模式保留系统底色。
struct InkWidgetBackground: View {
    @Environment(\.colorScheme) private var scheme
    let family: WidgetFamily
    var featured = false

    var body: some View {
        if family.isInkAccessory {
            Color.clear
        } else if featured {
            LinearGradient(colors: [Color(white: 0.075), Color(white: 0.17)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            scheme == .dark ? Color(white: 0.12) : Color.white
        }
    }
}

private struct InkWidgetContrast: ViewModifier {
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.colorScheme) private var scheme
    let featured: Bool
    let family: WidgetFamily

    private var inverted: Bool {
        guard featured, !family.isInkAccessory, mode == .fullColor else { return false }
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["CAMPUS_WIDGET_PREVIEW"] != nil { return true }
        #endif
        return showsBackground
    }

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, inverted ? .dark : scheme)
            .foregroundStyle(inverted ? Color.white : Color.primary)
            .privacySensitive()
    }
}

extension View {
    func inkWidgetContrast(family: WidgetFamily, featured: Bool = false) -> some View {
        modifier(InkWidgetContrast(featured: featured, family: family))
    }
}

/// 每个场景先给出最重要的一句话，选填的座位号、教师、说明单独处理截断顺序。
struct InkWidgetStory {
    var status: String
    var headline: String
    var detail: String
    var scene: InkSceneKind
    var smallScene: InkSceneKind? = nil
    var symbol: String? = nil
    var seat: String? = nil
    var time: String? = nil
    var extra: String? = nil
    var counter = false
    var counterCaption: String? = nil
    var spoken: String? = nil
    var compactStatus: String? = nil

    var voice: String {
        spoken ?? [status, headline, detail, seat ?? "", time ?? "", extra ?? ""].filter { !$0.isEmpty }.joined(separator: "，")
    }
}

private struct InkWidgetStatus: View {
    let story: InkWidgetStory

    var body: some View {
        if let compact = story.compactStatus {
            ViewThatFits(in: .horizontal) {
                Text(story.status).fixedSize(horizontal: true, vertical: false)
                Text(compact)
            }
            .lineLimit(1)
        } else {
            Text(story.status).lineLimit(1)
        }
    }
}

/// 横向空间紧张时保留座位号和教室末尾的房间号。
private struct InkWidgetDetails: View {
    let story: InkWidgetStory
    var splitSeat = false

    var body: some View {
        let layout = splitSeat ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 5))
        layout {
            if !story.detail.isEmpty {
                Text(story.detail).lineLimit(1).truncationMode(.middle)
            }
            if let time = story.time {
                Text(time).lineLimit(1).monospacedDigit().layoutPriority(1)
            }
            if let seat = story.seat, !seat.isEmpty {
                Text(seat).lineLimit(1).layoutPriority(1)
            }
        }
        .minimumScaleFactor(0.76)
    }
}

struct InkWidgetDial: View {
    let label: String
    let value: String
    let voice: String
    var badge: InkSymbol? = nil
    var roleLabel: String? = nil

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let roleLabel {
                // 身份占用原插图的位置。空间更小时合成一行，不牺牲时刻。
                ViewThatFits(in: .vertical) {
                    VStack(spacing: 0) {
                        Text(roleLabel).font(.system(size: roleLabel.count > 2 ? 9 : 10, weight: .semibold)).lineLimit(1)
                        words(label)
                    }
                    words("\(roleLabel) \(label)")
                }
            } else {
                ViewThatFits(in: .vertical) {
                    if let badge {
                        VStack(spacing: 2) {
                            InkBadge(symbol: badge, size: 12)
                            words(label)
                        }
                    }
                    words(label)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(voice)
    }

    private func words(_ label: String) -> some View {
        VStack(spacing: 1) {
            Text(label).font(.system(size: 10, weight: .medium, design: .rounded))
            Text(value).font(.system(size: 14, weight: .bold, design: .rounded)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.62).padding(.horizontal, 4)
    }
}

struct InkWidgetLockRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let story: InkWidgetStory
    let appearance: AppearancePreferences

    private var showsArt: Bool {
        appearance.density.showsCharacter && typeSize <= .xLarge
            && story.headline.count <= 7 && story.detail.count <= 10
            && story.seat == nil && story.status.count <= 13
            && (story.compactStatus == nil || story.status.count <= 10)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                if typeSize.isAccessibilitySize, let compact = story.compactStatus {
                    // 大字号用两行。换教室时主标题已经是新地点，课程名可由旁白完整读出。
                    Text(compact).font(.caption2.weight(.medium)).monospacedDigit().lineLimit(1)
                        .layoutPriority(1)
                    HStack(spacing: 4) {
                        Text(story.headline).font(.caption.bold()).lineLimit(1).truncationMode(.middle)
                        if story.time == nil && !story.detail.isEmpty {
                            Text(story.detail).font(.caption2).lineLimit(1).truncationMode(.middle)
                                .layoutPriority(1)
                        }
                    }
                } else {
                    InkWidgetStatus(story: story)
                        .font(.caption2.weight(.medium)).monospacedDigit().lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        if let caption = story.counterCaption {
                            Text(caption).font(.caption2).lineLimit(1)
                        }
                        Text(story.headline)
                            .font(.subheadline.weight(.bold)).lineLimit(1).layoutPriority(1)
                    }
                    .layoutPriority(1)
                    if !story.detail.isEmpty || story.seat != nil {
                        InkWidgetDetails(story: story).font(.caption2)
                    }
                }
            }
            .minimumScaleFactor(0.74)
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsArt {
                InkScene(kind: story.scene, persona: appearance.persona, density: .light, compact: true)
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(story.voice)
    }
}

struct InkWidgetInteraction {
    let responding: Bool
    let actionName: String
    let role: ScheduleRole?
}

/// 小号排成「短句 + 下沿」，中号留出右侧独立画面。正文及座位/时间先于插图分配高度。
struct InkWidgetDesktop: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var small: Bool
    let story: InkWidgetStory
    let appearance: AppearancePreferences
    var interaction: InkWidgetInteraction? = nil

    private var canDraw: Bool {
        appearance.density.showsCharacter && !typeSize.isAccessibilitySize
    }

    var body: some View {
        if small {
            VStack(alignment: .leading, spacing: 0) {
                copy
                if canDraw && typeSize <= .xLarge && story.seat == nil {
                    Spacer(minLength: 1)
                    artwork.frame(maxWidth: .infinity)
                        .frame(minHeight: interaction == nil ? 0 : 44, idealHeight: 48, maxHeight: 56, alignment: .bottom)
                        .layoutPriority(-1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .center, spacing: 8) {
                copy.frame(maxWidth: .infinity, alignment: .leading)
                if canDraw {
                    artwork.frame(width: typeSize > .xLarge ? 80 : 112)
                        .frame(maxHeight: 114)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: small ? 4 : 6) {
            HStack(spacing: 5) {
                if let symbol = story.symbol, story.compactStatus == nil || (!small && typeSize <= .xLarge) {
                    Image(systemName: symbol).accessibilityHidden(true)
                }
                InkWidgetStatus(story: story)
            }
            .font(small ? .caption.weight(.medium) : .subheadline.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .minimumScaleFactor(0.74)
            .layoutPriority(2)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let caption = story.counterCaption {
                    Text(caption).font(.caption.weight(.medium)).lineLimit(1)
                        .minimumScaleFactor(0.74)
                }
                Text(story.headline)
                    .font(headlineFont)
                    .lineLimit(story.counter || typeSize.isAccessibilitySize ? 1 : 2)
                    .truncationMode(story.time == nil ? .tail : .middle)
                    .minimumScaleFactor(story.counter ? 0.62 : 0.78)
                    .foregroundStyle(.primary)
                    .layoutPriority(1)
            }
            .layoutPriority(1)
            if !story.detail.isEmpty || story.seat != nil {
                InkWidgetDetails(story: story, splitSeat: small && story.seat != nil)
                    .font(small ? .caption.weight(.medium) : .subheadline.weight(.medium))
                    .foregroundStyle(story.counter ? HierarchicalShapeStyle.secondary : .primary)
                    .layoutPriority(2)
            }
            if !small, let extra = story.extra, !extra.isEmpty, typeSize <= .xLarge {
                Text(extra).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(story.voice)
    }

    private var headlineFont: Font {
        if story.counter {
            return .system(small ? .title : .largeTitle, design: .rounded, weight: .bold).monospacedDigit()
        }
        return small ? .headline.bold() : .title3.bold()
    }

    @ViewBuilder private var artwork: some View {
        if let interaction, appearance.allowsCharacterInteraction {
            Button(intent: RespondToCampusCharacterIntent(role: interaction.role)) {
                ZStack {
                    Color.clear
                    scene(responding: interaction.responding)
                        .id(interaction.responding)
                        .transition(reduceMotion ? .identity : .opacity)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).invalidatableContent()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: interaction.responding)
            .accessibilityLabel("\(appearance.persona.title)，\(interaction.actionName)")
            .accessibilityHint("轻点回应，不会修改课程")
        } else {
            scene(responding: false).accessibilityHidden(true)
        }
    }

    private func scene(responding: Bool) -> some View {
        let kind = small && !responding ? (story.smallScene ?? story.scene) : story.scene
        return InkScene(kind: kind, persona: appearance.persona, density: appearance.density,
                        response: responding, compact: !small)
    }
}

// MARK: - 当前课程与下一节

struct ScheduleWidgetContent: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let family: WidgetFamily
    let entry: ScheduleEntry
    private var next: CourseOccurrence? { ScheduleRules.next(in: entry.courses, now: entry.date) }

    var body: some View {
        Group {
            if let next {
                content(next)
            } else {
                empty
            }
        }
        .inkWidgetContrast(family: family, featured: entry.inkHighlightsChange)
    }

    private func day(_ date: Date) -> String {
        SmartAgenda.dayLabel(date, now: entry.date, calendar: ScheduleRules.calendar)
    }

    private func change(_ course: CourseOccurrence) -> String? {
        CourseLivePlan.changedFrom(course)
    }

    private func clock(_ course: CourseOccurrence) -> String {
        if course.start <= entry.date { return "\(ScheduleRules.time(course.end)) 下课" }
        return "\(day(course.start)) \(ScheduleRules.time(course.start))"
    }

    private var interaction: InkWidgetInteraction? {
        guard entry.appearance.allowsCharacterInteraction, !entry.courses.isEmpty else { return nil }
        let context = CampusScheduleContext.make(items: entry.courses, now: entry.date, leadMinutes: entry.leadMinutes)
        let key = CampusWidgetCharacterPlan.key(context: context, now: entry.date)
        let responding = entry.interaction?.contextKey == key && entry.interaction?.responding == true
        return InkWidgetInteraction(responding: responding, actionName: responding ? "恢复当前姿势" : "轻点打招呼",
                                    role: entry.role)
    }

    private func story(for course: CourseOccurrence, teaching: WidgetTeachingClock?) -> InkWidgetStory {
        let active = course.start <= entry.date
        let room = CourseLivePlan.knownRoom(course.room).map(NowStatus.shorten) ?? "地点待确认"
        let teacher = teaching == nil ? CourseDisplay.teacher(course.teacher) : nil
        let sameDay = ScheduleRules.calendar.isDate(course.start, inSameDayAs: entry.date)
        if let old = change(course), !active {
            let heading = teaching?.changedRoomTitle ?? "临时换教室"
            return InkWidgetStory(status: heading, headline: "改到 \(room)",
                                  detail: course.title, scene: .stairs,
                                  symbol: "arrow.turn.up.right", time: teaching?.when ?? clock(course),
                                  extra: "原教室 \(NowStatus.shorten(old))",
                                  spoken: "\(heading)，\(course.title)，\(clock(course))，本次从\(old)改到\(course.room)",
                                  compactStatus: teaching?.compact)
        }
        let state = course.wasRescheduled ? "本次调整 · " : ""
        let status = active ? (teaching?.status ?? "正在上课 · \(clock(course))")
                            : state + (teaching?.status ?? clock(course))
        let kind = InkSceneKind.course(course, now: entry.date)
        let place = change(course) == nil ? room : "本次改到 \(room)"
        return InkWidgetStory(status: status, headline: course.title, detail: place, scene: kind,
                              smallScene: sameDay ? nil : .sunrise, extra: teacher, compactStatus: teaching?.compact)
    }

    @ViewBuilder private func content(_ course: CourseOccurrence) -> some View {
        let teaching = entry.role == .teacher || course.isTeaching == true
            ? WidgetTeachingClock(course: course, now: entry.date) : nil
        let story = story(for: course, teaching: teaching)
        switch family {
        case .accessoryInline:
            let label = change(course) == nil ? course.title : "改到 \(NowStatus.shorten(course.room))"
            Text("\(teaching?.compact ?? clock(course)) · \(label)").accessibilityLabel(story.voice)
        case .accessoryCircular:
            let active = course.start <= entry.date
            let label = active ? "下课" : day(course.start)
            let badge: InkSymbol = change(course) == nil ? .course(course.title) : .moved
            InkWidgetDial(label: teaching?.dialAction ?? label, value: ScheduleRules.time(active ? course.end : course.start),
                          voice: story.voice, badge: entry.appearance.density.showsCharacter ? badge : nil,
                          roleLabel: teaching?.dialRole)
        case .accessoryRectangular:
            InkWidgetLockRow(story: story, appearance: entry.appearance)
        case .systemMedium, .systemLarge:
            itinerary(course, story: story)
        default:
            InkWidgetDesktop(small: true, story: story, appearance: entry.appearance, interaction: interaction)
        }
    }

    private func itinerary(_ course: CourseOccurrence, story: InkWidgetStory) -> some View {
        let large = family == .systemLarge
        let limit = large ? (typeSize > .xLarge ? 2 : 3) : (typeSize > .xLarge ? 0 : 1)
        let currentKey = course.occurrenceKey.resolvingTerm(entry.termID)
        let following = entry.courses.filter {
            $0.end > entry.date && $0.occurrenceKey.resolvingTerm(entry.termID) != currentKey
        }
            .sorted(by: ScheduleRules.chronological)
            .prefix(limit)
        return VStack(alignment: .leading, spacing: large ? 9 : 4) {
            InkWidgetDesktop(small: false, story: story, appearance: entry.appearance, interaction: interaction)
            ForEach(following, id: \.occurrenceKey) { item in
                if let url = CourseDeepLink.url(courseID: item.courseID, termID: item.termID ?? entry.termID,
                                               occurrenceID: item.id) {
                    if large { Divider() }
                    Link(destination: url) {
                        followingRow(item, overlap: item.start < course.end, large: large)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func followingRow(_ item: CourseOccurrence, overlap: Bool, large: Bool) -> some View {
        let room = CourseDisplay.room(item.room).map(NowStatus.shorten) ?? ""
        let time = "\(day(item.start)) \(ScheduleRules.time(item.start))"
        let prefix = overlap ? "冲突" : change(item) != nil ? "改到" : ""
        return HStack(spacing: 5) {
            if large && entry.appearance.density.showsCharacter {
                InkBadge(symbol: .course(item.title), size: 27)
            }
            Text(time).monospacedDigit().layoutPriority(1)
            Text(item.title).fontWeight(.medium)
            Spacer(minLength: 0)
            if !room.isEmpty || !prefix.isEmpty {
                Text([prefix, room].filter { !$0.isEmpty }.joined(separator: " "))
                    .truncationMode(.middle)
            }
            Image(systemName: "chevron.right").font(.caption2).accessibilityHidden(true)
        }
        .font(large ? .subheadline : .caption)
        .foregroundStyle(large ? HierarchicalShapeStyle.primary : .secondary)
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, minHeight: large ? 40 : 21, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var empty: some View {
        let missing = entry.hasSavedCourses == nil
        let initial = entry.courses.isEmpty && entry.hasSavedCourses == false
        let title = missing ? "等待课表更新" : initial ? "课表还空着" : "暂时没有课"
        let message = InkWidgetStory(status: entry.role?.title ?? "课间册", headline: title,
                                     detail: missing ? "打开课间册刷新" : initial ? "打开课间册添加课程" : "把时间留给自己",
                                     scene: missing ? .books : initial ? .empty : .bench)
        switch family {
        case .accessoryInline:
            Text(entry.role == .teacher ? "授课 · \(title)" : title)
        case .accessoryCircular:
            if entry.role == .teacher {
                InkWidgetDial(label: "授课", value: initial ? "待添加" : "无课", voice: message.voice)
            } else {
                Image(systemName: missing ? "arrow.clockwise" : initial ? "calendar.badge.plus" : "moon.stars")
                    .font(.headline).accessibilityLabel(title)
            }
        case .accessoryRectangular:
            InkWidgetLockRow(story: message, appearance: entry.appearance)
        default:
            InkWidgetDesktop(small: family == .systemSmall, story: message,
                             appearance: entry.appearance, interaction: interaction)
        }
    }
}
