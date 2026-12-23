import SwiftUI

/// One vertical scale for the axis, separators, hit targets and time-adjusted lessons.
/// Breaks between periods are collapsed, leaving space at noon and in the evening.
struct WeekGrid {
    struct Slot: Identifiable {
        let id: Int
        let start: String
        let end: String
        let y: CGFloat
        let group: String?
    }

    struct Block: Identifiable {
        let id: String
        var items: [DemoCourse]
        let top: CGFloat
        var bottom: CGFloat
        var conflict: Bool
    }

    let slots: [Slot]
    let stride: CGFloat
    let height: CGFloat
    static let breakHeight: CGFloat = 15

    init(periods: [DemoPeriod], available: CGFloat) {
        var groups = [Int: String]()
        if let noon = periods.firstIndex(where: { $0.start >= "12:00" && $0.start < "18:00" }), noon > 0 {
            groups[noon] = "下午"
        }
        if let evening = periods.firstIndex(where: { $0.start >= "18:00" }), evening > 0 {
            groups[evening] = "晚上"
        }
        let count = CGFloat(max(1, periods.count))
        let spacing = CGFloat(groups.count) * Self.breakHeight
        let row = max(48, min(60, floor((available - spacing) / count)))
        var y: CGFloat = 0
        var layout: [Slot] = []
        for (index, period) in periods.enumerated() {
            if groups[index] != nil { y += Self.breakHeight }
            layout.append(Slot(id: period.id, start: period.start, end: period.end, y: y, group: groups[index]))
            y += row
        }
        slots = layout
        stride = row
        height = y
    }

    func position(_ time: String, end: Bool = false) -> CGFloat {
        func minutes(_ text: String) -> Int {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 ? parts[0] * 60 + parts[1] : 0
        }
        for (index, slot) in slots.enumerated() {
            if time < slot.start || (end && time == slot.start) {
                if !end { return slot.y }
                return index == 0 ? 0 : slots[index - 1].y + stride
            }
            if time < slot.end || (end && time == slot.end) {
                let start = minutes(slot.start)
                let length = max(1, minutes(slot.end) - start)
                return slot.y + stride * CGFloat(minutes(time) - start) / CGFloat(length)
            }
        }
        return height
    }

    func contains(_ course: DemoCourse) -> Bool {
        // 课间和午休在时间轴上已折叠，不能把落在其中的时刻吸附到相邻节次。
        course.startTime < course.endTime
            && slots.contains { $0.start <= course.startTime && course.startTime < $0.end }
            && slots.contains { $0.start < course.endTime && course.endTime <= $0.end }
    }

    func standard(_ course: DemoCourse) -> Bool {
        slots.contains { $0.start == course.startTime } && slots.contains { $0.end == course.endTime }
    }

    func sections(for courses: [DemoCourse]) -> (grid: [DemoCourse], separate: [DemoCourse]) {
        // 单独的自定义课直接列出起止时间。能映射到时间轴、且需要共用触控区的课一起打开。
        let placed = courses.filter(contains)
        guard placed.contains(where: { !standard($0) }) else {
            return (placed, courses.filter { !contains($0) })
        }
        var grouped = Set<String>()
        for daily in Dictionary(grouping: placed, by: \.weekday).values {
            for block in blocks(for: daily) where block.items.count > 1 {
                grouped.formUnion(block.items.map(\.id))
            }
        }
        let visible = Set(placed.filter { standard($0) || grouped.contains($0.id) }.map(\.id))
        return (placed.filter { visible.contains($0.id) }, courses.filter { !visible.contains($0.id) })
    }

    func bounds(_ course: DemoCourse) -> (top: CGFloat, height: CGFloat) {
        let top = min(height - 44, position(course.startTime))
        return (top, max(44, position(course.endTime, end: true) - top - 4))
    }

    func blocks(for daily: [DemoCourse]) -> [Block] {
        let groups = ScheduleRules.overlapGroups(daily.map { (start: $0.startTime, end: $0.endTime) })
        var blocks: [Block] = []
        for indices in groups {
            let group = indices.map { daily[$0] }
            guard let first = group.first else { continue }
            let top = bounds(first).top
            let bottom = group.map { course in
                let rect = bounds(course)
                return rect.top + rect.height
            }.max() ?? top + 44
            if let previous = blocks.last, previous.bottom > top {
                let last = blocks.count - 1
                blocks[last].items.append(contentsOf: group)
                blocks[last].bottom = max(previous.bottom, bottom)
                // Very short adjacent courses can share a hit target without conflicting in time.
                blocks[last].conflict = previous.conflict || group.count > 1
            } else {
                blocks.append(Block(id: first.id, items: group, top: top, bottom: bottom, conflict: group.count > 1))
            }
        }
        return blocks
    }
}

/// The next class is inked in, ordinary courses use paper, and finished ones recede.
/// The timetable stays readable even when there is no room for an icon or a time.
struct WeekLessonTile: View {
    let course: DemoCourse
    let width: CGFloat
    let height: CGFloat
    let emphasized: Bool
    let active: Bool
    let ended: Bool
    let conflict: Bool
    let usesColor: Bool
    let decorated: Bool
    @Environment(\.colorScheme) private var scheme

    private var compact: Bool { width < 55 }
    private var short: Bool { height < 74 }
    private var shortTag: Bool {
        short && compact && course.teaching == nil && (course.wasRescheduled || conflict)
    }
    private var cornerWidth: CGFloat { course.wasRescheduled && conflict ? 19 : 14 }
    private var cornerInset: CGFloat {
        guard short && !shortTag && (course.wasRescheduled || conflict) else { return 0 }
        return cornerWidth + 3 - inset
    }
    private var inset: CGFloat { compact ? 3 : 6 }
    private var foreground: Color { DesignSystem.inkTitle }
    private var note: Color { emphasized ? DesignSystem.inkTitle : DesignSystem.inkNote }
    private var badge: String? { course.wasRescheduled ? "调课" : course.weekPattern.badge }
    private var tag: String? {
        if conflict && course.wasRescheduled { return compact ? "调课冲突" : "调课·冲突" }
        if conflict { return "冲突" }
        guard let badge else { return nil }
        if badge == "部分周" { return compact ? "指定" : badge }
        return badge + (badge.count == 1 ? "周" : "")
    }
    private var background: Color {
        if emphasized { return DesignSystem.inkSelected }
        if ended { return Color.primary.opacity(scheme == .dark ? 0.085 : 0.052) }
        return DesignSystem.inkCard
    }

    private var room: String {
        guard let place = CourseLivePlan.knownRoom(course.shortRoom) else { return "待定" }
        if compact { return place.replacingOccurrences(of: " ", with: "") }
        return place
    }

    private var ordinaryContent: some View {
        let showSymbol = decorated && !short && (!compact || tag == nil) && !(course.wasRescheduled && conflict)
        let hasTop = shortTag || (!short && (showSymbol || tag != nil || (active && !compact)))
        let showEnd = height >= 112 && !compact && course.title.count <= 8
        return VStack(alignment: .leading, spacing: shortTag ? 0 : short ? 1 : 3) {
            if hasTop {
                topLine(symbol: showSymbol)
            }
            Text(course.title)
                .font(.system(size: compact ? 12 : 14, weight: emphasized ? .bold : .semibold))
                .lineLimit(short ? (height >= 54 && !shortTag ? 2 : 1) : height >= 130 ? 4 : 3)
                .minimumScaleFactor(compact ? 0.87 : 0.84)
                .foregroundStyle(ended ? DesignSystem.inkNote : foreground)
                .padding(.trailing, cornerInset)
                .layoutPriority(1)
            Text(room)
                .font(.system(size: compact ? 10.5 : 11.5, weight: course.wasRescheduled || emphasized ? .semibold : .regular))
                .foregroundStyle(course.wasRescheduled ? foreground : note)
                .lineLimit(height >= 112 && !showEnd ? 2 : 1)
                .truncationMode(.middle)
                .minimumScaleFactor(0.84)
                .layoutPriority(2)
            if showEnd {
                Spacer(minLength: 0)
                Text("至 \(course.endTime)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(note).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(.vertical, shortTag ? 1 : short ? 3 : 6)
    }

    /// 单节最短只有 44 点。班名保留尾号，双节优先把校区和教室拆行。
    private func teachingContent(_ assignment: TeachingAssignment) -> some View {
        let showSymbol = decorated && height >= 130 && (!compact || tag == nil) && !(course.wasRescheduled && conflict)
        let hasTop = !short && (showSymbol || tag != nil || (active && !compact))
        let group = assignment.groupLabel.isEmpty ? assignment.taskCode : assignment.groupLabel
        let campus = CourseDisplay.weekCampus(assignment, room: room) ?? ""
        let separate = !campus.isEmpty && (group.isEmpty || height >= (hasTop ? 108 : 86))
        let compactCampus = campus.hasSuffix("校区") && campus.count > 2 ? String(campus.dropLast(2)) : campus
        let location = separate || campus.isEmpty ? room : "\(compactCampus)·\(room.replacingOccurrences(of: " ", with: ""))"
        let textSize: CGFloat = short ? 10 : compact ? 10.5 : 11.5
        return VStack(alignment: .leading, spacing: short ? 0 : 2) {
            if hasTop { topLine(symbol: showSymbol) }
            Text(course.title)
                .font(.system(size: short ? 11.5 : compact ? 12 : 14, weight: emphasized ? .bold : .semibold))
                .foregroundStyle(ended ? DesignSystem.inkNote : foreground)
                .lineLimit(short ? 1 : height >= 148 ? 3 : 2).minimumScaleFactor(0.84)
                .padding(.trailing, cornerInset)
            if !group.isEmpty {
                let compactGroup = group.filter { !$0.isWhitespace }
                // 极窄列若只剩「计…班」，两个班就无法区分。为班号让出最后一位。
                let brief = compactGroup.hasSuffix("班") && compactGroup.count > 1
                    ? String(compactGroup.dropLast()) : compactGroup
                ViewThatFits(in: .horizontal) {
                    Text(group).fixedSize()
                    Text(brief).lineLimit(height >= 130 ? 2 : 1)
                        .truncationMode(.middle).minimumScaleFactor(0.78)
                }
                .font(.system(size: textSize, weight: .semibold)).foregroundStyle(foreground)
                .layoutPriority(2)
            }
            if separate {
                Text(campus).font(.system(size: textSize)).foregroundStyle(note)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(location)
                .font(.system(size: textSize, weight: course.wasRescheduled || emphasized ? .semibold : .regular))
                .foregroundStyle(course.wasRescheduled ? foreground : note)
                .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.78)
                .layoutPriority(3)
        }
        .padding(.vertical, short ? 2 : 3)
    }

    var body: some View {
        Group {
            if let teaching = course.teaching {
                teachingContent(teaching)
            } else {
                ordinaryContent
            }
        }
        .padding(.horizontal, inset)
        .frame(width: width, height: height, alignment: .topLeading)
        .background {
            background
            if usesColor && !emphasized { course.color.accentColor.opacity(ended ? 0.045 : 0.15) }
        }
        .overlay(alignment: .topTrailing) {
            if cornerInset > 0 {
                Text(course.wasRescheduled ? (conflict ? "调!" : "调") : "!")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(DesignSystem.inverse)
                    .frame(width: cornerWidth, height: 14)
                    .background(foreground, in: Capsule())
                    .padding(2)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(.rect(cornerRadius: compact ? 9 : 12, style: .continuous))
        .overlay {
            if emphasized {
                RoundedRectangle(cornerRadius: compact ? 9 : 12, style: .continuous)
                    .strokeBorder(DesignSystem.inkTitle.opacity(0.88), lineWidth: active ? 2 : 1.5)
                    .allowsHitTesting(false)
            } else if course.wasRescheduled {
                RoundedRectangle(cornerRadius: compact ? 9 : 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.68), style: StrokeStyle(lineWidth: 1.2, dash: [4, 2]))
            }
        }
    }

    private func topLine(symbol: Bool) -> some View {
        HStack(spacing: 2) {
            if symbol {
                if ended {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(note)
                } else {
                    InkBadge(symbol: .course(course.title), size: compact ? 14 : 16)
                }
            }
            if let tag {
                Text(tag)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(foreground)
                    .lineLimit(1).minimumScaleFactor(0.77)
            } else if active && !compact {
                Text("上课中").font(.system(size: 9, weight: .medium)).foregroundStyle(foreground)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            if usesColor && (tag == nil || !compact) && !active {
                Circle().fill(course.color.accentColor).frame(width: 5, height: 5)
            }
        }
        .frame(height: compact ? 14 : 16)
        .accessibilityHidden(true)
    }
}
