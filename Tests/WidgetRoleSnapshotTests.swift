import Foundation
import Testing
@testable import ScheduleCore

struct WidgetRoleSnapshotTests {
    private let now = ScheduleRules.calendar.date(from: DateComponents(year: 2027, month: 3, day: 8, hour: 9))!

    private func sample(_ role: ScheduleRole) throws -> WidgetRolePayload {
        let teaching = role == .teacher
        let term = teaching ? "teacher-term" : "student-term"
        let title = teaching ? "构成设计" : "大学英语"
        let lesson = CourseOccurrence(id: "same-session", courseID: "same-course", title: title,
                                      room: teaching ? "A401" : "B205",
                                      start: now, end: now.addingTimeInterval(3600),
                                      termID: term, isTeaching: teaching ? true : nil)
        let exam = Exam(id: "same-exam", courseTitle: title, date: now, startTime: "13:00", endTime: "15:00",
                        room: teaching ? "C301" : "D201", notes: "私密考试备注")
        let session = try #require(ExamSession(exam: exam, termID: term))
        let task = AgendaTask(id: "same-task", courseID: lesson.courseID, courseTitle: title,
                              title: teaching ? "授课待办" : "交作业", due: now.addingTimeInterval(5400), termID: term)
        var payload = WidgetRolePayload(courses: [lesson], reminderLeadMinutes: 15, termID: term,
                                        exams: [session], appearance: .init(persona: .boy, effects: .staticOnly),
                                        tasks: [task])
        payload.generatedAt = now
        return payload
    }

    @Test func oldFileIsOnlyAStudentTimetable() throws {
        let data = Data(#"{"courses":[]}"#.utf8)
        let previous = try JSONDecoder().decode(WidgetRoleSnapshot.self, from: data)
        #expect(previous.payload()?.role == .student)
        #expect(previous.payload()?.hasSavedCourses == false)
        #expect(previous.payload(for: .student) == previous.payload())
        #expect(previous.payload(for: .teacher) == nil)
    }

    @Test func switchingRolesKeepsTwoIndependentTimetablesAndAnOldStyleRoot() throws {
        let student = try sample(.student)
        let teacher = try sample(.teacher)
        for active in ScheduleRole.allCases {
            let snapshot = try WidgetRoleSnapshot(activeRole: active, payloads: [.student: student, .teacher: teacher])
            let data = try JSONEncoder().encode(snapshot)
            let restored = try JSONDecoder().decode(WidgetRoleSnapshot.self, from: data)
            let legacy = try JSONDecoder().decode(WidgetRolePayload.self, from: data)
            #expect(legacy.role == active)
            #expect(legacy == restored.payload())
            #expect(restored.payload() == restored.payload(for: active))
            #expect(!String(decoding: data, as: UTF8.self).contains("私密考试备注"))
            for role in ScheduleRole.allCases {
                let pinned = try #require(restored.payload(for: role))
                let expected = role == .teacher ? teacher : student
                #expect(pinned.role == role)
                #expect(pinned.courses == expected.courses)
                #expect(pinned.exams == expected.exams)
                #expect(pinned.tasks == expected.tasks)
                #expect(pinned.termID == expected.termID)
                #expect(pinned.appearance.persona == .boy)
                #expect(!pinned.appearance.allowsCharacterInteraction)
                #expect(pinned.reminderLeadMinutes == 15)
            }
        }
    }

    @Test func smartSelectionKeepsLabelsAndTargetsScopedToTheRequestedRole() throws {
        let snapshot = try WidgetRoleSnapshot(activeRole: .student,
                                              payloads: [.student: sample(.student), .teacher: sample(.teacher)])
        let desktop = SmartAgendaOptions.defaults(forLockScreen: false)
        let locked = SmartAgendaOptions.defaults(forLockScreen: true)
        for role in ScheduleRole.allCases {
            let pinned = try #require(snapshot.payload(for: role))
            let term = try #require(pinned.termID)
            let before = pinned.agendaSelection(at: now.addingTimeInterval(-300), options: desktop)
            let lesson = pinned.agendaSelection(at: now, options: locked)
            #expect(before.primary?.status.contains("授课") == (role == .teacher))
            #expect(lesson.primary?.status.contains("正在授课") == (role == .teacher))
            #expect(lesson.primary?.target == .course(courseID: "same-course", termID: term, occurrenceID: "same-session"))
            #expect(lesson.secondary?.kind != .task)
            let after = pinned.agendaSelection(at: now.addingTimeInterval(3610), options: desktop)
            #expect(after.primary?.target == .task(courseID: "same-course", termID: term))
            let exam = pinned.agendaSelection(at: now.addingTimeInterval(3 * 3600 + 60), options: locked)
            #expect(exam.primary?.target == .exam(id: "same-exam", termID: term))
            #expect(exam.overdueCount == 0)
        }
    }

    @Test func anAbsentOrEmptyRoleDoesNotBorrowAnotherRolesClasses() throws {
        let student = try sample(.student)
        let empty = WidgetRolePayload(courses: [], termID: "teacher-term", hasSavedCourses: true)
        let snapshot = try WidgetRoleSnapshot(activeRole: .student, payloads: [.student: student, .teacher: empty])
        let teacher = try #require(snapshot.payload(for: .teacher))
        #expect(teacher.hasSavedCourses)
        #expect(teacher.courses.isEmpty)
        #expect(teacher.agendaSelection(at: now, options: .init()).isEmpty)
        let afterDeletion = try WidgetRoleSnapshot(activeRole: .student, payloads: [.student: student])
        let data = try JSONEncoder().encode(afterDeletion)
        let restored = try JSONDecoder().decode(WidgetRoleSnapshot.self, from: data)
        #expect(restored.payload(for: .teacher) == nil)
        #expect(restored.payload(for: .student)?.courses == student.courses)
    }

    @Test func teacherExamLabelsSurvivePrimarySecondaryAndActiveTransitions() throws {
        let snapshot = try WidgetRoleSnapshot(activeRole: .teacher,
                                              payloads: [.student: sample(.student), .teacher: sample(.teacher)])
        let payload = try #require(snapshot.payload())
        let exam = try #require(payload.exams.first)
        let locked = SmartAgendaOptions.defaults(forLockScreen: true)
        let early = payload.agendaPresentation(at: now, options: locked)
        #expect(early.selection.secondary?.kind == .exam)
        #expect(early.selection.secondary?.status == "授课考试 13:00")
        for date in [exam.start.addingTimeInterval(-60), exam.start] {
            let smart = payload.agendaPresentation(at: date, options: locked)
            let fixed = WidgetTeachingClock(exam: exam, now: date)
            #expect(smart.clock == fixed)
            #expect(smart.selection.primary?.status == fixed.status)
            #expect(fixed.status.contains("授课"))
            #expect(fixed.compact.contains("授课"))
            #expect(fixed.dialRole == "授课考试")
            #expect(fixed.dialAction == (date < exam.start ? "开考" : "结束"))
            #expect(fixed.time == (date < exam.start ? "13:00" : "15:00"))
            #expect(fixed.compact.contains(fixed.time))
            #expect(smart.selection.primary?.accessibilityText.contains("授课") == true)
            let student = snapshot.payload(for: .student)?.agendaPresentation(at: date, options: locked)
            #expect(student?.clock == nil)
            #expect(student?.selection.primary?.status.contains("授课") == false)
        }
        let tomorrow = WidgetTeachingClock(exam: exam, now: now.addingTimeInterval(-86400))
        #expect(tomorrow.dialAction == "明天")
        #expect(tomorrow.compact.contains("明天"))
    }

    @Test func changedClassKeepsTeachingIdentityAndTimeInCompactLayouts() throws {
        var source = try sample(.teacher)
        source.courses[0].wasRescheduled = true
        source.courses[0].originalRoom = "B205"
        let snapshot = try WidgetRoleSnapshot(activeRole: .student,
                                              payloads: [.student: sample(.student), .teacher: source])
        let payload = try #require(snapshot.payload(for: .teacher))
        let locked = SmartAgendaOptions.defaults(forLockScreen: true)
        let before = now.addingTimeInterval(-60)
        let smart = payload.agendaPresentation(at: before, options: locked)
        let fixed = WidgetTeachingClock(course: source.courses[0], now: before)
        #expect(smart.clock == fixed)
        #expect(smart.selection.primary?.changedRoom == "A401")
        #expect(fixed.changedRoomTitle == "授课换教室")
        #expect(fixed.dialRole == "授课")
        #expect(fixed.dialAction == "换教室")
        #expect(fixed.compact == "授课 09:00")
        let live = payload.agendaPresentation(at: now, options: locked)
        #expect(live.clock?.dialAction == "下课")
        #expect(live.clock?.compact == "授课至 10:00")
        #expect(live.selection.primary?.accessibilityText.contains("正在授课") == true)
    }

    @Test func teacherSnapshotScrubsLegacyNamesAndPrivateTaskTitlesBeforeSharing() throws {
        var source = try sample(.teacher)
        source.courses[0].teacher = "旧任课教师与教学班"
        source.tasks[0].title = "备课私人备注"
        let snapshot = try WidgetRoleSnapshot(activeRole: .student,
                                              payloads: [.student: sample(.student), .teacher: source])
        let data = try JSONEncoder().encode(snapshot)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("旧任课教师与教学班"))
        #expect(!json.contains("备课私人备注"))
        let restored = try JSONDecoder().decode(WidgetRoleSnapshot.self, from: data)
        #expect(restored.payload(for: .teacher)?.courses.first?.teacher == "")
        #expect(restored.payload(for: .teacher)?.tasks.first?.title == "授课待办")
        #expect(restored.payload(for: .student)?.tasks.first?.title == "交作业")
    }

    @Test func rejectsCrossRoleAssignmentsAndMismatchedLessonFlags() throws {
        let student = try sample(.student)
        var teaching = try sample(.teacher)
        #expect(throws: WidgetRoleSnapshot.Failure.missingActiveRole) {
            try WidgetRoleSnapshot(activeRole: .teacher, payloads: [.student: student])
        }
        #expect(throws: WidgetRoleSnapshot.Failure.invalidRole) {
            try WidgetRoleSnapshot(activeRole: .student, payloads: [.student: teaching])
        }
        teaching.tasks = student.tasks
        #expect(throws: WidgetRoleSnapshot.Failure.overlappingTerms) {
            try WidgetRoleSnapshot(activeRole: .student, payloads: [.student: student, .teacher: teaching])
        }
    }

    @Test func rejectsAmbiguousOrUnsupportedRoleMetadata() {
        let invalid = [
            #"{"version":2,"courses":[]}"#,
            #"{"role":"teacher","courses":[],"alternate":{"role":"teacher","courses":[]}}"#,
            #"{"role":"student","courses":[],"alternate":{"courses":[]}}"#,
            #"{"courses":[],"alternate":{"role":"teacher","courses":[]}}"#,
            #"{"role":"student","courses":[],"alternate":{"role":"teacher","version":42,"courses":[]}}"#
        ]
        for json in invalid {
            #expect(throws: WidgetRoleSnapshot.Failure.self) {
                try JSONDecoder().decode(WidgetRoleSnapshot.self, from: Data(json.utf8))
            }
        }
    }

    @Test func emptyWidgetLinksCarryRoleOrTermButNeverSensitiveFields() throws {
        for role in ScheduleRole.allCases {
            let url = try #require(WidgetRoleSnapshot.timetableURL(for: role))
            #expect(url.absoluteString == "campusschedule://timetable?role=" + role.rawValue)
            let term = try #require(try sample(role).termID)
            let exams = try #require(ExamDeepLink.url(termID: term))
            #expect(ExamDeepLink.target(exams) == .init(examID: nil, termID: term))
        }
    }
}
