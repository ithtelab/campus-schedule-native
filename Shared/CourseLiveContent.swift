import SwiftUI
import AppIntents
import WidgetKit
@preconcurrency import ActivityKit

/// 所有布局共享同一次状态计算。预排后仍可更换形象，锁屏不可读时回退到活动快照。
struct CourseLiveDisplay {
    let content: CourseLivePresentation
    let persona: CampusPersona
    let density: DecorationDensity
    #if targetEnvironment(simulator)
    var previewDate: Date?
    #endif

    init(course: CourseOccurrence, appearance: AppearancePreferences, now: Date, isStale: Bool = false) {
        content = CourseLivePresentation(course: course, now: now, isStale: isStale)
        persona = appearance.persona
        density = appearance.density
    }

    init(attributes: CourseActivityAttributes, state: CourseActivityAttributes.ContentState, stale: Bool) {
        let course = CourseOccurrence(
            id: attributes.occurrenceID, courseID: attributes.courseID ?? "",
            title: attributes.title, room: attributes.room, teacher: state.isTeaching == true ? "" : attributes.teacher,
            start: attributes.start, end: state.end, nextTitle: state.nextTitle, nextRoom: state.nextRoom,
            wasRescheduled: state.wasRescheduled ?? false, originalRoom: state.originalRoom,
            termID: attributes.termID, isTeaching: state.isTeaching
        )
        let appearance = SystemSnapshot.readAppearance() ?? AppearancePreferences(
            persona: state.persona ?? .fallback, density: state.decorationDensity ?? .light
        )
        self.init(course: course, appearance: appearance, now: Date(), isStale: stale)
    }

    var symbol: InkSymbol {
        switch content.phase {
        case .ended: .done
        case .needsUpdate: .classroom
        case .upcoming: content.originalRoom == nil ? .course(content.title) : .moved
        case .inClass: .course(content.title)
        }
    }

    var scene: InkSceneKind {
        switch content.phase {
        case .upcoming: content.originalRoom == nil ? .corridor : .stairs
        case .inClass: .desk
        case .ended: .bench
        case .needsUpdate: .empty
        }
    }

    var timeLabel: String { content.timeLabel }
}

/// 系统根据时钟刷新“19 分钟后 / 3 分钟前”。即使 App 挂起，课前排版也不会卡在 00:00。
/// 长时段不展示逐秒数字，避免常亮屏降频时出现没有含义的横线。
struct CourseLiveRelativeTime: View {
    let display: CourseLiveDisplay
    var body: some View {
        switch display.content.phase {
        case .upcoming, .inClass:
            let event = display.content.phase == .upcoming ? display.content.course.start : display.content.course.end
            relativeTime(to: event)
                .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
                .lineLimit(1).minimumScaleFactor(0.75)
                .monospacedDigit()
        case .needsUpdate, .ended:
            EmptyView()
        }
    }

    private func relativeTime(to event: Date) -> Text {
        let style = SystemFormatStyle.DateReference(to: event, allowedFields: [.hour, .minute], maxFieldCount: 1)
        #if targetEnvironment(simulator)
        if let date = display.previewDate {
            return Text(style.locale(Locale(identifier: "zh_Hans_CN")).format(date))
        }
        #endif
        return Text(.currentDate, format: style)
    }
}

struct CourseLiveCard: View {
    let display: CourseLiveDisplay
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    InkBadge(symbol: display.symbol, size: 15)
                    CourseLiveRelativeTime(display: display)
                    Text(display.timeLabel).lineLimit(1).minimumScaleFactor(0.8)
                }
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                CourseLiveLines(content: display.content, expanded: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CourseLiveAside(display: display, expanded: false, largeType: typeSize.isAccessibilitySize)
        }
        // 系统在约 160 pt 高度截断活动。大字优先给课名、教室与时间让出空间。
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 16)
        .padding(.vertical, typeSize >= .xxLarge ? 8 : 12)
        .foregroundStyle(.primary)
    }
}

private struct CourseLiveLines: View {
    let content: CourseLivePresentation
    let expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(content.headline)
                .font(expanded ? .headline : .title3.weight(.bold))
                .lineLimit(expanded ? 1 : 2).minimumScaleFactor(0.8)
                .truncationMode(.middle)
            HStack(spacing: 5) {
                Text(content.detail)
                    .font(.subheadline.weight(.semibold))
                    .truncationMode(.middle).layoutPriority(1)
                if let teacher = content.teacher {
                    Text(teacher).font(.caption).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            if content.phase == .upcoming || content.phase == .inClass {
                HStack(spacing: 7) {
                    Text(content.timeRange).monospacedDigit().layoutPriority(1)
                    if let note = content.note {
                        Text(note).truncationMode(.middle)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.accessibilitySummary)
    }
}

private struct CourseLiveAside: View {
    let display: CourseLiveDisplay
    let expanded: Bool
    let largeType: Bool

    var body: some View {
        if display.content.phase == .ended {
            // 系统可能在 App 下次获得执行时间前保留已结束课程。只收起本次，不改提醒开关。
            Button(intent: EndCourseIntent(id: display.content.course.id, termID: display.content.course.termID)) {
                Text("收起").font(.caption.weight(.semibold)).lineLimit(1)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(display.content.isTeaching ? "收起这次已结束的授课" : "收起这次已结束的课程")
        } else if display.density.showsCharacter && !largeType && display.content.phase != .needsUpdate
                    && display.content.headline.count <= 14 && display.content.detail.count <= 12 {
            InkScene(kind: display.scene, persona: display.persona, density: display.density,
                     ink: expanded ? .white : .primary,
                     paper: expanded ? .black : Color(uiColor: .systemBackground), compact: true)
                .frame(width: expanded ? 70 : 84, height: expanded ? 56 : 72)
                .accessibilityHidden(true)
        }
    }
}

/// 系统把前后区域分置摄像头两侧；底部是一整行，给长课名和门牌更多可读宽度。
struct CourseIslandHeading: View {
    let display: CourseLiveDisplay
    var body: some View {
        HStack(spacing: 5) {
            InkBadge(symbol: display.symbol, size: 16, inverted: true)
            Text(display.timeLabel).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(.white)
    }
}

struct CourseIslandExpanded: View {
    let display: CourseLiveDisplay
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        HStack(spacing: 8) {
            CourseLiveLines(content: display.content, expanded: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            CourseLiveAside(display: display, expanded: true, largeType: typeSize.isAccessibilitySize)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

struct CourseIslandMark: View {
    let display: CourseLiveDisplay
    var body: some View {
        Group {
            if display.content.isTeaching {
                // 左侧保留独立身份，右侧完整留给门牌或时刻。
                Text("授").font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.black).frame(width: 17, height: 17)
                    .background(.white, in: .rect(cornerRadius: 5))
            } else {
                InkBadge(symbol: display.symbol, size: 17, inverted: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.content.accessibilitySummary)
    }
}

struct CourseIslandTrailing: View {
    let display: CourseLiveDisplay

    var body: some View {
        Group {
            switch display.content.compactValue {
            case .room(let code): Text(code)
            case .endsAt(let time):
                ViewThatFits(in: .horizontal) {
                    Text("至 \(time)").fixedSize()
                    Text(time)
                }
            case .ended: Text(display.content.isTeaching ? "结束" : "下课")
            case .needsUpdate: Image(systemName: "arrow.clockwise")
            }
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75)
        .accessibilityLabel(display.content.accessibilitySummary)
    }
}
