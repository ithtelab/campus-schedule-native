import SwiftUI

/// 表格核对只产生 ParseOutcome，课程更新、冲突和写入共用原有导入预览。
struct StudentTableMappingView: View {
    private typealias Field = StudentTableImport.Field
    private typealias Numbering = StudentTableImport.Numbering

    private struct Selection: Equatable, Sendable {
        var mapping: StudentTableImport.Mapping
        var numbering: Numbering
    }

    private struct Check {
        let selection: Selection
        let result: Result<ParseOutcome, any Error>
    }

    @Environment(\.dismiss) private var dismiss
    @State private var selection: Selection
    @State private var check: Check?
    private let table: StudentTableImport.Table
    private let totalWeeks: Int
    private let onPreview: (ParseOutcome) -> Void

    init(table: StudentTableImport.Table, totalWeeks: Int, numbering: AcademicSystemProfile.WeekdayNumbering,
         onPreview: @escaping (ParseOutcome) -> Void) {
        self.table = table
        self.totalWeeks = totalWeeks
        self.onPreview = onPreview
        _selection = State(initialValue: Selection(mapping: table.suggestedMapping,
                                                  numbering: numbering == .automatic ? .mondayOne : numbering))
    }

    private var sample: StudentTableImport.Row? {
        table.rows.dropFirst(selection.mapping.hasHeader ? 1 : 0).first
    }

    private var outcome: ParseOutcome? {
        guard let check, check.selection == selection, case .success(let parsed) = check.result else { return nil }
        return parsed
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("第 \(table.rows.first?.line ?? 1) 行是表头", isOn: Binding(
                        get: { selection.mapping.hasHeader },
                        set: { selection.mapping = table.suggestion(hasHeader: $0) }
                    ))
                    .accessibilityIdentifier("student.table.header")
                    Toggle("开始节和结束节在同一列", isOn: $selection.mapping.combinedPeriods)
                        .accessibilityIdentifier("student.table.combined")
                    Picker("星期格式", selection: $selection.numbering) {
                        Text("周一对应 1").tag(Numbering.mondayOne)
                        Text("周一对应 0").tag(Numbering.mondayZero)
                    }
                    .accessibilityIdentifier("student.table.numbering")
                } header: {
                    Text("\(table.rows.count) 行 · \(table.columnCount) 列")
                } footer: {
                    if let heading = table.heading, let title = heading.cells.first(where: { !$0.isEmpty }) {
                        Text("第 \(heading.line) 行的标题「\(String(title.prefix(40)))」不导入。")
                    }
                    if let sample {
                        Text("从第 \(sample.line) 行开始导入。请对照这一行的样例，核对下方各列。")
                    }
                }

                status
                Section("必填") {
                    ForEach(selection.mapping.required, id: \.self) { field in
                        columnPicker(field, required: true)
                    }
                }
                Section {
                    columnPicker(.teacher, required: false)
                    columnPicker(.room, required: false)
                } header: {
                    Text("选填")
                } footer: {
                    let unused = table.unusedColumns(selection.mapping)
                    if !unused.isEmpty {
                        Text("未使用的列有 \(unused.map(columnTitle).joined(separator: "、"))。请核对是否遗漏教师、地点或周次。")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .navigationTitle("核对表头")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("student.table.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("预览") {
                        if let outcome { onPreview(outcome) }
                    }
                    .disabled(outcome == nil)
                    .accessibilityIdentifier("student.table.preview")
                }
            }
            .task(id: selection) {
                let requested = selection
                let task = Task.detached(priority: .userInitiated) { [table, totalWeeks] in
                    try table.parse(mapping: requested.mapping, totalWeeks: totalWeeks, numbering: requested.numbering)
                }
                let result = await withTaskCancellationHandler {
                    await task.result
                } onCancel: {
                    task.cancel()
                }
                guard !Task.isCancelled, selection == requested else { return }
                check = Check(selection: requested, result: result)
            }
        }
    }

    @ViewBuilder private var status: some View {
        Section {
            if let check, check.selection == selection {
                switch check.result {
                case .success(let parsed):
                    Label("已识别 \(parsed.courses.count) 条安排", systemImage: "checkmark.circle")
                        .accessibilityIdentifier("student.table.count")
                case .failure(let error):
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("student.table.issue")
                    if let line = (error as? StudentTableImport.Issue)?.line,
                       let row = table.rows.first(where: { $0.line == line }) {
                        Text(verbatim: row.cells.map { $0.isEmpty ? "（空）" : $0 }.joined(separator: " ｜ "))
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("student.table.issue.source")
                    }
                }
            } else {
                ProgressView("正在核对课程…")
            }
        }
    }

    private func columnTitle(_ index: Int) -> String {
        let value = selection.mapping.hasHeader ? table.rows.first?.cells[index] ?? "" : ""
        return value.isEmpty ? "第 \(index + 1) 列" : "\(index + 1) · \(value.prefix(40))"
    }

    private func columnPicker(_ field: Field, required: Bool) -> some View {
        Picker(field.rawValue, selection: Binding(
            get: { selection.mapping.columns[field] },
            set: { selection.mapping.columns[field] = $0 }
        )) {
            Text(required ? "请选择" : "留空").tag(nil as Int?)
            ForEach(0..<table.columnCount, id: \.self) { index in
                let source = sample?.cells ?? []
                let value = source.indices.contains(index) ? source[index] : ""
                let example = value.isEmpty ? "（空）" : String(value.prefix(40))
                Text("\(columnTitle(index)) · \(example)").tag(Optional(index))
            }
        }
        .pickerStyle(.navigationLink)
        .accessibilityIdentifier("student.table.column.\(field.rawValue)")
    }
}
