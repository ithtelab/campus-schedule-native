import SwiftUI

/// A choice is valid only for the page, local semester and previous connection
/// the user reviewed. Neither the consent sheet nor the model sees any cookies.
struct AcademicConsent: Identifiable {
    let id = UUID()
    let scope: AcademicRefreshScope
    let pageRevision: UUID
    let term: TermSummary
    let previousID: UUID?
    let previousSchool: String?
    let reconnecting: Bool
    var mode: AcademicCheckMode
    var days: Int
    var notify: Bool

    var summary: String {
        switch mode {
        case .importOnly: "仅本次导入"
        case .review: "变更由我确认 · \(days) 天"
        case .classrooms: "仅自动更新教室 · \(days) 天"
        }
    }
}

struct AcademicConsentView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AcademicConsent
    @State private var confirmsAccount = false
    @State private var confirmsHTTP = false
    @State private var confirmsReplacement = false
    let onAccept: (AcademicConsent) -> Void

    init(request: AcademicConsent, onAccept: @escaping (AcademicConsent) -> Void) {
        _draft = State(initialValue: request)
        self.onAccept = onAccept
    }

    private var checking: Bool { draft.mode != .importOnly }
    private var replacing: Bool { !draft.reconnecting && checking && draft.previousID != nil }

    private var ready: Bool {
        if draft.reconnecting && (!checking || !confirmsAccount) { return false }
        if checking && draft.scope.usesHTTP && !confirmsHTTP { return false }
        return !replacing || confirmsReplacement
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("教务网站", value: draft.scope.page.host ?? "")
                    LabeledContent("当前学期", value: draft.term.name)
                    LabeledContent("第一周周一") {
                        Text(ScheduleRules.lessonDay(draft.term.startDate, includeYear: true, includeWeekday: false))
                    }
                } footer: {
                    if draft.reconnecting {
                        Text("用新登录核对已绑定的课表。核对时只列出变化，不会再次导入或改动本机课程。")
                    }
                }
                Section {
                    if !draft.reconnecting {
                        option(.importOnly, "仅本次导入", "关闭网页后不保留这次登录。已有教务检查保持原样。")
                    }
                    option(.review, "变更由我确认", "学校有调课、停课或换教室时，你可以逐条核对和处理。")
                    if !draft.scope.usesHTTP {
                        option(.classrooms, "仅自动更新教室", "只更新已核验的未来课次。身份、学期或教学任务无法核实，有冲突或涉及改期时，留给你确认。")
                    }
                } header: {
                    Text("教务更新方式")
                } footer: {
                    if checking {
                        Text("验证通过后，通常每隔 6 小时检查一次。打开 App 时会补查，后台时间由系统安排。学校可能提前要求重新登录。")
                    }
                }
                if checking {
                    Section {
                        if draft.scope.usesHTTP {
                            LabeledContent("登录保留上限", value: "7 天")
                        } else {
                            Picker("登录保留上限", selection: $draft.days) {
                                ForEach([7, 30, 90], id: \.self) { days in
                                    Text("\(days) 天").tag(days)
                                }
                            }
                            .pickerStyle(.menu)
                            .accessibilityIdentifier("academic.consent.days")
                        }
                        Toggle("有教务变化时通知我", isOn: $draft.notify)
                            .accessibilityIdentifier("academic.consent.notify")
                    } footer: {
                        Text("登录会话只存本机钥匙串，不保存密码，也不随 iCloud 同步。可在「设置 → 课表管理」关闭检查并清除会话。通知仅在连接成功后申请，关闭通知也能在 App 内核对。")
                    }
                    if draft.scope.usesHTTP {
                        Section {
                            Toggle("允许通过 HTTP 发送登录会话", isOn: $confirmsHTTP)
                                .accessibilityIdentifier("academic.consent.http")
                        } header: {
                            Text("此网站使用未加密的 HTTP")
                        } footer: {
                            Text("网络中的其他人可能读取或篡改课表及登录会话。请仅在可信网络使用。这里不支持自动更新教室。")
                        }
                    }
                    if draft.reconnecting {
                        Section {
                            Toggle("已核对是同一教务账号和学期", isOn: $confirmsAccount)
                                .accessibilityIdentifier("academic.consent.account")
                        }
                    } else if replacing {
                        Section {
                            Toggle("同意替换已保存的连接", isOn: $confirmsReplacement)
                                .accessibilityIdentifier("academic.consent.replace")
                        } footer: {
                            Text("验证通过后，\(draft.previousSchool ?? "原学校")的旧会话和待核对记录将被替换。若只需续登录，请返回「导入课表」选择「重新登录」。")
                        }
                    }
                }
            }
            .tint(DesignSystem.switchTint)
            .navigationTitle(draft.reconnecting ? "重新连接并核对" : "导入后的更新")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.reconnecting ? "开始核对" : "确定") {
                        guard ready else { return }
                        onAccept(draft)
                        dismiss()
                    }
                    .disabled(!ready)
                    .accessibilityIdentifier("academic.consent.accept")
                }
            }
        }
    }

    private func option(_ mode: AcademicCheckMode, _ title: String, _ detail: String) -> some View {
        let selected = draft.mode == mode
        return Button {
            draft.mode = mode
            if mode == .importOnly {
                confirmsHTTP = false
                confirmsReplacement = false
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? DesignSystem.inkTitle : DesignSystem.inkNote)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.footnote).foregroundStyle(DesignSystem.inkNote)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(DesignSystem.inkTitle)
            .padding(.vertical, 5)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("academic.consent.\(mode.rawValue)")
    }
}
