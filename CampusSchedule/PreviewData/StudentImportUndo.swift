import Foundation

extension DemoCourse {
    func importingDetails(from row: ParsedCourse) -> DemoCourse {
        DemoCourse(id: id, sourceID: sourceID, remindersEnabled: remindersEnabled,
                   title: title, room: row.room, teacher: row.teacher, weekday: weekday,
                   startPeriod: startPeriod, endPeriod: endPeriod, startTime: startTime, endTime: endTime,
                   color: color, weeks: weeks, teaching: teaching, wasRescheduled: wasRescheduled,
                   originalRoom: originalRoom, weekPattern: weekPattern)
    }
}

@MainActor
extension PreviewStore {
    struct StudentImportUndo {
        let id = UUID()
        let termID: String
        let before: TermContent
        let after: TermContent
        let academicTransactionID: UUID?
        var previousWeek: Int? = nil
    }

    var canUndoLastImport: Bool { lastImportUndoID != nil }

    /// 弹出确认时记住这个 ID，避免等待期间的新导入被旧弹窗撤销。
    var lastImportUndoID: UUID? { availableImportUndo(using: .shared)?.id }

    func availableImportUndo(using refresh: AcademicRefreshService) -> StudentImportUndo? {
        guard let undo = studentImportUndo, !storageReadOnly, pendingCloudConflict == nil,
              activeTermID == undo.termID, activeRole == .student,
              academicTransactionID == undo.academicTransactionID,
              termContents[undo.termID] == undo.after else { return nil }
        // 网页导入落盘后才会异步建立连接。撤销时重新检查，不能把已绑定的
        // 教务基准留在钥匙串里、却单独撤销它所对应的本机课程。
        guard !refresh.busy, !refresh.unreadableConnection else { return nil }
        if let connection = refresh.connection, connection.termID == nil || connection.termID == undo.termID {
            return nil
        }
        return undo
    }

    @discardableResult
    func undoLastImport(id: UUID) -> Bool {
        guard let undo = availableImportUndo(using: .shared), undo.id == id, Self.isValid(undo.before) else {
            errorMessage = "课表、导入记录或同步状态已变化，无法安全撤销这次导入。"
            return false
        }
        do { try backupBeforeReplacing() }
        catch { errorMessage = "无法备份当前课表，未撤销导入。"; return false }
        guard commitBatch({
            termContents[undo.termID] = undo.before
            selectedWeek = min(undo.before.totalWeeks, max(1, undo.previousWeek ?? selectedWeek))
        }) else { return false }
        studentImportUndo = nil
        errorMessage = nil
        return true
    }
}
