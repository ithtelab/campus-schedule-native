import SwiftUI

struct AcademicSettingsView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var start = Date()
    @State private var weeks = 20
    @State private var periods: [DemoPeriod] = []
    @State private var termID = ""
    @State private var pendingReview: AcademicReview?
    @State private var dismissAfterReview = false
    @State private var saveError: String?
    private var hasName: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isMonday: Bool { ScheduleRules.calendar.component(.weekday, from: start) == 2 }

    private var valid: Bool {
        hasName && isMonday && PreviewStore.supportedPeriodRange.contains(periods.count)
            && periods.indices.allSatisfy { PeriodTimeRow.error(at: $0, in: periods) == nil }
    }

    /// 按上午 / 下午 / 晚上分组展示。节次数量随学校而异，因此按实际数量分组。
    private var groups: [(title: String, range: Range<Int>)] {
        let count = periods.count
        let morningEnd = min(count, 4)
        let afternoonEnd = min(count, 8)
        var result: [(String, Range<Int>)] = [("上午", 0..<morningEnd)]
        if afternoonEnd > morningEnd { result.append(("下午", morningEnd..<afternoonEnd)) }
        if count > afternoonEnd { result.append(("晚上", afternoonEnd..<count)) }
        return result
    }

    private var maxCount: Int {
        if !periods.isEmpty, DemoPeriod.extending(periods, to: periods.count + 1) == nil { return periods.count }
        return PreviewStore.supportedPeriodRange.upperBound
    }

    /// 让 Stepper 用 Int 绑定数量，而不是直接编辑数组。
    private var countBinding: Binding<Int> {
        Binding(get: { max(1, periods.count) }, set: { target in
            if let changed = DemoPeriod.extending(periods, to: target) { periods = changed }
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("学期名称", text: $name)
                    if !hasName { Text("请填写学期名称。").font(.footnote).foregroundStyle(.secondary) }
                    DatePicker("第一周周一", selection: $start, displayedComponents: .date)
                    if !isMonday {
                        Button("改为本周周一", systemImage: "calendar.badge.exclamationmark") {
                            let calendar = ScheduleRules.calendar
                            let offset = (calendar.component(.weekday, from: start) + 5) % 7
                            start = calendar.date(byAdding: .day, value: -offset, to: start) ?? start
                        }
                    }
                    Stepper("共 \(weeks) 个教学周", value: $weeks, in: 1...53)
                } header: { Text("学期") }
                footer: { Text("第一周从周一开始。设置后，课表的日期与教学周会一起调整。") }

                Section {
                    Stepper("共 \(periods.count) 节", value: countBinding,
                            in: PreviewStore.supportedPeriodRange.lowerBound...maxCount)
                    if maxCount < PreviewStore.supportedPeriodRange.upperBound {
                        Text("当天剩余时间不足以追加一节课，请先调整最后一节的下课时间。").font(.footnote)
                    }
                } header: { Text("节次数量") }
                footer: { Text("按学校作息设置。多数学校为 8–14 节。") }

                ForEach(groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.range, id: \.self) { index in
                            if periods.indices.contains(index) { PeriodTimeRow(index: index, periods: $periods) }
                        }
                    }
                }
                if let saveError { Section { Text(saveError).font(.footnote) } }
            }
            .navigationTitle("学期与作息").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: reviewChanges)
                    .disabled(!valid || store.storageReadOnly || termID != store.activeTermID)
                }
            }
            .task {
                guard termID.isEmpty else { return }
                name = store.semesterName; start = store.semesterStart
                weeks = store.totalWeeks; periods = store.periods
                termID = store.activeTermID
            }
            .sheet(item: $pendingReview, onDismiss: {
                if dismissAfterReview { dismiss() }
            }) { review in
                AcademicReviewView(review: review, termID: termID) {
                    dismissAfterReview = save()
                    pendingReview = nil
                }
            }
        }
        .environment(\.calendar, ScheduleRules.calendar)
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
        .presentationDetents([.large])
    }

    private func reviewChanges() {
        guard valid, termID == store.activeTermID, let original = store.termContents[termID] else { return }
        saveError = nil
        let affected = store.academicChangeImpact(termID: termID, periodCount: periods.count, weeks: weeks)
        var conflicts: [ScheduleConflict] = []
        if let candidate = PreviewStore.academicCandidate(original, name: name, start: start, weeks: weeks, periods: periods) {
            conflicts = ScheduleConflicts.newOverlaps(before: store.occurrences(in: termID),
                after: PreviewStore.occurrences(in: candidate, termID: termID), exams: candidate.exams)
        } else if !affected.contains(where: \.crossesBoundary) {
            saveError = "未能核对新作息，请检查学期名称、开学日期和节次。"
            return
        }
        if !affected.isEmpty || !conflicts.isEmpty {
            pendingReview = .init(original: original, affected: affected, conflicts: conflicts)
        } else if save() {
            dismiss()
        }
    }

    private func save() -> Bool {
        guard store.applyAcademicSettings(termID: termID, name: name, start: start, weeks: weeks, periods: periods) else {
            saveError = store.errorMessage ?? "未能保存，请检查学期设置。"
            return false
        }
        return true
    }
}

extension PreviewStore {
    func academicChangeImpact(termID: String, periodCount: Int, weeks: Int) -> [AcademicChangeImpact] {
        guard let content = termContents[termID] else { return [] }
        let courses = content.courses.map { course in
            SearchableCourse(id: course.id, title: course.title, teacher: course.teacher, room: course.room,
                             weekday: course.weekday, startPeriod: course.startPeriod,
                             endPeriod: course.endPeriod, weeks: course.weeks)
        }
        return AcademicChangeImpact.evaluate(courses: courses, semesterStart: content.startDate,
            totalWeeks: content.totalWeeks, exceptions: content.exceptions, tasks: content.courseTasks,
            periodCount: periodCount, weeks: weeks)
    }
}

private struct AcademicReview: Identifiable {
    let id = UUID()
    let original: PreviewStore.TermContent
    let affected: [AcademicChangeImpact]
    let conflicts: [ScheduleConflict]
}

private struct AcademicReviewView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let review: AcademicReview
    let termID: String
    let onConfirm: () -> Void

    private var isCurrent: Bool {
        !store.storageReadOnly && termID == store.activeTermID && store.termContents[termID] == review.original
    }

    var body: some View {
        let blocked = review.affected.filter(\.crossesBoundary)
        NavigationStack {
            List {
                if !isCurrent {
                    Label("学期数据或访问权限已变化，请返回重新确认。", systemImage: "exclamationmark.circle")
                }
                if !blocked.isEmpty {
                    changes(blocked, title: "先处理跨学期的调课")
                } else {
                    changes(review.affected.filter(\.removesCourse), title: "将移除整门课")
                    changes(review.affected.filter { !$0.removesCourse }, title: "仅移除超出范围的安排")
                    if !review.conflicts.isEmpty {
                        Section {
                            ForEach(review.conflicts, id: \.self) { item in
                                Text(item.summary).monospacedDigit()
                            }
                        } header: { Text("新作息与这些安排重叠") }
                        footer: { Text("确认后，重叠的课程和考试都会保留。") }
                    }
                    Section {
                        Button(review.affected.isEmpty ? "仍然保存" : "移除并保存",
                               role: review.affected.isEmpty ? nil : .destructive) {
                            if isCurrent { onConfirm() }
                        }
                        .disabled(!isCurrent)
                    } footer: {
                        Text("保存前会保留一份副本，可在「数据与同步」里恢复。")
                    }
                }
            }
            .navigationTitle("确认学期调整")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("继续编辑") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func changes(_ items: [AcademicChangeImpact], title: String) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.headline)
                        Text(item.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }
}
