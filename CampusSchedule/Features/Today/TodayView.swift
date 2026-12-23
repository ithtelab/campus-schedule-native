import SwiftUI

private struct CombinedTodayKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 合并只影响从今日页进入的课次。课表和组件仍以它们自己的身份为准。
    var combinedToday: Bool {
        get { self[CombinedTodayKey.self] }
        set { self[CombinedTodayKey.self] = newValue }
    }
}

struct TodayView: View {
    var permitsPreviewSheets = true
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.campusSuppressMotion) private var suppressMotion
    @AppStorage("campus.combineAgenda") private var combineAgenda = false
    @State private var previewCombined = false
    @State private var selection: Date?
    @State private var pickingDate = false
    @State private var draftDate = Date()
    @State private var expanded = false
    @State private var detail: Detail?
    @State private var editorTarget: CourseDayTarget?
    @State private var newTerm: NewTermPlan<DemoPeriod>?
    @State private var gap: TermGap?
    @State private var preferredCourse: CourseOccurrenceKey?
    @State private var importDestination: AcademicImportDestination?
    @State private var showingTaskOverview = false
    @State private var focusHidden = false
    @State private var undo: Completion?
    @State private var message: String?
    @State private var feedback = 0

    private struct Detail: Identifiable {
        var course: DemoCourse
        var termID: String
        var id: String { termID + "/" + course.id }
    }

    private struct Completion {
        let id = UUID()
        var task: CourseTask
        var termID: String
    }

    private struct DayScope: Equatable {
        let date: Date
        let role: ScheduleRole
        let combined: Bool
    }

    private struct TermGap {
        let day: Date
        let term: TermSummary
        let role: ScheduleRole
        let importing: Bool
    }

    private var calendar: Calendar { ScheduleRules.calendar }
    private var date: Date { selection ?? store.now }
    private var combineSelection: Binding<Bool> { store.isPreview ? $previewCombined : $combineAgenda }
    private var combined: Bool { store.hasBothRoles && combineSelection.wrappedValue }
    private var teachingOnly: Bool { !combined && store.activeRole == .teacher }
    private var freeToday: String { teachingOnly ? "今天没有授课安排" : "今天没课" }
    private var termID: String { store.agendaTermID(on: date) }
    private var term: TermSummary? { store.terms.first { $0.id == termID } }
    private var visibleTerms: [TermSummary] {
        guard combined else { return term.map { [$0] } ?? [] }
        return ScheduleRole.allCases.compactMap { role in
            guard let id = store.systemTermID(at: date, role: role) else { return nil }
            return store.allTerms.first { $0.id == id }
        }
    }
    private func roleLabel(for id: String) -> String? {
        combined ? store.termContents[id]?.role.title : nil
    }
    private var motion: Animation? { reduceMotion || suppressMotion ? nil : .easeInOut(duration: 0.21) }

    var body: some View {
        let plan = store.inkDay(on: date, combined: combined)
        let agenda = TodayAgendaPresentation(day: plan, now: store.now, role: store.activeRole, preferred: preferredCourse)
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 21) {
                        calendarStrip(plan).id("day-start")
                        AcademicStatusNotice(termID: termID, destination: $importDestination)
                        focusArea(plan, agenda: agenda)
                        if !agenda.ongoing.isEmpty { group("进行中", rows: agenda.ongoing) }
                        if plan.isToday { milestones }
                        if !agenda.remaining.isEmpty {
                            group(plan.isToday ? "接下来" : "当天安排", rows: agenda.remaining)
                        }
                        if !plan.finished.isEmpty { finished(plan.finished) }
                        if let upcoming = plan.upcoming { nextDay(upcoming) }
                        if let exam = plan.laterExam { group("近期考试", rows: [.exam(exam)]) }
                        if !plan.otherTasks.isEmpty { group("临近截止", rows: plan.otherTasks.map(InkDay.Row.task)) }
                        if plan.overdueCount > 0 {
                            Button { showingTaskOverview = true } label: {
                                HStack(spacing: 10) {
                                    InkBadge(symbol: .task, size: 24)
                                    Text("\(plan.overdueCount) 项待办已逾期").font(.subheadline.weight(.medium))
                                    Spacer(minLength: 2)
                                    chevron
                                }
                                .frame(minHeight: 50).padding(.horizontal, 16)
                                .background(DesignSystem.inkCard, in: .rect(cornerRadius: 17))
                                .contentShape(.rect)
                            }
                            .buttonStyle(CampusPressStyle())
                            .accessibilityIdentifier("today.overdue")
                            .accessibilityHint("打开待办总览")
                        }
                        if plan.isToday { summary }
                        Color.clear.frame(height: 1).id("agenda-end")
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                }
                .coordinateSpace(name: "todayScroll")
                .background(DesignSystem.inkCanvas)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let undo {
                        confirmation(undo)
                            .padding(.horizontal, 14).padding(.vertical, 3)
                            .frame(maxWidth: 620)
                            .background(.regularMaterial, in: .rect(cornerRadius: 20))
                            .padding(.horizontal, 15).padding(.bottom, 8)
                    }
                }
                .overlay(alignment: .top) {
                    if focusHidden, let lesson = agenda.focusCourses.first, !typeSize.isAccessibilitySize {
                        if let title = agenda.groupTitle {
                            Button {
                                withAnimation(motion) { proxy.scrollTo("day-start", anchor: .top) }
                            } label: {
                                Label(title, systemImage: "chevron.up")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .frame(maxWidth: 642, minHeight: 46)
                                    .background(.regularMaterial, in: .rect(cornerRadius: 17))
                            }
                            .buttonStyle(.plain).padding(.horizontal, 15)
                            .accessibilityHint("返回并列课程")
                        } else {
                            pinned(lesson)
                        }
                    }
                }
                .onChange(of: DayScope(date: plan.date, role: store.activeRole, combined: combined)) {
                    expanded = false
                    focusHidden = false
                    preferredCourse = nil
                    undo = nil
                    proxy.scrollTo("day-start", anchor: .top)
                }
                .onChange(of: plan.focus?.id) { focusHidden = false }
                .task {
                    #if targetEnvironment(simulator)
                    guard store.isPreview, permitsPreviewSheets else { return }
                    switch ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SHEET"] {
                    case "course": addCourse()
                    case "detail":
                        if let item = ScheduleRules.next(in: plan.courses, now: store.now) { open(item) }
                    default: break
                    }
                    if ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SCROLL"] == "1" {
                        try? await Task.sleep(for: .milliseconds(700))
                        proxy.scrollTo("agenda-end", anchor: .bottom)
                    }
                    #endif
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        draftDate = date
                        pickingDate = true
                    } label: {
                        HStack(spacing: 6) {
                            Text(weekCaption).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                            Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                        }
                    }
                    .accessibilityHint("选择日期")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("待办总览", systemImage: "checklist") { showingTaskOverview = true }
                    Button(store.activeRole == .teacher ? "添加授课" : "添加课程", systemImage: "plus") {
                        addCourse()
                    }
                    .accessibilityHint("在「\(store.activeRole.title)」添加\(ScheduleRules.lessonDay(date))的课程")
                    .disabled(store.storageReadOnly)
                }
            }
            .sheet(item: $detail) { selected in
                CourseDetailView(course: selected.course, linkedTermID: selected.termID)
                    .environment(\.combinedToday, combined)
            }
            .sheet(item: $editorTarget) { target in CourseEditorView(dayTarget: target) }
            .sheet(item: $newTerm) { plan in NewTermView(plan: plan) }
            .alert("所选日期不在学期内", isPresented: Binding(
                get: { gap != nil }, set: { if !$0 { gap = nil } }
            ), presenting: gap) { item in
                Button("新建学期") {
                    if store.activeRole == item.role { newTerm = store.newTermPlan(suggestedDay: item.day) }
                }
                if item.term.startDate > item.day {
                    Button(item.importing ? "导入到「\(item.term.name)」" : "查看「\(item.term.name)」第一周") {
                        guard store.activeRole == item.role, store.terms.contains(item.term) else { return }
                        if item.importing { beginImport(in: item.term.id) }
                        else { select(item.term.startDate) }
                    }
                }
                Button("重选日期") {
                    draftDate = item.day
                    pickingDate = true
                }
                Button("取消", role: .cancel) {}
            } message: { item in
                Text("\(item.role.title) · \(ScheduleRules.lessonDay(item.day, includeYear: true))\n\(item.term.name) · \(item.term.courseDateRange)")
            }
            .sheet(item: $importDestination) { destination in
                ImportView(showChangesOnOpen: destination == .changes)
            }
            .sheet(isPresented: $showingTaskOverview) { CourseTaskOverviewView(combined: combined) }
            .sheet(isPresented: $pickingDate) { dateSheet }
            .alert("待办未更新", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("知道了", role: .cancel) { message = nil }
            } message: { Text(message ?? "") }
            .sensoryFeedback(.selection, trigger: feedback)
            .task(id: undo?.id) {
                guard let id = undo?.id else { return }
                do { try await Task.sleep(for: .seconds(12)) } catch { return }
                guard !Task.isCancelled, undo?.id == id else { return }
                withAnimation(motion) { undo = nil }
            }
        }
    }

    private func addCourse(importing: Bool = false) {
        guard !store.storageReadOnly, let term else { return }
        let day = calendar.startOfDay(for: date)
        guard let target = CourseDayTarget(day: day, term: term, role: store.activeRole) else {
            gap = TermGap(day: day, term: term, role: store.activeRole, importing: importing)
            return
        }
        if importing { beginImport(in: term.id) }
        else if !store.beginCalendarIfNeeded(.manualForDay(day), in: term.id) {
            editorTarget = target
        }
    }

    private func beginImport(in target: String) {
        guard !store.beginCalendarIfNeeded(.school, in: target) else { return }
        if target != store.activeTermID { store.selectTerm(target, now: store.now) }
        if store.activeTermID == target { importDestination = .sources }
    }

    private var weekCaption: String {
        if combined { return dayLabel(date) }
        let month = calendar.component(.month, from: date)
        guard let term else { return "\(month)月" }
        let week = ScheduleRules.week(on: date, semesterStart: term.startDate)
        guard week > 0 else {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: term.startDate).day ?? 0
            return "距开学 \(days) 天"
        }
        return week <= term.totalWeeks ? "\(month)月 · 第\(week)周" : "\(month)月 · 学期已结束"
    }

    private func dayLabel(_ date: Date) -> String {
        "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
    }

    private var dateSheet: some View {
        NavigationStack {
            ScrollView {
                DatePicker("查看日期", selection: $draftDate, displayedComponents: [.date])
                    .datePickerStyle(.graphical).padding(.horizontal, 12)
                ForEach(visibleTerms, id: \.id) { term in
                    Button(CourseDisplay.details([roleLabel(for: term.id), "查看学期第一周"])) {
                        select(term.startDate)
                        pickingDate = false
                    }.buttonStyle(.bordered)
                }
            }
            .navigationTitle("选择日期").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { pickingDate = false } }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { select(draftDate); pickingDate = false } }
            }
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .presentationDetents([.medium, .large])
    }

    private func select(_ newDay: Date) {
        let next = calendar.isDate(newDay, inSameDayAs: store.now) ? nil : calendar.startOfDay(for: newDay)
        guard selection != next else { return }
        feedback += 1
        withAnimation(motion) { selection = next }
    }

    private func calendarStrip(_ plan: InkDay) -> some View {
        VStack(spacing: 11) {
            HStack(spacing: 0) {
                ForEach(plan.week.indices, id: \.self) { index in
                    let day = plan.week[index]
                    let chosen = calendar.isDate(day, inSameDayAs: plan.date)
                    let weekday = ["一", "二", "三", "四", "五", "六", "日"][index]
                    Button { select(day) } label: {
                        VStack(spacing: 6) {
                            Text(weekday).font(.caption)
                            Text("\(calendar.component(.day, from: day))")
                                .font(.callout.weight(.semibold).monospacedDigit())
                        }
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .foregroundStyle(chosen ? Color.black : Color.primary.opacity(0.68))
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background {
                            if chosen { Capsule().fill(.white).frame(maxWidth: 42) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("today.day.\(index)")
                    .accessibilityLabel("\(dayLabel(day))，星期\(weekday)")
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            if !plan.isToday {
                HStack {
                    Text(verbatim: "\(calendar.component(.year, from: date))年\(dayLabel(date))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button("回到今天") { select(store.now) }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("today.return")
                }
                .padding(.horizontal, 5)
            }
            if store.hasBothRoles {
                Picker("查看安排", selection: combineSelection) {
                    Text(store.activeRole.title).tag(false)
                    Text("合并查看").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("today.combined")
                .accessibilityHint("合并显示上课与授课安排，新增课程仍归当前身份。")
            }
        }
    }

    @ViewBuilder private func focusArea(_ plan: InkDay, agenda: TodayAgendaPresentation) -> some View {
        if let focus = plan.focus {
            switch focus {
            case .course(let course):
                Group {
                    if let title = agenda.groupTitle {
                        TodayOverlappingLessons(title: title, courses: agenda.focusCourses, combined: combined,
                                                preferred: $preferredCourse, open: open)
                    } else {
                        let info = store.lessonInfo(for: course, in: course.termID ?? termID, combined: combined)
                        TodayCourseFocus(course: course, now: store.now, info: info, dayCourses: plan.courses) { open(course) }
                    }
                }
                .onGeometryChange(for: Bool.self) {
                    $0.frame(in: .named("todayScroll")).maxY < 5
                } action: { focusHidden = $0 }
            case .task(let task):
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(plan.courses.isEmpty ? freeToday : "今日待办").font(.headline)
                        Spacer()
                        Text("\(plan.taskCount) 项待办").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.horizontal, 5)
                    taskCard(task, featured: true)
                }
            case .exam(let session):
                NavigationLink { ExamSessionView(session: session) } label: {
                    VStack(spacing: 0) {
                        if store.showsCharacter && !typeSize.isAccessibilitySize {
                            CampusPaperScene(kind: .exam, appearance: store.appearance, cornerRadius: 0)
                                .frame(height: 118)
                        }
                        VStack(spacing: 8) {
                            let status = session.start <= store.now ? "正在考试" : "今天 \(ScheduleRules.time(session.start)) 开考"
                            Text(CourseDisplay.details([roleLabel(for: session.termID), status]))
                                .font(.subheadline)
                            Text(session.title).font(.title.weight(.semibold))
                            if !session.location.isEmpty { Text(session.location).font(.headline) }
                            Text("\(ScheduleRules.time(session.end)) 结束").font(.footnote)
                        }
                        .padding(18)
                    }
                    .foregroundStyle(DesignSystem.inkTitle).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .background(DesignSystem.inkFocus)
                    .clipShape(.rect(cornerRadius: 27, style: .continuous))
                    .contentShape(.rect)
                }.buttonStyle(CampusPressStyle()).accessibilityIdentifier("today.focus")
            }
        } else if plan.isToday && visibleTerms.allSatisfy({ store.courses(in: $0.id).isEmpty }) {
            firstCourse
        } else if plan.remaining.isEmpty {
            VStack(spacing: 0) {
                TodayInkScene(kind: .bench, height: 156)
                Text(emptyTitle(plan)).font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center).padding(18)
            }
            .frame(maxWidth: .infinity)
            .background(DesignSystem.inkCard)
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
        }
    }

    private func emptyTitle(_ plan: InkDay) -> String {
        if !plan.isToday { return "这天没有安排" }
        if !plan.courses.isEmpty { return teachingOnly ? "今天的授课已结束" : "今天的课上完了" }
        if plan.overdueCount > 0 { return freeToday }
        let hasCompleted = visibleTerms.contains { term in
            store.courseTasks(in: term.id).contains { task in
                task.isCompleted && task.due.map { calendar.isDate($0, inSameDayAs: plan.date) } == true
            }
        }
        return hasCompleted ? "今天就到这里" : freeToday
    }

    private var firstCourse: some View {
        VStack(spacing: 0) {
            TodayInkScene(kind: .empty, height: 106)
            Text(store.activeRole == .teacher ? "安排这个学期的授课" : "开始安排这个学期").font(.title3.weight(.semibold))
                .multilineTextAlignment(.center).padding(.horizontal, 16).padding(.vertical, 16)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Button(store.activeRole == .teacher ? "导入授课表" : "导入课表") {
                    addCourse(importing: true)
                }
                .buttonStyle(.borderedProminent).tint(.primary).foregroundStyle(DesignSystem.inverse)
                Button("手动添加") {
                    addCourse()
                }.buttonStyle(.bordered)
            }
            .controlSize(.regular).buttonBorderShape(.capsule).disabled(store.storageReadOnly)
            .padding(.horizontal, 16).padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity)
        .background(DesignSystem.inkCard)
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
    }

    @ViewBuilder private var milestones: some View {
        if !store.pinnedMilestones.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("记住这一天").font(.headline).padding(.leading, 5)
                VStack(spacing: 0) {
                    ForEach(store.pinnedMilestones) { event in
                        let reading = MilestoneCounter.read(event, now: store.now)
                        NavigationLink { MilestoneDetailView(id: event.id) } label: {
                            HStack {
                                InkAgendaLabel(symbol: .milestone(event), title: event.title,
                                    note: MilestoneFormat.dateText(reading.effectiveDate, relativeTo: store.now),
                                    time: MilestoneFormat.primary(event, reading: reading))
                                chevron
                            }
                            .frame(minHeight: 48).padding(.horizontal, 16).padding(.vertical, 9)
                            .contentShape(.rect)
                        }
                        .buttonStyle(CampusPressStyle())
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(MilestoneFormat.sentence(event, reading: reading))
                    }
                }.background(DesignSystem.inkCard, in: .rect(cornerRadius: 22))
            }
        }
    }

    private func group(_ heading: String, rows: [InkDay.Row]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading).font(.headline).padding(.horizontal, 5).accessibilityAddTraits(.isHeader)
            list(rows)
        }
    }

    private func list(_ rows: [InkDay.Row]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                if rows.first?.id != row.id { Divider().padding(.leading, typeSize.isAccessibilitySize ? 16 : 60) }
                switch row {
                case .task(let task):
                    taskCard(task, featured: false)
                case .course(let course):
                    let info = store.lessonInfo(for: course, in: course.termID ?? termID, combined: combined)
                    let moved = CourseLivePlan.changedFrom(course) != nil
                    Button { open(course) } label: {
                        rowContent(symbol: moved ? .moved : .course(course.title), title: course.title,
                                   note: info.rowNote(for: course),
                                   time: ScheduleRules.time(course.start))
                    }
                    .buttonStyle(CampusPressStyle())
                    .accessibilityHint("查看课程详情")
                case .exam(let exam):
                    let time = ScheduleRules.time(exam.start)
                    let sameDay = calendar.isDate(exam.start, inSameDayAs: date)
                    NavigationLink { ExamSessionView(session: exam) } label: {
                        rowContent(symbol: .exam, title: exam.title,
                            note: CourseDisplay.details([roleLabel(for: exam.termID), "考试", exam.location]),
                            time: sameDay ? time : "\(exam.dateLabel(relativeTo: store.now)) \(time)")
                    }
                    .buttonStyle(CampusPressStyle())
                }
            }
        }
        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 23))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private func rowContent(symbol: InkSymbol, title: String, note: String, time: String) -> some View {
        HStack(spacing: 9) {
            InkAgendaLabel(symbol: symbol, title: title, note: note, time: time)
            chevron
        }
        .frame(minHeight: 46)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(.rect)
    }

    private func finished(_ courses: [CourseOccurrence]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                withAnimation(motion) { expanded.toggle() }
            } label: {
                HStack {
                    Text("已结束 \(courses.count) 节")
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.leading, 6).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.finished")
            .accessibilityValue(expanded ? "已展开" : "已折叠")
            if expanded { list(courses.map(InkDay.Row.course)) }
        }
    }

    private func nextDay(_ next: CourseOccurrence) -> some View {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: store.now) ?? store.now
        let nextClass = teachingOnly ? "下一次授课" : "下一节课"
        let isTomorrow = calendar.isDate(next.start, inSameDayAs: tomorrow)
        // 只看下次上课日所属学期的课次，避免再次加载全部考试和待办。
        let ids = combined
            ? ScheduleRole.allCases.compactMap { store.systemTermID(at: next.start, role: $0) }
            : [next.termID ?? store.agendaTermID(on: next.start)]
        let lessons = ids.flatMap { store.occurrences(in: $0) }
        let first = TodayAgendaPresentation.upcoming(next, in: lessons, role: store.activeRole)
        let label: String
        if first.count > 1 {
            let day = isTomorrow ? "明天" : dayLabel(next.start)
            label = "\(day) \(ScheduleRules.time(next.start)) · \(first.count) 门课同时开始"
        } else {
            label = isTomorrow ? "明天第一节" : "\(dayLabel(next.start)) · \(nextClass)"
        }
        return group(label, rows: first.map(InkDay.Row.course))
    }

    @ViewBuilder private var summary: some View {
        if store.appearance.density.showsStats {
            ForEach(visibleTerms, id: \.id) { term in
                let stats = ScheduleSummary.make(occurrences: store.occurrences(in: term.id), now: store.now,
                                                 semesterStart: term.startDate)
                if stats.weekSessions + stats.monthSessions > 0 && term.contains(store.now) {
                    let counts = "本周 \(stats.weekSessions) 节 · 本月已结束 \(stats.monthCompleted)/\(stats.monthSessions) 节"
                    Text(CourseDisplay.details([roleLabel(for: term.id), counts]))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func pinned(_ course: CourseOccurrence) -> some View {
        let model = CourseLivePresentation(course: course, now: store.now)
        let info = store.lessonInfo(for: course, in: course.termID ?? termID, combined: combined)
        let action = info.role == .teacher ? "授课" : "上课"
        return Button { open(course) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CourseDisplay.details([info.roleLabel, model.headline])).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(CourseDisplay.details([model.detail, info.location.campus, info.groups]))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(course.start <= store.now ? "\(ScheduleRules.time(course.end)) 下课" : "\(ScheduleRules.time(course.start)) \(action)")
                    .font(.subheadline.monospacedDigit())
                chevron
            }
            .frame(maxWidth: 642, minHeight: 46).padding(.horizontal, 15).padding(.vertical, 6)
            .background(.regularMaterial, in: .rect(cornerRadius: 17))
        }
        .buttonStyle(.plain).padding(.horizontal, 15)
    }

    private func open(_ course: CourseOccurrence) {
        let source = course.termID ?? termID
        guard let model = store.displayCourse(course, in: source) else { return }
        feedback += 1
        detail = Detail(course: model, termID: source)
    }

    private func taskCard(_ item: AgendaTask, featured: Bool) -> some View {
        let source = item.termID ?? termID
        return TodayTaskCard(task: item, now: store.now, featured: featured, displayedDate: date,
                             roleLabel: roleLabel(for: source)) {
            if let owner = store.course(withID: item.courseID, in: source) {
                detail = Detail(course: owner, termID: source)
            }
        } complete: {
            guard let task = store.courseTasks(in: source).first(where: { $0.id.uuidString == item.id }),
                  !task.isCompleted, store.setTaskCompletion(true, matching: task, termID: source) else {
                message = store.errorMessage ?? "待办有变化，请重新查看。"
                return
            }
            var completed = task
            completed.isCompleted = true
            feedback += 1
            withAnimation(motion) { undo = Completion(task: completed, termID: source) }
        }
    }

    private func confirmation(_ item: Completion) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "checkmark.circle").accessibilityHidden(true)
            Text("已完成「\(item.task.title)」").lineLimit(2)
            Spacer(minLength: 0)
            Button("撤销") {
                if !store.setTaskCompletion(false, matching: item.task, termID: item.termID) {
                    message = "待办已被修改或删除，无法撤销。"
                }
                withAnimation(motion) { undo = nil }
            }
            .frame(minWidth: 44, minHeight: 44)
            .buttonStyle(.plain)
            .layoutPriority(1)
            .fontWeight(.semibold)
            .accessibilityIdentifier("today.undo")
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity)
    }
}
