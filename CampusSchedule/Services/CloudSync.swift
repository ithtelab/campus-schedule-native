import Foundation

/// 通过 iCloud 键值存储在多台设备之间同步课表。
///
/// 同步和单次查看副本都由用户主动发起，查看不会建立同步连接。
@MainActor
final class CloudSync {
    static let shared = CloudSync()

    enum Event {
        case remote(StampedPayload)
        case accountChanged
        case cloudCopyRemoved
        case quotaExceeded
    }

    private enum Key {
        static let stamped = "schedule.stamped"
        static let lastSynced = "schedule.lastSyncedPayload"
        static let device = "schedule.deviceID"
        static let accountIdentity = "schedule.cloudAccountIdentity"
        static let acceptedGeneration = "schedule.acceptedCloudGeneration"
        static let deletionGeneration = "schedule.cloudDeletionGeneration"
    }

    private let store = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard
    private var observer: NSObjectProtocol?
    private var onRemoteChange: ((Event) -> Void)?
    private var accountAuthorizationInvalidated = false

    /// 检查这个 App 的键值存储可用性，不以 iCloud 云盘的文件身份判断。
    func requestSync() throws {
        guard !accountChanged else { throw CloudSyncError.accountChanged }
        guard store.synchronize() else { throw CloudSyncError.unavailable }
        guard !accountChanged else { throw CloudSyncError.accountChanged }
        guard canUseRemote(remoteStamp()) else {
            throw CloudSyncError.cloudCopyRemoved
        }
        if defaults.data(forKey: Key.accountIdentity) == nil { try rememberIdentity() }
    }

    /// Called only when the person actively enables syncing. Existing local data is retained.
    func authorizeConnection() throws {
        guard store.synchronize() else { throw CloudSyncError.unavailable }
        let generation = deletionGeneration ?? remoteStamp()?.deletionGeneration
        if accountChanged || generation != acceptedGeneration { resetSyncState() }
        try rememberIdentity()
        defaults.set(generation, forKey: Key.acceptedGeneration)
        accountAuthorizationInvalidated = false
    }

    private var acceptedGeneration: String? { defaults.string(forKey: Key.acceptedGeneration) }
    private var deletionGeneration: String? { store.string(forKey: Key.deletionGeneration) }

    private func canUseRemote(_ stamped: StampedPayload?) -> Bool {
        CloudSyncPlan.canUseRemote(stamped, acceptedGeneration: acceptedGeneration, deletionGeneration: deletionGeneration)
    }

    private func isCurrent(_ stamped: StampedPayload) -> Bool {
        guard let deletionGeneration else { return true }
        return stamped.deletionGeneration == deletionGeneration
    }

    private var accountChanged: Bool {
        guard !accountAuthorizationInvalidated else { return true }
        guard defaults.object(forKey: Key.accountIdentity) != nil else { return false }
        guard let saved = defaults.data(forKey: Key.accountIdentity),
              let current = FileManager.default.ubiquityIdentityToken else { return true }

        // 身份令牌由系统提供，私有实现可能变化。旧存档也只允许以当前令牌类型和基础值类型解码。
        let tokenClass: AnyClass = type(of: current as AnyObject)
        if current is NSSecureCoding,
           let previous = try? NSKeyedUnarchiver.unarchivedObject(
               ofClasses: [tokenClass, NSString.self, NSData.self, NSNumber.self, NSUUID.self], from: saved
           ) {
            return !current.isEqual(previous)
        }
        // 旧系统只保证 NSCoding。不要关闭安全解码来读取旧对象；仅当当前令牌重新归档后
        // 与原字节完全一致才放行。无法确认时保留旧身份，等待用户重新开启同步。
        guard let encoded = try? NSKeyedArchiver.archivedData(withRootObject: current, requiringSecureCoding: false)
        else { return true }
        return encoded != saved
    }

    private func rememberIdentity() throws {
        let token = FileManager.default.ubiquityIdentityToken
        let data = try token.map { try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: false) }
        defaults.set(data, forKey: Key.accountIdentity)
    }

    /// 本机标识，用来区分自己写入的回声和真实远端变更。
    private(set) lazy var deviceID: String = {
        if let existing = defaults.string(forKey: Key.device) { return existing }
        let created = UUID().uuidString
        defaults.set(created, forKey: Key.device)
        return created
    }()

    /// 上一次成功同步的内容，用于判断本地是否被改动。
    private var lastSyncedPayload: Data? {
        get { defaults.data(forKey: Key.lastSynced) }
        set { defaults.set(newValue, forKey: Key.lastSynced) }
    }

    /// 供界面层做冲突判断时读取，避免把内部存储细节暴露出去。
    var lastSyncedPayloadForComparison: Data? { lastSyncedPayload }

    // MARK: 远端读取

    /// 只在预览期间保留。身份令牌不写进偏好或备份，基础同步版本也不随预览变化。
    struct RestoreCopy {
        let archive: ScheduleArchive
        fileprivate let stamp: StampedPayload
        fileprivate let identity: (any NSObjectProtocol)?
    }

    enum RestoreError: LocalizedError {
        case missing, changed, needsConsent

        var errorDescription: String? {
            switch self {
            case .missing: "暂时没有找到 iCloud 副本。刚换设备时，副本可能还在同步，请稍后再试。"
            case .changed: "iCloud 副本已经更新，请取消预览，重新查看后再恢复。"
            case .needsConsent: "iCloud 里的课表曾被删除后重建。请到「数据与同步」确认新副本，或选择备份文件。"
            }
        }
    }

    func readRestoreCopy() throws -> RestoreCopy {
        let identity = FileManager.default.ubiquityIdentityToken
        let stamp = try readRestoreStamp(identity: identity)
        var archive = try ScheduleArchive.decoded(from: stamp.payload)
        // 云端为比较内容会把导出时间归零，预览应显示实际写入时间。
        archive.exportedAt = stamp.updatedAt
        return RestoreCopy(archive: archive, stamp: stamp, identity: identity)
    }

    func verifyRestoreCopy(_ copy: RestoreCopy) throws {
        guard try readRestoreStamp(identity: copy.identity) == copy.stamp else {
            throw RestoreError.changed
        }
    }

    private func readRestoreStamp(identity: (any NSObjectProtocol)?) throws -> StampedPayload {
        // iCloud 云盘关闭时键值存储仍可能可用，此时预览页同时监听系统账户切换通知。
        @MainActor func sameAccount() -> Bool {
            guard !accountChanged else { return false }
            let current = FileManager.default.ubiquityIdentityToken
            guard let identity else { return current == nil }
            guard let current else { return false }
            return identity.isEqual(current)
        }
        guard sameAccount() else { throw CloudSyncError.accountChanged }
        // requestSync() 会记住账户；单次恢复不应授权、写入或重置任何同步状态。
        guard store.synchronize() else { throw CloudSyncError.unavailable }
        guard sameAccount() else { throw CloudSyncError.accountChanged }
        guard let data = store.data(forKey: Key.stamped) else {
            guard canUseRemote(nil), deletionGeneration == nil else { throw CloudSyncError.cloudCopyRemoved }
            throw RestoreError.missing
        }
        guard data.count <= CloudSyncPlan.maximumPayloadBytes else {
            throw CloudSyncError.payloadTooLarge(data.count, CloudSyncPlan.maximumPayloadBytes)
        }
        guard let stamp = try? JSONDecoder().decode(StampedPayload.self, from: data) else {
            throw CloudSyncError.decodeFailed
        }
        guard isCurrent(stamp), !stamp.isDeletion else {
            throw CloudSyncError.cloudCopyRemoved
        }
        guard canUseRemote(stamp) else { throw RestoreError.needsConsent }
        guard sameAccount() else { throw CloudSyncError.accountChanged }
        return stamp
    }

    /// 读取云端内容。数据损坏时返回 nil 并保留错误，避免把坏数据当成「云端为空」。
    private func remoteStamp() -> StampedPayload? {
        guard let data = store.data(forKey: Key.stamped) else { return nil }
        return try? JSONDecoder().decode(StampedPayload.self, from: data)
    }

    func remote() -> StampedPayload? {
        guard let stamped = remoteStamp(), isCurrent(stamped), !stamped.isDeletion else { return nil }
        return stamped
    }

    /// 云端存在但无法解码时，明确报告而不是静默覆盖。
    var remoteIsCorrupt: Bool {
        guard let data = store.data(forKey: Key.stamped) else { return false }
        guard let stamped = try? JSONDecoder().decode(StampedPayload.self, from: data) else { return true }
        return isCurrent(stamped) && !stamped.isDeletion && (try? ScheduleArchive.decoded(from: stamped.payload)) == nil
    }

    // MARK: 推送

    /// 把本地内容写入 iCloud。成功后才记录为「已同步」。
    func push(_ payload: Data, at date: Date = Date()) throws {
        try requestSync()
        guard !remoteIsCorrupt else { throw CloudSyncError.decodeFailed }
        let payload = CloudSyncPlan.canonicalPayload(payload)
        if let remote = remote(), CloudSyncPlan.canonicalPayload(remote.payload) == payload {
            lastSyncedPayload = payload
            return
        }
        let stamped = StampedPayload(updatedAt: date, deviceID: deviceID, payload: payload,
                                     deletionGeneration: acceptedGeneration)
        let encoded = try CloudSyncPlan.storageData(stamped)
        guard !accountChanged else { throw CloudSyncError.accountChanged }
        store.set(encoded, forKey: Key.stamped)
        guard store.synchronize() else { throw CloudSyncError.writeRejected }
        lastSyncedPayload = payload
    }

    /// 采用远端内容后调用，把云端内容记为已同步，避免下次又判定成冲突。
    func markSynced(_ payload: Data) {
        lastSyncedPayload = CloudSyncPlan.canonicalPayload(payload)
    }

    func removeCloudCopy() throws {
        try requestSync()
        let generation = UUID().uuidString
        let marker = StampedPayload(updatedAt: Date(), deviceID: deviceID, payload: Data(),
                                    deletionGeneration: generation)
        let encoded = try CloudSyncPlan.storageData(marker)
        guard !accountChanged else { throw CloudSyncError.accountChanged }
        // Separate key prevents an offline device's queued archive write from erasing the deletion.
        store.set(generation, forKey: Key.deletionGeneration)
        store.set(encoded, forKey: Key.stamped)
        guard store.synchronize() else { throw CloudSyncError.writeRejected }
    }

    // MARK: 变更监听

    /// 开始监听云端变化。回调在主线程执行，只推送与本地不同的内容。
    func startObserving(_ handler: @escaping (Event) -> Void) {
        onRemoteChange = handler
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            // 上面明确指定了主队列。同步处理账户切换，避免延后到下一次上传之后。
            MainActor.assumeIsolated { self.handleExternalChange(reason: reason) }
        }
    }

    private func handleExternalChange(reason: Int?) {
        if reason == NSUbiquitousKeyValueStoreAccountChange || accountChanged {
            // 即使没有云盘令牌，键值存储发出的账户切换通知也立即阻断进行中的同步。
            accountAuthorizationInvalidated = true
            onRemoteChange?(.accountChanged)
            return
        }
        if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
            onRemoteChange?(.quotaExceeded)
            return
        }
        let stamped = remoteStamp()
        if !canUseRemote(stamped) {
            onRemoteChange?(.cloudCopyRemoved)
        } else if let stamped, isCurrent(stamped), !stamped.isDeletion, stamped.deviceID != deviceID {
            onRemoteChange?(.remote(stamped))
        }
    }

    func stopObserving() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        onRemoteChange = nil
    }

    /// 决定这次启动该做什么。
    func decision(local: Data?) -> SyncDecision {
        let localStamped = local.map {
            StampedPayload(updatedAt: Date(), deviceID: deviceID, payload: $0)
        }
        return CloudSyncPlan.decide(local: localStamped, remote: remote(), lastSyncedPayload: lastSyncedPayload)
    }

    /// 清除本地记录的同步状态，仅在用户明确关闭同步时调用。
    func resetSyncState() {
        defaults.removeObject(forKey: Key.lastSynced)
    }
}
