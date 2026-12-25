import SwiftUI

enum SettingsRoute: Hashable {
    case appearance, role, schedule, exams, milestones
    case reminders, widgets, assistant, data, about
    case calendarExport, backupHistory
}

struct SettingsView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var appearance: AppAppearance
    let academicConnection: AcademicRefreshService?
    @State private var path = NavigationPath()
    @State private var academic = false
    @State private var terms = false
    @State private var importing = false
    @State private var sharing = false
    @State private var undoID: UUID?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if store.storageReadOnly {
                        attention("原始数据已保护，查看恢复选项", symbol: "lock.shield", route: .data)
                    } else if store.pendingCloudConflict != nil {
                        attention("本机和 iCloud 课表有差异，点此核对", symbol: "icloud", route: .data)
                    } else if store.needsCloudRestoreUploadConfirmation {
                        attention("已恢复到本机，核对 iCloud 上传", symbol: "icloud.and.arrow.up", route: .data)
                    } else if let refresh = academicConnection {
                        if refresh.unreadableConnection {
                            attention("教务登录信息无法读取", symbol: "exclamationmark.circle", route: .schedule)
                        } else if let connection = refresh.connection {
                            let status = AcademicConnectionHealth.current(connection, refresh: refresh, store: store)
                            if status.needsAttention {
                                attention(status.title, symbol: status.symbol, route: .schedule)
                            }
                        }
                    }
                    appearanceCard
                    scheduleGroup
                    systemGroup
                    if let message = store.errorMessage, !store.storageReadOnly {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Label(message, systemImage: "exclamationmark.circle")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("知道了") { store.errorMessage = nil }.frame(minHeight: 44)
                        }
                        .font(.footnote)
                    }
                    row("关于课间册", "info.circle", route: .about, id: "settings.about")
                        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 19))
                }
                .frame(maxWidth: 620)
                .padding(.horizontal, 16).padding(.top, 9).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .background(DesignSystem.inkCanvas)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SettingsRoute.self) { destination($0) }
            .task {
                #if targetEnvironment(simulator)
                guard store.isPreview, path.isEmpty else { return }
                switch ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SHEET"] {
                case "academic": academic = true
                case "terms": terms = true
                case "import": importing = true
                case "exams", "exam-editor": path.append(SettingsRoute.exams)
                case "milestones", "milestone-editor": path.append(SettingsRoute.milestones)
                case "appearance": path.append(SettingsRoute.appearance)
                case "schedule": path.append(SettingsRoute.schedule)
                case "data": path.append(SettingsRoute.data)
                case "reminders": path.append(SettingsRoute.reminders)
                case "widgets": path.append(SettingsRoute.widgets)
                case "assistant": path.append(SettingsRoute.assistant)
                default: break
                }
                #endif
            }
        }
        .sheet(isPresented: $academic) { AcademicSettingsView() }
        .sheet(isPresented: $terms) { TermListView() }
        .sheet(isPresented: $importing) { ImportView() }
        .sheet(isPresented: $sharing) { ScheduleSharingView() }
        .studentImportUndoAlert(id: $undoID)
    }

    private func attention(_ text: String, symbol: String, route: SettingsRoute) -> some View {
        NavigationLink(value: route) {
            HStack {
                Label(text, systemImage: symbol)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(DesignSystem.inkCard, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(CampusPressStyle())
        .accessibilityIdentifier("settings.attention")
    }

    @ViewBuilder private func destination(_ route: SettingsRoute) -> some View {
        switch route {
        case .role: ScheduleRoleSettingsView()
        case .schedule: scheduleSettings
        case .exams: ExamListView()
        case .milestones: MilestoneListView()
        case .appearance: AppearanceSettingsView()
        case .reminders: ReminderSettingsView()
        case .widgets: WidgetGuideView()
        case .assistant: MCPSettingsView(appearance: $appearance)
        case .data: DataSettingsView()
        case .about: AboutView()
        case .calendarExport: CalendarExportView()
        case .backupHistory: BackupHistoryView()
        }
    }

    private var appearanceCard: some View {
        VStack(spacing: 0) {
            NavigationLink(value: SettingsRoute.appearance) {
                SettingsCampusHeader()
            }
            .buttonStyle(CampusPressStyle())
            .accessibilityLabel("人物与主题")
            .accessibilityValue(store.showsCharacter ? store.appearance.persona.title : "人物已隐藏")
            Divider().padding(.horizontal, 16)
            Menu {
                Picker("显示模式", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "circle.lefthalf.filled").frame(width: 24)
                    Text("显示模式")
                    Spacer(minLength: 0)
                    Text(appearance.title).font(.subheadline).foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8).padding(.horizontal, 16)
                .frame(minHeight: 49)
                .contentShape(.rect)
            }
            .accessibilityLabel("显示模式")
            .accessibilityValue(appearance.title)
            .accessibilityIdentifier("settings.appearance")
        }
        .background(DesignSystem.inkCard)
        .clipShape(.rect(cornerRadius: 23, style: .continuous))
    }

    private var scheduleGroup: some View {
        let exams = store.exams.filter { !ExamPlan.isFinished($0, now: store.now) }.count
        let milestones = store.milestones.filter { !MilestoneCounter.read($0, now: store.now).isHidden(expiry: $0.expiry) }.count
        return group("日程") {
            row("课表身份", "person.2", route: .role, id: "settings.role", value: store.activeRole.title)
            separator
            row("课表管理", "calendar", route: .schedule, id: "settings.schedule", value: weekCaption)
            separator
            row("考试安排", "doc.text", route: .exams, id: "settings.exams", value: exams == 0 ? nil : "\(exams) 场")
            separator
            row("纪念事件", "heart", route: .milestones, id: "settings.milestones",
                value: milestones == 0 ? nil : "\(milestones) 个")
        }
    }

    private var weekCaption: String {
        if store.currentWeek == 0 { return "尚未开学" }
        if store.currentWeek > store.totalWeeks { return "已结束" }
        return "第 \(store.currentWeek) 周"
    }

    private var systemGroup: some View {
        group("偏好与数据") {
            row("提醒与实时活动", "bell", route: .reminders, id: "settings.reminders")
            separator
            row("桌面与锁屏", "rectangle.grid.2x2", route: .widgets, id: "settings.widgets")
            separator
            row("AI 助手", "sparkles", route: .assistant, id: "settings.assistant", value: "MCP")
            separator
            row("数据与同步", "icloud", route: .data, id: "settings.data", value: dataSummary)
        }
    }

    private var dataSummary: String {
        if store.storageReadOnly { return "查看备份" }
        if store.pendingCloudConflict != nil || store.needsCloudRestoreUploadConfirmation { return "待处理" }
        return store.cloudSyncEnabled ? "iCloud" : "仅本机"
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.leading, 12).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .background(DesignSystem.inkCard, in: .rect(cornerRadius: 20, style: .continuous))
        }
    }

    private var separator: some View { Divider().padding(.leading, 52) }

    private func row(_ title: String, _ icon: String, route: SettingsRoute, id: String,
                     value: String? = nil) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 6))
        return NavigationLink(value: route) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.body.weight(.medium)).frame(width: 24).accessibilityHidden(true)
                layout {
                    Text(title).frame(maxWidth: .infinity, alignment: .leading)
                    if let value { Text(value).font(.subheadline).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(minHeight: 51)
            .contentShape(.rect)
        }
        .buttonStyle(CampusPressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "")
        .accessibilityIdentifier(id)
    }

    private var scheduleSettings: some View {
        Form {
            Section {
                Button { academic = true } label: {
                    HStack(spacing: 12) {
                        InkBadge(symbol: .classroom, size: 30)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("学期与作息").font(.headline)
                            Text("\(store.semesterName) · \(weekCaption)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.padding(.vertical, 5)
                }
                .accessibilityLabel("学期与作息")
                .accessibilityValue("\(store.semesterName)，\(weekCaption)")
                .disabled(store.storageReadOnly)
                Button("全部学期", systemImage: "square.stack") { terms = true }
            }
            Section {
                Button(store.activeRole == .teacher ? "导入授课模板" : "导入课表", systemImage: "square.and.arrow.down") {
                    if !store.beginCalendarIfNeeded(.school) { importing = true }
                }
                    .disabled(store.storageReadOnly)
                Button("分享课表", systemImage: "square.and.arrow.up") { sharing = true }
                    .accessibilityIdentifier("settings.schedule.share")
                    .disabled(store.storageReadOnly)
                NavigationLink(value: SettingsRoute.calendarExport) {
                    Label("导出到日历", systemImage: "calendar.badge.plus")
                }
                if let id = store.lastImportUndoID {
                    Button("撤销上次导入", systemImage: "arrow.uturn.backward") { undoID = id }
                        .accessibilityIdentifier("settings.schedule.undo")
                }
            }
            if let refresh = academicConnection {
                if refresh.connection != nil || refresh.unreadableConnection {
                    Section("学生教务连接") {
                        if let connection = refresh.connection {
                            AcademicConnectionSummary(connection: connection, refresh: refresh)
                            LabeledContent("学校", value: connection.school)
                            if let id = connection.termID, let term = store.termContents[id], term.role == .student {
                                LabeledContent("绑定学期", value: term.name)
                                if store.activeRole == .student {
                                    Button("查看教务连接", systemImage: "arrow.triangle.2.circlepath") { importing = true }
                                        .disabled(store.storageReadOnly)
                                } else {
                                    Text("切换到学生课表后，可检查变化或重新登录。")
                                        .font(.footnote).foregroundStyle(DesignSystem.inkNote)
                                }
                            } else {
                                Text("找不到绑定的学生学期，教务检查已暂停。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        AcademicDisconnectButton(refresh: refresh)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .navigationTitle("课表管理")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { academicConnection?.restore() }
    }
}
