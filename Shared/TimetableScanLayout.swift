import Foundation

enum TimetableScanLimit {
    static let bytes = 20 * 1024 * 1024
    static let pages = 8
    static let textLength = 60_000
    static let renderEdge = 3_072

    static func acceptsImage(width: Int, height: Int) -> Bool {
        (1...16_000).contains(width) && (1...16_000).contains(height) && width * height <= 50_000_000
    }

    static func pageOrder(_ selected: Set<Int>, count: Int) -> [Int]? {
        guard (1...pages).contains(count), !selected.isEmpty,
              selected.allSatisfy({ (0..<count).contains($0) }) else { return nil }
        return selected.sorted()
    }
}

/// 裁切比例作用于按 EXIF 方向转正的图片。向内取整，避免把遮盖的边缘像素送去识别。
struct TimetableScanCrop: Sendable, Equatable {
    var top: Double = 0
    var bottom: Double = 0
    var left: Double = 0
    var right: Double = 0

    func rect(in size: CGSize) -> CGRect? {
        guard [top, bottom, left, right].allSatisfy({ (0...90).contains($0) }),
              top + bottom <= 90, left + right <= 90,
              size.width.isFinite, size.height.isFinite else { return nil }
        let x = (size.width * CGFloat(left) / 100).rounded(.up)
        let y = (size.height * CGFloat(top) / 100).rounded(.up)
        let width = (size.width * CGFloat(100 - right) / 100).rounded(.down) - x
        let height = (size.height * CGFloat(100 - bottom) / 100).rounded(.down) - y
        guard width > 0, height > 0 else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Vision 和 PDF 都用左下角为原点的坐标。每一页单独整理，不把上一页表头套到下一页。
enum TimetableScanLayout {
    struct Block: Sendable {
        let text: String
        let bounds: CGRect
        var valid: Bool { bounds.midX.isFinite && bounds.midY.isFinite && !bounds.isEmpty }
    }

    struct Page: Sendable {
        let original: String
        let text: String
        let restoredColumns: Bool
    }

    private static func hasTimeMarker(_ text: String) -> Bool {
        TimetableTextParser.parseWeekday(text) != nil || TimetableTextParser.cellContainsPeriod(text)
            || text.range(of: #"(?:星期|周|礼拜)[一二三四五六日天](?:星期|周|礼拜)"#, options: .regularExpression) != nil
    }

    private static func isPrintMetadata(_ row: String) -> Bool {
        ["打印日期", "打印时间", "导出时间", "制表日期"].contains { row.contains($0) }
    }

    /// 周几、节次表头和打印时间也可能是可复制文字。至少应能读出一条含课程名的安排。
    static func hasScheduleText(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { line in
            let row = String(line)
            guard !isPrintMetadata(row), TimetableTextParser.parseWeekday(row) != nil,
                  !TimetableTextParser.isGridHeader(row.split(whereSeparator: \.isWhitespace).map(String.init)) else { return false }
            return TimetableTextParser.parseLines(row, totalWeeks: 53).courses.contains { course in
                let title = course.title.trimmingCharacters(in: .punctuationCharacters)
                return !["节次", "课程", "课程名称", "课程表", "课表", "时间", "星期", "日期"].contains(title)
                    && TimetableTextParser.gridWeekday(title) == nil
            }
        }
    }

    /// 每页独立选择文字层或图片。手动重识别时不再访问可能缺失或损坏的文字层。
    static func readPDFPage(asImage: Bool, textLayer: () throws -> Page,
                            recognize: () throws -> Page) rethrows -> (page: Page, usedVision: Bool) {
        if asImage { return (try recognize(), true) }
        let native = try textLayer()
        if native.restoredColumns || hasScheduleText(native.text) { return (native, false) }
        let scanned = try recognize()
        if scanned.text.isEmpty && !native.text.isEmpty { return (native, false) }
        return (scanned, true)
    }

    static func page(_ blocks: [Block], original: String? = nil) -> Page {
        let valid = blocks.allSatisfy(\.valid)
        let rows = valid ? Self.rows(in: blocks) : []
        let raw = (original ?? (valid
            ? rows.map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")
            : blocks.map(\.text).joined(separator: "\n")))
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let result = courseLines(rows) else {
            return Page(original: raw, text: raw, restoredColumns: false)
        }
        return Page(original: raw, text: result, restoredColumns: true)
    }

    /// 先按纵坐标排序，再把中心线接近的片段组成一行。不同高度的行不会因边缘相交而合并。
    private static func rows(in blocks: [Block]) -> [[Block]] {
        let sorted = blocks.sorted { $0.bounds.midY > $1.bounds.midY }
        var rows: [[Block]] = []
        for block in sorted {
            if let first = rows.last?.first,
               abs(block.bounds.midY - first.bounds.midY) < min(block.bounds.height, first.bounds.height) * 0.55 {
                rows[rows.count - 1].append(block)
            } else {
                rows.append([block])
            }
        }
        return rows.map { $0.sorted { $0.bounds.minX < $1.bounds.minX } }
    }

    /// 只转换能唯一定位的规则表格。空白列按表头位置保留，不按每行出现的课程顺序补齐。
    private static func courseLines(_ rows: [[Block]]) -> String? {
        let headers = rows.indices.filter { TimetableTextParser.isGridHeader(rows[$0].map(\.text)) }
        guard headers.count == 1, let header = headers.first else { return nil }
        // 上方还有逐行课程、表头夹杂课程或缺列时，不能仅返回可定位的那一部分。
        guard !rows.prefix(header).contains(where: {
            let row = $0.map(\.text).joined(separator: " ")
            return hasTimeMarker(row) && !(isPrintMetadata(row) && !TimetableTextParser.cellContainsPeriod(row))
        }),
              rows[header].allSatisfy({ TimetableTextParser.gridWeekday($0.text) != nil
                  || ["节次", "节数", "星期", "日期", "时间", "时间/星期", "节次/星期"].contains($0.text) }) else { return nil }
        let columns = rows[header].filter { TimetableTextParser.gridWeekday($0.text) != nil }
        let days = columns.compactMap { TimetableTextParser.gridWeekday($0.text) }
        guard days.count >= 2, Set(days).count == days.count else { return nil }
        let width = (columns[days.count - 1].bounds.midX - columns[0].bounds.midX) / CGFloat(days.count - 1)
        guard width > 0 else { return nil }
        for i in 1..<days.count {
            let gap = columns[i].bounds.midX - columns[i - 1].bounds.midX
            guard days[i] == (days[i - 1] + 1) % 7, abs(gap - width) <= 0.2 * width else { return nil }
        }

        let firstEdge = columns[0].bounds.midX - width / 2
        let body = rows.dropFirst(header + 1).flatMap { $0 }
        var periods: [(bounds: CGRect, label: String)] = []
        var lastEnd = 0
        for block in body where block.bounds.midX < firstEdge {
            if ["上午", "下午", "晚上", "中午"].contains(block.text) { continue }
            let label = block.text.filter { !$0.isWhitespace }
            guard label.range(of: #"^第?[0-9０-９一二三四五六七八九十]{1,2}(?:[-－~～–—−至、,，][0-9０-９一二三四五六七八九十]{1,2})?节?$"#,
                              options: .regularExpression) != nil,
                  let period = TimetableTextParser.parsePeriods(label), period.start > lastEnd else { return nil }
            lastEnd = period.end
            let span = period.start == period.end ? "\(period.start)" : "\(period.start)-\(period.end)"
            periods.append((block.bounds, "第\(span)节"))
        }
        guard !periods.isEmpty else { return nil }
        var cells = Array(repeating: Array(repeating: [String](), count: days.count), count: periods.count)
        for block in body where block.bounds.midX >= firstEdge {
            let box = block.bounds
            guard let column = columns.indices.first(where: {
                let x = columns[$0].bounds.midX
                return abs(x - box.midX) < 0.45 * width && max(x - box.minX, box.maxX - x) < 0.56 * width
            }) else { return nil }
            // 不推测跨节色块的长度。仅在节次标签附近合并同格的教师、地点和周次。
            let matching = periods.indices.filter { index in
                let anchor = periods[index].bounds
                let delta = box.midY - anchor.midY
                let neighbor = delta > 0 ? index - 1 : index + 1
                let limit = periods.indices.contains(neighbor)
                    ? abs(periods[neighbor].bounds.midY - anchor.midY) * 0.46
                    : anchor.height * 2
                return abs(delta) <= min(limit, max(box.height, anchor.height) * 2.5)
            }
            guard matching.count == 1, let row = matching.first else { return nil }
            cells[row][column].append(block.text)
        }

        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        var result: [String] = []
        for row in cells.indices {
            for col in days.indices where !cells[row][col].isEmpty {
                let content = cells[row][col].joined(separator: " ")
                guard !hasTimeMarker(content),
                      TimetableTextParser.parseCourseCell(content, totalWeeks: 53) != nil else { return nil }
                result.append("\(names[days[col]]) \(periods[row].label) \(content)")
            }
        }
        return result.isEmpty ? nil : result.joined(separator: "\n")
    }
}
