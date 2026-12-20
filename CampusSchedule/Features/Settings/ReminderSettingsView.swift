import SwiftUI
@preconcurrency import ActivityKit

enum ReminderLead: Int, CaseIterable {
    case five = 5, ten = 10, fifteen = 15, thirty = 30

    var minutes: Int { rawValue }
    var title: String { "\(rawValue) 分钟" }
}

/// 下课提醒的提前量。0 表示下课时。
enum EndReminderLead: Int, CaseIterable {
    case atEnd = 0, one = 1, three = 3, five = 5

    var minutes: Int { rawValue }
    var title: String {
        self == .atEnd ? "下课时" : "提前 \(rawValue) 分钟"
    }
}

struct ReminderSettingsView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var status: CourseNotifications.Status?
    @State private var requesting = false
    @State private var permissionError: String?
    @State private var allowsActivities = true

    var body: some View {
        @Bindable var settings = store
        Form {
            Section("课程提醒") {
                Toggle("上课提醒", isOn: $settings.reminderPreview)
                    .tint(DesignSystem.switchTint)
                    .accessibilityIdentifier("settings.reminder.start")
                if settings.reminderPreview { leadPicker("提前时间") }

                Toggle("下课提醒", isOn: $settings.endReminder)
                    .tint(DesignSystem.switchTint)
                    .accessibilityIdentifier("settings.reminder.end")
                if settings.endReminder {
                    Picker("提醒时间", selection: $settings.endLead) {
                        ForEach(EndReminderLead.allCases, id: \.self) { lead in
                            Text(lead.title).tag(lead.minutes)
                        }
                    }
                    .accessibilityIdentifier("settings.reminder.endLead")
                }
            }
            .disabled(store.storageReadOnly || requesting)

            if let status { notificationSection(status) }

            Section {
                Toggle("课程实时活动", isOn: $settings.liveEnabled)
                    .tint(DesignSystem.switchTint)
                    .disabled(store.storageReadOnly)
                    .accessibilityIdentifier("settings.live")
                if settings.liveEnabled {
                    // 上课提醒和课前活动共用同一提前量，通知关闭后仍可调节。
                    if !settings.reminderPreview {
                        leadPicker("提前显示").disabled(store.storageReadOnly)
                    }
                    if !allowsActivities {
                        Button("在系统设置中允许实时活动", systemImage: "gear") {
                            openSettings(UIApplication.openSettingsURLString)
                        }
                    }
                }
            } footer: {
                if !settings.liveEnabled {
                    Text("开启后，课前看教室，课中看下课时间。课程信息会显示在锁屏和灵动岛上。")
                } else if !allowsActivities {
                    Text("系统已关闭课间册的实时活动。允许后，锁屏和灵动岛才能显示课程。")
                } else if #available(iOS 26.0, *) {
                    Text("课前 \(settings.reminderMinutes) 分钟起，锁屏和灵动岛会自动显示课程。上课后可查看下课时间，具体显示和收起时间由系统决定。")
                } else {
                    Text("课前 \(settings.reminderMinutes) 分钟内或上课时打开课间册，课程会自动显示在锁屏和灵动岛上。显示与收起时间由系统决定。")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .navigationTitle("提醒与实时活动")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: phase) { await monitorStatus() }
        .task(id: status?.nextCourseReminder) {
            guard let next = status?.nextCourseReminder else { return }
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 1))
            guard !Task.isCancelled else { return }
            await refreshStatus()
        }
    }

    private func leadPicker(_ title: String) -> some View {
        @Bindable var settings = store
        return Picker(title, selection: $settings.reminderMinutes) {
            ForEach(ReminderLead.allCases, id: \.self) { lead in
                Text(lead.title).tag(lead.minutes)
            }
        }
        .accessibilityIdentifier("settings.reminder.startLead")
    }

    private func notificationSection(_ status: CourseNotifications.Status) -> some View {
        Section {
            switch status.permission {
            case .needsRequest:
                LabeledContent("系统通知", value: "尚未授权")
                    .accessibilityIdentifier("settings.notification.status")
                if store.reminderPreview || store.endReminder {
                    Button("允许发送通知", systemImage: "bell", action: requestPermission)
                        .disabled(requesting || store.storageReadOnly)
                        .accessibilityIdentifier("settings.reminder.permission")
                }
            case .denied:
                LabeledContent("系统通知", value: "未允许")
                    .accessibilityIdentifier("settings.notification.status")
                Button("打开系统通知设置", systemImage: "gear") {
                    openSettings(UIApplication.openNotificationSettingsURLString)
                }
            case .quiet, .allowed:
                LabeledContent("系统通知", value: status.permission == .quiet ? "静默送达" : "已允许")
                    .accessibilityIdentifier("settings.notification.status")
                if status.permission == .quiet {
                    Button("更改通知方式", systemImage: "gear") {
                        openSettings(UIApplication.openNotificationSettingsURLString)
                    }
                }
                if store.reminderPreview || store.endReminder {
                    LabeledContent("下次课程提醒") {
                        if let date = status.nextCourseReminder {
                            Text(date, format: .dateTime.month().day().hour().minute()).monospacedDigit()
                        } else {
                            Text("暂无安排")
                        }
                    }
                    .accessibilityIdentifier("settings.reminder.next")
                }
            }
        } footer: {
            if let error = permissionError ?? status.scheduleError {
                Label(error, systemImage: "exclamationmark.circle")
            }
        }
    }

    private func openSettings(_ address: String) {
        guard let url = URL(string: address) else { return }
        openURL(url)
    }

    private func monitorStatus() async {
        guard phase == .active, !store.isPreview else { return }
        allowsActivities = ActivityAuthorizationInfo().areActivitiesEnabled
        // 开关和时间写入时 PreviewStore.save() 已触发同步，这里只在队列更新后查询实际安排。
        let changes = await CourseNotifications.shared.statusChanges()
        for await _ in changes {
            guard !Task.isCancelled else { return }
            await refreshStatus()
        }
    }

    private func refreshStatus() async {
        let current = await CourseNotifications.shared.status()
        guard !Task.isCancelled else { return }
        if current.permission != .needsRequest { permissionError = nil }
        status = current
    }

    private func requestPermission() {
        guard !requesting, !store.isPreview, !store.storageReadOnly,
              status?.permission == .needsRequest, store.reminderPreview || store.endReminder else { return }
        requesting = true
        permissionError = nil
        Task { @MainActor in
            defer { requesting = false }
            do {
                if try await CourseNotifications.shared.authorize() {
                    await store.synchronize()?.value
                }
            } catch { permissionError = error.localizedDescription }
            await refreshStatus()
        }
    }
}
