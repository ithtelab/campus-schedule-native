import SwiftUI

@MainActor
extension PeriodDraft where Period == DemoPeriod {
    var maximumCount: Int {
        if !canRestore, !periods.isEmpty, DemoPeriod.extending(periods, to: periods.count + 1) == nil {
            return periods.count
        }
        return PreviewStore.supportedPeriodRange.upperBound
    }

    @discardableResult
    mutating func resize(to count: Int) -> Bool {
        resize(to: count) { DemoPeriod.extending($0, to: $1) }
    }
}

struct TermDatePreview: View {
    let term: TermSummary
    let otherTerms: [TermSummary]

    var body: some View {
        let first = ScheduleRules.lessonDay(term.startDate, includeYear: true)
        let last = ScheduleRules.lessonDay(term.endDate, includeYear: true)
        let overlaps = term.overlappingTerms(in: otherTerms)
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                Text("\(first) 至 \(last)").fixedSize()
                VStack(alignment: .leading, spacing: 3) {
                    Text("开学  \(first)")
                    Text("期末  \(last)")
                }
            }
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("开学 \(first)，学期末 \(last)")
            if let overlap = overlaps.first {
                let others = overlaps.count > 1 ? "等 \(overlaps.count) 个学期" : ""
                Label("与「\(overlap.name)」\(others)日期重叠，提醒和组件会按日期选择学期。",
                      systemImage: "calendar.badge.exclamationmark")
            }
        }
        .font(.footnote)
        .foregroundStyle(DesignSystem.inkNote)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct AcademicSettingsView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var start = Date()
    @State private var weeks = 20
    @State private var clock = PeriodDraft<DemoPeriod>([])
    private var periods: [DemoPeriod] { clock.periods }
    @State private var termID = ""
    @State private var original: PreviewStore.TermContent?
    @State private var pendingReview: AcademicReview?
    @State private var dismissAfterReview = false
    @State private var saveError: String?
    private var hasName: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isMonday: Bool { ScheduleRules.calendar.component(.weekday, from: start) == 2 }

    private var editingIssue: String? {
        if store.storageReadOnly || store.pendingCloudConflict != nil {
            return store.storageIssue ?? "请先在「数据与同步」里核对课表。"
        }
        guard let original else { return nil }
        guard store.activeTermID == termID, store.termContents[termID] == original else {
            return "学期已切换或内容已变化，请重新打开「学期与作息」后再编辑。"
        }
        return nil
    }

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

    /// 让 Stepper 用 Int 绑定数量，而不是直接编辑数组。
    private var countBinding: Binding<Int> {
        Binding(get: { max(1, periods.count) }, set: { target in
            clock.resize(to: target)
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                if let editingIssue {
                    Section { Label(editingIssue, systemImage: "exclamationmark.circle") }
                } else if let saveError {
                    Section { Label(saveError, systemImage: "exclamationmark.circle").font(.footnote) }
                }
                Section {
                    TextField("学期名称", text: $name)
                    if !hasName { Text("请填写学期名称。").font(.footnote).foregroundStyle(.secondary) }
                    DatePicker("第一周周一", selection: $start, displayedComponents: .date)
                    if !isMonday {
                        Button("改为所选日期的周一", systemImage: "calendar.badge.exclamationmark") {
                            start = TermSelection.firstMonday(containing: start)
                        }
                    }
                    Stepper("共 \(weeks) 个教学周", value: $weeks, in: 1...53)
                    if isMonday, let original, editingIssue == nil {
                        TermDatePreview(term: .init(id: termID, name: name, startDate: start, totalWeeks: weeks),
                                        otherTerms: store.terms(for: original.role))
                            .accessibilityIdentifier("academic.term-range")
                    }
                } header: { Text("学期") }
                footer: { Text("更改第一周周一后，课表日期会随之调整。") }

                Section {
                    Stepper("共 \(periods.count) 节", value: countBinding,
                            in: PreviewStore.supportedPeriodRange.lowerBound...clock.maximumCount)
                        .accessibilityIdentifier("academic.period-count")
                    if clock.maximumCount < PreviewStore.supportedPeriodRange.upperBound {
                        Text("当天剩余时间不足以追加一节课，请先调整最后一节的下课时间。").font(.footnote)
                    }
                } header: { Text("节次数量") }
                footer: {
                    Text(clock.canRestore ? "保存前再增加节次，可恢复刚收起的上课和下课时间。" : "按学校作息设置。多数学校为 8–14 节。")
                }

                ForEach(groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.range, id: \.self) { index in
                            if periods.indices.contains(index) { PeriodTimeRow(index: index, periods: $clock.periods) }
                        }
                    }
                }
            }
            .navigationTitle("学期与作息").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: reviewChanges)
                    .disabled(!valid || original == nil || editingIssue != nil)
                }
            }
            .task {
                guard termID.isEmpty, let term = store.termContents[store.activeTermID] else { return }
                name = term.name
                start = term.startDate
                weeks = term.totalWeeks
                clock = PeriodDraft(term.periods)
                termID = store.activeTermID
                original = term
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
        .tint(DesignSystem.toolbarTint)
        .environment(\.calendar, ScheduleRules.calendar)
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
        .presentationDetents([.large])
    }

    private func reviewChanges() {
        guard valid, editingIssue == nil, let original else { return }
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
        guard valid, original != nil, editingIssue == nil else { return false }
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
        !store.storageReadOnly && store.pendingCloudConflict == nil
            && termID == store.activeTermID && store.termContents[termID] == review.original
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
