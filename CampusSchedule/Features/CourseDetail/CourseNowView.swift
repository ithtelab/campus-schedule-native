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

struct CourseSessionActions: View {
    let cancelled: Bool
    let onAdjust: () -> Void
    let onAddTask: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Button(action: onAdjust) {
                Label(cancelled ? "恢复或改期" : "改本次", systemImage: "calendar.badge.clock")
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .contentShape(.rect)
            }
            .accessibilityHint(cancelled ? "核对停课前的安排，也可以改到其他时段" : "只调整这一次课的时间、教室或停课")
            .accessibilityIdentifier("course.adjustment.open")
            Button(action: onAddTask) {
                Label("加待办", systemImage: "plus.circle")
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .contentShape(.rect)
            }
            .accessibilityHint("为这门课程添加待办")
            .accessibilityIdentifier("course-task.add")
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 15))
        .tint(DesignSystem.inkTitle)
        .font(.headline)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shared by the timetable, Today and system links. Original series details remain in course management.
struct CourseSessionHeader: View {
    let item: CourseOccurrence
    let original: DemoCourse
    let termID: String
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.combinedToday) private var combinedToday

    private var role: ScheduleRole { store.termContents[termID]?.role ?? store.activeRole }
    private var combined: Bool { store.hasBothRoles && combinedToday }

    private var previousRoom: String? {
        guard item.wasRescheduled, let previous = item.originalRoom,
              ScheduleRules.needsMove(from: previous, to: item.room) == true else { return nil }
        return previous
    }

    private var originalTime: String? {
        guard item.wasRescheduled, let day = store.termContents[termID]?.exceptions.last(where: {
            $0.courseID == original.id && $0.occurrenceID == item.id
        })?.day else { return nil }
        guard let start = ScheduleRules.date(day: day, time: original.startTime),
              let end = ScheduleRules.date(day: day, time: original.endTime),
              start != item.start || end != item.end else { return nil }
        return "\(shortDate(day)) \(original.startTime)–\(original.endTime)"
    }

    private func shortDate(_ day: Date) -> String {
        let anotherYear = !ScheduleRules.calendar.isDate(day, equalTo: store.now, toGranularity: .year)
        return ScheduleRules.lessonDay(day, includeYear: anotherYear)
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
        if role == .student, let teacher = CourseDisplay.teacher(item.teacher) { pieces.append(teacher) }
        return pieces.joined(separator: " · ")
    }

    private var isLiveTerm: Bool {
        if role == store.activeRole { return termID == store.todayTermID }
        return termID == store.systemTermID(at: store.now, role: role)
    }

    var body: some View {
        let now = store.now
        let lesson = store.lessonInfo(for: item, in: termID, combined: combined)
        let ongoing = isLiveTerm && now >= item.start && now < item.end
        let time = "\(store.time(item.start))–\(store.time(item.end))"
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text(CourseDisplay.details([store.hasBothRoles ? role.title : nil, dateLabel]))
                    .font(.subheadline.weight(.medium)).foregroundStyle(DesignSystem.inkNote)
                HStack(alignment: .center, spacing: 13) {
                    if store.showsCharacter && !typeSize.isAccessibilitySize {
                        InkBadge(symbol: .course(item.title), size: 38, ink: DesignSystem.inkTitle)
                    }
                    Text(item.title)
                        .font(.title.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("course.now.title")
                }
                if let groups = lesson.groups {
                    Text(groups)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("course.now.groups")
                }
                let info = courseInfo
                let layout = typeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                layout {
                    Text(time).font(.body.weight(.semibold)).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    if !info.isEmpty {
                        Text(info).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 19).padding(.top, 19).padding(.bottom, 14)

            if let previousRoom {
                Divider().padding(.horizontal, 18)
                if let campus = lesson.location.campus {
                    Text(campus).font(.subheadline.weight(.medium))
                        .padding(.horizontal, 19).padding(.top, 12)
                }
                CourseRoomChange(previous: previousRoom, current: item.room, appearance: store.appearance)
                    .padding(.horizontal, 15).padding(.vertical, 14)
            } else {
                let kind = InkSceneKind.course(item, now: now)
                TodayInkScene(kind: kind, height: 127, identifier: "course.now.character")
                    .id(kind)
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "mappin.and.ellipse").font(.body.weight(.semibold))
                        .accessibilityHidden(true)
                    Text(lesson.location.text())
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("course.now.room")
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 19).padding(.vertical, 14)
            }
            if let originalTime {
                Text("原定 \(originalTime)").font(.footnote).foregroundStyle(DesignSystem.inkNote)
                    .padding(.horizontal, 19).padding(.bottom, 10)
            }
            Divider().padding(.horizontal, 18)
            VStack(alignment: .leading, spacing: 8) {
                if isLiveTerm {
                    Text(timingNote(now: now)).font(.body.weight(.semibold).monospacedDigit())
                } else if let semester = store.termContents[termID] {
                    Text(semester.name).font(.subheadline.weight(.medium))
                }
                if previousRoom != nil || originalTime != nil {
                    Text("只调整这一次，其他周照常。").font(.footnote).foregroundStyle(DesignSystem.inkNote)
                }
                if ongoing {
                    let progress = now.timeIntervalSince(item.start) / max(1, item.end.timeIntervalSince(item.start))
                    ProgressView(value: min(1, max(0, progress))).tint(.primary)
                        .accessibilityLabel("上课进度")
                    if combined || role == .teacher {
                        if let handoff = store.lessonHandoff(after: item, in: termID, combined: combined) {
                            Label(handoff, systemImage: "arrow.turn.up.right")
                                .font(.footnote.weight(.medium)).foregroundStyle(DesignSystem.inkNote)
                        }
                    } else if let title = item.nextTitle, let room = item.nextRoom,
                       ScheduleRules.needsMove(from: item.room, to: room) == true {
                        Label("下节 \(title) · \(room)", systemImage: "arrow.turn.up.right")
                            .font(.footnote.weight(.medium)).foregroundStyle(DesignSystem.inkNote)
                    }
                }
            }
            .padding(.horizontal, 19).padding(.vertical, 13)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(DesignSystem.inkTitle)
        .background(DesignSystem.inkCard)
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
    }

    private func timingNote(now: Date) -> String {
        if now >= item.end { return "本次已结束" }
        if now >= item.start {
            return "还有 \(max(1, Int(ceil(item.end.timeIntervalSince(now) / 60)))) 分钟下课"
        }
        let action = role == .teacher ? "授课" : "上课"
        if !ScheduleRules.calendar.isDate(now, inSameDayAs: item.start) {
            return ScheduleRules.calendar.dateComponents([.day], from: ScheduleRules.calendar.startOfDay(for: now),
                                                         to: ScheduleRules.calendar.startOfDay(for: item.start)).day == 1
                ? "明天\(action)" : "待\(action)"
        }
        let minutes = max(1, Int(ceil(item.start.timeIntervalSince(now) / 60)))
        if minutes < 60 { return "\(minutes) 分钟后\(action)" }
        let left = minutes % 60
        return left == 0 ? "\(minutes / 60) 小时后\(action)" : "\(minutes / 60) 小时 \(left) 分钟后\(action)"
    }
}
