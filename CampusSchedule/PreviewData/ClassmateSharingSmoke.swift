#if targetEnvironment(simulator)
import Foundation
import UniformTypeIdentifiers

/// 仅用于模拟器的空白内存学期，不打开系统分享面板，也不发送文件。
@MainActor enum ClassmateSharingSmoke {
    static func run(_ check: (Bool, String) -> Void) {
        let store = PreviewStore(testingInMemory: true)
        let id = store.activeTermID
        let first = store.date(week: 1)
        let periods = PreviewStore.defaultPeriods
        let course = DemoCourse(id: "private-id", sourceID: "private-source", remindersEnabled: false,
            title: "制图", room: "北 201", teacher: "林老师", weekday: 0, startPeriod: 1, endPeriod: 2,
            startTime: "08:00", endTime: "09:35", color: .blue, weeks: [1, 2, 3])
        let task = CourseTask(courseID: course.id, title: "个人待办")
        let exam = Exam(courseTitle: "个人考试", date: store.date(week: 3), startTime: "09:00",
                        endTime: "11:00", seatNumber: "私人座位")
        let cancelled = CourseException(courseID: course.id, day: store.date(week: 2), cancelled: true)
        var sender = PreviewStore.TermContent(name: "本人学期", startDate: first, totalWeeks: 20,
            periods: periods, courses: [course], exceptions: [cancelled], exams: [exam], courseTasks: [task])
        sender.calendarConfirmed = true
        sender.schoolRevision = UUID()
        do {
            let document = try sender.sharing(ids: [course.id], rooms: false, teachers: false)
            let file = try OutgoingSchedule(document: document)
            defer { file.remove() }
            let declared = Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]]
            let types = declared?.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] } ?? []
            check(types.contains(ClassmateSchedule.identifier) &&
                  UTType(filenameExtension: file.url.pathExtension)?.identifier == ClassmateSchedule.identifier,
                  "classmate document type is registered")
            let bytes = try Data(contentsOf: file.url)
            let raw = String(decoding: bytes, as: UTF8.self)
            let privateFields = [course.id, "private-source", course.room, course.teacher, "本人学期", "个人待办",
                                 "个人考试", "私人座位", "schoolRevision", "remindersEnabled"]
            check(privateFields.allSatisfy { !raw.contains($0) }, "sharing excludes private fields")
            let read = try ScheduleFileReader.classmate(file.url)
            check(read == document, "real protected file round trip")
            let request = StudentImportInput(source: .file(file.url), target: .init(store), numbering: .automatic)
            if case .shared(let selected) = try request.read() {
                check(selected == read, "document picker and AirDrop agree")
            } else { check(false, "picker must offer shared schedule") }
            file.remove()
            check(!FileManager.default.fileExists(atPath: file.url.path), "temporary file cleared")

            var outdated = sender
            outdated.courses = [course.replacingTimes(start: "08:05", end: "09:35")]
            check((try? outdated.sharing(ids: [course.id], rooms: true, teachers: true)) == nil,
                  "custom clocks cannot be silently replaced by bells")
            var local = sender
            local.courses[0].weeks = [1]
            local.exceptions = []
            store.termContents[id] = local
            let draft = try ClassmateImportDraft(document: read, store: store)
            let review = try draft.prepare(in: store, separate: false, name: "", indices: [0])
            check(review.conflicts.contains { $0.id == exam.id } && review.count == 1,
                  "only missing weeks checked against existing exams")
            check(store.termContents[id] == local && !store.canUndoLastImport, "cancelled preview is read only")
            try store.acceptClassmateSchedule(review)
            let after = store.termContents[id]
            check(after?.courses.count == 2 && after?.courses.first == local.courses.first &&
                  after?.courses.last?.weeks == [2, 3] && after?.courseTasks == [task] && after?.exams == [exam] &&
                  after?.exceptions.first?.courseID == after?.courses.last?.id && after?.exceptions.first?.cancelled == true,
                  "overlapping weeks preserve the original course, tasks, exams and missing cancellations")
            check(store.occurrences(in: id).count == 2, "cancelled shared lesson hidden")
            let repeated = try ClassmateImportDraft(document: read, store: store)
            check(repeated.compatibleRows.allSatisfy { $0.missing == nil }, "repeated share is idempotent")
            do {
                try store.acceptClassmateSchedule(review)
                check(false, "stale confirmation must fail")
            } catch { check(store.termContents[id] == after, "stale confirmation is read only") }
            guard let undoID = store.lastImportUndoID else { check(false, "missing undo for shared file"); return }
            check(store.undoLastImport(id: undoID) && store.termContents[id] == local, "undo classmate merge")

            let empty = PreviewStore.TermContent(name: "当前学期", startDate: store.date(week: 2), totalWeeks: 4,
                                                  periods: periods, courses: [])
            store.termContents[id] = empty
            store.selectedWeek = 3
            let firstRun = try ClassmateImportDraft(document: read, store: store)
            let adopting = try firstRun.prepare(in: store, separate: false, name: "", indices: [0])
            try store.acceptClassmateSchedule(adopting)
            check(store.termContents[id]?.sharedCalendar == read.term && store.termContents[id]?.calendarConfirmed == true,
                  "untouched placeholder adopts public calendar")
            if let undoID = store.lastImportUndoID {
                check(store.undoLastImport(id: undoID) && store.termContents[id] == empty && store.selectedWeek == 3,
                      "undo restores the placeholder and selected week")
            } else { check(false, "missing placeholder undo") }

            var teacher = empty
            teacher.role = .teacher
            teacher.calendarConfirmed = true
            store.termContents[id] = teacher
            let other = try ClassmateImportDraft(document: read, store: store)
            check(other.mismatch != nil && other.compatibleRows.isEmpty, "teacher cannot merge into teaching term")
            let revision = store.roleNavigationRevision
            let fresh = try other.prepare(in: store, separate: true, name: other.suggestedName, indices: [0])
            try store.acceptClassmateSchedule(fresh)
            check(store.activeTermID == fresh.targetID && store.activeRole == .student && store.termContents[id] == teacher
                  && store.roleNavigationRevision > revision && !store.canUndoLastImport,
                  "new student schedule is independent of teaching data")
        } catch { check(false, "schedule sharing smoke failed \(error.localizedDescription)") }
    }
}
#endif
