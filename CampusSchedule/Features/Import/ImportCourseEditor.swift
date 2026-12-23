import SwiftUI

/// 只修改本次导入的草稿。课表和输入源都由外层预览保管。
struct ImportCourseEditor: View {
    let original: ParsedCourse
    let periods: [DemoPeriod]
    let totalWeeks: Int
    let blockReason: String?
    let onSave: (ParsedCourse) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draft: ParsedCourse
    @State private var pattern: WeekPattern
    @State private var customWeeks: Set<Int>

    init(course: ParsedCourse, original: ParsedCourse, periods: [DemoPeriod], totalWeeks: Int,
         blockReason: String?, onSave: @escaping (ParsedCourse) -> Void) {
        self.original = original
        self.periods = periods
        self.totalWeeks = totalWeeks
        self.blockReason = blockReason
        self.onSave = onSave
        _draft = State(initialValue: course)
        _pattern = State(initialValue: WeekPattern.infer(from: course.weeks, totalWeeks: totalWeeks))
        _customWeeks = State(initialValue: course.weeks.isEmpty ? Set(1...max(1, totalWeeks)) : course.weeks)
    }

    private var allWeeks: Set<Int> { Set(1...max(1, totalWeeks)) }
    private var weeks: Set<Int> {
        switch pattern {
        case .everyWeek: allWeeks
        case .odd: allWeeks.filter { $0 % 2 == 1 }
        case .even: allWeeks.filter { $0 % 2 == 0 }
        case .custom: customWeeks.intersection(allWeeks)
        }
    }

    private var proposed: ParsedCourse {
        var result = draft
        // 只清理用户改动的字段，避免改地点时也改了教务记录中的原名。
        if draft.title != original.title { result.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines) }
        if draft.teacher != original.teacher { result.teacher = draft.teacher.trimmingCharacters(in: .whitespacesAndNewlines) }
        if draft.room != original.room { result.room = draft.room.trimmingCharacters(in: .whitespacesAndNewlines) }
        // 保持未指定周次的原始写法，避免只改教师就改变该行的身份。
        result.weeks = draft.weeks.isEmpty && weeks == allWeeks ? [] : weeks
        return result
    }

    private var missingTitle: Bool { draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var valid: Bool {
        blockReason == nil && !missingTitle && !weeks.isEmpty && totalWeeks > 0
            && (0..<7).contains(draft.weekday) && draft.startPeriod <= draft.endPeriod
            && periods.contains(where: { $0.id == draft.startPeriod })
            && periods.contains(where: { $0.id == draft.endPeriod })
    }

    var body: some View {
        NavigationStack {
            Form {
                if let blockReason {
                    Section { Label(blockReason, systemImage: "exclamationmark.triangle") }
                }
                Section {
                    field("课程名称", text: $draft.title, id: "title", required: true)
                    field("任课教师", text: $draft.teacher, id: "teacher")
                    field("上课地点", text: $draft.room, id: "room")
                } header: {
                    Text("课程信息")
                } footer: {
                    if missingTitle { Text("请填写课程名称。") }
                    else { Text("保存后回到预览，确认导入后才会写入课表。") }
                }
                timeSection
                weekSection
                if proposed != original {
                    Section {
                        Button("还原这条安排") {
                            draft = original
                            pattern = WeekPattern.infer(from: original.weeks, totalWeeks: totalWeeks)
                            customWeeks = original.weeks.isEmpty ? allWeeks : original.weeks
                        }
                        .accessibilityIdentifier("import.edit.reset")
                    } footer: { Text("还原为首次预览时的课程信息和时间。") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("编辑导入安排")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { if valid { onSave(proposed) } }
                        .accessibilityIdentifier("import.edit.save")
                        .disabled(!valid)
                }
            }
        }
    }

    private func field(_ title: String, text: Binding<String>, id: String, required: Bool = false) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(title).foregroundStyle(DesignSystem.inkNote).fixedSize(horizontal: true, vertical: false)
            TextField(required ? "必填" : "选填", text: text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .frame(minHeight: 44)
                .accessibilityLabel(title)
                .accessibilityIdentifier("import.edit.\(id)")
        }
    }

    private var timeSection: some View {
        Section("上课时间") {
            Picker("星期", selection: $draft.weekday) {
                ForEach(0..<7, id: \.self) { day in Text(CourseSearch.weekdayName(day)).tag(day) }
            }
            .accessibilityIdentifier("import.edit.weekday")
            Picker("开始节次", selection: Binding(get: { draft.startPeriod }, set: { value in
                draft.startPeriod = value
                draft.endPeriod = max(draft.endPeriod, value)
            })) {
                ForEach(periods, id: \.id) { period in Text("第 \(period.id) 节").tag(period.id) }
            }
            .accessibilityIdentifier("import.edit.start")
            Picker("结束节次", selection: $draft.endPeriod) {
                ForEach(periods.filter { $0.id >= draft.startPeriod }, id: \.id) { period in
                    Text("第 \(period.id) 节").tag(period.id)
                }
            }
            .accessibilityIdentifier("import.edit.end")
            if let first = periods.first(where: { $0.id == draft.startPeriod }),
               let last = periods.first(where: { $0.id == draft.endPeriod }) {
                LabeledContent("对应时间", value: "\(first.start)–\(last.end)")
                    .foregroundStyle(DesignSystem.inkNote)
            }
        }
    }

    private var patternPicker: some View {
        Picker("重复", selection: $pattern) {
            Text("每周").tag(WeekPattern.everyWeek)
            Text("单周").tag(WeekPattern.odd)
            Text("双周").tag(WeekPattern.even)
            Text("指定").tag(WeekPattern.custom)
        }
        .accessibilityIdentifier("import.edit.pattern")
    }

    private var weekSection: some View {
        Section {
            if typeSize.isAccessibilitySize { patternPicker.pickerStyle(.menu) }
            else { patternPicker.pickerStyle(.segmented) }
            if pattern == .custom {
                Button(customWeeks.isEmpty ? "选择全部周次" : "清空周次") {
                    customWeeks = customWeeks.isEmpty ? allWeeks : []
                }
                .accessibilityIdentifier("import.edit.toggleWeeks")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 72 : 44))], spacing: 8) {
                    ForEach(1...max(1, totalWeeks), id: \.self) { week in
                        let selected = customWeeks.contains(week)
                        Button {
                            if selected { customWeeks.remove(week) } else { customWeeks.insert(week) }
                        } label: {
                            Text("\(week)").font(.subheadline.monospacedDigit())
                                .foregroundStyle(selected ? DesignSystem.inkCanvas : DesignSystem.inkTitle)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(selected ? DesignSystem.inkTitle : DesignSystem.inkCanvas,
                                            in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(week) 周")
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                        .accessibilityIdentifier("import.edit.week.\(week)")
                    }
                }
            }
        } header: {
            Text("上课周次")
        } footer: {
            if weeks.isEmpty { Text("请至少选择一个教学周。") }
            else { Text("已选 \(weeks.count) 周 · \(CourseSearch.weeksText(weeks, totalWeeks: totalWeeks))") }
        }
    }
}
