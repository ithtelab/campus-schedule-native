import SwiftUI

/// 按实际课次查看选中日期。即使切换了学期，新增和详情也仍绑定打开时的学期。
struct WeekDaySheet: View {
    let date: Date
    let termID: String
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var route: Route?

    private enum Route: Identifiable {
        case add
        case detail(DemoCourse)

        var id: String {
            switch self {
            case .add: "add"
            case .detail(let course): "detail." + course.id
            }
        }
    }

    private var title: String {
        let calendar = ScheduleRules.calendar
        let weekday = (calendar.component(.weekday, from: date) + 5) % 7
        return "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日 \(CourseSearch.weekdayName(weekday))"
    }

    private var courses: [DemoCourse] {
        let calendar = ScheduleRules.calendar
        return store.occurrences(in: termID)
            .filter { calendar.isDate($0.start, inSameDayAs: date) }
            .sorted(by: ScheduleRules.chronological)
            .compactMap { store.displayCourse($0, in: termID) }
    }

    private struct DayChange: Identifiable {
        /// 与正常课次一样，id 指向原课次，sourceID 指向整门课程。
        let course: DemoCourse
        let note: String
        var id: String { course.id }
    }

    /// 只解释原定今天、实际不在今天的课。换教室和当天换时段留在正常课次中。
    private var dayChanges: [DayChange] {
        let calendar = ScheduleRules.calendar
        guard let term = store.termContents[termID],
              term.exceptions.contains(where: { calendar.isDate($0.day, inSameDayAs: date) }) else { return [] }
        let week = ScheduleRules.week(on: date, semesterStart: term.startDate)
        let weekday = (calendar.component(.weekday, from: date) + 5) % 7
        let changes = WeekCourseChanges(week: week, semesterStart: term.startDate,
                                        exceptions: term.exceptions, occurrences: store.occurrences(in: termID))
        return term.courses.filter { $0.weekday == weekday && $0.weeks.contains(week) }
            .sorted { ($0.startTime, $0.id) < ($1.startTime, $1.id) }
            .compactMap { course in
                guard let status = changes.statuses(for: course.id).first else { return nil }
                switch status {
                case .cancelled(let change) where calendar.isDate(change.day, inSameDayAs: date):
                    guard let item = change.cancelledDisplayOccurrence(title: course.title, startTime: course.startTime,
                                                                       endTime: course.endTime, room: course.room),
                          let cancelled = store.displayCourse(item, in: termID) else { return nil }
                    let day = calendar.isDate(item.start, inSameDayAs: date) ? "" : "\(ScheduleRules.lessonDay(item.start)) "
                    return DayChange(course: cancelled, note: "已停课 · \(day)\(cancelled.startTime)–\(cancelled.endTime)")
                case .rescheduled(let item) where !calendar.isDate(item.start, inSameDayAs: date):
                    guard let moved = store.displayCourse(item, in: termID) else { return nil }
                    let room = CourseDisplay.weekLocation(CourseDisplay.room(item.room) ?? "地点待确认", teaching: moved.teaching)
                    let time = "\(ScheduleRules.lessonDay(item.start)) \(moved.startTime)–\(moved.endTime)"
                    return DayChange(course: moved, note: "已调课 · 改到 \(time) · \(room)")
                default:
                    return nil
                }
            }
    }

    var body: some View {
        let items = courses
        let changes = dayChanges
        let empty = items.isEmpty && changes.isEmpty
        let validDay = store.terms.contains { $0.id == termID && $0.contains(date) }
        NavigationStack {
            Group {
                if !validDay {
                    ContentUnavailableView("学期已更新", systemImage: "calendar.badge.exclamationmark")
                } else if empty {
                    emptyDay
                } else {
                    agenda(items, changes: changes)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DesignSystem.inkCanvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if validDay && !empty && !store.storageReadOnly {
                    ToolbarItem(placement: .topBarLeading) {
                        addButton.labelStyle(.iconOnly)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("schedule.day.done")
                }
            }
            .sheet(item: $route) { destination in
                switch destination {
                case .add:
                    CourseEditorView(targetTermID: termID, suggestedDay: date)
                case .detail(let course):
                    CourseDetailView(course: course, linkedTermID: termID)
                }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var addButton: some View {
        Button("添加课程", systemImage: "plus") {
            if !store.beginCalendarIfNeeded(.manualForDay(date), in: termID) { route = .add }
        }
            .accessibilityHint("为\(title)添加课程")
            .accessibilityIdentifier("schedule.day.add")
    }

    private var emptyDay: some View {
        ScrollView {
            VStack(spacing: 18) {
                if store.showsCharacter {
                    CampusPaperScene(kind: .bench, appearance: store.appearance)
                        .aspectRatio(3, contentMode: .fit).frame(maxWidth: 300)
                }
                Text("这天没课").font(.title3.weight(.semibold))
                if !store.storageReadOnly {
                    addButton.buttonStyle(.bordered).controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity).padding(22)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }

    private func agenda(_ items: [DemoCourse], changes: [DayChange]) -> some View {
        let groups = ScheduleRules.overlapGroups(items.map { (start: $0.startTime, end: $0.endTime) })
        let conflicts = Set(groups.filter { $0.count > 1 }.flatMap { $0 }.map { items[$0].id })
        let time = termID == store.todayTermID && ScheduleRules.calendar.isDate(date, inSameDayAs: store.now)
            ? store.timeText : nil
        return ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(items) { course in
                    let ongoing = time.map { course.startTime <= $0 && $0 < course.endTime } ?? false
                    row(course, ongoing: ongoing, conflict: conflicts.contains(course.id))
                }
                ForEach(changes) { change in
                    Button { route = .detail(change.course) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(CourseDisplay.details([change.course.title, change.course.teaching?.weekCaption]))
                                .font(.headline)
                            Text(change.note).font(.subheadline.weight(.medium)).foregroundStyle(DesignSystem.inkNote)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(16)
                        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 18))
                        .contentShape(.rect)
                    }
                    .buttonStyle(CampusPressStyle())
                    .accessibilityHint("查看课程详情")
                    .accessibilityIdentifier("schedule.day.change.\(change.course.sourceID ?? change.course.id)")
                }
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
    }

    private func row(_ course: DemoCourse, ongoing: Bool, conflict: Bool) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: 14))
        let room = CourseLivePlan.knownRoom(course.room) ?? "地点待确认"
        let location = CourseDisplay.weekLocation(room, teaching: course.teaching)
        let original: String? = course.originalRoom.flatMap {
            course.wasRescheduled && ScheduleRules.needsMove(from: $0, to: room) == true ? $0 : nil
        }
        let note = [ongoing ? "正在上课" : "", conflict ? "时间冲突" : "",
                    course.wasRescheduled ? "已调课" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let summary = CourseDisplay.details([course.title, course.teaching?.weekCaption, ScheduleRules.lessonDay(date),
            "\(course.startTime) 至 \(course.endTime)", location, original.map { "原教室 \($0)" }, note],
            separator: "，")
        let muted = DesignSystem.inkNote
        return Button { route = .detail(course) } label: {
            HStack(spacing: 10) {
                layout {
                    if stacked {
                        Text("\(course.startTime)–\(course.endTime)")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(muted)
                    } else {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(course.startTime).font(.subheadline.weight(.semibold))
                            Text(course.endTime).font(.caption).foregroundStyle(muted)
                        }
                        .monospacedDigit().fixedSize()
                    }
                    if !stacked && store.showsCharacter {
                        InkBadge(symbol: .course(course.title), size: 32, ink: DesignSystem.inkTitle)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(course.title).font(.headline)
                        if let caption = course.teaching?.weekCaption, !caption.isEmpty {
                            Text(caption).font(.subheadline.weight(.medium))
                        }
                        Text(original == nil ? location : "改到 \(location)")
                            .font(.subheadline).foregroundStyle(muted)
                        if let original {
                            Text("原教室 \(original)").font(.caption).foregroundStyle(muted)
                        }
                        if !note.isEmpty {
                            Text(note).font(.caption.weight(.semibold))
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(muted).accessibilityHidden(true)
            }
            .foregroundStyle(DesignSystem.inkTitle)
            .padding(16)
            .background(ongoing ? DesignSystem.inkFocus : DesignSystem.inkCard, in: .rect(cornerRadius: 18))
            .overlay {
                if ongoing {
                    RoundedRectangle(cornerRadius: 18)
                        .strokeBorder(DesignSystem.inkTitle.opacity(0.8), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(CampusPressStyle())
        .accessibilityLabel(summary)
        .accessibilityHint("查看本次课程")
        .accessibilityIdentifier("schedule.day.course.\(course.sourceID ?? course.id)")
    }
}
