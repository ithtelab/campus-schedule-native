import Foundation
import CoreFoundation
import UniformTypeIdentifiers

struct StudentImportInput: Sendable, Identifiable {
    let id = UUID()
    let source: Source
    let target: Target
    let numbering: AcademicSystemProfile.WeekdayNumbering

    struct Target: Sendable, Equatable {
        let id: String
        let term: ClassmateSchedule.Term

        @MainActor init(_ store: PreviewStore) {
            id = store.activeTermID
            term = .init(startDate: store.semesterStart, totalWeeks: store.totalWeeks,
                         periods: store.periods.map { .init(start: $0.start, end: $0.end) })
        }
    }

    struct TextInput: Sendable {
        let name: String?
        let text: String
        var warnings: [String] = []
    }

    enum Source: Sendable {
        case text(TextInput)
        case file(URL)
    }

    enum Result: Sendable {
        case parsed(TextInput, StudentImportRouter.Destination)
        case workbook(String, [SchoolWorkbook.Sheet])
        case backup(Data)
        case shared(ClassmateSchedule)
    }

    static var allowedTypes: [UTType] {
        let extras = ["xlsx", "xls", "csv", "tsv", "ics"].compactMap { UTType(filenameExtension: $0) }
        return [.classmateSchedule, .plainText, .html, .json, .text, .spreadsheet, .image, .pdf] + extras
    }

    func read() throws -> Result {
        switch source {
        case .text(let contents):
            return try route(contents)
        case .file(let url):
            let ext = url.pathExtension.lowercased()
            if ext == ClassmateSchedule.fileExtension {
                return .shared(try ScheduleFileReader.classmate(url))
            }
            let limit: Int
            switch ext {
            case "json": limit = 24 * 1_048_576
            case "xlsx": limit = SchoolWorkbook.maximumBytes
            case "ics": limit = CalendarScheduleImport.maximumBytes
            default: limit = 4_194_304
            }
            let data = try ScheduleFileReader.data(from: url, limit: limit, tooLarge: "文件过大，请保留课表部分或拆成 \(limit / 1_048_576) MB 以内的文件。")
            try Task.checkCancellation()
            if ext == "xlsx" || data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
                let sheets = try SchoolWorkbook.read(data)
                if sheets.count == 1, let sheet = sheets.first {
                    return try route(TextInput(name: "\(url.lastPathComponent) · \(sheet.name)", text: sheet.tsv, warnings: sheet.warnings))
                }
                return .workbook(url.lastPathComponent, sheets)
            }
            if data.starts(with: [0xd0, 0xcf, 0x11, 0xe0]) {
                throw StudentImportRouter.Problem("这是旧版或加密的 Excel 文件。请另存为未加密的 .xlsx 或 UTF-8 CSV。")
            }
            if let header = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if header["format"] as? String == ClassmateSchedule.identifier {
                    return .shared(try ClassmateSchedule.read(data))
                }
                if header["schema"] != nil, header["semesters"] != nil { return .backup(data) }
            }
            let text = try Self.decode(data)
            if ext == "ics" && !CalendarScheduleImport.recognizes(text) {
                throw StudentImportRouter.Problem("没有找到有效的日历开头，请重新导出 .ics 文件。")
            }
            return try route(TextInput(name: url.lastPathComponent, text: text))
        }
    }

    private func route(_ contents: TextInput) throws -> Result {
        try Task.checkCancellation()
        let destination = try StudentImportRouter.route(contents.text, term: target.term, numbering: numbering)
        return .parsed(contents, destination)
    }

    static func decode(_ data: Data) throws -> String {
        let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let decoded = utf16 ? String(data: data, encoding: .utf16)
            : String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb18030)
        guard let decoded, !decoded.contains("\u{fffd}"),
              decoded.unicodeScalars.allSatisfy({ $0.value >= 32 || [9, 10, 13].contains($0.value) }) else {
            throw StudentImportRouter.Problem("文件编码无法识别，请另存为 UTF-8 后重试。")
        }
        return String(decoded.drop(while: { $0 == "\u{FEFF}" }))
    }
}
