import Foundation

/// 只处理显示值。旧课表、备份与教务对比依然使用原始字段。
enum CourseDisplay {
    private static func trimmed(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    /// 仅匹配整段占位，保留人名、复姓、合授名单和校内格式中的空格。
    static func teacher(_ value: String?) -> String? {
        guard let text = trimmed(value) else { return nil }
        switch text.filter({ !$0.isWhitespace }) {
        case "教师待定", "教师待确认", "任课教师待定", "老师待定", "待定", "待确认", "未设置", "未填写":
            return nil
        default:
            return text
        }
    }

    static func room(_ value: String?) -> String? {
        guard let text = trimmed(value) else { return nil }
        switch text.filter({ !$0.isWhitespace && $0 != "·" }) {
        case "", "地点待定", "地点待确认", "教室待定", "教室待确认", "待定", "待确认", "未设置", "未填写":
            return nil
        default:
            return text
        }
    }

    static func details(_ parts: [String?], separator: String = " · ") -> String {
        parts.compactMap(trimmed).joined(separator: separator)
    }

    /// 单次调课可能已把新校区写进地点，此时不能再拼上原校区。
    static func weekCampus(_ teaching: TeachingAssignment?, room: String) -> String? {
        guard let campus = trimmed(teaching?.campus),
              !room.contains(campus), !room.contains("校区") else { return nil }
        return campus
    }

    static func weekLocation(_ room: String, teaching: TeachingAssignment?) -> String {
        details([weekCampus(teaching, room: room), room])
    }
}
