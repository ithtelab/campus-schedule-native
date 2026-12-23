import SwiftUI

/// A single session drives both the outlined timetable cell and this summary.
/// Previewing a different week must never show a countdown for today's class.
struct WeekInkHeader: View {
    let plan: InkWeek
    let week: Int
    let now: Date
    let open: (CourseOccurrence) -> Void
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize

    private var scene: WeekCampusScene {
        guard let item = plan.focus else {
            return plan.completed == plan.items.count ? .rest : .planning
        }
        if plan.activeIDs.contains(item.id) { return .studying }
        return item.wasRescheduled ? .changed : .arrival
    }

    private func timing(_ item: CourseOccurrence) -> String {
        let calendar = ScheduleRules.calendar
        let active = plan.activeIDs.contains(item.id)
        let minutes = Int(ceil((active ? item.end : item.start).timeIntervalSince(now) / 60))
        if active { return "上课中 · \(minutes) 分钟后下课" }
        if calendar.isDate(item.start, inSameDayAs: now) {
            return minutes <= 60 ? "下一节 · \(minutes) 分钟后" : "今天的下一节"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(tomorrow, inSameDayAs: item.start) { return "明天第一节" }
        let weekday = (calendar.component(.weekday, from: item.start) + 5) % 7
        return "下一节 · " + ["周一","周二","周三","周四","周五","周六","周日"][weekday]
    }

    private func lesson(_ item: CourseOccurrence) -> some View {
        let teaching = store.activeRole == .teacher
            ? store.course(withID: item.courseID, in: item.termID ?? store.activeTermID)?.teaching : nil
        let room = CourseLivePlan.knownRoom(item.room).map(NowStatus.shorten) ?? ""
        let moved = !room.isEmpty && CourseLivePlan.changedFrom(item) != nil
        let time = ScheduleRules.time(item.start) + "–" + ScheduleRules.time(item.end)
        let when = timing(item)
        let location = CourseDisplay.weekLocation(room, teaching: teaching)
        let heading = moved ? "改到 \(location)" : item.title
        let subtitle = CourseDisplay.details([time, moved ? item.title : location])
        let spokenRoom = CourseDisplay.weekLocation(CourseDisplay.room(item.room) ?? "地点待确认", teaching: teaching)
        let summary = CourseDisplay.details([when, item.title, teaching?.weekCaption,
            item.wasRescheduled ? "已调课" : nil, ScheduleRules.lessonDay(item.start),
            "\(ScheduleRules.time(item.start)) 至 \(ScheduleRules.time(item.end))",
            moved ? "改到 \(spokenRoom)" : spokenRoom, CourseLivePlan.changedFrom(item).map { "原教室 \($0)" },
            plan.conflictIDs.contains(item.id) ? "时间冲突" : nil], separator: "，")
        return Button { open(item) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    if item.wasRescheduled {
                        Image(systemName: "arrow.turn.up.right").accessibilityHidden(true)
                    }
                    Text(item.wasRescheduled ? "已调课 · \(when)" : when)
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                HStack(spacing: 6) {
                    Text(heading).font(.title3.weight(.bold))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .minimumScaleFactor(0.86)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                        .foregroundStyle(DesignSystem.inkNote).accessibilityHidden(true)
                }
                if let teaching {
                    let group = teaching.groupLabel.isEmpty ? teaching.weekTask ?? "" : teaching.groupLabel
                    if !group.isEmpty {
                        Text(group).font(.subheadline.weight(.semibold))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            .truncationMode(.middle).minimumScaleFactor(0.88)
                    }
                }
                Text(subtitle).font(.subheadline.weight(.medium)).monospacedDigit()
                    .foregroundStyle(DesignSystem.inkTitle)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .minimumScaleFactor(0.88)
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(.rect)
        }
        .foregroundStyle(DesignSystem.inkTitle)
        .buttonStyle(CampusPressStyle())
        .accessibilityLabel(summary)
        .accessibilityHint("查看这一次的课程详情")
        .accessibilityIdentifier("schedule.focus")
    }

    private var overview: some View {
        let total = plan.items.count
        let teachingDays = (0..<7).filter { plan.count(on: $0) > 0 }.count
        let title: String = if plan.isThisWeek {
            total == 0 ? "这周没有课" : "这周的课上完了"
        } else if total == 0 {
            "第 \(week) 周没有课"
        } else if plan.completed == total {
            "第 \(week) 周已结束"
        } else {
            "第 \(week) 周 · \(total) 次课"
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.title3.weight(.bold))
            if teachingDays > 0 {
                Text("\(teachingDays) 天有课 · \(7 - teachingDays) 天无课")
                    .font(.subheadline)
                    .foregroundStyle(DesignSystem.inkNote)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(DesignSystem.inkTitle)
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let item = plan.focus { lesson(item) } else { overview }
            if store.showsCharacter && typeSize <= .xxLarge {
                WeekArtButton(scene: scene)
                    .frame(minWidth: 102, maxWidth: typeSize > .large ? 114 : 140)
                    .frame(height: typeSize > .large ? 66 : 81)
                    .padding(4)
                    .background { CampusDrawingPaper(theme: store.appearance.theme) }
                    .clipShape(.rect(cornerRadius: 15, style: .continuous))
                    .id(scene)
            }
        }
        .padding(.leading, 17)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .background(DesignSystem.inkFocus)
        .clipShape(.rect(cornerRadius: 23, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .strokeBorder(DesignSystem.inkTitle.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Keep the character and the timetable targets separate. No polling or repeat
/// animations. A change of week or scene cancels the previous interaction.
struct WeekArtButton: View {
    let scene: WeekCampusScene
    @Environment(PreviewStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.campusSuppressMotion) private var suppressMotion
    @State private var response = false

    private var interactive: Bool {
        !reduceMotion && !suppressMotion && store.appearance.allowsCharacterInteraction
    }

    private var art: some View {
        WeekCampusArt(persona: store.appearance.persona, density: store.appearance.density,
                      scene: scene, ink: DesignSystem.drawingInk,
                      paper: DesignSystem.drawingPaper,
                      response: interactive && response)
    }

    var body: some View {
        Group {
            if interactive {
                Button {
                    guard !response else { return }
                    withAnimation(.easeOut(duration: 0.26)) { response = true }
                } label: {
                    Color.clear.overlay { art }.contentShape(.rect)
                }
                .buttonStyle(CampusPressStyle())
                .accessibilityLabel(store.appearance.persona.title)
                .accessibilityHint("轻点与角色互动")
                .accessibilityIdentifier("schedule.character")
                .sensoryFeedback(.selection, trigger: response) { _, new in new }
            } else {
                art
            }
        }
        .task(id: response) {
            guard response else { return }
            do { try await Task.sleep(for: .milliseconds(1150)) } catch { return }
            withAnimation(.easeInOut(duration: 0.25)) { response = false }
        }
        .onChange(of: phase) { if phase != .active { response = false } }
        .onChange(of: store.appearance) { response = false }
        .onDisappear { response = false }
    }
}
