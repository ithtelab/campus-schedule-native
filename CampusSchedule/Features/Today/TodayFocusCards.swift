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
            .frame(height: height)
            .background { CampusDrawingPaper(theme: store.appearance.theme) }
            .clipShape(.rect(cornerRadius: 15, style: .continuous))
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
    let open: () -> Void
    @Environment(PreviewStore.self) private var store
    private var model: CourseLivePresentation { .init(course: course, now: now) }
    private var moved: Bool { model.originalRoom != nil && model.phase == .upcoming }
    private var active: Bool { model.phase == .inClass }
    private var minutes: Int { max(1, Int(ceil((active ? course.end : course.start).timeIntervalSince(now) / 60))) }

    private var kind: InkSceneKind {
        InkSceneKind.course(course, now: now)
    }
    private var eyebrow: String {
        if moved { return "临时换教室" }
        if active { return "上课中 · \(model.detail)" }
        if course.wasRescheduled { return "本次安排已调整" }
        return minutes > 90 ? "下一节课" : "\(minutes) 分钟后上课"
    }
    private var subtitle: String {
        if active { return "\(ScheduleRules.time(course.end)) 下课  ·  还剩 \(minutes) 分钟" }
        if moved { return "\(course.title)  ·  \(model.timeRange)" }
        return "\(model.timeRange)  ·  \(model.room)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if !moved {
                TodayInkScene(kind: kind, height: 130).padding(.horizontal, 12).id(kind)
            }
            Button(action: open) {
                VStack(spacing: 7) {
                    HStack(spacing: 6) {
                        if moved { Image(systemName: "arrow.turn.up.right") }
                        Text(eyebrow)
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(DesignSystem.inkNote)
                    Text(model.headline).font(.title.weight(.semibold))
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
                    } else if active, let note = model.note {
                        Text(note).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
                .contentShape(.rect)
            }
            .foregroundStyle(DesignSystem.inkTitle)
            .buttonStyle(CampusPressStyle())
            .accessibilityIdentifier("today.focus")
            .accessibilityHint("查看课程详情")
            if moved {
                TodayInkScene(kind: .stairs, height: 109).padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 10)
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

struct TodayTaskCard: View {
    let task: AgendaTask
    let now: Date
    let featured: Bool
    let displayedDate: Date
    let open: () -> Void
    let complete: () -> Void
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var size
    private var overdue: Bool { task.due < now }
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
                                    Text(task.courseTitle).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Text(task.title).font(.title.weight(.semibold))
                                Label(deadline, systemImage: overdue ? "exclamationmark.clock" : "clock")
                                    .font(.body.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        } else {
                            InkAgendaLabel(symbol: icon, title: task.title, note: task.courseTitle, time: deadline)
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
                .accessibilityLabel("完成\(task.title)")
                .accessibilityIdentifier("today.task.toggle.\(task.title)")
            }
            .padding(.leading, featured ? 20 : 16)
            .padding(.trailing, featured ? 14 : 6)
            .padding(.top, featured ? 20 : 11)
            .padding(.bottom, featured ? 4 : 11)

            if featured {
                TodayInkScene(kind: .homework, height: 133)
                    .padding(.horizontal, 14).padding(.bottom, 12)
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
            if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(.secondary) }
        }
    }
    private var deadline: some View {
        Text(time).font(.subheadline.weight(.medium).monospacedDigit())
    }
}
