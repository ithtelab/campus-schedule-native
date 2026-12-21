import SwiftUI

/// Changing what is visible and moving a semester are deliberately separate actions.
struct ScheduleRoleSettingsView: View {
    @Environment(PreviewStore.self) private var store
    @State private var adding: ScheduleRole?
    @State private var move: Move?
    @State private var issue: String?

    private struct Move: Identifiable {
        let id: String
        let snapshot: PreviewStore.TermContent
        let target: ScheduleRole
    }

    private var other: ScheduleRole { store.activeRole == .student ? .teacher : .student }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("这会儿看哪份课表？").font(.title2.bold())
                    Text("切换只改变当前查看的安排。已开启的提醒会照常送达。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.padding(.horizontal, 5)
                VStack(spacing: 0) {
                    choice(.student)
                    Divider().padding(.leading, 68)
                    choice(.teacher)
                }
                .background(DesignSystem.inkCard, in: .rect(cornerRadius: 21))

                if let adding, store.terms(for: adding).isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("单独建一份空课表，沿用当前的开学日和作息。下一步可以调整。")
                            .font(.subheadline)
                        Button {
                            store.introduction = .newRole(adding)
                        } label: {
                            Text(adding == .teacher ? "新建授课表" : "新建上课表")
                                .font(.headline)
                                .foregroundStyle(DesignSystem.inkCanvas)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(DesignSystem.inkTitle, in: .capsule)
                        }
                        .buttonStyle(CampusPressStyle())
                        .accessibilityIdentifier("role.create")
                    }
                    .padding(16)
                    .background(DesignSystem.inkCard, in: .rect(cornerRadius: 20))
                }
                if let issue {
                    Label(issue, systemImage: "exclamationmark.circle").font(.subheadline)
                }
                if store.hasBothRoles {
                    Label("在「今日」可以合并看两边的安排。长按「指定身份课表」小组件，可固定其中一份。", systemImage: "rectangle.on.rectangle")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 5)
                }
                if let term = store.termContents[store.activeTermID] {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("已有的课表").font(.subheadline.bold())
                        Text("如果「\(term.name)」原本属于另一种身份，可将整个学期移过去。课程、调课、待办和考试一起保留。")
                            .font(.footnote).foregroundStyle(.secondary)
                        if other == .student && (!term.teachingRecords.isEmpty || term.courses.contains(where: { $0.teaching != nil })) {
                            Text("这个学期有教学班或备课资料。请另建学生课表，保留授课记录。")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Button {
                                move = Move(id: store.activeTermID, snapshot: term, target: other)
                            } label: {
                                Label("将本学期移到「\(other.title)」", systemImage: "arrow.right.arrow.left")
                                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("role.moveSemester")
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DesignSystem.inkCard, in: .rect(cornerRadius: 20))
                }
            }
            .disabled(store.storageReadOnly)
            .foregroundStyle(DesignSystem.inkTitle)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16).frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(DesignSystem.inkCanvas)
        .navigationTitle("课表身份")
        .navigationBarTitleDisplayMode(.inline)
        .alert(item: $move) { intent in
            let term = intent.snapshot
            let summary = "包含 \(term.courses.count) 门课程、\(term.courseTasks.count) 项待办和 \(term.exams.count) 场考试。移动前会保留一份本机备份。"
            let revealsTasks = intent.target == .student && !term.courseTasks.isEmpty
            let privacy = "\n\n移到「我上课」后，原来显示为「授课待办」的提醒和小组件可能会显示待办原文。若包含学生信息，请先取消并修改标题。"
            return Alert(title: Text("将「\(term.name)」移到「\(intent.target.title)」？"),
                         message: Text(summary + (revealsTasks ? privacy : "")),
                         primaryButton: .default(Text(revealsTasks ? "允许显示标题并移动" : "确认移动")) {
                             if !store.assignCurrentSemester(to: intent.target, expectedID: intent.id, expected: term) {
                                 issue = store.errorMessage ?? "学期未移动，请重新核对。"
                             }
                         }, secondaryButton: .cancel(Text("取消")))
        }
    }

    private func choice(_ role: ScheduleRole) -> some View {
        let current = store.activeRole == role
        let terms = store.terms(for: role)
        let caption = role == .teacher ? "教学班、合班、备课和批改" : "校园教务、课程、作业和考试"
        return Button {
            issue = nil
            if terms.isEmpty {
                adding = adding == role ? nil : role
            } else {
                adding = nil
                if !store.switchRole(role) { issue = store.errorMessage ?? "课表已变化，请重新选择。" }
            }
        } label: {
            HStack(spacing: 12) {
                InkBadge(symbol: role == .teacher ? .classroom : .graduation, size: 40, ink: DesignSystem.inkTitle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(role.title).font(.headline)
                    Text(caption).font(.subheadline).foregroundStyle(.secondary)
                    if !terms.isEmpty {
                        Text(current ? "当前 · \(store.semesterName)" : "\(terms.count) 个学期")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: current ? "checkmark.circle.fill" :
                        terms.isEmpty ? (adding == role ? "minus.circle" : "plus.circle") : "chevron.forward")
                    .font(.title3).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(16).contentShape(.rect)
        }
        .buttonStyle(CampusPressStyle())
        .accessibilityIdentifier("role.\(role.rawValue)")
        .accessibilityLabel(role.title)
        .accessibilityValue(current ? "当前，\(store.semesterName)" : terms.isEmpty ? "尚未创建" : "\(terms.count) 个学期")
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
