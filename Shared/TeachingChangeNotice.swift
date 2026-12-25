import Foundation

/// 仅投影一门课。分享载荷不接收另一门课、班级名单、任务编号或备课内容。
struct TeachingChangeNotice: Equatable {
    let heading: String
    let text: String

    init?(title: String, campus: String?, before: CourseAdjustment.Slot, after: CourseAdjustment.Slot?) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, before != after else { return nil }
        let location = campus.map { TeachingAssignment(groups: [], campus: $0) }
        let previous = before.summary(for: location)
        if let after {
            heading = "调课通知"
            text = "《\(name)》本次调课\n原安排  \(previous)\n现改为  \(after.summary(for: location))"
        } else {
            heading = "停课通知"
            text = "《\(name)》本次停课\n原安排  \(previous)\n本次课取消。"
        }
    }

    init?(title: String, campus: String?, saved: CourseAdjustment, beforeSwap: CourseAdjustment.Slot? = nil) {
        // 换回学期原定时段后没有例外记录，但仍然需要通知这次变更。
        if let beforeSwap, !saved.cancelled {
            self.init(title: title, campus: campus, before: beforeSwap, after: saved.scheduled)
            return
        }
        guard saved.exception != nil else { return nil }
        self.init(title: title, campus: campus,
                  before: saved.cancelled ? saved.scheduled : saved.original,
                  after: saved.cancelled ? nil : saved.scheduled)
    }
}
