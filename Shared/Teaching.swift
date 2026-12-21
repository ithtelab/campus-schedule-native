import Foundation

/// 身份属于整份学期，切换显示范围不会更改课程的归属。
public enum ScheduleRole: String, Codable, CaseIterable, Sendable {
    case student, teacher

    public var title: String {
        switch self {
        case .student: "我上课"
        case .teacher: "我授课"
        }
    }
}

/// 合班课共享时间和进度。一门课可以关联多个教学班。
public struct TeachingAssignment: Codable, Hashable, Sendable {
    public var groups: [String]
    public var campus: String
    public var taskCode: String

    public init(groups: [String], campus: String = "", taskCode: String = "") {
        self.groups = groups
        self.campus = campus
        self.taskCode = taskCode
    }

    public var groupLabel: String {
        groups.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " / ")
    }

    /// 保留班名中的空格。再次编辑合班文本时按原输入顺序显示。
    public static func parseGroups(_ text: String) -> [String] {
        let separators = CharacterSet(charactersIn: "/／、,，;；").union(.newlines)
        var seen = Set<String>()
        return text.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public var isValid: Bool {
        let names = groups.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return !names.contains("") && Set(names).count == names.count
            && (!names.isEmpty || !campus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !taskCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

/// 原排课程和教学周唯一确定一节课。单次改期、换教室或平移学期都保留这个键。
public struct TeachingRecord: Codable, Equatable, Sendable, Identifiable {
    public var courseID: String
    public var week: Int
    public var topic: String
    public var materials: String
    public var progress: String
    public var grading: String
    public var prepared: Bool

    public init(courseID: String, week: Int, topic: String = "", materials: String = "",
                progress: String = "", grading: String = "", prepared: Bool = false) {
        self.courseID = courseID
        self.week = week
        self.topic = topic
        self.materials = materials
        self.progress = progress
        self.grading = grading
        self.prepared = prepared
    }

    public var id: String { "\(courseID):\(week)" }

    public var isEmpty: Bool {
        !prepared && [topic, materials, progress, grading].allSatisfy {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public var isValid: Bool {
        !courseID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (1...53).contains(week) && !isEmpty
    }

    public static func isValid(_ records: [TeachingRecord], role: ScheduleRole,
                               weeksByCourse: [String: Set<Int>]) -> Bool {
        guard role == .teacher else { return records.isEmpty }
        var seen = Set<String>()
        return records.allSatisfy { record in
            record.isValid && seen.insert(record.id).inserted
                && weeksByCourse[record.courseID]?.contains(record.week) == true
        }
    }
}
