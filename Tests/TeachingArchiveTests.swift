import Foundation
import Testing
@testable import ScheduleCore

struct TeachingArchiveTests {
    private let start = Date(timeIntervalSince1970: 1_788_710_400)

    private func sample(_ role: ScheduleRole = .teacher) -> ArchivedSemester {
        let groups = TeachingAssignment(groups: ["视觉 2402", "视觉 2401"], campus: "东校区", taskCode: "FA-2")
        let course = ArchivedCourse(id: "c1", title: "设计基础", room: "艺术 401", teacher: "",
                                    weekday: 0, startPeriod: 1, endPeriod: 1, color: "blue", weeks: [1, 3],
                                    teaching: role == .teacher ? groups : nil)
        let notes = [
            TeachingRecord(courseID: "c1", week: 3, topic: "构图", materials: "画纸\n马克笔",
                           progress: "第 2 章", grading: "评图", prepared: true),
            TeachingRecord(courseID: "c1", week: 1, prepared: true)
        ]
        return ArchivedSemester(id: role.rawValue, name: "秋季", startDate: start, totalWeeks: 16,
                                periods: [ArchivedPeriod(index: 1, start: "09:00", end: "09:45")],
                                courses: [course], exceptions: [], role: role,
                                teachingRecords: role == .teacher ? notes : [])
    }

    private func archive(_ terms: [ArchivedSemester]) -> ScheduleArchive {
        ScheduleArchive(exportedAt: start, semesters: terms)
    }

    @Test func oldFilesWithoutAnyRoleKeyKeepTheStudentSchedule() throws {
        let student = sample(.student)
        for schema in [1, 2] {
            var original = archive([student])
            original.schema = schema
            if schema == 2 { original.semesters[0].courseTasks = [CourseTask(courseID: "c1", title: "交画稿")] }
            let raw = try JSONSerialization.jsonObject(with: original.encoded())
            var root = try #require(raw as? [String: Any])
            var terms = try #require(root["semesters"] as? [[String: Any]])
            terms[0].removeValue(forKey: "role")
            terms[0].removeValue(forKey: "teachingRecords")
            root["semesters"] = terms
            let old = try JSONSerialization.data(withJSONObject: root)
            let migrated = try ScheduleArchive.decoded(from: old)
            #expect(migrated == original)
            #expect(migrated.requiredSchema == schema)
            let canonical = CloudSyncPlan.canonicalPayload(old)
            #expect(try ScheduleArchive.decoded(from: canonical).schema == schema)
            #expect(try CloudSyncPlan.canonicalPayload(original.encoded()) == canonical)
        }
    }

    @Test func classesUseTheSameSeparatorsForInputAndDisplay() {
        let groups = TeachingAssignment.parseGroups(" 视觉 2402 ／ 视觉 2401、视觉 2402，\n 视觉 2403; ；")
        #expect(groups == ["视觉 2402", "视觉 2401", "视觉 2403"])
        let assignment = TeachingAssignment(groups: groups)
        #expect(assignment.groupLabel == "视觉 2402 / 视觉 2401 / 视觉 2403")
        #expect(TeachingAssignment.parseGroups(assignment.groupLabel) == groups)
        #expect(assignment.isValid)
        #expect(!TeachingAssignment(groups: ["  ", "二班"]).isValid)
        #expect(!TeachingAssignment(groups: ["一班", " 一班 "]).isValid)
        #expect(!TeachingAssignment(groups: [], campus: " ", taskCode: "\n").isValid)
        #expect(TeachingAssignment(groups: [], campus: "主校区").isValid)
        #expect(TeachingAssignment(groups: [], taskCode: "D-1").isValid)
    }

    @Test func bothRolesRoundTripWithoutCombiningIdenticalCourseIDs() throws {
        let original = archive([sample(.student), sample()])
        #expect(original.requiredSchema == 3)
        #expect(original.summary.contains("秋季 · 我上课"))
        #expect(original.summary.contains("秋季 · 我授课"))
        #expect(original.summary.contains("2 条备课记录"))
        #expect(original.teachingRecordCount == 2)
        #expect(!original.semesters[0].restoreSummary.contains("备课"))
        #expect(original.semesters[1].restoreSummary.contains("2 条备课记录"))
        let restored = try ScheduleArchive.decoded(from: original.encoded())
        #expect(restored == original)
        #expect(restored.semesters.map(\.role.title) == ["我上课", "我授课"])
        #expect(restored.semesters[0].teachingRecords.isEmpty)
        #expect(restored.semesters[1].teachingRecords.first?.materials == "画纸\n马克笔")
        #expect(restored.semesters[1].courses.first?.teaching?.campus == "东校区")
    }

    @Test func teacherRoleAloneRequiresNewSchemaAndCanExistWithoutClasses() throws {
        var term = sample(.student)
        term.role = .teacher
        #expect(try archive([term]).validated().requiredSchema == 3)
        term.courses = []
        let canonical = CloudSyncPlan.canonicalPayload(try archive([term]).encoded())
        let restored = try ScheduleArchive.decoded(from: canonical)
        #expect(restored.schema == 3)
        #expect(restored.semesters == [term])
        for schema in [1, 2] {
            var mislabeled = archive([term])
            mislabeled.schema = schema
            #expect(throws: ArchiveError.invalidTeachingData(term.name)) { try mislabeled.validated() }
        }
    }

    @Test func refusesTeacherDataOnAStudentTimetable() {
        var term = sample(.student)
        term.courses[0].teaching = TeachingAssignment(groups: ["一班"])
        #expect(throws: ArchiveError.invalidTeachingData(term.name)) { try archive([term]).validated() }
        term.courses[0].teaching = nil
        term.teachingRecords = [TeachingRecord(courseID: "c1", week: 1, topic: "不能串到学生学期")]
        #expect(throws: ArchiveError.invalidTeachingData(term.name)) { try archive([term]).validated() }
    }

    @Test func invalidClassMetadataOrUnlinkedNotesFailBeforeRestore() {
        var term = sample()
        term.courses[0].teaching = TeachingAssignment(groups: ["视觉", "视觉"])
        #expect(throws: ArchiveError.invalidTeachingData(term.name)) { try archive([term]).validated() }
        term = sample()
        let invalid = [
            TeachingRecord(courseID: "unknown", week: 3, prepared: true),
            TeachingRecord(courseID: "c1", week: 2, prepared: true),
            TeachingRecord(courseID: "c1", week: 54, prepared: true),
            TeachingRecord(courseID: "c1", week: 0, prepared: true),
            TeachingRecord(courseID: "", week: 1, topic: "空标识"),
            TeachingRecord(courseID: "c1", week: 1, materials: "\n ")
        ]
        for record in invalid {
            term.teachingRecords = [record]
            #expect(throws: ArchiveError.invalidTeachingData(term.name)) { try archive([term]).validated() }
        }
        term.teachingRecords = [
            TeachingRecord(courseID: "c1", week: 1, prepared: true),
            TeachingRecord(courseID: "c1", week: 1, grading: "另一份记录")
        ]
        #expect(throws: ArchiveError.invalidTeachingData(term.name)) { try archive([term]).validated() }
    }

    @Test func rescheduledAndCancelledLessonsKeepOriginalWeek() throws {
        var term = sample()
        let moved = start.addingTimeInterval(7 * 86_400 + 3600)
        term.exceptions = [
            ArchivedException(id: "move", courseID: "c1", day: start,
                              start: moved, end: moved.addingTimeInterval(2700), room: "A302"),
            ArchivedException(id: "cancel", courseID: "c1", day: start.addingTimeInterval(14 * 86_400), cancelled: true)
        ]
        let data = try archive([term]).encoded()
        let restored = try ScheduleArchive.decoded(from: CloudSyncPlan.canonicalPayload(data))
        #expect(restored.semesters[0].teachingRecords.map(\.week) == [1, 3])
        #expect(restored.semesters[0].teachingRecords.last?.topic == "构图")
    }

    @Test func cloudIgnoresArrayOrderButDetectsMaterialAndRoleChanges() throws {
        let student = sample(.student)
        var teacher = sample()
        let original = CloudSyncPlan.canonicalPayload(try archive([teacher, student]).encoded())
        teacher.teachingRecords.reverse()
        teacher.courses[0].teaching?.groups.reverse()
        let reordered = CloudSyncPlan.canonicalPayload(try archive([student, teacher]).encoded())
        #expect(reordered == original)
        teacher.teachingRecords[0].materials = "追加材料"
        let changed = CloudSyncPlan.canonicalPayload(try archive([teacher, student]).encoded())
        #expect(changed != original)
        var converted = student
        converted.role = .teacher
        let left = CloudSyncPlan.canonicalPayload(try archive([student]).encoded())
        let right = CloudSyncPlan.canonicalPayload(try archive([converted]).encoded())
        #expect(left != right)
    }

    @Test func oneDeviceCanStartTeachingWithoutOverwritingAnotherDevicesEdits() throws {
        var original = archive([sample(.student)])
        original.schema = 1
        let baseline = try original.encoded()
        var local = StampedPayload(updatedAt: start, deviceID: "phone", payload: baseline)
        var remote = StampedPayload(updatedAt: start, deviceID: "pad", payload: baseline)

        let combined = archive([sample(.student), sample(.teacher)])
        local.payload = try combined.encoded()
        #expect(CloudSyncPlan.decide(local: local, remote: remote, lastSyncedPayload: baseline) == .pushLocal)
        local.payload = baseline
        remote.payload = try combined.encoded()
        #expect(CloudSyncPlan.decide(local: local, remote: remote, lastSyncedPayload: baseline) == .applyRemote)

        original.semesters[0].courses[0].room = "艺术 402"
        local.payload = try original.encoded()
        #expect(CloudSyncPlan.decide(local: local, remote: remote, lastSyncedPayload: baseline) == .conflict)
        var notesOnPhone = combined
        notesOnPhone.semesters[1].teachingRecords[0].progress = "已完成"
        var notesOnPad = combined
        notesOnPad.semesters[1].teachingRecords[0].grading = "待批改"
        local.payload = try notesOnPhone.encoded()
        remote.payload = try notesOnPad.encoded()
        let previous = try combined.encoded()
        #expect(CloudSyncPlan.decide(local: local, remote: remote, lastSyncedPayload: previous) == .conflict)
    }
}
