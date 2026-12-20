import SwiftUI

struct WeekScheduleView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.verticalSizeClass) private var verticalSize
    @AppStorage("schedule.showsWeekend") private var showsWeekend = ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_WEEKEND"] == "1"
    @AppStorage("schedule.showsDayList") private var showsDayList = false
    @State private var selectedCourse: CourseSelection?
    @State private var selectedConflict: CourseConflict?
    @State private var conflictCourse: CourseSelection?
    @State private var showingWeeks = false
    @State private var showingEditor = false
    @State private var showingImport = false
    @State private var showingSearch = false
    private let days = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    private let rowHeight: CGFloat = 56
    private let groupGap: CGFloat = 22
    private var dayCount: Int { showsWeekend ? 7 : 5 }
    private var usesList: Bool { typeSize.isAccessibilitySize || showsDayList }
    private var scrollsHeader: Bool { typeSize.isAccessibilitySize || (usesList && verticalSize == .compact) }
    /// 网格总高度：按实际节次数计算，额外的高度来自上下午之间的分组间隔。
    private var totalHeight: CGFloat {
        CGFloat(max(1, store.periods.count)) * rowHeight + groupGap * CGFloat(periodGroupMarks.count)
    }

    var body: some View {
        @Bindable var calendar = store
        NavigationStack {
            Group {
                if store.courses.isEmpty && !store.isPreview {
                    emptyTermGuide
                } else {
                    VStack(spacing: 0) {
                        if !scrollsHeader { pageHeader }
                        TabView(selection: $calendar.selectedWeek) {
                            ForEach(1...store.totalWeeks, id: \.self) { week in
                                weekPage(week).tag(week)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .id(store.activeTermID)
                    }
                }
            }
            .background(DesignSystem.inkCanvas)
            .navigationTitle("课表").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("这一周的课").font(.headline).accessibilityAddTraits(.isHeader)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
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
                        Picker("显示天数", selection: $showsWeekend) {
                            Label("显示五天", systemImage: "calendar").tag(false)
                            Label("显示七天", systemImage: "calendar").tag(true)
                        }
                        if !typeSize.isAccessibilitySize {
                            Picker("显示方式", selection: $showsDayList) {
                                Label("周课表", systemImage: "calendar").tag(false)
                                Label("按天列表", systemImage: "list.bullet").tag(true)
                            }
                        }
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("课表显示选项")
                    .tint(DesignSystem.toolbarTint)
                    Button("添加课程", systemImage: "plus") { showingEditor = true }
                        .tint(DesignSystem.toolbarTint)
                        .keyboardShortcut("n", modifiers: .command)
                }
            }
            .sheet(item: $selectedCourse) { CourseDetailView(course: $0.course, linkedTermID: $0.termID) }
            .sheet(item: $selectedConflict) { conflictList($0) }
            .sheet(isPresented: $showingEditor) { CourseEditorView() }
            .sheet(isPresented: $showingWeeks) { weekPicker }
            .sheet(isPresented: $showingImport) { ImportView() }
            .sheet(isPresented: $showingSearch) { CourseSearchView() }
        }
    }

    @ViewBuilder private var termName: some View {
        if store.terms.count > 1 {
            Text(store.semesterName)
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .accessibilityLabel("正在查看：\(store.semesterName)")
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.selectedWeek == store.currentWeek && verticalSize != .compact {
                nowStatusBar
            }
            termName.padding(.horizontal, 20).padding(.top, 8)
            weekHeader
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func weekPage(_ week: Int) -> some View {
        if usesList { dayList(week: week) }
        else {
            GeometryReader { geometry in
                // iPad 全屏时单日列会被拉到 200 点以上，课程卡里的两行文字显得很空。
                // 限制内容宽度并居中，让五天网格保持手机上的疏密比例。
                let available = min(geometry.size.width, Self.maximumContentWidth)
                let width = max(1, (available - 24 - 33 - CGFloat(dayCount) * 4) / CGFloat(dayCount))
                let pageCourses = store.courses(in: week).filter { (0..<dayCount).contains($0.weekday) }
                let sections = Dictionary(grouping: pageCourses, by: fitsTimetable)
                VStack(spacing: 0) {
                    weekdayHeader(width: width, week: week)
                    ScrollView(.vertical) {
                        outsideTimetable(sections[false] ?? [])
                        timetable(width: width, week: week, courses: sections[true] ?? []).padding(.bottom, 20)
                    }
                }
                .background(DesignSystem.inkCard)
                .frame(width: available)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    /// 五天网格超过这个宽度后不再变宽，只增加两侧留白。
    private static let maximumContentWidth: CGFloat = 620

    private var canReturnToCurrentWeek: Bool {
        (1...store.totalWeeks).contains(store.currentWeek) && store.selectedWeek != store.currentWeek
    }

    private var weekDateRange: String {
        let start = store.date(week: store.selectedWeek)
        let end = store.date(week: store.selectedWeek, day: 6)
        let crossesYear = !ScheduleRules.calendar.isDate(start, equalTo: end, toGranularity: .year)
        return "\(formattedDate(start, includeYear: crossesYear)) — \(formattedDate(end, includeYear: crossesYear))"
    }

    private func formattedDate(_ date: Date, includeYear: Bool = false) -> String {
        var style = Date.FormatStyle.dateTime.month().day()
        if includeYear { style = style.year() }
        style.calendar = ScheduleRules.calendar
        style.timeZone = ScheduleRules.calendar.timeZone
        return date.formatted(style)
    }

    /// 切换周次时，状态条只跟随正在查看的当周，避免把今天的课误看成下周的课。
    @ViewBuilder private var nowStatusBar: some View {
        let now = store.now
        let items = store.occurrences
        let phase = NowStatus.phase(for: items, now: now)
        if let title = NowStatus.title(phase), let detail = NowStatus.detail(phase),
           let item = items.first(where: { $0.end > now && ScheduleRules.calendar.isDate($0.start, inSameDayAs: now) }),
           let course = store.displayCourse(item, in: store.activeTermID) {
            Button { openCourse(course) } label: {
                HStack(spacing: 12) {
                    if store.showsCharacter && !typeSize.isAccessibilitySize {
                        InkBadge(symbol: .course(title), size: 30).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.subheadline.weight(.semibold))
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(DesignSystem.inkCard, in: .rect(cornerRadius: 16))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.top, 6)
            .accessibilityLabel("\(title)，\(detail)")
            .accessibilityHint("查看本次课程")
        }
    }

    /// 空学期不加载后面的网格，避免旁白聚焦到被遮挡的周次按钮。
    private var emptyTermGuide: some View {
        ScrollView {
            VStack(spacing: 16) {
                termName
                if store.showsCharacter && !typeSize.isAccessibilitySize {
                    InkScene(kind: .empty, persona: store.appearance.persona, density: store.appearance.density,
                             paper: DesignSystem.inkCanvas)
                        .aspectRatio(4, contentMode: .fit).frame(maxWidth: 342)
                }
                VStack(spacing: 6) {
                    Text("还没有课程").font(.headline)
                    Text("从教务系统导入，或手动添加第一门课。")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Button("导入课表") { showingImport = true }
                        .accessibilityIdentifier("schedule.empty.import")
                    Button("手动添加") { showingEditor = true }
                }
                .buttonStyle(.bordered)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }

    private var weekSummary: String {
        let progress = NowStatus.weekProgress(for: store.occurrences, week: store.selectedWeek,
                                              semesterStart: store.semesterStart, now: store.now)
        if progress.total == 0 { return "这周无课" }
        if progress.completed == 0 { return "共 \(progress.total) 次课" }
        return "已结束 \(progress.completed)/\(progress.total) 次课"
    }

    private var weekHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Button { showingWeeks = true } label: {
                    HStack(spacing: 5) {
                        Text("第 \(store.selectedWeek) 周").font(.title3.weight(.semibold))
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .accessibilityHint("选择教学周")
                Spacer(minLength: 0)
                if canReturnToCurrentWeek && !typeSize.isAccessibilitySize {
                    backToCurrentWeek
                }
                weekArrow(-1).keyboardShortcut(.leftArrow, modifiers: .command)
                weekArrow(1).keyboardShortcut(.rightArrow, modifiers: .command)
            }
            if canReturnToCurrentWeek && typeSize.isAccessibilitySize {
                backToCurrentWeek
            }
            Text("\(weekDateRange) · \(weekSummary)")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if hasHiddenWeekendCourses {
                Button {
                    showsWeekend = true
                } label: {
                    Label("周末有课 · 显示七天", systemImage: "calendar.badge.plus")
                        .font(.footnote.weight(.medium))
                        .frame(minHeight: 44).contentShape(.rect)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).padding(.bottom, 10)
    }

    private var backToCurrentWeek: some View {
        Button { returnToCurrentWeek() } label: {
            Text("回到本周").font(.subheadline.weight(.medium))
                .frame(minHeight: 44).contentShape(.rect)
        }
    }

    private func weekArrow(_ delta: Int) -> some View {
        let previous = delta < 0
        return Button { changeWeek(delta) } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
                .font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(previous ? "上一周" : "下一周")
        .disabled(previous ? store.selectedWeek <= 1 : store.selectedWeek >= store.totalWeeks)
    }

    private func weekdayHeader(width: CGFloat, week: Int) -> some View {
        HStack(spacing: 4) {
            Text("节次").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 33)
            ForEach(0..<dayCount, id: \.self) { day in
                let isToday = week == store.currentWeek && day == (ScheduleRules.calendar.component(.weekday, from: store.now) + 5) % 7
                VStack(spacing: 5) {
                    Text(days[day]).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    Text("\(ScheduleRules.calendar.component(.day, from: store.date(week: week, day: day)))")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .frame(width: 28, height: 28)
                        .foregroundStyle(isToday ? DesignSystem.inverse : Color.primary)
                        .background(isToday ? DesignSystem.accent : Color.clear, in: Circle())
                }
                .frame(width: width).accessibilityElement(children: .combine)
                .accessibilityLabel("\(isToday ? "今天，" : "")\(days[day])，\(formattedDate(store.date(week: week, day: day)))")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func timetable(width: CGFloat, week: Int, courses: [DemoCourse]) -> some View {
        HStack(alignment: .top, spacing: 4) {
            ZStack(alignment: .top) {
                ForEach(store.periods) { period in
                    VStack(spacing: 3) {
                        Text("\(period.id)").font(.system(size: 11, weight: .medium))
                        Text(period.start).font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(width: 33, height: rowHeight, alignment: .top)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("第 \(period.id) 节，\(period.start) 至 \(period.end)")
                    .offset(y: offset(period.id) + 8)
                }
            }
            .frame(width: 33, height: totalHeight, alignment: .top)
            ForEach(0..<dayCount, id: \.self) { day in dayColumn(day, width: width, week: week, courses: courses) }
        }
        .frame(height: totalHeight, alignment: .top).padding(.horizontal, 12)
        .overlay(alignment: .topLeading) {
            ForEach(periodGroupMarks, id: \.self) { mark in
                Text(mark.label).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.leading, 16).offset(y: offset(mark.period) - 19)
            }
        }
    }

    /// 按节次的实际开始时间划分时段。
    private struct PeriodGroupMark: Hashable {
        let period: Int
        let label: String
    }

    private var periodGroupMarks: [PeriodGroupMark] {
        var marks: [PeriodGroupMark] = []
        if let afternoon = store.periods.first(where: { $0.start >= "12:00" && $0.start < "18:00" }) {
            marks.append(PeriodGroupMark(period: afternoon.id, label: "下午"))
        }
        if let evening = store.periods.first(where: { $0.start >= "18:00" }) {
            marks.append(PeriodGroupMark(period: evening.id, label: "晚上"))
        }
        return marks
    }

    /// 教室文案。调课换教室时同时给出原地点，便于对照。
    private func roomText(_ course: DemoCourse) -> String {
        let location = course.shortRoom.isEmpty ? "地点待确认" : course.shortRoom
        guard course.wasRescheduled, let original = course.originalRoom, !original.isEmpty else {
            return location
        }
        return "\(location)（原 \(DemoCourse.shorten(original))）"
    }

    /// 最短课程也保留可点面积。显示区域相交不代表实际冲突，两类情况需要不同文案。
    private struct GridBlock: Identifiable {
        let id: String
        var items: [DemoCourse]
        var top: CGFloat
        var bottom: CGFloat
        var conflict: Bool
    }

    private func blocks(for daily: [DemoCourse]) -> [GridBlock] {
        let groups = ScheduleRules.overlapGroups(daily.map { (start: $0.startTime, end: $0.endTime) })
        var blocks: [GridBlock] = []
        for indices in groups {
            let group = indices.map { daily[$0] }
            guard let first = group.first, let end = group.map(\.endTime).max() else { continue }
            let top = min(totalHeight - 44, position(first.startTime))
            let bottom = max(top + 44, position(end, isEnd: true) - 4)
            if let previous = blocks.last, previous.bottom > top {
                let last = blocks.count - 1
                blocks[last].items.append(contentsOf: group)
                blocks[last].bottom = max(previous.bottom, bottom)
                // 合并后的组中有时间不重叠的短课，不能给整组打上「冲突」标签。
                blocks[last].conflict = false
            } else {
                blocks.append(GridBlock(id: first.id, items: group, top: top, bottom: bottom, conflict: group.count > 1))
            }
        }
        return blocks
    }

    private func dayColumn(_ day: Int, width: CGFloat, week: Int, courses: [DemoCourse]) -> some View {
        let daily = courses.filter { $0.weekday == day }
        return ZStack(alignment: .top) {
            ForEach(store.periods.map(\.id), id: \.self) { period in
                Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).offset(y: offset(period))
            }
            ForEach(blocks(for: daily)) { block in
                if block.items.count == 1, let course = block.items.first {
                    courseCard(course, day: day, week: week, width: width)
                } else if block.items.count == 2 && width >= 104 {
                    HStack(alignment: .top, spacing: 3) {
                        ForEach(block.items) { course in
                            courseCard(course, day: day, week: week, width: (width - 3) / 2)
                        }
                    }
                } else {
                    groupedCard(block, day: day, week: week, width: width)
                }
            }
        }
        .frame(width: width, height: totalHeight, alignment: .top)
        .overlay(alignment: .topLeading) {
            if week == store.currentWeek, day == (ScheduleRules.calendar.component(.weekday, from: store.now) + 5) % 7,
               let nowLineOffset {
                // 当前时刻只标在列边，不要横穿课名、教室。
                Circle().fill(.primary).frame(width: 6, height: 6)
                    .background(Circle().fill(DesignSystem.inkCard).padding(-1))
                    .offset(x: -2, y: nowLineOffset - 3).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private func groupedCard(_ block: GridBlock, day: Int, week: Int, width: CGFloat) -> some View {
        let label = block.conflict ? "冲突" : "相邻"
        return Button {
            selectedConflict = CourseConflict(block: block, termID: store.activeTermID, day: day, week: week)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: block.conflict ? "rectangle.on.rectangle" : "list.bullet")
                Text("\(block.items.count) 门\(label)").lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.system(size: 11, weight: .semibold))
            .frame(width: width, height: block.bottom - block.top)
            .background(DesignSystem.inkCanvas, in: .rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(DesignSystem.rule) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(days[day])，\(block.items.count) 门课程\(label)")
        .accessibilityHint("查看这些课程")
        .accessibilityIdentifier(block.conflict ? "schedule.conflict" : "schedule.neighbors")
        .offset(y: block.top)
    }

    private struct CourseConflict: Identifiable {
        let block: GridBlock
        let termID: String
        let day: Int
        let week: Int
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
        let daily = store.courses(in: conflict.week).filter { $0.weekday == conflict.day && fitsTimetable($0) }
        let latest = blocks(for: daily).first { $0.id == conflict.id && $0.items.count > 1 }
        let hasConflict = latest?.conflict ?? conflict.block.conflict
        return NavigationStack {
            Group {
                if let latest, store.activeTermID == conflict.termID {
                    List(latest.items) { course in
                        Button {
                            conflictCourse = CourseSelection(course: course, termID: conflict.termID)
                        } label: {
                            courseRow(course)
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

    private func courseCard(_ course: DemoCourse, day: Int, week: Int, width: CGFloat) -> some View {
        let top = min(totalHeight - 44, position(course.startTime))
        let height = max(44, position(course.endTime, isEnd: true) - top - 4)
        let date = store.date(week: week, day: day)
        let ended = (ScheduleRules.date(day: date, time: course.endTime) ?? .distantFuture) <= store.now
        let ongoing = (ScheduleRules.date(day: date, time: course.startTime) ?? .distantFuture) <= store.now && !ended
        let secondaryInk = ongoing ? DesignSystem.inverse.opacity(0.86) : Color.secondary
        let hint = course.color.accentColor
        let cardFill = ongoing ? DesignSystem.accent
            : ended ? course.color.endedFill(for: scheme) : course.color.fill(for: scheme)
        let borderColor = ongoing ? DesignSystem.accent : course.color.border(for: scheme)
        let narrow = width < 55
        let tag = course.wasRescheduled ? "调课" : course.weekPattern.badge
        let showsTag = tag != nil && height >= 84
        let titleLines = height >= 135 ? 4 : height >= 96 ? 3 : height >= 50 ? 2 : 1
        return Button { openCourse(course) } label: {
            HStack(spacing: narrow ? 3 : 4) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(hint).frame(width: narrow ? 2 : 3)
                    .padding(.leading, narrow ? 2 : 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(course.title)
                        .font(.system(size: narrow ? 12 : 13, weight: .semibold))
                        .lineLimit(titleLines)
                        .minimumScaleFactor(0.86)
                        .layoutPriority(2)
                    Text(course.shortRoom.isEmpty ? "待定" : course.shortRoom)
                        .font(.system(size: narrow ? 9 : 10))
                        .lineLimit(height >= 135 ? 2 : 1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(secondaryInk)
                        .layoutPriority(1)
                    if showsTag, let tag {
                        Text(tag)
                            .font(.system(size: 9, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 2).padding(.vertical, 1)
                            .background((ongoing ? DesignSystem.inverse : hint).opacity(0.16),
                                        in: RoundedRectangle(cornerRadius: 3))
                    }
                    Spacer(minLength: 0)
                    if height >= 78 && (!showsTag || height >= 108) {
                        VStack(alignment: .leading, spacing: 0) {
                            if !narrow && (height >= 130 || (!showsTag && height >= 102)) {
                                Text(course.startTime)
                            }
                            Text(course.endTime)
                        }
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, narrow ? 2 : 4)
            }
            .padding(.vertical, height < 65 ? 3 : 5)
            .frame(width: width, height: height)
            .foregroundStyle(ongoing ? DesignSystem.inverse : Color.primary)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(borderColor, lineWidth: 0.8) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([days[day], course.title, "\(course.startTime)至\(course.endTime)",
                             roomText(course), course.teacher, tag ?? "", ongoing ? "正在上课" : ""]
            .filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityHint("查看课程详情")
        .offset(y: top)
    }

    private var nowLineOffset: CGFloat? {
        let time = store.timeText
        guard store.periods.contains(where: { time >= $0.start && time < $0.end }) else { return nil }
        return position(time)
    }

    private func dayList(week: Int) -> some View {
        let weekCourses = store.courses(in: week)
        return List {
            if scrollsHeader {
                pageHeader
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            ForEach(0..<dayCount, id: \.self) { day in
                Section("\(days[day]) · \(formattedDate(store.date(week: week, day: day)))") {
                    let daily = weekCourses.filter { $0.weekday == day }.sorted { $0.startTime < $1.startTime }
                    if daily.isEmpty { Text("没有课程").foregroundStyle(.secondary) }
                    ForEach(daily) { course in
                        Button { openCourse(course) } label: { courseRow(course) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func courseRow(_ course: DemoCourse) -> some View {
        let periods = course.startPeriod == course.endPeriod ? "第 \(course.startPeriod) 节"
            : "第 \(course.startPeriod)–\(course.endPeriod) 节"
        let detail = [course.wasRescheduled ? "已调课" : periods, course.teacher]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 12) {
            if store.showsCharacter && !typeSize.isAccessibilitySize {
                InkBadge(symbol: .course(course.title), size: 32).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(course.title).font(.headline)
                Text("\(course.startTime)–\(course.endTime) · \(roomText(course))")
                    .font(.subheadline.monospacedDigit())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }

    private func fitsTimetable(_ course: DemoCourse) -> Bool {
        guard let first = store.periods.first, let last = store.periods.last else { return false }
        return course.startTime >= first.start && course.endTime <= last.end
            && position(course.startTime) < position(course.endTime, isEnd: true)
    }

    @ViewBuilder private func outsideTimetable(_ courses: [DemoCourse]) -> some View {
        if !courses.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("节次外安排").font(.caption.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(courses) { course in
                    Button {
                        openCourse(course)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(course.title).font(.subheadline.weight(.semibold))
                            Text("\(days[course.weekday]) · \(course.startTime)–\(course.endTime) · \(roomText(course))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("查看课程详情")
                }
            }
            .padding(12)
            .background(DesignSystem.surface, in: .rect(cornerRadius: 10))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    private var weekPicker: some View {
        NavigationStack {
            List(1...store.totalWeeks, id: \.self) { week in
                Button {
                    store.selectedWeek = week
                    showingWeeks = false
                } label: {
                    HStack {
                        Text("第 \(week) 周")
                        Text(formattedDate(store.date(week: week))).foregroundStyle(.secondary)
                        Spacer()
                        if store.selectedWeek == week { Image(systemName: "checkmark") }
                    }
                    .fontWeight(store.selectedWeek == week ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .accessibilityAddTraits(store.selectedWeek == week ? .isSelected : [])
            }
            .navigationTitle("选择教学周").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showingWeeks = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func offset(_ period: Int) -> CGFloat {
        // 每个分组标记之前都留出间隔，位置与「下午/晚上」标签使用同一份数据源。
        let extra = CGFloat(periodGroupMarks.filter { period >= $0.period }.count) * groupGap
        return CGFloat(period - 1) * rowHeight + extra
    }
    private func position(_ time: String, isEnd: Bool = false) -> CGFloat {
        func minutes(_ text: String) -> Int {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 ? parts[0] * 60 + parts[1] : 0
        }
        let value = minutes(time)
        let periods = store.periods
        for (index, period) in periods.enumerated() {
            let start = minutes(period.start), end = minutes(period.end)
            // 上下午之间有额外留白。午休里的结束时间贴上节底边，开始时间贴下节顶边。
            if value < start || (value == start && isEnd) {
                if !isEnd { return offset(period.id) }
                return index == 0 ? 0 : offset(periods[index - 1].id) + rowHeight
            }
            if value < end || (value == end && isEnd) {
                return offset(period.id) + rowHeight * CGFloat(value - start) / CGFloat(max(1, end - start))
            }
        }
        return totalHeight
    }
    private func changeWeek(_ delta: Int) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            store.selectedWeek = min(store.totalWeeks, max(1, store.selectedWeek + delta))
        }
    }
    private var hasHiddenWeekendCourses: Bool {
        guard !showsWeekend else { return false }
        let saturday = ScheduleRules.calendar.startOfDay(for: store.date(week: store.selectedWeek, day: 5))
        let monday = ScheduleRules.calendar.startOfDay(for: store.date(week: store.selectedWeek, day: 7))
        return store.occurrences.contains { $0.start >= saturday && $0.start < monday }
    }
    private func returnToCurrentWeek() { store.selectedWeek = min(store.totalWeeks, max(1, store.currentWeek)) }
}
