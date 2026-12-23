import SwiftUI

/// One touch plays one gesture belonging to this part of the day. A new day,
/// backgrounding the app or disabling motion cancels it, including the return stroke.
struct TodayInkScene: View {
    let kind: InkSceneKind
    var height: CGFloat = 102
    var identifier = "today.character"
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.campusSuppressMotion) private var suppress
    @Environment(\.scenePhase) private var phase
    @State private var gesture = 0
    @State private var responding = false

    private var interactive: Bool {
        !suppress && !reduce && store.appearance.allowsCharacterInteraction
    }
    @ViewBuilder var body: some View {
        if store.showsCharacter && !size.isAccessibilitySize {
            Group {
                if interactive {
                    Button { if !responding { gesture += 1 } } label: {
                        Color.clear.overlay { art }.contentShape(.rect)
                    }
                    .buttonStyle(CampusPressStyle())
                    .accessibilityLabel(store.appearance.persona.title)
                    .accessibilityValue(gesture == 0 ? "" : "已回应")
                    .accessibilityHint("轻点回应当前场景")
                    .accessibilityIdentifier(identifier)
                    .sensoryFeedback(.selection, trigger: gesture)
                } else {
                    art
                }
            }
            // Clip only the outer card. An inset rounded drawing leaves two
            // visible gutters at the ends of the floor line in dark mode.
            .frame(maxWidth: .infinity).frame(height: height)
            .background { CampusDrawingPaper(theme: store.appearance.theme) }
            .task(id: gesture) {
                guard gesture != 0, interactive, phase == .active else { return }
                withAnimation(.easeInOut(duration: 0.45)) { responding = true }
                do { try await Task.sleep(for: .milliseconds(1100)) }
                catch { return }
                withAnimation(.easeInOut(duration: 0.42)) { responding = false }
            }
            .onChange(of: phase) { if phase != .active { responding = false; gesture = 0 } }
            .onChange(of: interactive) { responding = false; gesture = 0 }
            .onChange(of: store.appearance.persona) { responding = false; gesture = 0 }
            .onDisappear { responding = false; gesture = 0 }
        }
    }
    private var art: some View {
        InkScene(kind: kind, persona: store.appearance.persona, density: store.appearance.density,
                 ink: DesignSystem.drawingInk, paper: DesignSystem.drawingPaper, response: responding)
    }
}

struct TodayCourseFocus: View {
    let course: CourseOccurrence
    let now: Date
    let info: TodayLessonInfo
    let dayCourses: [CourseOccurrence]
    let open: () -> Void
    @Environment(PreviewStore.self) private var store
    private var model: CourseLivePresentation { .init(course: course, now: now) }
    private var moved: Bool { model.originalRoom != nil && model.phase == .upcoming }
    private var active: Bool { model.phase == .inClass }
    private var minutes: Int { max(1, Int(ceil((active ? course.end : course.start).timeIntervalSince(now) / 60))) }

    private var kind: InkSceneKind {
        InkSceneKind.course(course, now: now)
    }
    private var location: String {
        info.location.text(shortened: true)
    }
    private var handoff: String? {
        guard active else { return nil }
        guard info.combined || info.role == .teacher else { return model.note }
        return store.lessonHandoff(after: course, in: course.termID ?? store.todayTermID,
                                   combined: info.combined, dayCourses: dayCourses)
    }
    private var eyebrow: String {
        if moved { return "临时换教室" }
        if active {
            if info.combined { return model.originalRoom == nil ? "进行中" : "进行中 · 已换教室" }
            if info.role == .teacher { return model.originalRoom == nil ? "授课中" : "授课中 · 已换教室" }
            return "上课中 · \(model.detail)"
        }
        if course.wasRescheduled { return "本次安排已调整" }
        if info.combined { return minutes > 90 ? "下一节" : "\(minutes) 分钟后开始" }
        if minutes > 90 { return info.role == .teacher ? "下一次授课" : "下一节课" }
        return info.role == .teacher ? "\(minutes) 分钟后授课" : "\(minutes) 分钟后上课"
    }
    private var subtitle: String {
        if active { return "\(ScheduleRules.time(course.end)) 下课  ·  还剩 \(minutes) 分钟" }
        if moved { return "\(course.title)  ·  \(model.timeRange)" }
        return "\(model.timeRange)  ·  \(location)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if !moved {
                TodayInkScene(kind: kind, height: 130).id(kind)
            }
            Button(action: open) {
                VStack(spacing: 7) {
                    HStack(spacing: 6) {
                        if moved { Image(systemName: "arrow.turn.up.right") }
                        Text(CourseDisplay.details([info.roleLabel, eyebrow, info.preparation]))
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(DesignSystem.inkNote)
                    Text(moved ? "改到 \(location)" : model.headline).font(.title.weight(.semibold))
                    if let groups = info.groups {
                        Text(groups).font(.headline)
                    }
                    if active && (info.role == .teacher || info.combined) {
                        Text(location).font(.body.weight(.medium))
                    }
                    HStack(spacing: 5) {
                        Text(subtitle).font(.body.weight(.medium)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption.weight(.medium))
                            .accessibilityHidden(true)
                    }
                    if moved, let original = model.originalRoom {
                        HStack(spacing: 5) {
                            Text("原教室")
                            Text(NowStatus.shorten(original)).strikethrough()
                        }
                        .font(.subheadline)
                        .foregroundStyle(DesignSystem.inkNote)
                    } else if let note = handoff {
                        Text(note).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                    }
                    if let warning = info.overlapNotice(for: course, in: dayCourses, now: now) {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(DesignSystem.inkNote)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.vertical, 18)
                .contentShape(.rect)
            }
            .foregroundStyle(DesignSystem.inkTitle)
            .buttonStyle(CampusPressStyle())
            .accessibilityIdentifier("today.focus")
            .accessibilityHint(info.role == .teacher ? "查看本次授课和备课记录" : "查看课程详情")
            if moved {
                TodayInkScene(kind: .stairs, height: 109)
            }
        }
        .frame(maxWidth: .infinity)
        .background(DesignSystem.inkFocus)
        .clipShape(.rect(cornerRadius: 29, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 29, style: .continuous)
                .strokeBorder(DesignSystem.inkTitle.opacity(0.15), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 同时上课和授课时每行都是独立入口。并列的课次只在本页临时调整顺序。
struct TodayOverlappingLessons: View {
    let title: String
    let courses: [CourseOccurrence]
    let combined: Bool
    @Binding var preferred: CourseOccurrenceKey?
    let open: (CourseOccurrence) -> Void
    @Environment(PreviewStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            if let first = courses.first {
                let kind = InkSceneKind.course(first, now: store.now)
                TodayInkScene(kind: kind, height: 92).id(kind)
            }
            Label(title, systemImage: "exclamationmark.triangle")
                .font(.headline.monospacedDigit())
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .accessibilityAddTraits(.isHeader)
            ForEach(courses, id: \.occurrenceKey) { course in
                Divider().padding(.horizontal, 16)
                row(course)
            }
        }
        .foregroundStyle(DesignSystem.inkTitle)
        .frame(maxWidth: .infinity)
        .background(DesignSystem.inkFocus)
        .clipShape(.rect(cornerRadius: 29, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 29, style: .continuous)
                .strokeBorder(DesignSystem.inkTitle.opacity(0.15), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ course: CourseOccurrence) -> some View {
        let source = course.termID ?? store.todayTermID
        let info = store.lessonInfo(for: course, in: source, combined: combined)
        let key = course.occurrenceKey
        let isFirst = key == courses.first?.occurrenceKey
        let tied = courses.contains { $0.start == course.start && $0.occurrenceKey != key }
        let active = course.start <= store.now
        let status = active ? (info.role == .teacher ? "授课中" : "上课中") : nil
        let original = CourseLivePlan.changedFrom(course).map { "原教室 \(NowStatus.shorten($0))" }
        let note = CourseDisplay.details([info.rowNote(for: course), original, status])
        let times = "\(ScheduleRules.time(course.start))–\(ScheduleRules.time(course.end))"
        return Button { open(course) } label: {
            HStack(spacing: 9) {
                InkAgendaLabel(symbol: original == nil ? .course(course.title) : .moved,
                               title: course.title, note: note, time: times)
                Image(systemName: "chevron.right").font(.footnote.weight(.medium))
                    .foregroundStyle(DesignSystem.inkNote).accessibilityHidden(true)
            }
            .frame(minHeight: 46)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(CampusPressStyle())
        .accessibilityIdentifier(isFirst ? "today.focus" : "today.focus.\(key.identifier)")
        .accessibilityLabel(CourseDisplay.details([course.title, note, times, "时间重叠"], separator: "，"))
        .accessibilityHint(tied ? "查看本次课程。长按可调整这次的显示顺序。" : "查看本次课程")
        .contextMenu {
            if tied {
                if preferred == key {
                    Button("恢复默认顺序", systemImage: "arrow.counterclockwise") { preferred = nil }
                } else {
                    Button("本次优先显示", systemImage: "arrow.up.to.line") { preferred = key }
                }
            }
        }
    }
}

struct TodayTaskCard: View {
    let task: AgendaTask
    let now: Date
    let featured: Bool
    let displayedDate: Date
    let roleLabel: String?
    let open: () -> Void
    let complete: () -> Void
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var size
    private var overdue: Bool { task.isOverdue(at: now) }
    private var courseLabel: String { CourseDisplay.details([roleLabel, task.courseTitle]) }
    private var deadline: String {
        if !featured && ScheduleRules.calendar.isDate(task.due, inSameDayAs: displayedDate) {
            return "\(ScheduleRules.time(task.due)) \(overdue ? "已逾期" : "截止")"
        }
        return CourseTaskDueLabel.text(task.due, now: now) + (overdue ? "" : " 截止")
    }
    private var icon: InkSymbol {
        let icon = InkSymbol.course(task.courseTitle)
        return icon == InkSymbol.course ? .task : icon
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                Button(action: open) {
                    Group {
                        if featured {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    InkBadge(symbol: icon, size: 22)
                                    Text(courseLabel).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                                }
                                Text(task.title).font(.title.weight(.semibold))
                                Label(deadline, systemImage: overdue ? "exclamationmark.clock" : "clock")
                                    .font(.body.monospacedDigit()).foregroundStyle(DesignSystem.inkNote)
                            }
                        } else {
                            InkAgendaLabel(symbol: icon, title: task.title, note: courseLabel, time: deadline)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .multilineTextAlignment(.leading).contentShape(.rect)
                }
                .buttonStyle(CampusPressStyle())
                .accessibilityHint("查看所属课程")
                .accessibilityIdentifier("today.course-task.\(task.title)")

                Button(action: complete) {
                    Image(systemName: "circle").font(featured ? .title : .title3)
                        .frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(CampusPressStyle())
                .disabled(store.storageReadOnly)
                .accessibilityLabel(CourseDisplay.details([roleLabel, "完成\(task.title)"]))
                .accessibilityIdentifier("today.task.toggle.\(task.title)")
            }
            .padding(.leading, featured ? 20 : 16)
            .padding(.trailing, featured ? 14 : 6)
            .padding(.top, featured ? 20 : 11)
            .padding(.bottom, featured ? 4 : 11)

            if featured {
                TodayInkScene(kind: .homework, height: 133)
            }
        }
        .padding(.bottom, featured && (size.isAccessibilitySize || !store.showsCharacter) ? 18 : 0)
        .background {
            if featured {
                DesignSystem.inkCard
                if store.showsCharacter { CampusTexture(theme: store.appearance.theme) }
            }
        }
        .clipShape(.rect(cornerRadius: featured ? 26 : 0))
    }
}

struct InkAgendaLabel: View {
    var symbol: InkSymbol
    var title: String
    var note: String
    var time: String
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 12) {
            if !size.isAccessibilitySize {
                InkBadge(symbol: symbol, size: 32)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    words.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    deadline.fixedSize()
                }
                VStack(alignment: .leading, spacing: 5) {
                    words
                    deadline
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline)
            if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(DesignSystem.inkNote) }
        }
    }
    private var deadline: some View {
        Text(time).font(.subheadline.weight(.medium).monospacedDigit())
    }
}
