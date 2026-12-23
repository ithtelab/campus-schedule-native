import SwiftUI

extension TeachingAssignment {
    var weekTask: String? { taskCode.isEmpty ? nil : "任务号 \(taskCode)" }
    var weekCaption: String { CourseDisplay.details([groupLabel, weekTask]) }
}

extension CourseDisplay {
    /// 单次调课可能已把新校区写进地点，此时不能再拼上原校区。
    static func weekCampus(_ teaching: TeachingAssignment?, room: String) -> String? {
        guard let campus = teaching?.campus, !campus.isEmpty,
              !room.contains(campus), !room.contains("校区") else { return nil }
        return campus
    }

    static func weekLocation(_ room: String, teaching: TeachingAssignment?) -> String {
        details([weekCampus(teaching, room: room), room])
    }
}

struct WeekScheduleView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.campusSuppressMotion) private var suppressMotion
    @Environment(\.verticalSizeClass) private var verticalSize
    @AppStorage("schedule.showsWeekend") private var showsWeekend = ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_WEEKEND"] == "1"
    @AppStorage("schedule.showsDayList") private var showsDayList = ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_LIST"] == "1"
    @AppStorage("schedule.usesCourseColors") private var usesCourseColors = ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_WEEK_COLORS"] == "1"
    @State private var selectedDay: DaySelection?
    @State private var selectedCourse: CourseSelection?
    @State private var selectedConflict: CourseConflict?
    @State private var conflictCourse: CourseSelection?
    @State private var showingWeeks = false
    @State private var showingEditor = false
    @State private var importDestination: AcademicImportDestination?
    @State private var showingSearch = false
    @State private var showingShare = false
    @State private var undoID: UUID?
    @State private var roleSwitchError: String?
    private let days = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    private struct DaySelection: Identifiable {
        let date: Date
        let termID: String
        var id: Date { date }
    }

    private struct CalendarDay: Equatable {
        let termID: String
        let semesterStart: Date
        let day: Date
    }

    private var dayCount: Int { showsWeekend ? 7 : 5 }
    private var usesList: Bool { typeSize.isAccessibilitySize || showsDayList }
    private var scrollsHeader: Bool { typeSize.isAccessibilitySize || (usesList && verticalSize == .compact) }
    private var emptyTerm: Bool { store.courses.isEmpty }
    private var calendar: Calendar { ScheduleRules.calendar }
    private var canReturnToCurrentWeek: Bool {
        store.activeTermID == store.todayTermID && (1...store.totalWeeks).contains(store.currentWeek)
            && store.selectedWeek != store.currentWeek
    }

    private func plan(for week: Int) -> InkWeek {
        InkWeek(sortedSemester: store.occurrences, week: week, semesterStart: store.semesterStart,
                now: store.now, isCurrentTerm: store.activeTermID == store.todayTermID)
    }

    var body: some View {
        let calendarDay = CalendarDay(termID: store.activeTermID, semesterStart: store.semesterStart,
                                      day: calendar.startOfDay(for: store.now))
        // An outgoing page may finish a swipe after a widget has selected another semester.
        let selection = Binding(get: { store.selectedWeek }, set: { week in
            guard store.activeTermID == calendarDay.termID, store.semesterStart == calendarDay.semesterStart,
                  (1...store.totalWeeks).contains(week) else { return }
            store.selectedWeek = week
        })
        let current = plan(for: store.selectedWeek)
        NavigationStack {
            VStack(spacing: 0) {
                if !scrollsHeader { pageHeader(current, week: store.selectedWeek) }
                TabView(selection: selection) {
                    ForEach(1...store.totalWeeks, id: \.self) { week in
                        weekPage(week, plan: week == store.selectedWeek ? current : plan(for: week))
                            .accessibilityHidden(week != store.selectedWeek)
                            .tag(week)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .id(store.activeTermID)
            }
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .background(DesignSystem.inkCanvas)
            .onChange(of: calendarDay) { old, new in
                guard old.termID == new.termID, old.semesterStart == new.semesterStart,
                      store.activeTermID == new.termID, store.activeTermID == store.todayTermID, selectedDay == nil,
                      selectedCourse == nil, selectedConflict == nil, !showingWeeks else { return }
                let next = InkWeek.followingWeek(selected: store.selectedWeek, previousDay: old.day,
                    newDay: new.day, semesterStart: new.semesterStart, totalWeeks: store.totalWeeks)
                if next != store.selectedWeek { store.selectedWeek = next }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showingWeeks = true } label: {
                        HStack(spacing: 6) {
                            Text("第 \(store.selectedWeek) 周").font(.headline)
                            Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                        }
                        .lineLimit(1).minimumScaleFactor(0.78)
                    }
                    .accessibilityLabel("第 \(store.selectedWeek) 周")
                    .accessibilityHint("选择教学周")
                    .accessibilityIdentifier("schedule.week.picker")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        roleChoices
                        // 学期切换放在这里：课表上看到的是哪个学期，是使用中最常需要确认的事。
                        if store.terms.count > 1 {
                            Menu("切换学期", systemImage: "square.stack") {
                                ForEach(store.terms) { term in
                                    Button {
                                        store.selectTerm(term.id, now: store.now)
                                    } label: {
                                        if term.id == store.activeTermID {
                                            Label(term.name, systemImage: "checkmark")
                                        } else {
                                            Text(term.name)
                                        }
                                    }
                                }
                            }
                        }
                        Button("搜索课程", systemImage: "magnifyingglass") { showingSearch = true }
                        Button("分享课表", systemImage: "square.and.arrow.up") { showingShare = true }
                            .accessibilityIdentifier("schedule.share")
                            .disabled(store.storageReadOnly)
                        if let id = store.lastImportUndoID {
                            Button("撤销上次导入", systemImage: "arrow.uturn.backward") { undoID = id }
                                .accessibilityIdentifier("schedule.import.undo")
                        }
                        Picker("显示天数", selection: $showsWeekend) {
                            Label("显示五天", systemImage: "calendar").tag(false)
                            Label("显示七天", systemImage: "calendar").tag(true)
                        }
                        Toggle("显示课程颜色", isOn: $usesCourseColors)
                        if !typeSize.isAccessibilitySize {
                            Picker("显示方式", selection: $showsDayList) {
                                Label("周课表", systemImage: "calendar").tag(false)
                                Label("按天列表", systemImage: "list.bullet").tag(true)
                            }
                        }
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("课表显示选项")
                    .tint(DesignSystem.toolbarTint)
                    Button("添加课程", systemImage: "plus") {
                        if !store.beginCalendarIfNeeded(.manual) { showingEditor = true }
                    }
                        .tint(DesignSystem.toolbarTint)
                        .disabled(store.storageReadOnly)
                        .keyboardShortcut("n", modifiers: .command)
                }
            }
            .sheet(item: $selectedCourse) { CourseDetailView(course: $0.course, linkedTermID: $0.termID) }
            .sheet(item: $selectedConflict) { conflictList($0) }
            .sheet(item: $selectedDay) { WeekDaySheet(date: $0.date, termID: $0.termID) }
            .sheet(isPresented: $showingEditor) { CourseEditorView(targetTermID: store.activeTermID) }
            .sheet(isPresented: $showingWeeks) { WeekPickerSheet() }
            .sheet(item: $importDestination) { destination in
                ImportView(showChangesOnOpen: destination == .changes)
            }
            .sheet(isPresented: $showingSearch) { CourseSearchView() }
            .sheet(isPresented: $showingShare) { ScheduleSharingView() }
            .studentImportUndoAlert(id: $undoID)
            .alert("未能切换课表", isPresented: Binding(
                get: { roleSwitchError != nil }, set: { if !$0 { roleSwitchError = nil } }
            )) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(roleSwitchError ?? "")
            }
        }
    }

    @ViewBuilder private var roleChoices: some View {
        if store.hasBothRoles {
            Section("切换身份") {
                ForEach(ScheduleRole.allCases, id: \.self) { role in
                    Button {
                        guard role != store.activeRole else { return }
                        if !store.switchRole(role) {
                            roleSwitchError = store.errorMessage ?? "请检查学期设置后再试。"
                        }
                    } label: {
                        if role == store.activeRole {
                            Label(role.title, systemImage: "checkmark")
                        } else {
                            Text(role.title)
                        }
                    }
                    .disabled(store.storageReadOnly)
                    .accessibilityIdentifier("schedule.role.\(role.rawValue)")
                }
            }
        }
    }

    private func pageHeader(_ plan: InkWeek, week: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !emptyTerm && verticalSize != .compact {
                WeekInkHeader(plan: plan, week: week, now: store.now) { item in
                    if let course = store.displayCourse(item, in: store.activeTermID) { openCourse(course) }
                }
                .id(week)
                .padding(.top, 5)
            }
            if store.hasBothRoles || store.terms.count > 1 {
                let viewing = CourseDisplay.details([store.hasBothRoles ? store.activeRole.title : nil,
                                                     store.terms.count > 1 ? store.semesterName : nil])
                Text(viewing)
                    .font(.caption.weight(.medium)).foregroundStyle(DesignSystem.inkNote)
                    .lineLimit(1).padding(.top, 7)
                    .accessibilityLabel("正在查看 \(viewing)")
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: 5))
            layout {
                dateRange(week: week, plan: plan)
                    .frame(maxWidth: .infinity, alignment: .leading)
                weekControls
            }
            .padding(.top, 2)
            if canReturnToCurrentWeek && week == store.selectedWeek && !emptyTerm {
                FirstUseNote(.week, "点顶部的周次可跳到任意一周。想看今天，点「回到本周」。")
                    .id(week)
            }
            AcademicStatusNotice(termID: store.activeTermID, destination: $importDestination, spacingBelow: 7)
            if !showsWeekend && plan.hasWeekend {
                Button {
                    withAnimation(motion) { showsWeekend = true }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.badge.plus")
                        Text("周末有 \(plan.count(on: 5) + plan.count(on: 6)) 次课")
                        Spacer()
                        Text("显示七天")
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 13).frame(minHeight: 44)
                    .background(DesignSystem.inkCard, in: .rect(cornerRadius: 15))
                }
                .buttonStyle(CampusPressStyle())
                .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 14)
    }

    private func dateRange(week: Int, plan: InkWeek) -> some View {
        let first = store.date(week: week), last = store.date(week: week, day: 6)
        let crossesYear = !calendar.isDate(first, equalTo: last, toGranularity: .year)
        let includeYear = crossesYear || !calendar.isDate(first, equalTo: store.now, toGranularity: .year)
        let caption = "\(formattedDate(first, includeYear: includeYear)) – \(formattedDate(last, includeYear: crossesYear))"
        let count = plan.items.count
        let summary = plan.completed > 0 ? "已上 \(plan.completed)/\(count)" : "共 \(count) 次课"
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) {
                Text(caption).font(.subheadline.weight(.semibold))
                if count > 0 && plan.focus != nil {
                    Text(summary).font(.caption).foregroundStyle(DesignSystem.inkNote).monospacedDigit()
                }
            }.fixedSize(horizontal: true, vertical: false)
            Text(caption).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func formattedDate(_ date: Date, includeYear: Bool = false) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let prefix = includeYear ? "\(parts.year ?? 0)年" : ""
        return "\(prefix)\(parts.month ?? 1)月\(parts.day ?? 1)日"
    }

    private var weekControls: some View {
        HStack(spacing: 0) {
            if canReturnToCurrentWeek {
                Button("回到本周") {
                    withAnimation(motion) { store.selectedWeek = store.currentWeek }
                }
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
                .padding(.trailing, 4)
            }
            weekArrow(-1).keyboardShortcut(.leftArrow, modifiers: .command)
            weekArrow(1).keyboardShortcut(.rightArrow, modifiers: .command)
        }
        .buttonStyle(.plain)
    }

    private var motion: Animation? { reduceMotion || suppressMotion ? nil : .easeOut(duration: 0.22) }

    private func weekArrow(_ delta: Int) -> some View {
        let previous = delta < 0
        return Button {
            withAnimation(motion) { store.selectedWeek = min(store.totalWeeks, max(1, store.selectedWeek + delta)) }
        } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel(previous ? "上一周" : "下一周")
        .disabled(previous ? store.selectedWeek <= 1 : store.selectedWeek >= store.totalWeeks)
    }

    @ViewBuilder private func weekPage(_ week: Int, plan: InkWeek) -> some View {
        if emptyTerm {
            ScrollView {
                if scrollsHeader { pageHeader(plan, week: week) }
                if !typeSize.isAccessibilitySize {
                    weekdayHeader(week: week, plan: plan, columnWidth: nil)
                }
                emptyTermGuide
                if typeSize.isAccessibilitySize {
                    ForEach(0..<dayCount, id: \.self) { day in
                        let date = store.date(week: week, day: day)
                        Button { selectedDay = DaySelection(date: date, termID: store.activeTermID) } label: {
                            Text("\(days[day]) · \(formattedDate(date))")
                                .font(.body).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .accessibilityHint("打开这一天并添加课程")
                        .accessibilityIdentifier("schedule.day.\(day)")
                        .padding(.horizontal, 22)
                    }
                }
            }
        } else if usesList {
            dayList(week: week, plan: plan)
        } else {
            GeometryReader { proxy in
                let horizontal: CGFloat = 10
                let gap: CGFloat = dayCount == 7 ? 3 : 4
                let columns = CGFloat(dayCount)
                let width = max(1, (proxy.size.width - horizontal * 2 - 34 - columns * gap) / columns)
                let grid = WeekGrid(periods: store.periods, available: proxy.size.height - 64)
                let pageCourses = plan.items.filter {
                    dayCount == 7 || (calendar.component(.weekday, from: $0.start) + 5) % 7 < 5
                }.compactMap { store.displayCourse($0, in: store.activeTermID) }
                let sections = grid.sections(for: pageCourses)
                VStack(spacing: 0) {
                    weekdayHeader(week: week, plan: plan, columnWidth: width)
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            outsideTimetable(sections.separate, plan: plan, week: week)
                            timetable(week: week, plan: plan, courses: sections.grid,
                                      grid: grid, width: width, gap: gap)
                                .padding(.horizontal, horizontal)
                        }
                        .padding(.bottom, 14)
                    }
                }
            }
        }
    }

    private var emptyTermGuide: some View {
        VStack(spacing: 0) {
            if store.showsCharacter && !typeSize.isAccessibilitySize {
                WeekArtButton(scene: .planning)
                    .frame(maxWidth: 260)
                    .frame(height: 140)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background {
                        CampusDrawingPaper(theme: store.appearance.theme)
                    }
            }
            VStack(spacing: 9) {
                let teaching = store.activeRole == .teacher
                Text(teaching ? "还没有授课安排" : "还没有课程").font(.title2.weight(.bold))
                Text(teaching ? "从模板导入授课安排，或手动添加第一门课。" : "从教务系统导入，或手动添加第一门课。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Button(teaching ? "导入模板" : "导入课表") {
                        if !store.beginCalendarIfNeeded(.school) { importDestination = .sources }
                    }
                        .buttonStyle(WeekEntryStyle(primary: true))
                        .accessibilityIdentifier("schedule.empty.import")
                    Button("手动添加") {
                        if !store.beginCalendarIfNeeded(.manual) { showingEditor = true }
                    }
                        .buttonStyle(WeekEntryStyle(primary: false))
                }
                .frame(maxWidth: 320)
                .padding(.top, 11)
                .disabled(store.storageReadOnly)
                if store.needsFirstCalendar {
                    Button("确认开学日期与作息") { store.introduction = .calendar }
                        .font(.subheadline).frame(minHeight: 44)
                        .accessibilityIdentifier("schedule.empty.calibrate")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(DesignSystem.inkCard)
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
        .frame(maxWidth: 490)
        .padding(.horizontal, 15)
        .padding(.top, 15)
        .padding(.bottom, 24)
    }

    private struct WeekEntryStyle: ButtonStyle {
        let primary: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(primary ? DesignSystem.inverse : Color.primary)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(primary ? Color.primary : Color.primary.opacity(0.1), in: Capsule())
                .contentShape(.rect)
                .opacity(configuration.isPressed ? 0.65 : 1)
        }
    }

    private func weekdayHeader(week: Int, plan: InkWeek, columnWidth: CGFloat?) -> some View {
        HStack(spacing: dayCount == 7 ? 3 : 4) {
            if columnWidth != nil {
                Text("节次")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(DesignSystem.inkNote)
                    .frame(width: 34)
            }
            ForEach(0..<dayCount, id: \.self) { day in
                let date = store.date(week: week, day: day)
                let today = calendar.isDate(date, inSameDayAs: store.now)
                let count = plan.count(on: day)
                Button { selectedDay = DaySelection(date: date, termID: store.activeTermID) } label: {
                    VStack(spacing: 3) {
                        Text(String(days[day].suffix(1)))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(today ? DesignSystem.inverse.opacity(0.88) : DesignSystem.inkNote)
                        Text("\(calendar.component(.day, from: date))")
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(today ? DesignSystem.inverse : Color.primary)
                    }
                    .frame(width: 34, height: 43)
                    .background(today ? DesignSystem.accent : Color.clear, in: Capsule())
                    .frame(width: columnWidth)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(.rect)
                }
                .buttonStyle(CampusPressStyle())
                .accessibilityLabel("\(today ? "今天，" : "")\(days[day])，\(formattedDate(date))，\(count) 次课")
                .accessibilityHint("查看这一天或添加课程")
                .accessibilityIdentifier("schedule.day.\(day)")
            }
        }
        .frame(height: 50)
        .padding(.horizontal, 10)
    }

    private func timetable(week: Int, plan: InkWeek, courses: [DemoCourse],
                           grid: WeekGrid, width: CGFloat, gap: CGFloat) -> some View {
        let time = store.timeText
        return HStack(alignment: .top, spacing: gap) {
            ZStack(alignment: .top) {
                ForEach(grid.slots) { slot in
                    let active = plan.isThisWeek && time >= slot.start && time < slot.end
                    VStack(spacing: 2) {
                        Text("\(slot.id)").font(.system(size: 12, weight: .semibold))
                        Text(slot.start).font(.system(size: 10).monospacedDigit()).foregroundStyle(DesignSystem.inkNote)
                    }
                    .frame(width: 34, height: grid.stride - 4)
                    .background(active ? Color.primary.opacity(0.08) : Color.clear, in: .rect(cornerRadius: 10))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("第 \(slot.id) 节，\(slot.start) 至 \(slot.end)")
                    .offset(y: slot.y)
                }
            }
            .frame(width: 34, height: grid.height, alignment: .top)
            ForEach(0..<dayCount, id: \.self) { day in
                dayColumn(day, week: week, plan: plan, grid: grid, width: width,
                          courses: courses.filter { $0.weekday == day })
            }
        }
        .frame(height: grid.height, alignment: .top)
        .background(alignment: .topLeading) {
            // Only continuous horizontal guides cross the empty parts of the page.
            // There are no empty cell placeholders. Occupied slots cover the guides.
            ForEach(grid.slots) { slot in
                if let label = slot.group {
                    HStack(spacing: 4) {
                        Text(label).font(.system(size: 10, weight: .medium))
                            .foregroundStyle(DesignSystem.inkNote).frame(width: 34)
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5)
                    }
                    .frame(height: WeekGrid.breakHeight)
                    .offset(y: slot.y - WeekGrid.breakHeight - 2)
                } else if slot.y > 0 {
                    Rectangle().fill(Color.primary.opacity(0.052)).frame(height: 0.5)
                        .padding(.leading, 38).offset(y: slot.y - 2)
                }
            }
        }
    }

    private func dayColumn(_ day: Int, week: Int, plan: InkWeek, grid: WeekGrid,
                           width: CGFloat, courses: [DemoCourse]) -> some View {
        ZStack(alignment: .top) {
            ForEach(grid.blocks(for: courses)) { block in
                if block.items.count == 1, let course = block.items.first {
                    courseCard(course, week: week, plan: plan, grid: grid, width: width)
                } else if block.items.count == 2 && width >= 104 && block.items.allSatisfy(grid.standard) {
                    HStack(alignment: .top, spacing: 3) {
                        ForEach(block.items) { course in
                            courseCard(course, week: week, plan: plan, grid: grid, width: (width - 3) / 2)
                        }
                    }
                } else {
                    groupedCard(block, day: day, week: week, width: width, grid: grid)
                }
            }
        }
        .frame(width: width, height: grid.height, alignment: .top)
    }

    private func courseCard(_ course: DemoCourse, week: Int, plan: InkWeek, grid: WeekGrid, width: CGFloat) -> some View {
        let bounds = grid.bounds(course)
        let active = plan.activeIDs.contains(course.id)
        let ended = plan.completedIDs.contains(course.id)
        let conflict = plan.conflictIDs.contains(course.id)
        let next = plan.focus?.id == course.id
        let status = active ? "正在上课" : next ? "下一节" : ended ? "已结束" : ""
        return Button { openCourse(course) } label: {
            WeekLessonTile(course: course, width: width, height: bounds.height,
                           emphasized: active || next, active: active, ended: ended,
                           conflict: conflict, usesColor: usesCourseColors, decorated: store.showsCharacter)
                .contentShape(.rect)
        }
        .buttonStyle(CampusPressStyle())
        .accessibilityLabel(courseSummary(course, week: week, conflict: conflict, status: status))
        .accessibilityHint("查看课程详情")
        .accessibilityIdentifier("schedule.course.\(course.id)")
        .offset(y: bounds.top)
    }

    private func courseSummary(_ course: DemoCourse, week: Int, conflict: Bool, status: String) -> String {
        let date = store.date(week: week, day: course.weekday)
        let room = CourseDisplay.weekLocation(CourseDisplay.room(course.room) ?? "地点待确认", teaching: course.teaching)
        let original = course.wasRescheduled ? CourseDisplay.room(course.originalRoom) : nil
        return CourseDisplay.details([course.title, course.teaching?.weekCaption,
            course.wasRescheduled ? "已调课" : course.weekPattern.badge,
            ScheduleRules.lessonDay(date), "\(course.startTime) 至 \(course.endTime)", room,
            original.map { "原教室 \($0)" }, store.activeRole == .teacher ? nil : CourseDisplay.teacher(course.teacher),
            conflict ? "时间冲突" : nil, status], separator: "，")
    }

    private func roomText(_ course: DemoCourse) -> String {
        let location = CourseDisplay.weekLocation(CourseDisplay.room(course.shortRoom) ?? "地点待确认",
                                                  teaching: course.teaching)
        guard course.wasRescheduled, let original = CourseDisplay.room(course.originalRoom),
              ScheduleRules.needsMove(from: original, to: course.room) == true else {
            return location
        }
        return "\(location)（原 \(DemoCourse.shorten(original))）"
    }

    private func groupedCard(_ block: WeekGrid.Block, day: Int, week: Int, width: CGFloat, grid: WeekGrid) -> some View {
        let label = block.conflict ? (block.items.count > 2 ? "含冲突" : "冲突") : "相邻"
        let custom = !block.items.allSatisfy(grid.standard)
        let moved = block.items.contains(where: \.wasRescheduled)
        let start = block.items.map(\.startTime).min() ?? ""
        let end = block.items.map(\.endTime).max() ?? ""
        let caption = width < 48 ? "\(block.items.count)·\(label)" : "\(block.items.count) 门\(label)"
        return Button {
            selectedConflict = CourseConflict(block: block, termID: store.activeTermID, day: day, week: week, grid: grid)
        } label: {
            VStack(spacing: custom ? 1 : 3) {
                if !custom {
                    Image(systemName: block.conflict ? "rectangle.on.rectangle" : "list.bullet")
                }
                Text(caption).lineLimit(1).minimumScaleFactor(0.7)
                if custom {
                    Text(start).monospacedDigit().lineLimit(1).minimumScaleFactor(0.84)
                    Text(end).monospacedDigit().lineLimit(1).minimumScaleFactor(0.84)
                }
                if moved && block.bottom - block.top >= (custom ? 64 : 50) {
                    Text("有调课").font(.system(size: 10, weight: .medium))
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .frame(width: width, height: block.bottom - block.top)
            .background(DesignSystem.inkCard, in: .rect(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Color.primary.opacity(0.42), style: StrokeStyle(lineWidth: 1.1, dash: [4, 2])) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CourseDisplay.details([ScheduleRules.lessonDay(store.date(week: week, day: day)),
            "\(start) 至 \(end)", "\(block.items.count) 门课程\(label)", moved ? "有调课" : nil], separator: "，"))
        .accessibilityHint("查看这些课程")
        .accessibilityIdentifier(block.conflict ? "schedule.conflict" : "schedule.neighbors")
        .offset(y: block.top)
    }

    private struct CourseConflict: Identifiable {
        let block: WeekGrid.Block
        let termID: String
        let day: Int
        let week: Int
        let grid: WeekGrid
        var id: String { block.id }
    }

    private struct CourseSelection: Identifiable {
        let course: DemoCourse
        let termID: String
        var id: String { course.id }
    }

    private func openCourse(_ course: DemoCourse) {
        selectedCourse = CourseSelection(course: course, termID: store.activeTermID)
    }

    private func conflictList(_ conflict: CourseConflict) -> some View {
        // 详情里可以调课、停课或删除，返回时重新取仍在该组内的课。
        let daily = store.courses(in: conflict.week).filter { $0.weekday == conflict.day && conflict.grid.contains($0) }
        let latest = conflict.grid.blocks(for: daily).first { $0.id == conflict.id && $0.items.count > 1 }
        let summary = plan(for: conflict.week)
        let hasConflict = latest?.conflict ?? conflict.block.conflict
        return NavigationStack {
            Group {
                if let latest, store.activeTermID == conflict.termID {
                    List(latest.items) { course in
                        Button {
                            conflictCourse = CourseSelection(course: course, termID: conflict.termID)
                        } label: {
                            courseRow(course, week: conflict.week, active: summary.activeIDs.contains(course.id),
                                      conflict: summary.conflictIDs.contains(course.id))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("schedule.conflict.course.\(course.sourceID ?? course.id)")
                    }
                } else {
                    ContentUnavailableView("课表已更新", systemImage: "calendar.badge.checkmark",
                                           description: Text("返回课表查看最新安排。"))
                }
            }
            .navigationTitle(hasConflict ? "冲突课程" : "相邻课程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { selectedConflict = nil } }
            }
            .sheet(item: $conflictCourse) { CourseDetailView(course: $0.course, linkedTermID: $0.termID) }
        }
    }

    private func dayList(week: Int, plan: InkWeek) -> some View {
        let weekCourses = plan.items.compactMap { store.displayCourse($0, in: store.activeTermID) }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if scrollsHeader { pageHeader(plan, week: week) }
                ForEach(0..<dayCount, id: \.self) { day in
                    let daily = weekCourses.filter { $0.weekday == day }
                    let dayDate = store.date(week: week, day: day)
                    let today = calendar.isDate(dayDate, inSameDayAs: store.now)
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            selectedDay = DaySelection(date: dayDate, termID: store.activeTermID)
                        } label: {
                            HStack(spacing: 7) {
                                Text(today ? "今天" : days[day]).font(.headline)
                                Text(formattedDate(dayDate)).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                                Spacer(minLength: 0)
                                Text(daily.isEmpty ? "无课" : "\(daily.count) 次课")
                                    .font(.caption.weight(.medium)).foregroundStyle(DesignSystem.inkNote)
                                Image(systemName: "chevron.right").font(.caption2.bold())
                            }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .buttonStyle(CampusPressStyle())
                        .accessibilityIdentifier("schedule.day.\(day)")
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(daily) { course in
                                if course.id != daily.first?.id { Divider() }
                                Button { openCourse(course) } label: {
                                    courseRow(course, week: week, active: plan.activeIDs.contains(course.id),
                                              conflict: plan.conflictIDs.contains(course.id))
                                }
                                .buttonStyle(CampusPressStyle())
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 19))
                    }
                    .padding(.horizontal, 14)
                }
            }
            .padding(.bottom, 22)
        }
    }

    private func courseRow(_ course: DemoCourse, week: Int, active: Bool, conflict: Bool) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 12))
        let note = CourseDisplay.details([active ? "上课中" : nil, conflict ? "时间冲突" : nil,
            course.wasRescheduled ? "已调课" : course.weekPattern.badge,
            store.activeRole == .teacher ? course.teaching?.weekTask : CourseDisplay.teacher(course.teacher)])
        return HStack(spacing: 8) {
            layout {
                if stacked {
                    Text("\(course.startTime)–\(course.endTime)").font(.subheadline.monospacedDigit())
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(course.startTime).font(.subheadline.weight(.semibold))
                        Text(course.endTime).font(.caption).foregroundStyle(DesignSystem.inkNote)
                    }
                    .monospacedDigit().fixedSize()
                    if store.showsCharacter {
                        InkBadge(symbol: .course(course.title), size: 27, ink: DesignSystem.inkTitle)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if usesCourseColors { Circle().fill(course.color.accentColor).frame(width: 7, height: 7) }
                        Text(course.title).font(.headline)
                    }
                    if let group = course.teaching?.groupLabel, !group.isEmpty {
                        Text(group).font(.subheadline.weight(.semibold))
                    }
                    Text(roomText(course)).font(.subheadline)
                    if !note.isEmpty { Text(note).font(.caption).foregroundStyle(DesignSystem.inkNote) }
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(DesignSystem.inkNote)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(courseSummary(course, week: week, conflict: conflict, status: active ? "上课中" : ""))
    }

    @ViewBuilder private func outsideTimetable(_ courses: [DemoCourse], plan: InkWeek, week: Int) -> some View {
        if !courses.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("自定义时段").font(.caption.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(courses) { course in
                    Button {
                        openCourse(course)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(course.title).font(.subheadline.weight(.semibold))
                            if let caption = course.teaching?.weekCaption, !caption.isEmpty {
                                Text(caption).font(.subheadline)
                            }
                            Text("\(days[course.weekday]) · \(course.startTime)–\(course.endTime) · \(roomText(course))")
                                .font(.caption).foregroundStyle(DesignSystem.inkNote)
                            let status = CourseDisplay.details([course.wasRescheduled ? "已调课" : nil,
                                plan.conflictIDs.contains(course.id) ? "时间冲突" : nil])
                            if !status.isEmpty {
                                Text(status).font(.caption.weight(.semibold))
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(courseSummary(course, week: week,
                        conflict: plan.conflictIDs.contains(course.id), status: plan.activeIDs.contains(course.id) ? "上课中" : ""))
                    .accessibilityHint("查看课程详情")
                }
            }
            .padding(12)
            .background(DesignSystem.inkCard, in: .rect(cornerRadius: 16))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }
}
