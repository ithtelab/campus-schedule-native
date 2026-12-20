import SwiftUI

/// A system link names one occurrence. Never fall through to another week if it went away.
struct CourseNowView: View {
    let course: DemoCourse
    let termID: String
    var occurrenceID: String?
    var onClose: () -> Void

    var body: some View {
        CourseDetailView(course: course, onClose: onClose, linkedTermID: termID,
                         systemTarget: .init(courseID: course.id, termID: termID, occurrenceID: occurrenceID))
    }
}

/// Shared by the timetable, Today and system links. Original series details remain in course management.
struct CourseSessionHeader: View {
    let item: CourseOccurrence
    let original: DemoCourse
    let termID: String
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize

    private var previousRoom: String? {
        guard item.wasRescheduled, let previous = item.originalRoom,
              ScheduleRules.needsMove(from: previous, to: item.room) == true else { return nil }
        return previous
    }

    private var originalTime: String? {
        guard item.wasRescheduled,
              let key = item.id.split(separator: ":").last, let stamp = TimeInterval(key), stamp.isFinite else { return nil }
        let day = Date(timeIntervalSince1970: stamp)
        guard let start = ScheduleRules.date(day: day, time: original.startTime),
              let end = ScheduleRules.date(day: day, time: original.endTime),
              start != item.start || end != item.end else { return nil }
        return "\(shortDate(day)) \(original.startTime)–\(original.endTime)"
    }

    private func shortDate(_ day: Date) -> String {
        var style = Date.FormatStyle.dateTime.month().day().weekday(.abbreviated)
        style.locale = Locale(identifier: "zh_Hans_CN")
        style.calendar = ScheduleRules.calendar
        style.timeZone = ScheduleRules.calendar.timeZone
        let calendar = ScheduleRules.calendar
        return calendar.isDate(day, equalTo: store.now, toGranularity: .year)
            ? day.formatted(style) : day.formatted(style.year())
    }

    private var dateLabel: String {
        guard let term = store.termContents[termID] else { return shortDate(item.start) }
        let week = ScheduleRules.week(on: item.start, semesterStart: term.startDate)
        guard (1...term.totalWeeks).contains(week) else { return shortDate(item.start) }
        return "\(shortDate(item.start)) · 第 \(week) 周"
    }

    /// For a one-off change the original class periods can be wrong. Only label exact matches.
    private var courseInfo: String {
        let periods = store.periods(in: termID)
        var pieces: [String] = []
        if let first = periods.first(where: { $0.start == ScheduleRules.time(item.start) }),
           let last = periods.first(where: { $0.end == ScheduleRules.time(item.end) }) {
            pieces.append(first.id == last.id ? "第 \(first.id) 节" : "第 \(first.id)–\(last.id) 节")
        }
        if !item.teacher.isEmpty && item.teacher != "教师待定" { pieces.append(item.teacher) }
        return pieces.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 7) {
                Text(dateLabel).font(.subheadline).foregroundStyle(.secondary)
                Text(item.title).font(.largeTitle.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("course.now.title")
                Label("\(ScheduleRules.time(item.start))–\(ScheduleRules.time(item.end))", systemImage: "clock")
                    .font(.title3.monospacedDigit())
                let info = courseInfo
                if !info.isEmpty {
                    Text(info).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let now = store.isPreview ? store.now : context.date
                roomCard(now: now)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private func roomCard(now: Date) -> some View {
        VStack(spacing: 10) {
            if let previousRoom {
                CourseRoomChange(previous: previousRoom, current: item.room, appearance: store.appearance)
            } else {
                if store.appearance.density.showsCharacter && !typeSize.isAccessibilitySize {
                    InkScene(kind: scene(now: now), persona: store.appearance.persona, density: store.appearance.density,
                             ink: .primary, paper: DesignSystem.inkCard)
                        .frame(height: 86)
                        .accessibilityHidden(true)
                }
                Text(item.room.isEmpty ? "地点待确认" : item.room)
                    .font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("course.now.room")
                    .textSelection(.enabled)
            }
            if let originalTime {
                Text("原定 \(originalTime)").font(.footnote).foregroundStyle(.secondary)
            }
            if previousRoom != nil || originalTime != nil {
                Text("仅本次调整，其他周不变").font(.footnote).foregroundStyle(.secondary)
            }
            if now >= item.start && now < item.end {
                let progress = now.timeIntervalSince(item.start) / max(1, item.end.timeIntervalSince(item.start))
                ProgressView(value: min(1, max(0, progress))).tint(.primary).frame(maxWidth: 220)
                    .accessibilityLabel("上课进度")
            }
            Text(timingNote(now: now)).font(.subheadline.weight(.medium).monospacedDigit())
            if now >= item.start && now < item.end,
               let title = item.nextTitle, let room = item.nextRoom,
               ScheduleRules.needsMove(from: item.room, to: room) == true {
                Label("下节 \(title) · \(room)", systemImage: "arrow.turn.up.right")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(DesignSystem.inkCard, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func scene(now: Date) -> InkSceneKind {
        if now >= item.end { return .bench }
        if now >= item.start { return .desk }
        return ScheduleRules.calendar.isDate(now, inSameDayAs: item.start) ? .corridor : .sunrise
    }

    private func timingNote(now: Date) -> String {
        if now >= item.end { return "本次已结束" }
        if now >= item.start {
            return "还有 \(max(1, Int(ceil(item.end.timeIntervalSince(now) / 60)))) 分钟下课"
        }
        if !ScheduleRules.calendar.isDate(now, inSameDayAs: item.start) {
            return ScheduleRules.calendar.dateComponents([.day], from: ScheduleRules.calendar.startOfDay(for: now),
                                                         to: ScheduleRules.calendar.startOfDay(for: item.start)).day == 1
                ? "明天上课" : "尚未开始"
        }
        let minutes = max(1, Int(ceil(item.start.timeIntervalSince(now) / 60)))
        if minutes < 60 { return "\(minutes) 分钟后上课" }
        let left = minutes % 60
        return left == 0 ? "\(minutes / 60) 小时后上课" : "\(minutes / 60) 小时 \(left) 分钟后上课"
    }
}
