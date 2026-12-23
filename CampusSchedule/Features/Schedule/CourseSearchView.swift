import SwiftUI

/// 普通结果按整门课程聚合。临时调课另外列出具体日期，避免把临时教室当成整学期安排。
struct CourseSearchView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var selection: Selection?

    private struct Selection: Identifiable {
        let id: String
        let termID: String
        var occurrence = false
    }

    private func assignment(for item: CourseOccurrence) -> TeachingAssignment? {
        guard store.activeRole == .teacher else { return nil }
        return store.course(withID: item.courseID, in: item.termID ?? store.activeTermID)?.teaching
    }

    private func results() -> (courses: [CourseSearch.Hit], changes: [CourseOccurrence]) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let teaching = store.activeRole == .teacher
        let relevant = store.courses.map {
            SearchableCourse(id: $0.id, title: $0.title, teacher: teaching ? "" : $0.teacher, room: $0.room,
                             weekday: $0.weekday, startPeriod: $0.startPeriod,
                             endPeriod: $0.endPeriod, weeks: $0.weeks, teaching: teaching ? $0.teaching : nil)
        }
        // 结果页没有分页入口，不能用搜索组件默认的前 40 组。
        let hits = CourseSearch.search(relevant, query: text, totalWeeks: store.totalWeeks, limit: relevant.count)
        guard !store.exceptions.isEmpty, !text.isEmpty else { return (hits, []) }
        let changes = store.occurrences.filter { item in
            guard item.wasRescheduled else { return false }
            if CourseSearch.matches(query: text, title: item.title, teacher: teaching ? "" : item.teacher,
                                    room: item.room, teaching: assignment(for: item)) { return true }
            guard let previous = item.originalRoom else { return false }
            return CourseSearch.matches(query: text, title: "", teacher: "", room: previous)
        }
        return (hits, changes)
    }

    var body: some View {
        let matches = results()
        let schedule = WeekCourseChanges(week: store.selectedWeek, semesterStart: store.semesterStart,
                                         exceptions: store.exceptions, occurrences: store.occurrences)
        NavigationStack {
            Group {
                if store.courses.isEmpty {
                    ContentUnavailableView("这个学期还没有课程", systemImage: "magnifyingglass")
                } else if matches.courses.isEmpty && matches.changes.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List {
                        if !matches.changes.isEmpty {
                            Section("调课安排") {
                                ForEach(matches.changes) { item in
                                    Button {
                                        selection = Selection(id: item.id, termID: store.activeTermID, occurrence: true)
                                    } label: {
                                        adjustmentRow(item)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("schedule.search.adjustment.\(item.id)")
                                }
                            }
                        }
                        ForEach(matches.courses) { hit in
                            Section {
                                ForEach(hit.variants) { variant in
                                    row(variant, hit: hit, statuses: schedule.statuses(for: variant.id))
                                }
                            } header: {
                                header(hit)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("搜索课程")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: store.activeRole == .teacher ? "课程、教学班、校区、教室或任务号" : "课程名、教师或教室")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
            .sheet(item: $selection) { selected in
                if let course = resolve(selected) {
                    CourseDetailView(course: course, linkedTermID: selected.termID)
                } else {
                    NavigationStack {
                        ContentUnavailableView("课程已更新", systemImage: "calendar.badge.exclamationmark")
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) { Button("完成") { selection = nil } }
                            }
                    }
                }
            }
        }
    }

    private func resolve(_ selected: Selection) -> DemoCourse? {
        if !selected.occurrence { return store.course(withID: selected.id, in: selected.termID) }
        guard let item = store.occurrences(in: selected.termID).first(where: { $0.id == selected.id }) else { return nil }
        return store.displayCourse(item, in: selected.termID)
    }

    private func header(_ hit: CourseSearch.Hit) -> some View {
        HStack(spacing: 10) {
            if store.showsCharacter && !typeSize.isAccessibilitySize {
                InkBadge(symbol: .course(hit.title), size: 30).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(hit.title).font(.headline).foregroundStyle(.primary)
                if let caption = hit.teaching?.weekCaption, !caption.isEmpty {
                    Text(caption).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                }
                let description = CourseDisplay.details([hit.teacher, CourseDisplay.weekLocation(hit.room, teaching: hit.teaching)])
                if !description.isEmpty { Text(description).font(.subheadline).foregroundStyle(DesignSystem.inkNote) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .textCase(nil)
    }

    private func adjustmentRow(_ item: CourseOccurrence) -> some View {
        let teaching = assignment(for: item)
        let room = CourseDisplay.weekLocation(CourseDisplay.room(item.room) ?? "地点待确认", teaching: teaching)
        let date = ScheduleRules.lessonDay(item.start)
        let original = CourseLivePlan.changedFrom(item)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.headline)
                if let caption = teaching?.weekCaption, !caption.isEmpty {
                    Text(caption).font(.subheadline.weight(.medium))
                }
                Text("\(date) · \(store.time(item.start))–\(store.time(item.end))")
                    .font(.subheadline.monospacedDigit())
                Text(room).font(.subheadline.weight(.medium))
                if let original {
                    Text("原教室 \(original)").font(.caption).foregroundStyle(DesignSystem.inkNote)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            disclosure
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CourseDisplay.details([item.title, teaching?.weekCaption, "已调课", date,
            "\(store.time(item.start)) 至 \(store.time(item.end))", room, original.map { "原教室 \($0)" }],
            separator: "，"))
    }

    private func row(_ variant: CourseSearch.Variant, hit: CourseSearch.Hit,
                     statuses: [WeekCourseChanges.Status]) -> some View {
        let week = store.activeTermID == store.todayTermID && store.selectedWeek == store.currentWeek
            ? "本周" : "第 \(store.selectedWeek) 周"
        let changed = statuses.contains { status in
            if case .regular = status { return false }
            return true
        }
        let status = statuses.isEmpty ? "\(week)未排课" : statuses.map {
            statusText($0, week: week, teaching: hit.teaching)
        }.joined(separator: "\n")
        let location = CourseDisplay.weekLocation(hit.room, teaching: hit.teaching)
        return Button {
            selection = Selection(id: variant.id, termID: store.activeTermID)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(variant.slot).foregroundStyle(.primary)
                    Text(variant.weeksText).font(.caption).foregroundStyle(DesignSystem.inkNote)
                    Text(status)
                        .font(changed ? .subheadline.weight(.semibold) : .caption)
                        .foregroundStyle(changed ? DesignSystem.inkTitle : DesignSystem.inkNote)
                        .monospacedDigit()
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                disclosure
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CourseDisplay.details([hit.title, hit.teaching?.weekCaption, variant.slot,
            variant.weeksText, hit.teacher, changed && !location.isEmpty ? "原定地点 \(location)" : location,
            status], separator: "，"))
        .accessibilityIdentifier("schedule.search.course.\(variant.id)")
    }

    private func statusText(_ status: WeekCourseChanges.Status, week: String,
                            teaching: TeachingAssignment?) -> String {
        switch status {
        case .cancelled(let change):
            return "\(week)停课 · \(ScheduleRules.lessonDay(change.day, includeWeekday: false))"
        case .regular(let item):
            return "\(week) · \(store.time(item.start))–\(store.time(item.end))"
        case .rescheduled(let item), .incoming(let item):
            let label: String
            let actualWeek = ScheduleRules.week(on: item.start, semesterStart: store.semesterStart)
            if case .incoming = status {
                label = "已调课 · 调入\(week)"
            } else if actualWeek != store.selectedWeek {
                label = "\(week)已调课 · 改到第 \(actualWeek) 周"
            } else {
                label = "\(week)已调课"
            }
            let time = "\(ScheduleRules.lessonDay(item.start)) \(store.time(item.start))–\(store.time(item.end))"
            let room = CourseDisplay.weekLocation(CourseDisplay.room(item.room) ?? "地点待确认", teaching: teaching)
            return CourseDisplay.details([label, time, room])
        }
    }

    private var disclosure: some View {
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
    }
}
