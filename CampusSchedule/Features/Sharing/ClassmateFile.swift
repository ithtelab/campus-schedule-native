import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension UTType {
    static let classmateSchedule = UTType(exportedAs: ClassmateSchedule.identifier, conformingTo: .json)
}

enum ScheduleFileReader {
    /// 文件提供方可能尚在下载，或交付另一个临时 URL。只在协调读取期间复制数据。
    /// 这些同步操作在后台执行，不能把外部 URL 或文件句柄留到回调结束之后。
    private static func coordinated(_ url: URL, read: (URL) throws -> Data) throws -> Data {
        guard url.isFileURL else { throw ClassmateSchedule.Issue.invalidFile }
        try Task.checkCancellation()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var contents: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: .withoutChanges,
                                                        error: &coordinationError) { readableURL in
            contents = Result {
                try Task.checkCancellation()
                return try read(readableURL)
            }
        }
        try Task.checkCancellation()
        if let coordinationError { throw coordinationError }
        guard let contents else { throw AcademicEditFailure("未能读取文件，请等待下载完成后再试。") }
        return try contents.get()
    }

    /// 设置保留完整恢复大型个人备份的入口，不套用同学文件的上限。
    static func fullBackup(at url: URL) throws -> Data {
        try coordinated(url) { try Data(contentsOf: $0) }
    }

    /// 限制实际读取量，不能只信文件提供程序报告的大小。
    static func data(from url: URL, limit: Int, tooLarge: String) throws -> Data {
        try coordinated(url) { try boundedData(from: $0, limit: limit, tooLarge: tooLarge) }
    }

    private static func boundedData(from url: URL, limit: Int, tooLarge: String) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw AcademicEditFailure("请选择完整的课表文件。")
        }
        guard (values.fileSize ?? 0) <= limit else { throw AcademicEditFailure(tooLarge) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: min(65_536, limit + 1 - data.count)), !chunk.isEmpty {
            try Task.checkCancellation()
            data.append(chunk)
            guard data.count <= limit else { throw AcademicEditFailure(tooLarge) }
        }
        guard !data.isEmpty else { throw AcademicEditFailure("文件是空的，请重新选择。") }
        return data
    }

    static func classmate(_ url: URL) throws -> ClassmateSchedule {
        guard url.pathExtension.lowercased() == ClassmateSchedule.fileExtension else {
            throw ClassmateSchedule.Issue.invalidFile
        }
        return try ClassmateSchedule.read(data(from: url, limit: ClassmateSchedule.maximumBytes,
            tooLarge: ClassmateSchedule.Issue.tooLarge.localizedDescription))
    }
}

struct OutgoingSchedule: Identifiable, Sendable {
    let id = UUID()
    let url: URL

    init(document: ClassmateSchedule) throws {
        let bytes = try document.encoded()
        let directory = Self.root.appendingPathComponent(id.uuidString, isDirectory: true)
        let file = directory.appendingPathComponent("课间册课表").appendingPathExtension(ClassmateSchedule.fileExtension)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try bytes.write(to: file, options: [.atomic, .completeFileProtection])
            url = file
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ClassmateSchedules", isDirectory: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// 分享面板正常结束会立即清理。这里只回收系统中断后留下的旧临时副本。
    static func cleanInterruptedShares(now: Date = Date()) {
        let manager = FileManager.default
        let items = (try? manager.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.creationDateKey, .isDirectoryKey])) ?? []
        for item in items where UUID(uuidString: item.lastPathComponent) != nil {
            guard let resource = try? item.resourceValues(forKeys: [.creationDateKey, .isDirectoryKey]),
                  resource.isDirectory == true, let creation = resource.creationDate,
                  now.timeIntervalSince(creation) > 86_400 else { continue }
            try? manager.removeItem(at: item)
        }
    }
}

/// 传递实际文件 URL，系统按接收设备情况提供隔空投送、存储到文件等目的地。
struct ScheduleActivitySheet: UIViewControllerRepresentable {
    let item: OutgoingSchedule
    let onFinish: @MainActor (String?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [item.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { [item, onFinish] _, _, _, error in
            item.remove()
            let failure = error?.localizedDescription
            Task { @MainActor in onFinish(failure) }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
