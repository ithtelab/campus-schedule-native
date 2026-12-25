import SwiftUI
import UniformTypeIdentifiers

struct MCPSettingsView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var appearance: AppAppearance
    @AppStorage("schedule.showsWeekend") private var weekends = false
    @AppStorage("schedule.showsDayList") private var list = false
    @AppStorage("schedule.usesCourseColors") private var colors = false
    @State private var assistant = MCPAssistant()
    @State private var connection = MCPAssistant.Connection.desktop
    @State private var allowDisplay = true
    @State private var allowReminders = false
    @State private var allowProposals = false
    @State private var document: MCPGrantDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var undo: [MCPSettingsChange] = []

    private var current: MCPPreferences {
        ["appearance": .text(appearance.rawValue), "weekDays": .number(weekends ? 7 : 5),
         "weekLayout": .text(list ? "list" : "grid"), "courseColors": .flag(colors),
         "reminderMinutes": .number(store.reminderMinutes), "endReminderMinutes": .number(store.endLead)]
    }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                if !assistant.pending.isEmpty { review }
                if let error = assistant.issue {
                    Section {
                        Label(error, systemImage: "exclamationmark.circle").font(.callout)
                            .accessibilityIdentifier("mcp.error")
                    }
                }
                if let message = assistant.message {
                    Section {
                        Text(message).font(.callout).accessibilityIdentifier("mcp.message")
                        if !undo.isEmpty {
                            Button("撤销本次修改", systemImage: "arrow.uturn.backward") { commit(undo, undoing: true) }
                                .accessibilityIdentifier("mcp.undo")
                        }
                    }
                }
                if let session = assistant.session {
                    if assistant.pending.isEmpty {
                        activeSummary(session)
                        if connection == .local { localControls } else { desktopControls(session) }
                    }
                } else {
                    setup
                }
            }
            .onChange(of: assistant.pending) { _, items in
                if !items.isEmpty { proxy.scrollTo("review", anchor: .top) }
            }
        }
        .navigationTitle("AI 助手")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .tint(DesignSystem.inkTitle)
        .onChange(of: phase, initial: true) { _, value in
            assistant.updateActivity(active: value == .active, inBackground: value == .background)
        }
        .onDisappear {
            if !exporting && !importing { assistant.stop(); document = nil }
        }
        .onChange(of: exporting) { _, presented in
            if !presented { document = nil }
        }
        .onChange(of: assistant.session?.grant.sessionID) { _, id in
            if id == nil {
                document = nil
                exporting = false
                importing = false
                allowProposals = false
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                      defaultFilename: "课间册-MCP授权.json") { result in
            document = nil
            guard assistant.session != nil else { return }
            switch result {
            case .success: assistant.message = "授权已导出。完成后请删除电脑和手机上的文件副本。"
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { assistant.issue = "保存失败，请换个位置再试。" }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): Task { await assistant.importFile(url) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { assistant.issue = "未能打开文件，请重试。" }
            }
        }
    }

    @ViewBuilder private var setup: some View {
        Section {
            Picker("连接方式", selection: $connection) {
                Text("电脑助手").tag(MCPAssistant.Connection.desktop)
                Text("本机直连").tag(MCPAssistant.Connection.local)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("mcp.mode")
            Text(connection == .local
                 ? "适合模拟器或能在课间册保持前台时工作的同设备客户端。iPhone 切到另一 App 会断开，请优先使用电脑助手。"
                 : "导出所选偏好，在电脑上用课间册 MCP 工具生成建议，再带回这里确认。手机无需开启网络端口。")
                .font(.subheadline).foregroundStyle(.secondary)
        } header: { Text("MCP · 未开启") }
        Section {
            Toggle(isOn: $allowDisplay) {
                option("显示设置", "深浅模式、课表天数、布局和课程颜色开关")
            }.accessibilityIdentifier("mcp.display")
            Toggle(isOn: $allowReminders) {
                option("提醒时间", "仅上下课提醒提前量，不会打开通知")
            }.accessibilityIdentifier("mcp.reminders")
            Toggle(isOn: $allowProposals) {
                option("允许提出修改", "每次都要由你核对并确认")
            }.disabled(!allowDisplay && !allowReminders).accessibilityIdentifier("mcp.writable")
        } header: { Text("本次授权") } footer: {
            Text("助手始终可以查看空白模板的表头和填法。它无法通过此功能读取课表、账号或教务登录信息。只连接你信任的助手，内容可能由对方的云服务处理。")
        }
        .tint(DesignSystem.switchTint)
        .onChange(of: allowDisplay || allowReminders) { _, available in
            if !available { allowProposals = false }
        }
        Section {
            Button("开启 30 分钟", systemImage: "lock.open") {
                undo.removeAll()
                assistant.start(connection, current: current, display: allowDisplay,
                                reminders: allowReminders, writable: allowProposals)
            }.accessibilityIdentifier("mcp.start")
        } footer: { Text("离开本页即结束授权。已导出的副本需自行删除。") }
    }

    private func option(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func activeSummary(_ session: MCPSettingsSession) -> some View {
        Section {
            LabeledContent(connection == .local ? "本机直连" : "电脑助手") {
                Text("至 \(session.expiration, style: .time)").monospacedDigit()
            }
            Text(([allowDisplay ? "显示设置" : nil, allowReminders ? "提醒时间" : nil, "空白模板"]
                .compactMap { $0 }.joined(separator: "、")) + (session.grant.writable ? " · 可提建议" : " · 只读"))
                .font(.subheadline).foregroundStyle(.secondary)
            Button("结束授权", role: .destructive) { assistant.stop(message: "本次授权已结束。") }
                .accessibilityIdentifier("mcp.stop")
        } header: { Text("本次连接") }
    }

    @ViewBuilder private var localControls: some View {
        Section {
            if let address = assistant.address {
                Text(address).font(.callout.monospaced()).fixedSize(horizontal: false, vertical: true)
                    .privacySensitive().accessibilityIdentifier("mcp.endpoint")
                Button("复制地址", systemImage: "link") { assistant.copyConnectionInfo(credential: false) }
                Button("复制令牌", systemImage: "key") { assistant.copyConnectionInfo(credential: true) }
                LabeledContent("本次请求", value: String(assistant.requestCount))
                Button(assistant.checking ? "正在检查…" : "检查连接", systemImage: "checkmark.shield") {
                    Task { await assistant.checkConnection() }
                }.disabled(assistant.checking).accessibilityIdentifier("mcp.check")
            } else { ProgressView("正在开启本机连接…") }
        } header: { Text("Streamable HTTP") } footer: {
            Text("在同设备客户端填入地址，将令牌填入 Bearer Token。每次复制最多保留 90 秒。检查连接会请求一次工具清单。进入后台即断开。")
        }
    }

    @ViewBuilder private func desktopControls(_ session: MCPSettingsSession) -> some View {
        if session.grant.settings.isEmpty {
            Section("只使用空白模板") {
                Text("无需导出文件。用电脑上的 MCP 客户端运行课间册工具包中的 node server.mjs，即可获取学生或教师表头与填法。")
            }
        } else {
            Section {
                Button("导出授权文件", systemImage: "square.and.arrow.up") {
                    do {
                        try session.validate()
                        document = try MCPGrantDocument(data: session.grant.data())
                        assistant.issue = nil
                        assistant.message = nil
                        exporting = true
                    } catch { assistant.issue = error.localizedDescription }
                }.accessibilityIdentifier("mcp.export")
                DisclosureGroup("电脑端如何连接") {
                    Text("电脑需安装 Node.js 22 或更高版本。在 MCP 客户端选择 stdio，用 node 启动课间册工具包里的 server.mjs。脚本和文件请填写实际的完整路径。")
                    Text("node \"/课间册工具/server.mjs\" --session \"/文件夹/课间册-MCP授权.json\"")
                        .font(.footnote.monospaced()).textSelection(.enabled)
                    if session.grant.writable {
                        Text("助手会返回修改建议。也可以在启动参数末尾加 --out 建议.json，生成一个新文件。")
                    }
                }.font(.subheadline)
            } header: { Text("发送给电脑") } footer: {
                Text("本页需保持打开。结束授权会阻止手机接受建议。电脑仍有导出时的设置副本，请关闭工具并删除文件。")
            }
        }
        if session.grant.writable {
            Section {
                Button("选择建议文件", systemImage: "doc.badge.plus") {
                    assistant.message = nil
                    assistant.issue = nil
                    importing = true
                }.accessibilityIdentifier("mcp.import")
                if assistant.reading { ProgressView("正在读取建议…") }
                HStack {
                    Text("粘贴建议 JSON")
                    Spacer()
                    PasteButton(payloadType: String.self) { strings in
                        guard strings.count == 1, let text = strings.first,
                              text.utf8.count <= MCPSettingsSession.maximumProposalBytes else {
                            assistant.issue = "请只粘贴一份完整的 JSON 建议，大小不超过 16 KB。"
                            return
                        }
                        assistant.review(Data(text.utf8))
                    }.tint(DesignSystem.switchTint)
                }
            } header: { Text("取回修改建议") } footer: { Text("先预览，确认后才会修改。") }
            .disabled(assistant.reading)
        }
    }

    private var review: some View {
        Section {
            ForEach(assistant.pending) { item in
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title).font(.headline)
                    Text("\(item.readable(item.before)) → \(item.readable(item.after))").font(.body)
                }.accessibilityElement(children: .combine)
            }
            if assistant.pending.contains(where: { MCPSettingsSession.reminderKeys.contains($0.id) }) {
                Text("提前量适用于所有学期。上课提前量也用于课前实时活动。已关闭的提醒保持关闭。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if typeSize.isAccessibilitySize && assistant.pending.contains(where: { $0.id == "weekLayout" }) {
                Text("当前字体大小下会优先显示按天列表。").font(.footnote).foregroundStyle(.secondary)
            }
            Button("确认修改 \(assistant.pending.count) 项") {
                do { commit(try assistant.approve(current: current), undoing: false) }
                catch { assistant.issue = error.localizedDescription }
            }.accessibilityIdentifier("mcp.apply")
            Button("拒绝并结束授权", role: .destructive) { assistant.stop(message: "已拒绝建议，设置未变。") }
                .accessibilityIdentifier("mcp.reject")
        } header: { Text("核对修改建议") } footer: { Text("确认后本次授权自动结束。") }
        .id("review")
    }

    private func commit(_ changes: [MCPSettingsChange], undoing: Bool) {
        do {
            try MCPSettingsChange.commit(changes, current: current, saveReminders: store.saveAssistantReminderTimes) { values in
                if case .text(let mode) = values["appearance"], let choice = AppAppearance(rawValue: mode) {
                    appearance = choice
                }
                if case .number(let days) = values["weekDays"] { weekends = days == 7 }
                if case .text(let layout) = values["weekLayout"] { list = layout == "list" }
                if case .flag(let enabled) = values["courseColors"] { colors = enabled }
            }
            undo = undoing ? [] : changes.map(\.reversed)
            assistant.issue = nil
            assistant.message = undoing ? "已恢复本次修改前的设置。" : "已修改 \(changes.count) 项设置，本次授权已结束。"
        } catch {
            assistant.issue = error.localizedDescription
        }
    }
}

private struct MCPGrantDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private extension MCPSettingsChange {
    var title: String {
        switch id {
        case "appearance": "显示模式"
        case "weekDays": "周课表天数"
        case "weekLayout": "课表布局"
        case "courseColors": "课程颜色"
        case "reminderMinutes": "上课提醒"
        default: "下课提醒"
        }
    }

    func readable(_ value: MCPSettingValue) -> String {
        switch value {
        case .text(let mode) where id == "appearance": AppAppearance(rawValue: mode)?.title ?? mode
        case .text(let layout): layout == "grid" ? "周课表" : "按天列表"
        case .number(let days) where id == "weekDays": days == 7 ? "七天" : "五天"
        case .number(let minutes): minutes == 0 ? "下课时" : "提前 \(minutes) 分钟"
        case .flag(let enabled): enabled ? "开启" : "关闭"
        }
    }
}
