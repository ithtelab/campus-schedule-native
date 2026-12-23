import BackgroundTasks
import CoreFoundation
import Foundation
import CryptoKit
import Observation
import Security
import UserNotifications

@MainActor @Observable
final class AcademicRefreshService {
    static let shared = AcademicRefreshService()
    nonisolated static let taskID = "com.ithtelab.campustimetable.academic-refresh"
    private static let changeNoticeID = "academic.refresh.changes"

    struct Connection: Codable {
        let id: UUID
        let school: String
        let term: String
        let termID: String?
        let termStart: Date?
        let scope: AcademicRefreshScope
        let totalWeeks: Int
        let numbering: String
        let expires: Date
        var cookies: [AcademicRefreshCookie]
        var baseline: Set<ParsedCourse>
        var latest: Set<ParsedCourse>
        var checkedAt: Date
        var attemptedAt: Date
        var needsLogin = false


        // Optional storage preserves previously granted seven-day sessions
        // without silently extending or elevating their permissions.
        var chosenMode: AcademicCheckMode?
        var chosenDays: Int?
        var notifyChanges: Bool?
        var failures: Int?
        var warning: String?
        var signingScope: Data?
        var review: AcademicReviewState?
        var latestSource: AcademicVerifiedSource?
        var pending: PendingReview?
        var lastCommit: CompletedReview?
        var schoolRevision: UUID?

        var mode: AcademicCheckMode { chosenMode ?? .review }
        var retentionDays: Int { AcademicCheckPolicy.retentionDays(requested: chosenDays ?? 7, usesHTTP: scope.usesHTTP) }
        var notificationsEnabled: Bool { notifyChanges ?? true }
        var diff: AcademicRefreshDiff {
            var tags = review?.comparisonSource?.tasks
            if let reviewed = review?.reviewedTaskTags {
                tags = (tags ?? [:]).merging(reviewed) { _, newer in newer }
            }
            return .init(baseline: baseline, latest: latest, baselineTags: tags, latestTags: latestSource?.tasks)
        }

        func nextCheck(at now: Date) -> Date? {
            AcademicCheckPolicy.nextAttempt(checkedAt: checkedAt, attemptedAt: attemptedAt,
                failures: failures ?? 0, expires: expires, needsLogin: needsLogin, now: now)
        }
    }

    struct PendingReview: Codable {
        let id: UUID
        let target: AcademicReviewState
        let undo: Bool
    }

    struct CompletedReview: Codable {
        let id: UUID
        let previous: AcademicReviewState
    }

    private struct Fetched: Sendable {
        let rows: Set<ParsedCourse>
        let source: AcademicVerifiedSource?
    }

    private(set) var connection: Connection?
    private(set) var unreadableConnection = false
    private(set) var busy = false
    private(set) var message: String?
    private var revision = UUID()
    private var localTerms: [TermSummary]?
    @ObservationIgnored private let inMemory: Bool
    @ObservationIgnored private var committing = false

    init(testingInMemory: Bool = false) {
        inMemory = testingInMemory
    }

    #if targetEnvironment(simulator)
    /// A simulator fixture never reaches URLSession, the Keychain or the notification center.
    @ObservationIgnored var responseForTesting: String?
    #endif

    private func canReadPage(for store: PreviewStore) -> Bool {
        #if targetEnvironment(simulator)
        if inMemory { return store.isPreview && responseForTesting != nil }
        #endif
        return !inMemory && !store.isPreview
    }

    func updateLocalTerms(_ terms: [TermSummary]) {
        guard localTerms != terms else { return }
        localTerms = terms
        restore()
        scheduleNext()
    }

    func requiresReconnect(_ connection: Connection) -> Bool {
        guard let local = localTerms?.first(where: { $0.id == connection.termID }) else { return true }
        return local.startDate != connection.termStart || local.totalWeeks != connection.totalWeeks
    }

    func restore() {
        guard !busy, !committing else { return }
        do {
            if connection == nil && !inMemory {
                connection = try AcademicRefreshKeychain.read()
                unreadableConnection = false
            }
            guard var active = connection else { return }
            // Old versions allowed arbitrary query strings. Discard, rather than
            // replay, a stored URL which can carry a ticket or student number.
            guard AcademicVerifiedSource.permitsReuse(active.scope) else {
                disconnect()
                message = "旧教务地址不适合长期保留，请从学校的课表页重新连接。"
                return
            }
            let now = Date()
            if !active.needsLogin && (active.expires <= now || !active.cookies.contains(where: {
                $0.isUsable(in: active.scope, now: now)
            })) {
                active.cookies.removeAll()
                active.needsLogin = true
                try save(active)
                message = nil
            }
        } catch {
            if error is DecodingError { unreadableConnection = true }
            message = safeMessage(error)
        }
    }

    private nonisolated static func verified(_ html: String, scope: AcademicRefreshScope, school: String,
                            keyData: Data?, weeks: Int, numbering: AcademicSystemProfile.WeekdayNumbering,
                            rows: Set<ParsedCourse>) -> AcademicVerifiedSource? {
        guard !scope.usesHTTP, let keyData, keyData.count == 32 else { return nil }
        let key = SymmetricKey(data: keyData)
        let prefix = "\(scope.page.host?.lowercased() ?? "")|\(scope.page.port ?? 443)|\(school)|"
        return AcademicVerifiedSource.extract(html: html, totalWeeks: weeks, numbering: numbering, expected: rows) { raw in
            let value = HMAC<SHA256>.authenticationCode(for: Data((prefix + raw).utf8), using: key)
            return Data(value).base64EncodedString()
        }
    }

    /// A second read must reproduce what the user saw. Renewing the login
    /// preserves the last reviewed table so the changes remain inspectable.
    @discardableResult
    func connect(school: String, term: TermSummary, scope: AcademicRefreshScope,
                 numbering: AcademicSystemProfile.WeekdayNumbering, cookies: [AcademicRefreshCookie],
                 baseline: Set<ParsedCourse>, mode: AcademicCheckMode, retentionDays: Int,
                 notificationsEnabled: Bool, pageHTML: String, reconnecting: Bool, store: PreviewStore) async -> Bool {
        guard !busy, !store.storageReadOnly, canReadPage(for: store) else {
            message = "已有教务检查正在进行，或当前无法修改课表。请稍后重试。"
            return false
        }
        updateLocalTerms(store.terms(for: .student))
        guard mode != .importOnly, !baseline.isEmpty, AcademicVerifiedSource.permitsReuse(scope),
              let local = store.termContents[term.id], local.role == .student, store.activeTermID == term.id,
              local.totalWeeks == term.totalWeeks, local.startDate == term.startDate else {
            message = "学期或课表页已变化，未更新自动检查。请重新核对。"
            return false
        }
        do { try recoverInterruptedWrite(in: store) }
        catch { message = safeMessage(error); return false }
        let old = reconnecting ? connection : nil
        if reconnecting {
            guard let old, old.termID == term.id, old.school == school,
                  old.scope.entrance == scope.entrance, !requiresReconnect(old) else {
                message = "原连接的学校、学期或周次不匹配。请先核对学期设置，需要更换时请重新导入。"
                return false
            }
        }
        let now = Date()
        let days = AcademicCheckPolicy.retentionDays(requested: retentionDays, usesHTTP: scope.usesHTTP)
        let key = old?.signingScope ?? SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let retained = cookies.filter { $0.isUsable(in: scope, now: now) }
        guard !retained.isEmpty else { message = "页面没有可复查的登录会话。"; return false }
        var candidate = Connection(id: old?.id ?? UUID(), school: school, term: term.name, termID: term.id,
            termStart: term.startDate, scope: scope, totalWeeks: term.totalWeeks, numbering: numbering.rawValue,
            expires: now.addingTimeInterval(Double(days) * 86_400), cookies: retained, baseline: old?.baseline ?? baseline,
            latest: baseline, checkedAt: now, attemptedAt: now)
        candidate.chosenDays = days
        candidate.schoolRevision = local.schoolRevision
        candidate.notifyChanges = notificationsEnabled
        candidate.signingScope = key
        busy = true
        message = nil
        let currentRevision = revision
        defer { busy = false; scheduleNext() }
        do {
            let initial = await Task.detached(priority: .utility) {
                Self.verified(pageHTML, scope: scope, school: school, keyData: key, weeks: term.totalWeeks,
                              numbering: numbering, rows: baseline)
            }.value
            let repeated = try await fetch(candidate)
            try Task.checkCancellation()
            guard revision == currentRevision, store.termContents[term.id] == local, store.activeTermID == term.id,
                  !requiresReconnect(candidate) else { throw RefreshError.changed }
            guard repeated.rows == baseline, repeated.source == initial else { throw RefreshError.notReplayable }
            var previous = old?.review ?? AcademicReviewState.bind(candidate.baseline, to: local,
                                                                  source: reconnecting ? nil : initial)
            if let old {
                let identity = old.latestSource ?? previous.comparisonSource
                if let identity {
                    guard let initial, identity.sameAccountAndTerm(as: initial) else { throw RefreshError.identity }
                }
                guard AcademicRefreshDiff.hasContinuity(baseline: old.latest, latest: baseline,
                    previous: identity, incoming: initial) else {
                    throw RefreshError.identity
                }
                if AcademicCheckPolicy.suspiciousDrop(previous: old.latest, next: baseline, totalWeeks: term.totalWeeks) {
                    candidate.warning = Self.incompleteMessage
                }
                if previous.changedTask(in: initial) {
                    candidate.warning = Self.taskChangeMessage
                } else if previous.baseline == baseline, let initial, previous.source == nil,
                          previous.ignoredAdditions?.isEmpty != false,
                          !previous.links.values.contains(where: { $0.keptLocal }) {
                    // Only a new, explicit sign-in may establish missing tags.
                    // Match the full table to the exact original identifiers.
                    let rebound = AcademicReviewState.bind(baseline, to: local, source: initial)
                    if rebound.links.count == baseline.count, rebound.links == previous.links,
                       previous.overrides.isEmpty { previous = rebound }
                }
                candidate.lastCommit = old.lastCommit
            }
            let eligible = !scope.usesHTTP && initial != nil && candidate.warning == nil
                && previous.allowsRoomUpdates(for: local) && store.pendingCloudConflict == nil
            candidate.chosenMode = mode == .classrooms && eligible ? .classrooms : .review
            candidate.review = previous
            candidate.latestSource = initial
            candidate.checkedAt = Date()
            try save(candidate)
            revision = UUID()
            clearChangeNotice()
            if let warning = candidate.warning {
                message = warning
            } else if mode == .classrooms && !eligible {
                message = "已连接并启用检查。页面无法完整验证账号、学期和课次，所有变更都由你确认。"
            } else if !candidate.diff.isEmpty {
                message = "登录已更新，已保留你的课表。请核对这次发现的变化。"
            } else {
                message = reconnecting ? "登录已更新，课表没有新变化。" : "已通过再次读取验证，自动检查已开启。"
            }
            return true
        } catch is CancellationError { return false }
        catch {
            guard revision == currentRevision, !Task.isCancelled else { return false }
            message = (reconnecting ? "没有更新原连接。" : "未开启本次检查。") + safeMessage(error)
            return false
        }
    }

    private static let incompleteMessage = "教务返回的课次明显减少。请先确认学期或重试，课间册没有自动删除课程。"
    private static let taskChangeMessage = "教务系统更换了教学任务编号。已切换为手动核对，原有作业和调课均保留。"

    static func updateEvidence(_ active: inout Connection, rows: Set<ParsedCourse>, source: AcademicVerifiedSource?,
                               checkedAt: Date) {
        let drop = AcademicCheckPolicy.suspiciousDrop(previous: active.baseline, next: rows, totalWeeks: active.totalWeeks)
        active.latest = rows
        active.latestSource = source
        active.checkedAt = checkedAt
        active.failures = 0
        active.warning = drop ? incompleteMessage : nil
        // Even when displayed rows are identical, a new task must not
        // silently acquire the previous task's authority over local data.
        if active.review?.changedTask(in: source) == true {
            active.warning = taskChangeMessage
            active.chosenMode = .review
        }
    }

    func check(force: Bool = false, store: PreviewStore) async {
        guard !busy, !store.storageReadOnly, canReadPage(for: store) else { return }
        updateLocalTerms(store.terms(for: .student))
        restore()
        do { try recoverInterruptedWrite(in: store) }
        catch { message = safeMessage(error); return }
        guard var active = connection, !active.needsLogin, !requiresReconnect(active) else { return }
        let now = Date()
        guard let next = active.nextCheck(at: now), force || next <= now else { scheduleNext(); return }
        busy = true
        message = nil
        let currentRevision = revision
        defer { busy = false; scheduleNext() }
        do {
            active.attemptedAt = now
            try save(active)
            let fetched = try await fetch(active)
            try Task.checkCancellation()
            guard revision == currentRevision, !requiresReconnect(active),
                  active.expires > Date(), connection?.id == active.id else { return }
            let oldSource = active.latestSource ?? active.review?.comparisonSource
            if let oldSource {
                guard let newSource = fetched.source, oldSource.sameAccountAndTerm(as: newSource) else {
                    throw RefreshError.identity
                }
            }
            guard AcademicRefreshDiff.hasContinuity(baseline: active.latest, latest: fetched.rows,
                previous: oldSource, incoming: fetched.source) else {
                throw RefreshError.identity
            }
            let changed = fetched.rows != active.baseline && !AcademicRefreshDiff(
                baseline: active.latest, latest: fetched.rows,
                baselineTags: oldSource?.tasks, latestTags: fetched.source?.tasks).isEmpty
            let noOutstandingChanges = active.diff.isEmpty
            Self.updateEvidence(&active, rows: fetched.rows, source: fetched.source, checkedAt: Date())
            // Keep an explicit, durable review path even if automatic application fails.
            try save(active)
            if active.diff.isEmpty {
                clearChangeNotice()
                if force { message = active.warning ?? "已检查，未发现新变化。" }
                return
            }
            var appliedCount = 0
            if changed, noOutstandingChanges, active.warning == nil, let state = active.review,
               let edit = store.automaticRoomEdit(connection: active, previous: state) {
                do {
                    try commit(edit, using: active, in: store)
                    appliedCount = edit.receipt.roomChanges.count
                    if connection?.pending == nil {
                        message = "已更新 \(appliedCount) 次上课地点，可查看记录或撤销。"
                    }
                    await store.waitForScheduleRefresh()
                } catch {
                    message = "没有自动应用这次变化。" + safeMessage(error)
                }
            } else if force {
                message = active.warning ?? "有待核对的课表变更。"
            }
            if changed && active.notificationsEnabled {
                await alertIfAllowed(revision: currentRevision, appliedCount: appliedCount)
            }
        } catch is CancellationError {
            // attemptedAt is durable. An interrupted check retries after a short wait.
        } catch {
            guard revision == currentRevision, !Task.isCancelled else { return }
            let detail = safeMessage(error)
            if let reason = error as? RefreshError, reason == .needsLogin || reason == .identity {
                active.needsLogin = true
                active.cookies = []
                active.warning = detail
            } else {
                active.failures = min(4, max(0, active.failures ?? 0) + 1)
                active.warning = detail
            }
            do { try save(active); message = detail }
            catch { message = safeMessage(error) }
        }
    }

    func canReview(id: UUID, latest: Set<ParsedCourse>, changes: [AcademicRefreshChange]) -> Bool {
        guard !busy, !committing, let active = connection, active.pending == nil, !active.needsLogin,
              active.id == id, active.latest == latest, !requiresReconnect(active), !changes.isEmpty,
              Set(changes).count == changes.count else { return false }
        return Set(changes).isSubset(of: Set(active.diff.changes(totalWeeks: active.totalWeeks)))
    }

    func localCourse(for change: AcademicRefreshChange, store: PreviewStore) -> ParsedCourse? {
        guard let active = connection, let id = active.termID, let term = store.termContents[id], term.role == .student,
              let old = change.before else { return nil }
        let state = active.review ?? AcademicReviewState.bind(active.baseline, to: term, source: nil)
        guard let binding = state.links[old], let course = term.courses.first(where: { $0.id == binding.courseID })
        else { return nil }
        return PreviewStore.parsedCourse(course)
    }

    func prepare(_ chosen: [AcademicRefreshChange], in store: PreviewStore) throws -> AcademicEdit {
        try recoverInterruptedWrite(in: store)
        guard let active = connection, let id = active.termID,
              let local = store.termContents[id], local.role == .student, !active.needsLogin,
              canReview(id: active.id, latest: active.latest, changes: chosen) else { throw RefreshError.changed }
        let state = active.review ?? AcademicReviewState.bind(active.baseline, to: local, source: nil)
        if let edit = store.confirmedRoomEdit(connection: active, previous: state, changes: chosen) { return edit }
        return try store.manualAcademicEdit(chosen, connection: active, previous: state)
    }

    @discardableResult
    func apply(_ edit: AcademicEdit, in store: PreviewStore) -> Bool {
        do {
            guard let active = connection, edit.receipt.connectionID == active.id,
                  canReview(id: active.id, latest: active.latest, changes: edit.changes) else { throw RefreshError.changed }
            try commit(edit, using: active, in: store)
            if connection?.pending == nil { message = nil }
            return true
        } catch { message = safeMessage(error); return false }
    }

    private func commit(_ edit: AcademicEdit, using active: Connection, in store: PreviewStore) throws {
        guard active.id == edit.receipt.connectionID, active.checkedAt == edit.checkedAt,
              active.termID == edit.termID, !active.needsLogin, !requiresReconnect(active),
              active.baseline == edit.previous.baseline, active.pending == nil,
              active.review == nil || active.review == edit.previous,
              !edit.receipt.automatic || (edit.conflicts.isEmpty && active.mode == .classrooms
                  && active.latest == edit.next.baseline && !active.scope.usesHTTP) else {
            throw RefreshError.changed
        }
        guard edit.before.role == .student, edit.before.schoolRevision == active.schoolRevision else { throw RefreshError.changed }
        let now = Date()
        for change in edit.receipt.roomChanges {
            guard let course = edit.before.courses.first(where: { $0.id == change.courseID }),
                  let start = ScheduleRules.date(day: change.day, time: course.startTime), start > now else {
                throw AcademicEditFailure("有课次已经开始，请重新核对未来的上课地点。")
            }
        }
        let pending = PendingReview(id: edit.receipt.id, target: edit.next, undo: false)
        var current = active
        current.review = edit.previous
        try transaction(pending, on: current, store: store) { try store.commitAcademicEdit(edit) }
        if connection?.diff.isEmpty == true { clearChangeNotice() }
    }

    @discardableResult
    func markReviewed(id: UUID, latest: Set<ParsedCourse>, changes: [AcademicRefreshChange]) -> Bool {
        guard canReview(id: id, latest: latest, changes: changes), var active = connection,
              var state = active.review else { return false }
        state.advance(changes, latest: latest, source: active.latestSource, ignoring: true)
        active.review = state
        active.baseline = state.baseline
        active.lastCommit = nil
        if active.diff.isEmpty { active.warning = nil }
        do {
            try save(active)
            if active.diff.isEmpty { clearChangeNotice() }
            message = nil
            return true
        } catch { message = safeMessage(error); return false }
    }

    func receipt(in store: PreviewStore) -> AcademicReceipt? {
        guard let saved = store.academicReceipt, let active = connection,
              saved.connectionID == active.id, saved.termID == active.termID else { return nil }
        return saved
    }

    func canUndo(in store: PreviewStore) -> Bool {
        guard !busy, let active = connection, active.pending == nil, !requiresReconnect(active),
              let receipt = receipt(in: store), receipt.id == active.lastCommit?.id else { return false }
        return store.canUndoAcademicChanges(termID: receipt.termID)
    }

    @discardableResult
    func undo(in store: PreviewStore) -> Bool {
        do {
            try recoverInterruptedWrite(in: store)
            guard canUndo(in: store), let active = connection, let termID = active.termID,
                  let completed = active.lastCommit else { throw RefreshError.changed }
            let pending = PendingReview(id: UUID(), target: completed.previous, undo: true)
            try transaction(pending, on: active, store: store) {
                try store.undoAcademicChanges(termID: termID, transactionID: pending.id)
            }
            if connection?.pending == nil { message = "已撤销上次写入。教务变化仍可核对。" }
            return true
        } catch { message = safeMessage(error); return false }
    }

    // A transaction intentionally has no suspension point. Stage the review
    // in Keychain, then write one timetable + receipt, then finalize Keychain.
    // After termination, the local receipt decides which review to keep.
    private func transaction(_ pending: PendingReview, on original: Connection,
                             store: PreviewStore, write: () throws -> Void) throws {
        guard !committing, original.pending == nil else { throw RefreshError.changed }
        committing = true
        defer { committing = false }
        var staged = original
        staged.pending = pending
        try save(staged)
        do { try write() }
        catch {
            try? save(original)
            throw error
        }
        do { try recoverInterruptedWrite(in: store) }
        catch {
            // Local commit already succeeded. Never invite a second write.
            message = "课表已保存。解锁设备后将继续核对写入记录。"
        }
    }

    func localDataReplaced(in store: PreviewStore) {
        guard !committing else { return }
        if connection == nil { restore() }
        guard let active = connection, let id = active.termID else { return }
        let term = store.termContents[id]
        guard term?.role != .student || active.schoolRevision != term?.schoolRevision else { return }
        revision = UUID()
        do { try recoverInterruptedWrite(in: store) }
        catch { message = safeMessage(error) }
        scheduleNext()
    }

    func recoverInterruptedWrite(in store: PreviewStore) throws {
        guard var active = connection, !store.storageReadOnly else { return }
        if let id = active.termID {
            guard let term = store.termContents[id], term.role == .student else {
                if !active.needsLogin || !active.cookies.isEmpty || active.pending != nil {
                    active.pending = nil
                    active.lastCommit = nil
                    active.chosenMode = .review
                    active.cookies = []
                    active.needsLogin = true
                    active.warning = "原学生课表已移除，教务检查已停止。"
                    try save(active)
                    clearChangeNotice()
                }
                return
            }
            if active.schoolRevision != term.schoolRevision {
                let beforeLastWrite = active.pending == nil ? active.lastCommit?.previous : nil
                active.pending = nil
                active.lastCommit = nil
                active.chosenMode = .review
                active.cookies = []
                active.needsLogin = true
                active.schoolRevision = term.schoolRevision
                if let old = active.review {
                    let safe = old.afterRestoring(term, beforeLastWrite: beforeLastWrite)
                    active.review = safe
                    active.baseline = safe.baseline
                }
                active.warning = "本机课程已从备份或 iCloud 恢复。请重新登录并核对，自动更新教室已暂停。"
                try save(active)
                clearChangeNotice()
                return
            }
        }
        if let pending = active.pending {
            if store.academicTransactionID == pending.id {
                if pending.undo {
                    active.lastCommit = nil
                } else if let previous = active.review {
                    active.lastCommit = CompletedReview(id: pending.id, previous: previous)
                }
                active.review = pending.target
                active.baseline = pending.target.baseline
                if active.diff.isEmpty { active.warning = nil }
            }
            active.pending = nil
            try save(active)
        }
        if active.review == nil, !requiresReconnect(active), let termID = active.termID,
           let local = store.termContents[termID], local.role == .student {
            active.review = AcademicReviewState.bind(active.baseline, to: local, source: nil)
            try save(active)
        }
    }

    func updateNotificationPreference(_ enabled: Bool) {
        guard var active = connection, !busy, !committing else { return }
        active.notifyChanges = enabled
        do {
            try save(active)
            if !enabled { clearChangeNotice() }
        } catch { message = safeMessage(error) }
    }

    func requireManualReview() {
        guard var active = connection, !busy, !committing else { return }
        active.chosenMode = .review
        do { try save(active); message = "新的变更会等你确认后再应用。" }
        catch { message = safeMessage(error) }
    }

    #if targetEnvironment(simulator)
    func installForTesting(_ active: Connection, store: PreviewStore) {
        guard inMemory, store.isPreview else { return }
        localTerms = store.terms(for: .student)
        connection = active
        try? recoverInterruptedWrite(in: store)
    }
    #endif

    func disconnect(in store: PreviewStore? = nil) {
        do {
            if !inMemory { try AcademicRefreshKeychain.remove() }
            revision = UUID()
            connection = nil
            unreadableConnection = false
            clearChangeNotice()
            message = nil
            // Revoke network access first. The local, single-step undo copy
            // is not useful after its Keychain transaction has been removed.
            if let store, !store.forgetAcademicUndo() {
                message = "已清除教务连接。本机课表暂时无法写入，旧撤销记录未清除。"
                store.errorMessage = message
            }
            scheduleNext()
        } catch { message = safeMessage(error) }
    }

    private func save(_ active: Connection) throws {
        if !inMemory { try AcademicRefreshKeychain.write(active) }
        connection = active
        unreadableConnection = false
    }

    private func clearChangeNotice() {
        guard !inMemory else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.changeNoticeID])
    }

    func scheduleNext() {
        guard !inMemory else { return }
        let now = Date()
        let academicDate = connection.flatMap { active in
            requiresReconnect(active) ? nil : active.nextCheck(at: now).map { max(now.addingTimeInterval(60), $0) }
        }
        let cleanupDate = CourseLiveActivities.shared.cleanupDeadline
        let refillDate = CourseNotifications.refillDeadline
        guard let nextDate = [academicDate, cleanupDate, refillDate].compactMap({ $0 }).min() else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskID)
        request.earliestBeginDate = nextDate
        do { try BGTaskScheduler.shared.submit(request) }
        catch {
            if academicDate != nil && message == nil { message = "后台刷新暂不可用。打开 App 时仍会检查。" }
        }
    }

    private func alertIfAllowed(revision currentRevision: UUID, appliedCount: Int) async {
        guard !inMemory else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard revision == currentRevision, !Task.isCancelled, connection?.notificationsEnabled == true,
              settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = appliedCount > 0 ? "上课地点已更新" : "教务课表有变化"
        content.body = appliedCount > 0 ? "轻点查看变更记录或撤销。" : "轻点核对新旧安排。"
        content.userInfo = [CourseNotifications.destinationKey: "campusschedule://import"]
        try? await center.add(UNNotificationRequest(identifier: Self.changeNoticeID, content: content, trigger: nil))
    }

    private func fetch(_ active: Connection) async throws -> Fetched {
        let now = Date()
        guard let scope = AcademicRefreshScope(entrance: active.scope.entrance, page: active.scope.page),
              scope == active.scope, AcademicVerifiedSource.permitsReuse(scope) else { throw RefreshError.notReplayable }
        let cookies = active.cookies.filter { $0.isUsable(in: scope, now: now) }
        guard active.expires > now, !cookies.isEmpty else { throw RefreshError.needsLogin }
        #if targetEnvironment(simulator)
        if inMemory, let page = responseForTesting {
            return try await Self.parseResponse(page, active: active, scope: scope)
        }
        #endif
        guard !inMemory else { throw RefreshError.unavailable }
        var request = URLRequest(url: scope.page, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue(WebContentCollector.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(cookies.sorted { $0.path.count > $1.path.count }.map { "\($0.name)=\($0.value)" }.joined(separator: "; "),
                         forHTTPHeaderField: "Cookie")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 18
        let session = URLSession(configuration: configuration, delegate: AcademicNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw RefreshError.notReplayable }
        if (300..<400).contains(http.statusCode) || http.statusCode == 401 || http.statusCode == 403 {
            throw RefreshError.needsLogin
        }
        guard http.url == scope.page, http.statusCode == 200 else { throw RefreshError.unavailable }
        let limit = 4 * 1024 * 1024
        guard http.expectedContentLength <= limit else { throw RefreshError.notReplayable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw RefreshError.notReplayable }
            data.append(byte)
        }
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb18030) else {
            throw RefreshError.notReplayable
        }
        return try await Self.parseResponse(html, active: active, scope: scope)
    }

    private static func parseResponse(_ html: String, active: Connection, scope: AcademicRefreshScope) async throws -> Fetched {
        let numbering = AcademicSystemProfile.WeekdayNumbering(rawValue: active.numbering) ?? .automatic
        let school = active.school, weeks = active.totalWeeks, key = active.signingScope
        return try await Task.detached(priority: .utility) {
            if AcademicCheckPolicy.looksLikeLogin(html) { throw RefreshError.needsLogin }
            let result = AcademicSystemProfile.parsePage(html, totalWeeks: weeks, numbering: numbering)
            guard !result.courses.isEmpty, result.courses.count <= 400, result.warnings.isEmpty else {
                throw RefreshError.notReplayable
            }
            let rows = Set(result.courses)
            guard rows.count == result.courses.count else { throw RefreshError.notReplayable }
            let source = Self.verified(html, scope: scope, school: school, keyData: key,
                                       weeks: weeks, numbering: numbering, rows: rows)
            return Fetched(rows: rows, source: source)
        }.value
    }

    private func safeMessage(_ error: any Error) -> String {
        if error is URLError { return "暂时连不上教务系统，网络恢复后可点「立即检查」。" }
        if error is DecodingError { return "本机教务连接无法读取，请清除连接后重新登录。" }
        return error.localizedDescription
    }

    private enum RefreshError: LocalizedError, Equatable {
        case needsLogin, notReplayable, unavailable, changed, identity

        var errorDescription: String? {
            switch self {
            case .needsLogin: "教务登录已失效或页面要求重新验证。请重新登录并核对课表。"
            case .notReplayable: "无法直接读取与导入时一致的教务课表。请打开教务网页核对。"
            case .unavailable: "暂时无法读取教务课表。"
            case .changed: "学期或教务结果已经变化，请重新核对。"
            case .identity: "暂时无法确认账号、学期或课表来源一致。请重新登录后核对，本机课表未改动。"
            }
        }
    }
}

private final class AcademicNoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
private enum AcademicRefreshKeychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: AcademicRefreshService.taskID,
         kSecAttrAccount as String: "active-school",
         kSecAttrSynchronizable as String: false]
    }

    static func read() throws -> AcademicRefreshService.Connection? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw unavailable }
        return try JSONDecoder().decode(AcademicRefreshService.Connection.self, from: data)
    }

    static func write(_ connection: AcademicRefreshService.Connection) throws {
        let data = try JSONEncoder().encode(connection)
        guard data.count <= 1024 * 1024 else {
            throw AcademicEditFailure("教务数据量过大，未保存这次变更。可从学校页面核对后手动调整。")
        }
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw unavailable }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw unavailable }
    }

    private static var unavailable: any Error {
        NSError(domain: "AcademicRefresh", code: 1, userInfo: [NSLocalizedDescriptionKey: "暂时无法访问本机钥匙串。请解锁设备后重试。"])
    }
}
