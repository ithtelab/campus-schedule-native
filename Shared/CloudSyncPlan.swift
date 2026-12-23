import Foundation

/// 一份带时间戳的同步载荷。
///
/// 时间戳和内容一起存储，因为只看云端 `updatedAt` 无法区分「本地没改过」和
/// 「本地改过但还没推送」这两种情况，而它们的处理方式完全不同。
public struct StampedPayload: Codable, Equatable, Sendable {
    /// 内容最后一次修改的时间，由修改方写入。
    public var updatedAt: Date
    /// 生成这份内容的设备，仅用于把「自己的回声」和真实远端变更区分开。
    public var deviceID: String
    /// 课表备份的 JSON 字节。
    public var payload: Data
    /// Replaced on deletion and carried by every subsequent write. An empty payload with a generation is a deletion marker.
    public var deletionGeneration: String?

    public init(updatedAt: Date, deviceID: String, payload: Data, deletionGeneration: String? = nil) {
        self.updatedAt = updatedAt
        self.deviceID = deviceID
        self.payload = payload
        self.deletionGeneration = deletionGeneration
    }

    var isDeletion: Bool { payload.isEmpty && deletionGeneration != nil }
}

/// 一次同步应当执行的动作。
public enum SyncDecision: Equatable, Sendable {
    /// 两边都没有内容，不需要做事。
    case idle
    /// 云端没有内容，或本地更新：应当把本地推上去。
    case pushLocal
    /// 恢复后暂未看到副本。首次同步可能还在下载，需用户决定是否上传。
    case confirmRestoreUpload
    /// 只读到了刚提交的本机副本，继续保护后到的不同版本。
    case restoreUploadPending
    /// 本地没有内容，或云端更新且本地未改动：可以直接采用云端。
    case applyRemote
    /// 两份内容不同，且没有可靠的覆盖依据，必须由用户选择。
    case conflict
}

public enum CloudSyncPlan {
    enum Recovery: Equatable {
        case requireConsent
        case retryOnForeground
        case waitForChange
    }

    /// 只有已经启用的连接才可自动重试。首次连接失败、账户变化和删除副本都需要用户重新确认。
    static func recovery(after error: any Error, enabling: Bool = false) -> Recovery {
        guard !enabling else { return .requireConsent }
        guard let cloudError = error as? CloudSyncError else { return .waitForChange }
        switch cloudError {
        case .accountChanged, .cloudCopyRemoved:
            return .requireConsent
        case .unavailable, .writeRejected:
            return .retryOnForeground
        case .decodeFailed, .payloadTooLarge:
            return .waitForChange
        }
    }

    /// 导出时间、App 版本和数组顺序不是业务改动。旧同步载荷同样在比较时规范化。
    public static func canonicalPayload(_ data: Data) -> Data {
        (try? canonicalArchive(from: data).encoded()) ?? data
    }

    static func canonicalArchive(from data: Data) throws -> ScheduleArchive {
        var archive = try ScheduleArchive.decoded(from: data)
        archive.exportedAt = Date(timeIntervalSince1970: 0)
        archive.appVersion = nil
        archive.schema = archive.requiredSchema
        archive.semesters = archive.semesters.map { semester in
            var result = semester
            result.periods.sort { $0.index < $1.index }
            result.courses = result.courses.map { course in
                var value = course
                value.weeks.sort()
                value.teaching?.groups.sort()
                return value
            }.sorted { $0.id < $1.id }
            // 同一原课次可能留有多条历史调整，必须按原顺序取生效项之后再排序。
            result.exceptions = CourseAdjustment.effectiveExceptions(result.exceptions).sorted { $0.id < $1.id }
            result.exams.sort { $0.id < $1.id }
            result.courseTasks.sort { $0.id.uuidString < $1.id.uuidString }
            result.teachingRecords.sort {
                $0.courseID == $1.courseID ? $0.week < $1.week : $0.courseID < $1.courseID
            }
            return result
        }.sorted { $0.id < $1.id }
        return archive
    }

    /// NSUbiquitousKeyValueStore 对单个值有大小限制，超限写入会被拒绝，
    /// 因此在写入前判断而不是等系统报错。
    public static let maximumPayloadBytes = 900_000

    /// 只有持有真实写入时间的版本，才能在缺少基准时比较同设备的写入顺序。
    public static func decide(local: StampedPayload?, remote: StampedPayload?,
                              lastSyncedPayload: Data?) -> SyncDecision {
        let result = decide(snapshot: local?.payload, remote: remote, lastSyncedPayload: lastSyncedPayload,
                            requiresRestoreComparison: false)
        guard let local, let remote, local.deviceID == remote.deviceID, result != .idle else { return result }
        // 旧调用方可能给较早导出的备份重新打上恢复时间。规范化的云端载荷会把导出时间归零。
        if local.updatedAt > remote.updatedAt, let archive = try? ScheduleArchive.decoded(from: local.payload),
           archive.exportedAt != Date(timeIntervalSince1970: 0), archive.exportedAt < remote.updatedAt {
            return .conflict
        }
        guard lastSyncedPayload == nil, local.updatedAt != remote.updatedAt else { return result }
        return local.updatedAt < remote.updatedAt ? .applyRemote : .pushLocal
    }

    /// App 在启动、重试和收到通知时只有当前快照。此时生成的导出时间不能代表上次编辑时间。
    static func decide(snapshot: Data?, remote: StampedPayload?, lastSyncedPayload: Data?,
                       requiresRestoreComparison: Bool, submittedRestore: StampedPayload? = nil) -> SyncDecision {
        guard let snapshot else { return remote == nil ? .idle : .applyRemote }
        guard let remote else { return requiresRestoreComparison ? .confirmRestoreUpload : .pushLocal }
        let localPayload = canonicalPayload(snapshot)
        let remotePayload = canonicalPayload(remote.payload)
        // 键值存储会立即读回刚提交的内容。只有完整版本匹配时，才允许继续推送本机编辑。
        if requiresRestoreComparison, remote == submittedRestore {
            return localPayload == remotePayload ? .restoreUploadPending : .pushLocal
        }
        guard localPayload != remotePayload else { return .idle }

        // 恢复会替换此前已经同步的内容。即便云端仍等于基准，也不能据此推断用户想覆盖它。
        guard !requiresRestoreComparison, let lastSyncedPayload else { return .conflict }
        let baseline = canonicalPayload(lastSyncedPayload)
        if localPayload == baseline { return .applyRemote }
        if remotePayload == baseline { return .pushLocal }
        return .conflict
    }

    /// 写入前的体积检查。超过上限时明确报错，不截断也不丢字段。
    public static func storageData(_ stamped: StampedPayload) throws -> Data {
        let encoded = try JSONEncoder().encode(stamped)
        guard encoded.count <= maximumPayloadBytes else {
            throw CloudSyncError.payloadTooLarge(encoded.count, maximumPayloadBytes)
        }
        return encoded
    }

    static func canUseRemote(_ remote: StampedPayload?, acceptedGeneration: String?, deletionGeneration: String? = nil) -> Bool {
        (deletionGeneration ?? remote?.deletionGeneration) == acceptedGeneration
    }

    /// 把字节格式化成便于展示的大小。
    public static func sizeDescription(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }
}

/// 只显示少量差异示例。须先校验并规范化两份归档，避免把导出时间或排列顺序列为改动。
enum CloudArchiveComparison {
    static func summary(_ archive: ScheduleArchive) -> String {
        let tasks = archive.semesters.reduce(0) { $0 + $1.courseTasks.count }
        return "\(archive.semesters.count) 个学期、\(archive.courseCount) 门课、\(tasks) 项待办、\(archive.milestones.count) 个纪念事件"
    }

    static func examples(local: ScheduleArchive, remote: ScheduleArchive) -> [String] {
        var changes: [String] = []
        for term in local.semesters {
            guard changes.count < 3 else { break }
            guard let other = remote.semesters.first(where: { $0.id == term.id }) else {
                changes.append("仅本机有「\(term.displayName)」")
                continue
            }
            guard term != other else { continue }
            let courses = Dictionary(uniqueKeysWithValues: other.courses.map { ($0.id, $0) })
            for course in term.courses {
                guard changes.count < 3 else { break }
                guard let peer = courses[course.id] else {
                    changes.append("仅本机有「\(course.title)」")
                    continue
                }
                guard course != peer else { continue }
                let field: String
                if course.title != peer.title {
                    changes.append("课程名 · 本机「\(course.title)」，iCloud「\(peer.title)」")
                    continue
                } else if course.room != peer.room {
                    field = "本机 \(course.room.isEmpty ? "地点未填" : course.room)，iCloud \(peer.room.isEmpty ? "地点未填" : peer.room)"
                } else if course.teacher != peer.teacher {
                    field = "本机 \(course.teacher.isEmpty ? "教师未填" : course.teacher)，iCloud \(peer.teacher.isEmpty ? "教师未填" : peer.teacher)"
                } else if course.weeks != peer.weeks {
                    field = "上课周次不同"
                } else {
                    field = "课程安排或设置不同"
                }
                changes.append("「\(course.title)」\(field)")
            }
            let ids = Set(term.courses.map(\.id))
            if let extra = other.courses.first(where: { !ids.contains($0.id) }) {
                changes.append("仅 iCloud 有「\(extra.title)」")
            }
            if term.courseTasks != other.courseTasks { changes.append("「\(term.displayName)」的待办不同") }
            if term.exams != other.exams { changes.append("「\(term.displayName)」的考试不同") }
            if term.teachingRecords != other.teachingRecords { changes.append("「\(term.displayName)」的备课记录不同") }
            if term.exceptions != other.exceptions { changes.append("「\(term.displayName)」的调停课不同") }
            if term.displayName != other.displayName || term.startDate != other.startDate
                || term.totalWeeks != other.totalWeeks || term.periods != other.periods {
                changes.append("「\(term.displayName)」的学期设置不同")
            }
        }
        let terms = Set(local.semesters.map(\.id))
        if let extra = remote.semesters.first(where: { !terms.contains($0.id) }) {
            changes.append("仅 iCloud 有「\(extra.displayName)」")
        }
        if local.milestones != remote.milestones { changes.append("纪念事件不同") }
        return Array(changes.prefix(3))
    }
}

public enum CloudSyncError: LocalizedError, Equatable, Sendable {
    case unavailable
    case payloadTooLarge(Int, Int)
    case decodeFailed
    case writeRejected
    case accountChanged
    case cloudCopyRemoved

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            "未登录 iCloud，或系统未提供 iCloud 存储。请在系统设置中登录 Apple 账户后重试。"
        case .payloadTooLarge(let actual, let limit):
            "课表数据为 \(CloudSyncPlan.sizeDescription(actual))，超过 iCloud 键值存储的 \(CloudSyncPlan.sizeDescription(limit)) 上限。请减少课程后重试，或继续使用手动导出备份。"
        case .decodeFailed:
            "iCloud 中的课表数据无法解析，可能是更高版本的 App 写入的。"
        case .writeRejected:
            "iCloud 拒绝写入，可能是空间不足或暂时不可用。"
        case .accountChanged:
            "Apple 账户已变更。课表仍保存在本机，请确认账户后重新开启同步。"
        case .cloudCopyRemoved:
            "iCloud 课表副本已被删除。本机课表已保留，重新开启同步后才会上传。"
        }
    }
}
