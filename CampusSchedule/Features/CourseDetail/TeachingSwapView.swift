import SwiftUI

/// 只选择本学期已经排好的授课课次。备课始终跟着原课次，不跟着日期移动。
struct TeachingSwapView: View {
    let course: DemoCourse
    let termID: String
    let finish: () -> Void
    @Environment(PreviewStore.self) private var store
    @State private var lesson: CourseAdjustment
    @State private var week: Int?
    @State private var query = ""
    @State private var target: CourseAdjustment?
    @State private var targetCourse: DemoCourse?
    @State private var exchangeRooms = false
    @State private var review: TeachingSwapReview?
    @State private var receipt: TeachingSwapUndo?
    @State private var pendingUndo: TeachingSwapUndo?
    @State private var restored = false
    @State private var issue: String?

    init(course: DemoCourse, termID: String, lesson: CourseAdjustment, finish: @escaping () -> Void) {
        self.course = course
        self.termID = termID
        self.finish = finish
        _lesson = State(initialValue: lesson)
    }

    var body: some View {
        Group {
            if let review {
                confirmation(review)
            } else if let term = store.termContents[termID], term.role == .teacher, store.activeTermID == termID,
                      !lesson.cancelled,
                      CourseAdjustment(course: course, occurrenceID: lesson.id, termID: termID, store: store) == lesson {
                selection(term)
            } else {
                ContentUnavailableView("请重新选择授课课次", systemImage: "calendar.badge.exclamationmark",
                                       description: Text("请切到对应的授课学期，核对这次课的最新安排。已停课的课次需要先恢复。"))
            }
        }
        .navigationTitle(restored ? "已撤销换课" : receipt != nil ? "换课完成" : review == nil ? "换课" : "核对换课")
        .navigationBarTitleDisplayMode(.inline)
        .alert("未能完成操作", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(issue ?? "") }
        .alert("撤销这次换课？", isPresented: Binding(
            get: { pendingUndo != nil }, set: { if !$0 { pendingUndo = nil } }
        ), presenting: pendingUndo) { saved in
            Button("确认换回") { undo(saved) }
            Button("取消", role: .cancel) {}
        } message: { saved in
            let a = saved.review.firstCourse, b = saved.review.secondCourse
            let swap = saved.review.swap
            Text("两次课将一起恢复到换课前的安排。\n\n\(label(a))\n\(swap.first.scheduled.summary(for: a.teaching))\n\n\(label(b))\n\(swap.second.scheduled.summary(for: b.teaching))")
        }
    }

    private func selection(_ term: PreviewStore.TermContent) -> some View {
        let sessions = store.occurrences(in: termID).filter { $0.isTeaching == true && $0.courseID != course.id }
        let names = Dictionary(term.courses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let options = Set(sessions.map { ScheduleRules.week(on: $0.start, semesterStart: term.startDate) }).sorted()
        let sourceWeek = ScheduleRules.week(on: lesson.scheduled.start, semesterStart: term.startDate)
        let selected = week ?? (options.contains(sourceWeek) ? sourceWeek : 0)
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = sessions.filter { item in
            if selected != 0 && ScheduleRules.week(on: item.start, semesterStart: term.startDate) != selected { return false }
            let teaching = names[item.courseID]?.teaching
            let location = CourseDisplay.weekLocation(item.room, teaching: teaching)
            return filter.isEmpty || [item.title, teaching?.groupLabel ?? "", location].contains { $0.localizedCaseInsensitiveContains(filter) }
        }
        return ScrollViewReader { proxy in
            List {
                Section {
                    sessionLabel(course, slot: lesson.scheduled)
                } header: { Text("这次授课") }
                if let previous = store.teachingSwapUndo(termID: termID, occurrenceID: lesson.id) {
                    let other = previous.review.swap.first.id == lesson.id ? previous.review.secondCourse : previous.review.firstCourse
                    Section {
                        Button("撤销这次换课", systemImage: "arrow.uturn.backward") { pendingUndo = previous }
                            .accessibilityIdentifier("teaching.swap.undoPrevious")
                    } footer: {
                        Text("之前与「\(label(other))」互换过。可以先核对两边的原安排。")
                    }
                }
                if let target, let targetCourse {
                    Section {
                        sessionLabel(targetCourse, slot: target.scheduled)
                        Toggle("教室一起换", isOn: $exchangeRooms)
                            .tint(DesignSystem.switchTint).accessibilityIdentifier("teaching.swap.rooms")
                        Button("预览换课", systemImage: "arrow.left.arrow.right") {
                            preview(target, expected: targetCourse)
                        }.accessibilityIdentifier("teaching.swap.review")
                    } header: { Text("与这次课互换") } footer: {
                        Text(exchangeRooms ? "两门课互换时间和教室，教学班各自保留。" : "只交换时间，两门课仍在各自原来的教室。")
                    }
                    .id("swap-target")
                }
                if sessions.isEmpty {
                    Section {
                        ContentUnavailableView("没有其他授课可换", systemImage: "calendar",
                                               description: Text("换课需要同一学期的另一门课。只改这一次的时间或教室，请用「调课」。"))
                    }
                } else {
                    Section {
                        Picker("教学周", selection: Binding(get: { selected }, set: { week = $0 })) {
                            Text("全部周次").tag(0)
                            ForEach(options, id: \.self) { number in
                                Text("第 \(number) 周").tag(number)
                            }
                        }.accessibilityIdentifier("teaching.swap.week")
                        TextField("搜索课程、教学班或教室", text: $query)
                            .submitLabel(.search).accessibilityIdentifier("teaching.swap.search")
                        if matches.isEmpty { Text("没有匹配的授课，试试其他周次或关键词。").foregroundStyle(.secondary) }
                        ForEach(matches) { item in
                            if let other = names[item.courseID] {
                                candidate(item, other: other)
                            }
                        }
                    } header: { Text(target == nil ? "选择另一门课" : "重新选择") } footer: {
                        Text("只列出当前授课学期中其他课程的有效课次。不会更改学校教务系统。")
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .onChange(of: target?.id) { _, id in
                if id != nil { proxy.scrollTo("swap-target", anchor: .top) }
            }
        }
    }

    private func candidate(_ item: CourseOccurrence, other: DemoCourse) -> some View {
        let slot = CourseAdjustment.Slot(start: item.start, end: item.end, room: item.room)
        let overlap = item.start < lesson.scheduled.end && item.end > lesson.scheduled.start
        let selected = item.id == target?.id
        return Button {
            guard let candidate = CourseAdjustment(course: other, occurrenceID: item.id, termID: termID, store: store),
                  candidate.scheduled == slot, !candidate.cancelled else {
                issue = "这次授课已变更，请重新选择。"
                return
            }
            target = candidate
            targetCourse = other
            exchangeRooms = false
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    sessionLabel(other, slot: slot)
                    if overlap { Text("与当前课次重叠").font(.caption) }
                }
                Spacer(minLength: 6)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? DesignSystem.inkTitle : DesignSystem.inkNote)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(overlap)
        .accessibilityLabel(label(other) + "，" + slot.summary(for: other.teaching) + (overlap ? "，时间重叠" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("teaching.swap.candidate." + item.id)
    }

    private func preview(_ target: CourseAdjustment, expected: DemoCourse) {
        do {
            let result = try store.reviewTeachingSwap(termID: termID, first: lesson, second: target,
                                                      swapRooms: exchangeRooms)
            guard result.firstCourse == course, result.secondCourse == expected else {
                issue = "课程或教学班已更新，请重新选择。"
                return
            }
            review = result
        } catch { issue = error.localizedDescription }
    }

    private func undo(_ saved: TeachingSwapUndo) {
        do {
            try store.undoTeachingSwap(saved)
            review = saved.review
            receipt = nil
            restored = true
        } catch { issue = error.localizedDescription }
    }

    private func confirmation(_ result: TeachingSwapReview) -> some View {
        let swap = result.swap
        let first = swap.first.scheduled, second = swap.second.scheduled
        let finished = restored || receipt != nil
        return List {
            if finished {
                Section {
                    Label(restored ? "已撤销换课" : "两次授课已互换", systemImage: "checkmark.circle.fill")
                        .font(.headline).accessibilityIdentifier(restored ? "teaching.swap.restored" : "teaching.swap.saved")
                }
            }
            Section {
                comparison(result.firstCourse, before: first, after: swap.firstAfter, finished: finished)
                    .accessibilityIdentifier("teaching.swap.first")
                comparison(result.secondCourse, before: second, after: swap.secondAfter, finished: finished)
                    .accessibilityIdentifier("teaching.swap.second")
            } header: { Text(finished ? "当前安排" : swap.swapRooms ? "时间和教室一起换" : "只互换时间") } footer: {
                Text("只调整这两次授课，其他周不变。教学班和备课记录仍属于原课程。学校教务系统不会同步变更。")
            }
            if !finished {
                if first.end.timeIntervalSince(first.start) != second.end.timeIntervalSince(second.start) {
                    Section {
                        Label("两节课时长不同。换课后两门课各自使用对方的完整时段，请核对下课时间。", systemImage: "clock.badge.exclamationmark")
                    }
                }
                if min(first.start, second.start) < store.now {
                    Section { Label("其中有已开始或结束的课，请核对日期。", systemImage: "calendar.badge.clock") }
                }
                Section {
                    Button("确认换课", systemImage: "checkmark") {
                        do { receipt = try store.commitTeachingSwap(result) }
                        catch { issue = error.localizedDescription }
                    }.accessibilityIdentifier("teaching.swap.confirm")
                    Button("返回修改") { review = nil }.accessibilityIdentifier("teaching.swap.back")
                }
            } else {
                Section {
                    Button("完成", action: finish).accessibilityIdentifier("teaching.swap.done")
                    if let receipt {
                        Button("撤销换课", systemImage: "arrow.uturn.backward") { undo(receipt) }
                            .accessibilityIdentifier("teaching.swap.undo")
                    }
                } footer: {
                    if receipt != nil {
                        Text("关闭后，在这台设备上打开任一课次的「换课」，仍可撤销。再次改动任一安排后失效。")
                    }
                }
                if let receipt, store.teachingSwapUndo(termID: termID, occurrenceID: lesson.id) == receipt {
                    Section {
                        noticeRow(result.firstCourse, from: first, to: swap.firstAfter, id: "first")
                        noticeRow(result.secondCourse, from: second, to: swap.secondAfter, id: "second")
                    } header: { Text("分别预览调课通知") } footer: {
                        Text("每份只含一门课的课名、时间和地点。请核对后自行分享，撤销换课不会收回已发出的通知。")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
    }

    @ViewBuilder private func noticeRow(_ course: DemoCourse, from before: CourseAdjustment.Slot,
                                        to after: CourseAdjustment.Slot, id: String) -> some View {
        if let notice = TeachingChangeNotice(title: course.title, campus: course.teaching?.campus,
                                             before: before, after: after) {
            TeachingChangeNoticeRow(notice: notice, label: label(course), identifier: "teaching.swap.notice." + id)
        }
    }

    private func label(_ course: DemoCourse) -> String {
        guard let groups = course.teaching?.groupLabel, !groups.isEmpty else { return course.title }
        return course.title + "，" + groups
    }

    private func sessionLabel(_ course: DemoCourse, slot: CourseAdjustment.Slot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(course.title).font(.headline)
            if let groups = course.teaching?.groupLabel, !groups.isEmpty { Text(groups).font(.subheadline) }
            Text(slot.summary(for: course.teaching)).font(.subheadline).monospacedDigit().foregroundStyle(DesignSystem.inkNote)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func comparison(_ course: DemoCourse, before: CourseAdjustment.Slot,
                            after: CourseAdjustment.Slot, finished: Bool) -> some View {
        let slot = restored ? before : after
        let previous = before.summary(for: course.teaching)
        let updated = slot.summary(for: course.teaching)
        let detail = finished ? updated : "原来 \(previous)，换后 \(updated)"
        return VStack(alignment: .leading, spacing: 8) {
            Text(course.title).font(.headline)
            if let groups = course.teaching?.groupLabel, !groups.isEmpty { Text(groups).font(.subheadline) }
            if !finished { Text("原来  \(previous)").font(.subheadline).foregroundStyle(.secondary) }
            Text((finished ? "" : "换后  ") + updated).font(.body.weight(.medium))
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(course) + "，" + detail)
    }
}
