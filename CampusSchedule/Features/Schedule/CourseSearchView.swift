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
                                    Button {
                                        selection = Selection(id: variant.id, termID: store.activeTermID)
                                    } label: { row(variant) }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(CourseDisplay.details([hit.title, hit.teaching?.weekCaption,
                                            variant.slot, variant.weeksText, hit.teacher,
                                            CourseDisplay.weekLocation(hit.room, teaching: hit.teaching)], separator: "，"))
                                        .accessibilityIdentifier("schedule.search.course.\(variant.id)")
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
                if !description.isEmpty { Text(description).font(.subheadline).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .textCase(nil)
    }

    private func adjustmentRow(_ item: CourseOccurrence) -> some View {
        let calendar = ScheduleRules.calendar
        let month = calendar.component(.month, from: item.start)
        let day = calendar.component(.day, from: item.start)
        let teaching = assignment(for: item)
        let room = CourseDisplay.weekLocation(CourseDisplay.room(item.room) ?? "地点待确认", teaching: teaching)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.headline)
                if let caption = teaching?.weekCaption, !caption.isEmpty {
                    Text(caption).font(.subheadline.weight(.medium))
                }
                Text("\(month)月\(day)日 · \(store.time(item.start))–\(store.time(item.end))")
                    .font(.subheadline.monospacedDigit())
                Text(room).font(.subheadline.weight(.medium))
                if let original = CourseLivePlan.changedFrom(item) {
                    Text("原教室 \(original)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            disclosure
        }
        .contentShape(.rect)
    }

    private func row(_ variant: CourseSearch.Variant) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(variant.slot).foregroundStyle(.primary)
                Text(variant.weeksText).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            disclosure
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private var disclosure: some View {
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
    }
}
