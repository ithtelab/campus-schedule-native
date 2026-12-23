import SwiftUI

private struct StudentImportUndoAlert: ViewModifier {
    @Environment(PreviewStore.self) private var store
    @Binding var id: UUID?
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .alert("撤销上次导入？", isPresented: Binding(
                get: { id != nil }, set: { if !$0 { id = nil } }
            ), presenting: id) { expectedID in
                Button("取消", role: .cancel) {}
                Button("撤销导入", role: .destructive) {
                    if !store.undoLastImport(id: expectedID) {
                        message = store.errorMessage ?? "课表已变化，请重新核对。"
                    }
                }
            } message: { _ in
                Text("「\(store.semesterName)」将恢复到本次导入前。其他学期不变。")
            }
            .alert("暂时无法撤销", isPresented: Binding(
                get: { message != nil }, set: { if !$0 { message = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: { Text(message ?? "") }
    }
}

extension View {
    func studentImportUndoAlert(id: Binding<UUID?>) -> some View {
        modifier(StudentImportUndoAlert(id: id))
    }
}
