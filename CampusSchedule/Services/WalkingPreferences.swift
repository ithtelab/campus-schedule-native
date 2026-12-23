import Foundation
import Observation

enum WalkingLocalFiles {
    private static let folder = URL.applicationSupportDirectory.appending(path: "Walking", directoryHint: .isDirectory)
    static let routes = folder.appending(path: "routes-v1.json")
    static let history = folder.appending(path: "notifications-v1.json")

    static func write(_ value: some Encodable, to file: URL) throws {
        // 排除整个目录，原子替换文件后仍然不参与系统备份。
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// 本机偏好不属于课表，不进入课表归档、共享容器或 iCloud 同步。
@MainActor @Observable
final class WalkingPreferences {
    static let shared = WalkingPreferences()
    private(set) var value = WalkingSettings()
    private(set) var unreadable = false
    private let file: URL?

    init(preview: Bool = false) {
        file = preview ? nil : WalkingLocalFiles.routes
        reload()
    }

    func reload() {
        guard let file else { return }
        do {
            let saved = try JSONDecoder().decode(WalkingSettings.self, from: Data(contentsOf: file))
            guard Set(saved.routes.map(\.id)).count == saved.routes.count,
                  saved.routes.allSatisfy({ $0.validationError(in: saved.routes) == nil }) else {
                throw CocoaError(.coderReadCorrupt)
            }
            value = saved
            unreadable = false
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            value = .init()
            unreadable = false
        } catch {
            value = .init()
            unreadable = true
        }
    }

    func save(_ newValue: WalkingSettings) throws {
        if let file { try WalkingLocalFiles.write(newValue, to: file) }
        value = newValue
        unreadable = false
    }
}

extension WalkingReminderPlan {
    @MainActor init(terms: [String: PreviewStore.TermContent], enabled: Bool) {
        self.init()
        guard enabled else { return }
        settings = WalkingPreferences.shared.value
        guard settings.isActive else { return }
        for (termID, term) in terms where term.role == .teacher {
            for course in term.courses {
                guard let campus = course.teaching?.campus, !campus.isEmpty else { continue }
                campuses[termID, default: [:]][course.id] = campus
            }
        }
    }
}
