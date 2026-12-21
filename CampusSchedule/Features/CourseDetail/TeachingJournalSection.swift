import SwiftUI

/// The original week identifies the notes. The actual lesson identifies when and where to teach.
struct TeachingLesson: Identifiable, Equatable {
    let week: Int
    let occurrenceID: String
    let start: Date
    let end: Date
    let room: String
    let changed: Bool
    let cancelled: Bool

    var id: Int { week }

    var dateLabel: String {
        let calendar = ScheduleRules.calendar
        let weekday = CourseSearch.weekdayName((calendar.component(.weekday, from: start) + 5) % 7)
        let date = "\(calendar.component(.month, from: start)) 月 \(calendar.component(.day, from: start)) 日"
        let prefix = changed ? "原第 \(week) 周" : "第 \(week) 周"
        return "\(prefix) · \(date) \(weekday)"
    }

    var detail: String {
        if cancelled { return "已停课 · 保留本次记录" }
        let location = CourseDisplay.room(room).map { " · \($0)" } ?? ""
        return (changed ? "已调至 " : "") + "\(ScheduleRules.time(start))–\(ScheduleRules.time(end))\(location)"
    }

    @MainActor
    static func options(for course: DemoCourse, in termID: String, store: PreviewStore) -> [Self] {
        guard let term = store.termContents[termID], term.role == .teacher else { return [] }
        var lessons: [Int: Self] = [:]
        for item in store.occurrences(in: termID) where item.courseID == course.id {
            guard let week = store.originalWeek(for: item, in: termID) else { continue }
            lessons[week] = Self(week: week, occurrenceID: item.id, start: item.start, end: item.end,
                                 room: item.room, changed: item.wasRescheduled, cancelled: false)
        }
        // 停课不出现在课表中，但已写的教案仍须可读可改。
        let calendar = ScheduleRules.calendar
        for change in term.exceptions where change.courseID == course.id && change.cancelled {
            let day = calendar.startOfDay(for: change.day)
            let week = ScheduleRules.week(on: day, semesterStart: term.startDate)
            guard lessons[week] == nil, course.weeks.contains(week),
                  (calendar.component(.weekday, from: day) + 5) % 7 == course.weekday else { continue }
            let id = "\(course.id):\(Int(day.timeIntervalSince1970))"
            lessons[week] = Self(week: week, occurrenceID: id, start: day, end: day,
                                 room: course.room, changed: false, cancelled: true)
        }
        return lessons.values.sorted { $0.start == $1.start ? $0.week < $1.week : $0.start < $1.start }
    }
}

struct TeachingPlanSnapshot: Identifiable {
    let termID: String
    let course: DemoCourse
    let lesson: TeachingLesson
    let original: TeachingRecord?

    var id: String { "\(termID):\(course.id):\(lesson.week)" }
}

struct TeachingJournalSection: View {
    let course: DemoCourse
    let termID: String
    let occurrenceID: String?

    @Environment(PreviewStore.self) private var store
    @State private var chosenWeek: Int?
    @State private var editor: TeachingPlanSnapshot?
    @State private var saveCount = 0

    var body: some View {
        let options = TeachingLesson.options(for: course, in: termID, store: store)
        Section {
            if let lesson = selection(in: options) {
                let record = store.teachingRecord(courseID: course.id, week: lesson.week, in: termID)
                lessonChooser(lesson, in: options)
                planRow(lesson, record: record)
            } else {
                Text("暂无可选课次，请检查上课周次。")
                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
            }
        } header: {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("备课与进度").fixedSize()
                    Spacer()
                    taskCode.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("备课与进度")
                    taskCode
                }
            }
            .textCase(nil)
            .font(.headline)
            .foregroundStyle(DesignSystem.inkTitle)
        }
        .listRowBackground(DesignSystem.inkCard)
        .sheet(item: $editor) { snapshot in
            TeachingRecordEditor(snapshot: snapshot) {
                chosenWeek = snapshot.lesson.week
                saveCount += 1
            }
        }
        .sensoryFeedback(.success, trigger: saveCount)
    }

    @ViewBuilder private var taskCode: some View {
        if let code = course.teaching?.taskCode, !code.isEmpty {
            Text("任务号 \(code)").font(.footnote).foregroundStyle(DesignSystem.inkNote)
                .textSelection(.enabled)
        }
    }

    private func selection(in options: [TeachingLesson]) -> TeachingLesson? {
        if let chosenWeek, let picked = options.first(where: { $0.week == chosenWeek }) { return picked }
        if let occurrenceID, let tapped = options.first(where: { $0.occurrenceID == occurrenceID }) { return tapped }
        return options.first(where: { !$0.cancelled && $0.end > store.now })
            ?? options.last(where: { !$0.cancelled }) ?? options.last
    }

    @ViewBuilder
    private func lessonChooser(_ lesson: TeachingLesson, in options: [TeachingLesson]) -> some View {
        if options.count > 1 {
            Menu {
                ForEach(options) { choice in
                    let record = store.teachingRecord(courseID: course.id, week: choice.week, in: termID)
                    Button {
                        chosenWeek = choice.week
                    } label: {
                        Text(choice.dateLabel)
                        if choice.changed || choice.cancelled {
                            Text(choice.detail)
                        } else if let record {
                            Text(record.prepared ? "已备课" : "有记录")
                        }
                        if choice.week == lesson.week { Image(systemName: "checkmark") }
                    }
                }
            } label: {
                lessonLabel(lesson, selectable: true)
            }
            .accessibilityLabel("切换备课课次")
            .accessibilityValue("\(lesson.dateLabel)，\(lesson.detail)")
            .accessibilityIdentifier("teacher.lesson")
        } else {
            lessonLabel(lesson, selectable: false)
        }
    }

    private func lessonLabel(_ lesson: TeachingLesson, selectable: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(lesson.dateLabel).font(.headline).foregroundStyle(DesignSystem.inkTitle)
                if lesson.occurrenceID != occurrenceID || lesson.changed || lesson.cancelled {
                    Text(lesson.detail).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if selectable {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func planRow(_ lesson: TeachingLesson, record: TeachingRecord?) -> some View {
        let prepared = record?.prepared == true
        let status = prepared ? "已备课" : (record == nil ? "未备课" : "已记录")
        let action = store.storageReadOnly ? "查看记录" : (record == nil ? "开始备课" : "查看与编辑")
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                editor = .init(termID: termID, course: course, lesson: lesson, original: record)
            } label: {
                HStack(spacing: 10) {
                    Label(action, systemImage: "square.and.pencil")
                        .font(.body.weight(.medium)).foregroundStyle(DesignSystem.inkTitle)
                    Spacer(minLength: 0)
                    HStack(spacing: 5) {
                        if prepared { Image(systemName: "checkmark.circle.fill") }
                        Text(status)
                    }
                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(record == nil && store.storageReadOnly)
            .accessibilityLabel(action)
            .accessibilityValue(status)
            .accessibilityIdentifier("teacher.prepare")
            if let record {
                if !record.topic.isEmpty {
                    Text(record.topic).lineLimit(2)
                        .font(.callout).foregroundStyle(DesignSystem.inkTitle)
                        .accessibilityIdentifier("teacher.topicPreview")
                } else if !record.materials.isEmpty {
                    Text("准备 · \(record.materials)").lineLimit(2)
                        .font(.callout).foregroundStyle(DesignSystem.inkTitle)
                }
                if !record.progress.isEmpty {
                    Text("进度 · \(record.progress)").lineLimit(2)
                        .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                } else if !record.grading.isEmpty {
                    Text("批改 · \(record.grading)").lineLimit(2)
                        .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                }
            }
        }
    }
}
