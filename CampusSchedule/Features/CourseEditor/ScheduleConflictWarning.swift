import SwiftUI

/// 表单里始终能查看全部冲突。保存时的系统弹窗只列前几项。
struct ScheduleConflictWarning: View {
    let conflicts: [ScheduleConflict]

    static func message(for conflicts: [ScheduleConflict]) -> Text {
        let list = conflicts.prefix(3).map(\.summary).joined(separator: "\n")
        let more = conflicts.count > 3 ? "\n另有 \(conflicts.count - 3) 项重叠安排" : ""
        return Text("\(list)\(more)\n保存后，以上安排仍会保留。")
    }

    var body: some View {
        if !conflicts.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("与以下安排时间重叠，可同时保留。", systemImage: "exclamationmark.triangle")
                    .fontWeight(.medium)
                ForEach(conflicts, id: \.self) { conflict in
                    Text(conflict.summary).monospacedDigit()
                }
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension View {
    func confirmingScheduleConflicts(_ pending: Binding<[ScheduleConflict]?>,
                                      proceed: @escaping @MainActor ([ScheduleConflict]) -> Void) -> some View {
        alert("与其他安排时间重叠", isPresented: Binding(
            get: { pending.wrappedValue != nil },
            set: { if !$0 { pending.wrappedValue = nil } }
        ), presenting: pending.wrappedValue) { conflicts in
            Button("仍然保存") { proceed(conflicts) }
            Button("返回修改", role: .cancel) {}
        } message: { conflicts in
            ScheduleConflictWarning.message(for: conflicts)
        }
    }
}
