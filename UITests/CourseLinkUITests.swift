import XCTest
import UIKit

final class CourseLinkUITests: XCTestCase {
    @MainActor private func openSettingsPage(_ id: String, title: String, in app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 12))
        let link = app.buttons[id]
        reveal(link, in: app)
        link.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8))
    }

    @MainActor private func backToSettings(from title: String, in app: XCUIApplication) {
        let buttons = app.navigationBars[title].buttons
        let back = buttons["设置"]
        let target = back.exists ? back : buttons.firstMatch
        target.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))
    }

    @MainActor func testAssistantDefaultsToReadOnlyAndForgetsApproval() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings"]
        app.launch()
        openSettingsPage("settings.assistant", title: "AI 助手", in: app)
        let start = app.buttons["mcp.start"]
        let stop = app.buttons["mcp.stop"]
        let proposals = app.switches["mcp.writable"]
        XCTAssertTrue(proposals.waitForExistence(timeout: 8))
        XCTAssertEqual(proposals.value as? String, "0")
        XCTAssertEqual(app.switches["mcp.reminders"].value as? String, "0")
        capture(app, name: "assistant-permissions")
        reveal(start, in: app)
        start.tap()
        XCTAssertTrue(app.buttons["mcp.export"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["mcp.import"].exists)
        XCTAssertFalse(app.buttons["mcp.check"].exists)
        stop.tap()
        reveal(proposals, in: app)
        enableSwitch("mcp.writable", in: app)
        reveal(start, in: app)
        start.tap()
        XCTAssertTrue(app.buttons["mcp.import"].waitForExistence(timeout: 8))
        backToSettings(from: "AI 助手", in: app)
        openSettingsPage("settings.assistant", title: "AI 助手", in: app)
        XCTAssertTrue(proposals.waitForExistence(timeout: 8))
        XCTAssertEqual(proposals.value as? String, "0")
        XCTAssertFalse(stop.exists)
    }

    @MainActor func testAssistantLoopbackListsToolsAndStopsInBackground() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_SHEET": "assistant"]
        app.launch()
        let direct = app.buttons["本机直连"].firstMatch
        XCTAssertTrue(direct.wait(for: \.isHittable, toEqual: true, timeout: 12))
        direct.tap()
        let start = app.buttons["mcp.start"]
        reveal(start, in: app)
        start.tap()
        let check = app.buttons["mcp.check"]
        XCTAssertTrue(check.wait(for: \.isHittable, toEqual: true, timeout: 10))
        check.tap()
        let success = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                          "mcp.message", "已通过本机连接")).firstMatch
        XCTAssertTrue(success.waitForExistence(timeout: 8))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 6) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["mcp.stop"].exists)
        XCTAssertFalse(check.exists)
    }

    @MainActor func testNewTermSetupOpensEmptyTermWithImportActions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings"]
        app.launch()
        openSettingsPage("settings.schedule", title: "课表管理", in: app)
        let list = app.buttons["全部学期"]
        XCTAssertTrue(list.waitForExistence(timeout: 12))
        list.tap()
        app.navigationBars["学期"].buttons["新建"].tap()
        let editor = app.navigationBars["新建学期"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        editor.buttons["创建"].tap()
        let created = app.navigationBars["学期已创建"]
        XCTAssertTrue(created.waitForExistence(timeout: 8))
        let importButton = app.buttons["new-term.import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 8))
        importButton.tap()
        let importSheet = app.navigationBars["导入课表"]
        XCTAssertTrue(importSheet.waitForExistence(timeout: 8))
        importSheet.buttons["取消"].tap()
        let manualButton = app.buttons["new-term.add-course"]
        XCTAssertTrue(manualButton.waitForExistence(timeout: 8))
        manualButton.tap()
        let courseEditor = app.navigationBars["添加课程"]
        XCTAssertTrue(courseEditor.waitForExistence(timeout: 8))
        courseEditor.buttons["取消"].tap()
        created.buttons["完成"].tap()
        let newTerm = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "term.term-", "新学期")).firstMatch
        XCTAssertTrue(newTerm.waitForExistence(timeout: 8))
        XCTAssertTrue(newTerm.isSelected)
    }

    @MainActor private func checkTemplateFormats(_ role: String, name: String, in app: XCUIApplication) {
        // Revisit Excel after both text formats. Both actions must be ready for the
        // new filename, even when the previous share file finished writing later.
        let formats = [("Excel", "xlsx"), ("CSV", "csv"), ("TSV", "tsv"), ("Excel", "xlsx")]
        for (index, item) in formats.enumerated() {
            let segment = app.buttons[item.0].firstMatch
            XCTAssertTrue(segment.waitForExistence(timeout: 8))
            reveal(segment, in: app, towardTop: index > 0)
            if index > 0 { segment.tap() }
            XCTAssertTrue(segment.wait(for: \.isSelected, toEqual: true, timeout: 5), item.0)
            let filename = "课间册-\(name).\(item.1)"
            for action in ["template", "share"] {
                let id = "\(role).import.\(action)"
                let button = app.buttons.matching(NSPredicate(
                    format: "identifier == %@ AND value == %@", id, filename
                )).firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 8), "\(id) \(filename)")
                reveal(button, in: app)
                XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 5), id)
            }
            if index == 0 { capture(app, name: "\(role)-blank-template") }
        }
    }

    @MainActor func testStudentTemplateSaveAndShareFollowSelectedFormat() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_SHEET": "import",
                                 "CAMPUS_PREVIEW_LAYOUT": "empty"]
        app.launch()
        let file = app.buttons["文件"].firstMatch
        XCTAssertTrue(file.wait(for: \.isHittable, toEqual: true, timeout: 12))
        file.tap()
        let toggle = app.buttons["student.import.template.open"]
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(app.buttons["student.import.template"].exists)
        toggle.tap()
        checkTemplateFormats("student", name: "学生课表模板", in: app)
        reveal(toggle, in: app, towardTop: true)
        toggle.tap()
        XCTAssertTrue(app.buttons["student.import.template"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["student.import.share"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["import.file.open"].isEnabled)
    }

    @MainActor func testTeacherTemplateSaveAndSharePreserveImportDraft() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        startTeacherSetup(in: app, importing: true)
        let input = app.textViews["teacher.import.text"].firstMatch
        XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let draft = "Design,2401/2402,2,3,4,1-16,B205,East,T01"
        input.tap()
        input.typeText(draft)
        let close = app.buttons["teacher.import.dismissKeyboard"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        checkTemplateFormats("teacher", name: "授课模板", in: app)
        reveal(input, in: app, towardTop: true)
        XCTAssertEqual(input.value as? String, draft)
        XCTAssertTrue(app.buttons["teacher.import.file"].isEnabled)
        app.buttons["teacher.import.preview"].tap()
        let course = app.staticTexts["teacher.import.course.0"].firstMatch
        XCTAssertTrue(course.waitForExistence(timeout: 8))
        XCTAssertEqual(course.label, "Design")
    }

    @MainActor func testSparseTableImportKeepsWednesdayColumn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_SHEET": "import",
                                 "CAMPUS_PREVIEW_LAYOUT": "empty"]
        app.launch()
        let paste = app.buttons["粘贴"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 12))
        paste.tap()
        let input = app.textViews["import.paste.text"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("<table><tr><th>No</th><th>Mon</th><th>Tue</th><th>Wed</th></tr>"
                       + "<tr><td>1</td><td></td><td></td><td>English</td></tr></table>")
        let parse = app.buttons["解析并预览"]
        reveal(parse, in: app)
        parse.tap()
        let preview = app.navigationBars["确认导入"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["周三"].exists)
        XCTAssertTrue(app.staticTexts["English"].exists)
        capture(app, name: "ink-import-sparse-wednesday")
        preview.buttons["取消"].tap()
    }

    @MainActor private func openScheduleSharing(in app: XCUIApplication) {
        let share = app.buttons["settings.schedule.share"]
        reveal(share, in: app)
        share.tap()
        XCTAssertTrue(app.navigationBars["分享课表"].waitForExistence(timeout: 8))
    }

    @MainActor func testScheduleSharePreviewsOnlySelectedCourseAndKeepsLocalDetails() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings"]
        app.launch()
        openSettingsPage("settings.schedule", title: "课表管理", in: app)
        openScheduleSharing(in: app)
        for id in ["schedule.share.rooms", "schedule.share.teachers"] {
            let option = app.switches[id]
            XCTAssertTrue(option.waitForExistence(timeout: 8))
            XCTAssertEqual(option.value as? String, "0", id)
        }

        let preview = app.buttons["schedule.share.preview"]
        let all = app.buttons["schedule.share.all"]
        reveal(all, in: app)
        XCTAssertTrue(preview.isEnabled)
        all.tap()
        XCTAssertTrue(preview.wait(for: \.isEnabled, toEqual: false, timeout: 5))
        let math = app.buttons["schedule.share.course.math-mon"]
        reveal(math, in: app)
        XCTAssertFalse(math.isSelected)
        math.tap()
        XCTAssertTrue(preview.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(math.isSelected)
        let local = math.label
        for detail in ["高等数学", "302", "陈老师"] { XCTAssertTrue(local.contains(detail), local) }
        preview.tap()

        let sheet = app.navigationBars["分享预览"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 8))
        let controls = app.descendants(matching: .any)
        let lesson = controls["schedule.share.lesson.0"].firstMatch
        XCTAssertTrue(lesson.waitForExistence(timeout: 8))
        XCTAssertTrue(lesson.label.contains("高等数学"), lesson.label)
        for privateDetail in ["302", "陈老师", "大学英语"] {
            XCTAssertFalse(lesson.label.contains(privateDetail), lesson.label)
        }
        XCTAssertFalse(controls["schedule.share.lesson.1"].firstMatch.exists)
        XCTAssertTrue(app.buttons["schedule.share.send"].exists)
        capture(app, name: "schedule-share-private-preview")
        sheet.buttons["返回"].tap()
        let close = app.navigationBars["分享课表"].buttons["关闭"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 8))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 8))

        // A new draft must still see the original course details and the unshared lesson.
        XCTAssertTrue(app.navigationBars["课表管理"].waitForExistence(timeout: 8))
        openScheduleSharing(in: app)
        reveal(math, in: app)
        XCTAssertEqual(math.label, local)
        let english = app.buttons["schedule.share.course.english-mon"]
        reveal(english, in: app)
        XCTAssertTrue(english.isSelected)
        XCTAssertTrue(english.label.contains("大学英语"))
        close.tap()
        XCTAssertTrue(app.buttons["settings.schedule.share"].wait(for: \.isHittable, toEqual: true, timeout: 8))
    }

    @MainActor func testFreeTimePreviewIncludesOnlyChosenGap() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_LAYOUT": "sparse"]
        app.launch()
        openSettingsPage("settings.schedule", title: "课表管理", in: app)
        openScheduleSharing(in: app)
        let free = app.buttons["schedule.share.free"]
        XCTAssertTrue(free.wait(for: \.isHittable, toEqual: true, timeout: 8))
        free.tap()
        XCTAssertTrue(app.navigationBars["分享空闲时间"].waitForExistence(timeout: 8))
        let preview = app.buttons["freeTime.preview"]
        XCTAssertFalse(preview.exists)
        // The sparse fixture has one Monday class from 10:00 to 11:35.
        let slot = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "freeTime.slot", "08:00–10:00"
        )).firstMatch
        reveal(slot, in: app)
        slot.tap()
        XCTAssertTrue(preview.wait(for: \.isHittable, toEqual: true, timeout: 8))
        preview.tap()
        let text = app.staticTexts["freeTime.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertTrue(text.label.contains("北京时间"))
        XCTAssertTrue(text.label.contains("08:00–10:00"))
        for excluded in ["11:35", "21:00", "大学英语", "205", "林老师"] {
            XCTAssertFalse(text.label.contains(excluded), text.label)
        }
        capture(app, name: "free-time-one-gap-preview")
        app.buttons["返回修改"].tap()
        XCTAssertTrue(slot.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(slot.isSelected)
        slot.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
    }

    @MainActor func testPastedCSVMapsTitleAndEditsOneDraftWithoutSavingCourses() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_LAYOUT": "empty"]
        app.launch()
        let empty = app.buttons["schedule.empty.import"]
        XCTAssertTrue(empty.wait(for: \.isHittable, toEqual: true, timeout: 12))
        empty.tap()
        let importer = app.navigationBars["导入课表"]
        XCTAssertTrue(importer.waitForExistence(timeout: 8))
        let paste = app.buttons["粘贴"].firstMatch
        XCTAssertTrue(paste.wait(for: \.isHittable, toEqual: true, timeout: 8))
        paste.tap()
        let input = app.textViews["import.paste.text"].firstMatch
        XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 8))
        // Type into the paste editor without accessing the system pasteboard or photo library.
        let csv = "Discipline,day,periods,weeks,room\nGeometry,Mon,1-2,1-8,A101\nMusic,Tue,3-4,1-8,B205"
        input.tap()
        input.typeText(csv)
        let parse = app.buttons["解析并预览"]
        reveal(parse, in: app)
        parse.tap()

        XCTAssertTrue(app.navigationBars["核对表头"].waitForExistence(timeout: 8))
        let controls = app.descendants(matching: .any)
        let issue = controls["student.table.issue"].firstMatch
        XCTAssertTrue(issue.waitForExistence(timeout: 8))
        XCTAssertTrue(issue.label.contains("课程名称"), issue.label)
        let preview = app.buttons["student.table.preview"]
        XCTAssertFalse(preview.isEnabled)
        let titleColumn = controls["student.table.column.课程名称"].firstMatch
        reveal(titleColumn, in: app)
        titleColumn.tap()
        let option = controls.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "Discipline", "Geometry"
        )).firstMatch
        XCTAssertTrue(option.wait(for: \.isHittable, toEqual: true, timeout: 8))
        option.tap()
        if !app.navigationBars["核对表头"].waitForExistence(timeout: 2) {
            let back = app.navigationBars["课程名称"].buttons["核对表头"]
            XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 5))
            back.tap()
        }
        let count = controls["student.table.count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 8))
        XCTAssertTrue(count.label.contains("2"), count.label)
        XCTAssertTrue(preview.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        preview.tap()

        let review = app.navigationBars["确认导入"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        let edit = app.buttons["import.preview.edit.0"]
        let other = app.buttons["import.preview.edit.1"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(edit.label.contains("Geometry"))
        XCTAssertTrue(other.waitForExistence(timeout: 8))
        let untouched = other.label
        XCTAssertTrue(untouched.contains("Music"))
        edit.tap()
        let teacher = app.textFields["import.edit.teacher"]
        XCTAssertTrue(teacher.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(app.textFields["import.edit.title"].value as? String, "Geometry")
        teacher.tap()
        teacher.typeText("Morgan")
        app.buttons["import.edit.save"].tap()
        let edited = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "A101", "Morgan"
        )).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 8))
        XCTAssertEqual(other.label, untouched)
        XCTAssertTrue(app.staticTexts["B205"].exists)
        XCTAssertTrue(app.buttons["import.preview.confirm"].isEnabled)
        capture(app, name: "csv-mapped-single-draft-edit")
        review.buttons["取消"].tap()
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        XCTAssertEqual(input.value as? String, csv)
        importer.buttons["取消"].tap()
        XCTAssertTrue(empty.wait(for: \.isHittable, toEqual: true, timeout: 8))
    }

    @MainActor func testSmartAgendaTaskLinkOpensCorrectTerm() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_LAYOUT": "task-link"]
        app.launch()
        app.open(try XCTUnwrap(URL(string: "campusschedule://course-tasks?id=english-mon&term=preview-other-term")))
        confirmSystemOpenIfNeeded(app)
        XCTAssertTrue(app.navigationBars["课程待办"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["course-task.toggle.跨学期待办"].exists)
        XCTAssertFalse(app.navigationBars["本次课程"].exists)
        capture(app, name: "smart-agenda-task-destination")
        app.buttons["course-task.toggle.跨学期待办"].tap()
        XCTAssertEqual(app.buttons["course-task.toggle.跨学期待办"].label, "将跨学期待办标为未完成")
        app.navigationBars["课程待办"].buttons["完成"].tap()
        app.tabBars.buttons["设置"].tap()
        openSettingsPage("settings.schedule", title: "课表管理", in: app)
        app.buttons["全部学期"].tap()
        let originalTerm = app.buttons["term.preview-term"]
        XCTAssertTrue(originalTerm.waitForExistence(timeout: 8))
        XCTAssertTrue(originalTerm.isSelected)
    }

    @MainActor func testCourseLinkReturnsToTheLessonsSemester() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_LAYOUT": "task-link"]
        app.launch()
        let week = app.buttons["schedule.week.picker"]
        XCTAssertTrue(week.waitForExistence(timeout: 12))
        XCTAssertEqual(week.label, "第 8 周")
        app.open(try XCTUnwrap(URL(string: "campusschedule://course?id=english-mon&term=preview-other-term")))
        confirmSystemOpenIfNeeded(app)
        assertSession(app, title: "大学英语", screenshot: "linked-course-other-term")
        app.navigationBars["本次课程"].buttons["返回课表"].tap()
        XCTAssertTrue(week.waitForExistence(timeout: 8))
        XCTAssertEqual(week.label, "第 9 周")
        capture(app, name: "linked-course-return-week")
        // A widget can name a future occurrence, not just this week's class.
        // Nov 2, 2026 is week 10 in the destination semester, one week after the fixed date.
        let pinned = "campusschedule://course?id=english-mon&term=preview-other-term&occurrence=english-mon:1793548800"
        app.open(try XCTUnwrap(URL(string: pinned)))
        confirmSystemOpenIfNeeded(app)
        assertSession(app, title: "大学英语", screenshot: "linked-course-explicit-day")
        app.navigationBars["本次课程"].buttons["返回课表"].tap()
        XCTAssertTrue(week.wait(for: \.label, toEqual: "第 10 周", timeout: 8))
        capture(app, name: "linked-course-future-week")
        app.tabBars.buttons["设置"].tap()
        openSettingsPage("settings.schedule", title: "课表管理", in: app)
        app.buttons["全部学期"].tap()
        let destination = app.buttons["term.preview-other-term"]
        XCTAssertTrue(destination.waitForExistence(timeout: 8))
        XCTAssertTrue(destination.isSelected)
    }

    @MainActor func testRolePrivacyAndLockScreenChoice() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = ["-appAppearance", "light"]
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_LAYOUT": "dual-role"]
        app.launch()
        openSettingsPage("settings.reminders", title: "提醒与实时活动", in: app)
        let both = app.switches["settings.live.bothRoles"]
        XCTAssertFalse(both.exists)
        reveal(app.switches["settings.live"], in: app)
        enableSwitch("settings.live", in: app)
        reveal(both, in: app)
        XCTAssertEqual(both.value as? String, "0")
        enableSwitch("settings.live.bothRoles", in: app)
        capture(app, name: "role-live-preferences")
        backToSettings(from: "提醒与实时活动", in: app)
        openSettingsPage("settings.role", title: "课表身份", in: app)
        app.buttons["role.teacher"].tap()
        XCTAssertTrue(app.buttons["schedule.week.picker"].waitForExistence(timeout: 8))
        app.tabBars.buttons["设置"].tap()
        openSettingsPage("settings.role", title: "课表身份", in: app)
        let move = app.buttons["role.moveSemester"]
        reveal(move, in: app)
        move.tap()
        let warning = app.alerts.buttons["允许显示标题并移动"]
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        capture(app, name: "role-move-task-privacy")
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
        XCTAssertTrue(move.exists)
        backToSettings(from: "课表身份", in: app)
        openSettingsPage("settings.reminders", title: "提醒与实时活动", in: app)
        reveal(both, in: app)
        XCTAssertEqual(both.value as? String, "1")
    }

    @MainActor func testTodayCalibratesItsOwnSemesterWhenBrowsingTheNextOne() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = ["-appAppearance", "light"]
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_LAYOUT": "pending-calendar"]
        app.launch()
        let target = app.staticTexts["firstRun.targetTerm"]
        let skip = app.buttons["firstRun.skip"]
        let manual = app.buttons["firstRun.manual"]
        let entry = app.buttons["手动添加"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        for label in ["导入课表", "手动添加", "待办总览"] {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 8))
            button.tap()
            if label == "待办总览" {
                let add = app.buttons["添加课程"].firstMatch
                XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 8))
                add.tap()
            }
            XCTAssertTrue(target.waitForExistence(timeout: 8))
            XCTAssertTrue(target.label.contains("2026 秋季学期"))
            XCTAssertEqual(manual.exists, label != "导入课表")
            XCTAssertEqual(app.buttons["firstRun.import"].exists, label == "导入课表")
            skip.tap()
            XCTAssertTrue(entry.waitForExistence(timeout: 8))
        }
        app.tabBars.buttons["课表"].tap()
        let week = app.buttons["schedule.week.picker"]
        XCTAssertTrue(week.wait(for: \.label, toEqual: "第 1 周", timeout: 8))
        app.tabBars.buttons["今日"].tap()
        let add = app.buttons["添加课程"].firstMatch
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 8))
        add.tap()
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        capture(app, name: "first-run-pinned-calendar")
        reveal(manual, in: app)
        manual.tap()
        let editor = app.navigationBars["添加课程"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        editor.buttons["取消"].tap()
        XCTAssertTrue(skip.wait(for: \.isHittable, toEqual: true, timeout: 8))
        skip.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        app.tabBars.buttons["课表"].tap()
        XCTAssertTrue(week.wait(for: \.label, toEqual: "第 8 周", timeout: 8))
        XCTAssertFalse(app.buttons["schedule.empty.calibrate"].exists)
    }

    @MainActor func testExamReminderOptionsAndReadOnlyDetails() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_SHEET": "exams"]
        app.launch()

        // The add action must open a real editor on the very first tap.
        let add = app.buttons["exam.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 12))
        add.tap()
        let create = app.navigationBars["添加考试"]
        XCTAssertTrue(create.waitForExistence(timeout: 8))
        XCTAssertTrue(app.textFields["exam.title"].waitForExistence(timeout: 5))
        create.buttons["取消"].tap()

        let exam = app.buttons["exam.row.preview-exam-0"]
        XCTAssertTrue(exam.waitForExistence(timeout: 12))
        exam.tap()
        let save = app.buttons["保存"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        for id in ["exam.reminder.day-before", "exam.reminder.before-start"] {
            let option = app.switches[id]
            reveal(option, in: app)
            enableSwitch(id, in: app)
        }
        capture(app, name: "exam-reminder-options")
        save.tap()
        XCTAssertTrue(exam.waitForExistence(timeout: 8))
        exam.tap()
        let reminder = app.switches["exam.reminder.before-start"]
        reveal(reminder, in: app)
        XCTAssertEqual(reminder.value as? String, "1")
        app.buttons["取消"].tap()

        app.open(try XCTUnwrap(URL(string: "campusschedule://exams?id=preview-exam-0&term=preview-term")))
        confirmSystemOpenIfNeeded(app)
        XCTAssertTrue(app.navigationBars["考试详情"].waitForExistence(timeout: 10))
        let room = app.descendants(matching: .any)["exam.detail.room"].firstMatch
        let seat = app.descendants(matching: .any)["exam.detail.seat"].firstMatch
        XCTAssertTrue(room.exists && (room.label + (room.value as? String ?? "")).contains("A302"))
        XCTAssertTrue(seat.exists && (seat.label + (seat.value as? String ?? "")).contains("17"))
        XCTAssertFalse(app.buttons["保存"].exists)
        capture(app, name: "exam-read-only-details")
    }

    @MainActor func testCourseActionsCancelDeletionKeepsCourse() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_SCENE": "regular",
                                 "CAMPUS_PREVIEW_SHEET": "detail"]
        app.launch()
        let detail = app.navigationBars["课程详情"]
        XCTAssertTrue(detail.waitForExistence(timeout: 15))
        let title = app.staticTexts["course.now.title"]
        XCTAssertEqual(title.label, "大学英语")
        let more = app.buttons["course.more"]
        XCTAssertTrue(more.isHittable)
        XCTAssertFalse(app.buttons["开始本次实时活动"].exists)
        XCTAssertFalse(app.buttons["在锁屏显示本次课"].exists)
        let remove = app.buttons["删除整门课程"]
        XCTAssertFalse(remove.exists)
        capture(app, name: "ink-course-actions-closed")
        more.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["在锁屏显示本次课"].exists)
        XCTAssertTrue(app.buttons["单次停课或调课"].isHittable)
        XCTAssertTrue(app.buttons["添加一次补课"].isHittable)
        capture(app, name: "ink-course-actions-open")
        remove.tap()
        let confirmation = app.alerts.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        XCTAssertTrue(confirmation.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "大学英语")).firstMatch.exists)
        XCTAssertTrue(confirmation.buttons["删除"].isHittable)
        let cancel = confirmation.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "取消", "Cancel")).firstMatch
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 8))
        capture(app, name: "ink-course-delete-confirmation")
        cancel.tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 8))
        XCTAssertTrue(more.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(title.label, "大学英语")
        detail.buttons["完成"].tap()

        // Reopen through the schedule, so a stale detail sheet cannot mask deletion.
        let focus = app.buttons["today.focus"]
        XCTAssertTrue(focus.wait(for: \.isHittable, toEqual: true, timeout: 8))
        focus.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "大学英语")
        XCTAssertTrue(more.isHittable)
    }

    @MainActor func testCourseTaskAppearsInTodayAndCanBeCompleted() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_SHEET": "detail"]
        app.launch()

        XCTAssertTrue(app.navigationBars["课程详情"].waitForExistence(timeout: 12))
        let add = app.buttons["course-task.add"]
        reveal(add, in: app)
        add.tap()
        XCTAssertTrue(app.navigationBars["课程待办"].waitForExistence(timeout: 10))
        let title = app.textFields["course-task.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap()
        title.typeText("Read chapter")
        let dueRow = app.buttons["course-task.has-due"]
        let reminder = app.descendants(matching: .any)["course-task.reminder"].firstMatch
        XCTAssertTrue(dueRow.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(dueRow.value as? String, "已关闭")
        XCTAssertFalse(reminder.exists)
        // A single tap while the keyboard is still up must open the date and
        // reminder controls. Closing and reopening must preserve the draft.
        dueRow.tap()
        XCTAssertTrue(reminder.waitForExistence(timeout: 8))
        XCTAssertEqual(dueRow.value as? String, "已开启")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
        dueRow.tap()
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 8))
        XCTAssertEqual(dueRow.value as? String, "已关闭")
        dueRow.tap()
        XCTAssertTrue(reminder.waitForExistence(timeout: 8))
        XCTAssertEqual(title.value as? String, "Read chapter")
        let deadline = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "截止时间")).firstMatch
        XCTAssertTrue(deadline.exists || app.datePickers.firstMatch.waitForExistence(timeout: 15))
        capture(app, name: "course-task-deadline-enabled")
        app.navigationBars["课程待办"].buttons["保存"].tap()

        let detail = app.navigationBars["课程详情"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        let editCourse = app.buttons["编辑整门课程"]
        reveal(editCourse, in: app)
        editCourse.tap()
        let editor = app.navigationBars["编辑课程"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let room = app.textFields["上课地点，例如 A 楼 302"]
        room.tap()
        room.typeText(" 2")
        editor.buttons["保存"].tap()
        reveal(app.buttons["course-task.toggle.Read chapter"], in: app)
        detail.buttons["完成"].tap()
        let due = app.buttons["today.course-task.Read chapter"]
        reveal(due, in: app)
        capture(app, name: "today-due-course-task")
        due.tap()
        let toggle = app.buttons["course-task.toggle.Read chapter"]
        reveal(toggle, in: app)
        toggle.tap()
        XCTAssertEqual(toggle.label, "将Read chapter标为未完成")
        detail.buttons["完成"].tap()
        XCTAssertFalse(due.exists)
    }

    @MainActor private func enableSwitch(_ id: String, in app: XCUIApplication) {
        let option = app.switches[id]
        XCTAssertTrue(option.wait(for: \.isHittable, toEqual: true, timeout: 8))
        // SwiftUI can expose a whole labelled row and a separate UISwitch inside it.
        let control = option.descendants(matching: .switch).firstMatch
        if control.exists && control.isHittable {
            control.tap()
        } else {
            option.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                .withOffset(CGVector(dx: -min(42, option.frame.width / 2), dy: 0)).tap()
        }
        // Match the live hierarchy after SwiftUI inserts the conditional row.
        // Waiting on the previous row can time out even with the picker visible.
        let enabled = app.switches.matching(NSPredicate(format: "identifier == %@ AND value == %@", id, "1"))
            .firstMatch
        // The simulator can swallow a tap as this conditional row is inserted.
        // Never toggle again if the refreshed row already reflects the change.
        if !enabled.waitForExistence(timeout: 4), option.exists, option.value as? String == "0",
           control.exists, control.isHittable, control.value as? String == "0" {
            let thumb = control.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.5))
            thumb.press(forDuration: 0.15, thenDragTo: control.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.5)))
        }
        XCTAssertTrue(enabled.waitForExistence(timeout: 30), "\(id) did not turn on")
    }

    @MainActor func testWeekNavigationReturnsToFocusAndExpandsWeekend() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_LAYOUT": "dense",
                                 "CAMPUS_PREVIEW_PERSONA": "girl", "CAMPUS_PREVIEW_DENSITY": "rich"]
        app.launch()
        let picker = app.buttons["schedule.week.picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 15))
        XCTAssertEqual(picker.label, "第 8 周")
        let current = app.buttons["回到本周"]
        app.buttons["下一周"].tap()
        XCTAssertTrue(picker.wait(for: \.label, toEqual: "第 9 周", timeout: 8))
        XCTAssertTrue(current.isHittable)
        capture(app, name: "week-ink-next-week")
        app.buttons["上一周"].tap()
        XCTAssertTrue(picker.wait(for: \.label, toEqual: "第 8 周", timeout: 8))
        app.buttons["上一周"].tap()
        XCTAssertTrue(picker.wait(for: \.label, toEqual: "第 7 周", timeout: 8))
        current.tap()
        XCTAssertTrue(picker.wait(for: \.label, toEqual: "第 8 周", timeout: 8))
        let focus = app.buttons["schedule.focus"]
        XCTAssertTrue(focus.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let character = app.buttons["schedule.character"]
        XCTAssertTrue(character.isHittable)
        character.tap()
        XCTAssertTrue(focus.isHittable)
        XCTAssertTrue(focus.label.contains("大学英语"))
        XCTAssertFalse(app.navigationBars["课程详情"].exists)
        focus.tap()
        let detail = app.navigationBars["课程详情"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["course.now.title"].label, "大学英语")
        capture(app, name: "week-ink-focus-detail")
        detail.buttons["完成"].tap()

        let menu = app.buttons["课表显示选项"]
        @MainActor func chooseDays(_ title: String) {
            XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 8))
            menu.tap()
            let option = app.buttons[title].firstMatch
            if !option.waitForExistence(timeout: 2), app.buttons["显示天数"].exists {
                app.buttons["显示天数"].tap()
            }
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
        }
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let sunday = app.buttons["schedule.day.6"].firstMatch
        XCTAssertFalse(sunday.exists)
        chooseDays("显示七天")
        XCTAssertTrue(sunday.wait(for: \.isHittable, toEqual: true, timeout: 8))
        for index in 0..<7 {
            XCTAssertTrue(app.buttons["schedule.day.\(index)"].firstMatch.isHittable)
        }
        capture(app, name: "week-ink-seven-days")
        sunday.tap()
        XCTAssertTrue(app.staticTexts["这天没课"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["schedule.day.add"].isHittable)
        capture(app, name: "week-ink-empty-sunday")
        app.buttons["schedule.day.done"].tap()
        chooseDays("显示五天")
        XCTAssertTrue(sunday.wait(for: \.exists, toEqual: false, timeout: 8))
        XCTAssertTrue(app.buttons["schedule.day.4"].firstMatch.isHittable)
    }

    @MainActor func testWeekCurrentClassKeepsReadableDayAndDetailCards() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_SCENE": "active",
                                 "CAMPUS_PREVIEW_PERSONA": "girl", "CAMPUS_PREVIEW_DENSITY": "rich"]
        for style in ["light", "dark"] {
            app.launchArguments = ["-appAppearance", style]
            app.launch()
            let monday = app.buttons["schedule.day.0"].firstMatch
            XCTAssertTrue(monday.wait(for: \.isHittable, toEqual: true, timeout: 15))
            let focus = app.buttons["schedule.focus"]
            XCTAssertTrue(focus.label.contains("上课中"))
            try checkPaper(app.buttons["schedule.character"], light: style == "light")
            monday.tap()
            let course = app.buttons["schedule.day.course.english-mon"]
            XCTAssertTrue(course.wait(for: \.isHittable, toEqual: true, timeout: 8))
            for value in ["大学英语", "10:00", "11:35", "205", "正在上课"] {
                XCTAssertTrue(course.label.contains(value), course.label)
            }
            try checkDayBadge(course, light: style == "light", name: "week-active-badge-before-\(style)")
            capture(app, name: "week-active-day-\(style)")
            let row = try shades(of: course)
            if style == "light" {
                XCTAssertGreaterThan(row.mid, 195, "The active row should have a light background")
            } else {
                XCTAssertLessThan(row.mid, 110, "Dark-mode text must stay on a dark surface")
            }
            course.tap()
            XCTAssertTrue(app.navigationBars["课程详情"].waitForExistence(timeout: 8))
            XCTAssertEqual(app.staticTexts["course.now.title"].label, "大学英语")
            XCTAssertTrue(app.staticTexts["course.now.room"].firstMatch.label.contains("205"))
            capture(app, name: "week-active-detail-\(style)")
            try checkPaper(app.buttons["course.now.character"], light: style == "light")
            app.navigationBars["课程详情"].buttons["完成"].tap()
            XCTAssertTrue(course.wait(for: \.isHittable, toEqual: true, timeout: 8))
            try checkDayBadge(course, light: style == "light", name: "week-active-badge-after-\(style)")
            capture(app, name: "week-active-day-returned-\(style)")
            app.terminate()
        }
    }

    // In the default layout the 32 pt badge sits between the monospaced time and
    // title. Sample its arch and cut-out only, so the text and border can't pass the test.
    @MainActor private func checkDayBadge(_ course: XCUIElement, light: Bool, name: String) throws {
        let frame = course.frame
        let screenshot = course.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let image = try XCTUnwrap(screenshot.image.cgImage)
        guard frame.width >= 96, frame.height >= 24 else {
            return XCTFail("\(name) unexpected course frame \(frame)")
        }
        let scale = CGAffineTransform(scaleX: CGFloat(image.width) / frame.width,
                                      y: CGFloat(image.height) / frame.height)
        let box = CGRect(x: 76, y: frame.height / 2 - 12, width: 20, height: 24)
            .applying(scale).integral
        let badge = try XCTUnwrap(image.cropping(to: box))
        let samples = try graySamples(badge)
        let low = Int(samples[samples.count / 10])
        let high = Int(samples[samples.count * 9 / 10])
        let message = "\(name) English badge P10=\(low), P90=\(high)"
        XCTAssertGreaterThan(high - low, 120, message)
        if light {
            XCTAssertLessThan(low, 95, message)
        } else {
            XCTAssertGreaterThan(high, 170, message)
        }
    }

    // Sample the actual accessibility frame, independent of screen size and scale.
    // A broad luminance range rejects an empty frame. The median catches reversed
    // ink and paper without requiring an exact screenshot or a particular pose.
    @MainActor private func shades(of element: XCUIElement) throws -> (mid: Int, range: Int) {
        let image = try XCTUnwrap(element.screenshot().image.cgImage)
        let values = try graySamples(image)
        return (Int(values[values.count / 2]), Int(values[values.count - 1]) - Int(values[0]))
    }

    @MainActor private func graySamples(_ image: CGImage) throws -> [UInt8] {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8,
                                              bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 48))
        let data = try XCTUnwrap(context.data)
        return withExtendedLifetime(context) {
            UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 64 * 48).sorted()
        }
    }

    @MainActor private func checkPaper(_ artwork: XCUIElement, light: Bool) throws {
        XCTAssertTrue(artwork.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let sample = try shades(of: artwork)
        XCTAssertGreaterThan(sample.mid, light ? 185 : 102)
        XCTAssertGreaterThan(sample.range, 75, "The illustration should contain both paper and ink")
    }

    @MainActor func testWeekDayOpensCourseAndSupportsAddingAnotherCourse() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_SCENE": "moved",
                                 "CAMPUS_PREVIEW_PERSONA": "cat", "CAMPUS_PREVIEW_DENSITY": "rich"]
        app.launch()
        let monday = app.buttons["schedule.day.0"].firstMatch
        XCTAssertTrue(monday.wait(for: \.isHittable, toEqual: true, timeout: 15))
        monday.tap()
        let english = app.buttons["schedule.day.course.english-mon"]
        XCTAssertTrue(english.waitForExistence(timeout: 8))
        XCTAssertTrue(english.label.contains("C406") && english.label.contains("B205"))
        capture(app, name: "week-ink-monday")
        english.tap()
        let detail = app.navigationBars["课程详情"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["course.now.title"].label, "大学英语")
        let room = app.staticTexts["course.now.room"].firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        XCTAssertTrue(room.label.contains("C406"))
        capture(app, name: "week-ink-monday-moved")
        detail.buttons["完成"].tap()
        XCTAssertTrue(english.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let add = app.buttons["schedule.day.add"]
        reveal(add, in: app)
        add.tap()
        let editor = app.navigationBars["添加课程"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        capture(app, name: "week-ink-monday-add")
        let suggestedWeek = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@",
                                                             "第 8 周", "schedule.week.picker")).firstMatch
        reveal(suggestedWeek, in: app)
        XCTAssertTrue(suggestedWeek.isSelected)
        let nextWeek = app.buttons["第 9 周"].firstMatch
        XCTAssertTrue(nextWeek.exists && !nextWeek.isSelected)
        editor.buttons["取消"].tap()
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 8))
        app.buttons["schedule.day.done"].tap()
        XCTAssertTrue(monday.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(add.exists)
        XCTAssertEqual(app.buttons["schedule.week.picker"].label, "第 8 周")
    }

    @MainActor func testWeekConflictOpensBothCourses() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_LAYOUT": "conflict"]
        app.launch()

        let conflict = app.buttons["schedule.conflict"].firstMatch
        XCTAssertTrue(conflict.waitForExistence(timeout: 12))
        capture(app, name: "week-course-conflict")
        conflict.tap()
        XCTAssertTrue(app.navigationBars["冲突课程"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "schedule.conflict.course.")).count, 2)
        capture(app, name: "week-course-conflict-list")
        app.buttons["schedule.conflict.course.layout-conflict"].tap()
        XCTAssertTrue(app.navigationBars["课程详情"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["学术写作"].exists)
        // A pre-existing collision must not prevent a one-off room correction.
        app.buttons["course.more"].tap()
        app.buttons["单次停课或调课"].tap()
        let editor = app.navigationBars["单次调整"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let room = app.textFields["course.adjustment.room"]
        XCTAssertTrue(room.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(editor.buttons["保存"].isEnabled)
        app.buttons["停课"].tap()
        XCTAssertTrue(editor.buttons["确认停课"].waitForExistence(timeout: 5))
        XCTAssertFalse(room.exists)
        app.buttons["调课"].tap()
        XCTAssertTrue(room.wait(for: \.isHittable, toEqual: true, timeout: 5))
        room.tap()
        room.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "D301")
        let save = editor.buttons["保存"]
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        capture(app, name: "week-room-edit")
        save.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        let updated = app.staticTexts["course.now.room"].firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        XCTAssertTrue(updated.label.contains("D301"))
        capture(app, name: "week-room-saved")
    }

    @MainActor func testWeekSearchFindsCompactAndRescheduledRooms() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_LAYOUT": "changes"]
        app.launch()
        let query = openWeekSearch(in: app)
        query.typeText("A302")
        let regular = app.buttons["schedule.search.course.math-mon"]
        XCTAssertTrue(regular.waitForExistence(timeout: 5))
        query.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "605")
        let changed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@",
                                                       "schedule.search.adjustment.")).firstMatch
        XCTAssertTrue(changed.waitForExistence(timeout: 5))
        XCTAssertFalse(regular.exists)
        capture(app, name: "ink-search-rescheduled-room")
        changed.tap()
        XCTAssertTrue(app.navigationBars["课程详情"].waitForExistence(timeout: 8))
        let title = app.staticTexts["course.now.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "程序设计")
    }

    @MainActor private func openWeekSearch(in app: XCUIApplication) -> XCUIElement {
        let menu = app.buttons["课表显示选项"]
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        menu.tap()
        let search = app.buttons["搜索课程"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        let query = app.searchFields.firstMatch
        XCTAssertTrue(query.waitForExistence(timeout: 8))
        query.tap()
        return query
    }

    // A release launch can start on either screen when these tests share a simulator.
    // Wait for an actual destination before deciding whether onboarding needs dismissal.
    @MainActor @discardableResult private func skipWelcomeIfPresented(in app: XCUIApplication) -> Bool {
        let destination = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR identifier == %@", "firstRun.skip", "schedule.week.picker"
        )).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 15))
        let skip = app.buttons["firstRun.skip"]
        guard skip.exists else { return false }
        assertWelcome(in: app)
        capture(app, name: "release-first-run")
        skip.tap()
        XCTAssertTrue(app.buttons["schedule.empty.import"].waitForExistence(timeout: 8))
        return true
    }

    @MainActor private func assertWelcome(in app: XCUIApplication, expectScene: Bool = true) {
        XCTAssertTrue(app.buttons["firstRun.skip"].wait(for: \.isHittable, toEqual: true, timeout: 12))
        if expectScene { XCTAssertTrue(app.buttons["firstRun.scene"].isHittable) }
        XCTAssertTrue(app.buttons["firstRun.student"].exists)
        XCTAssertTrue(app.buttons["firstRun.teacher"].exists)
        XCTAssertTrue(app.buttons["firstRun.restore"].exists)
    }

    @MainActor func testAppearanceSwitchesAndDarkImport() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        // Isolate the appearance assertions from first-use semester confirmation.
        // The app-wide appearance preference still goes through AppStorage.
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_LAYOUT": "empty"]
        app.launch()
        let importButton = app.buttons["schedule.empty.import"]
        let manualButton = app.buttons["手动添加"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 8))
        assertBackground(dark: false, in: app)
        capture(app, name: "light-empty-import-button")
        app.tabBars.buttons["设置"].tap()
        selectAppearance("深色", in: app)
        assertBackground(dark: true, in: app)
        capture(app, name: "appearance-settings-dark")

        app.tabBars.buttons["课表"].tap()
        XCTAssertTrue(importButton.waitForExistence(timeout: 8))
        XCTAssertEqual(importButton.frame.width, manualButton.frame.width, accuracy: 1)
        XCTAssertEqual(importButton.frame.height, manualButton.frame.height, accuracy: 1)
        assertBackground(dark: true, in: app)
        capture(app, name: "dark-empty-import-button")
        importButton.tap()
        XCTAssertTrue(app.navigationBars["导入课表"].waitForExistence(timeout: 8))
        assertBackground(dark: true, in: app)
        capture(app, name: "dark-import-sheet")
        app.navigationBars["导入课表"].buttons["取消"].tap()

        app.tabBars.buttons["设置"].tap()
        let themes = app.buttons["人物与主题"]
        reveal(themes, in: app)
        themes.tap()
        reveal(app.buttons["appearance.persona.girl"], in: app)
        reveal(app.buttons["appearance.theme.notebook"], in: app)
        app.buttons["appearance.theme.notebook"].tap()
        capture(app, name: "dark-theme-swatches")
        app.navigationBars["人物与主题"].buttons.firstMatch.tap()

        selectAppearance("跟随系统", in: app)
        assertBackground(dark: false, in: app)
        capture(app, name: "appearance-follows-light-system")
        selectAppearance("深色", in: app)
        assertBackground(dark: true, in: app)
        selectAppearance("浅色", in: app)
        assertBackground(dark: false, in: app)
        capture(app, name: "appearance-explicit-light")
        selectAppearance("跟随系统", in: app)
    }

    @MainActor private func selectAppearance(_ option: String, in app: XCUIApplication) {
        let picker = app.buttons["settings.appearance"]
        reveal(picker, in: app)
        picker.tap()
        let choice = app.buttons[option].firstMatch
        XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 12))
        choice.tap()
    }

    @MainActor private func assertBackground(dark: Bool, in app: XCUIApplication) {
        for _ in 0..<8 {
            if let image = app.screenshot().image.cgImage,
               let pixel = image.cropping(to: CGRect(x: Double(image.width) * 0.014,
                                                     y: Double(image.height) * 0.56, width: 1, height: 1)) {
                var rgba = [UInt8](repeating: 0, count: 4)
                let sampled = rgba.withUnsafeMutableBytes { buffer in
                    guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1,
                                                  bitsPerComponent: 8, bytesPerRow: 4,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                    context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    return true
                }
                if sampled && (dark ? rgba[0] < 65 : rgba[0] > 180) { return }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        capture(app, name: "unexpected-interface-style")
        XCTFail("Expected a \(dark ? "dark" : "light") screen background")
    }

    @MainActor func testSettingsCategoriesAndWidgetGuide() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        // The preview fixture skips notification status. Exercise the ordinary route
        // without requesting permission, changing reminders or enabling cloud sync.
        app.launchEnvironment = [:]
        app.launchArguments = ["-appAppearance", "light"]
        app.launch()
        skipWelcomeIfPresented(in: app)
        let settings = app.tabBars.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        XCTAssertTrue(app.buttons["settings.appearance"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["人物与主题"].isHittable)
        reveal(app.buttons["settings.role"], in: app)
        XCTAssertFalse(app.buttons["全部学期"].exists)
        XCTAssertFalse(app.switches["settings.icloud"].exists)
        XCTAssertFalse(app.buttons["试发一条提醒"].exists)
        capture(app, name: "ink-settings-home")

        openSettingsPage("settings.schedule", title: "课表管理", in: app)
        reveal(app.buttons["全部学期"], in: app)
        XCTAssertTrue(app.buttons["全部学期"].isHittable)
        reveal(app.buttons["导入课表"], in: app)
        XCTAssertTrue(app.buttons["导入课表"].isHittable)
        capture(app, name: "ink-settings-schedule")
        backToSettings(from: "课表管理", in: app)
        for (id, title) in [("settings.exams", "考试安排"), ("settings.milestones", "纪念事件")] {
            openSettingsPage(id, title: title, in: app)
            capture(app, name: "ink-\(id)-empty")
            backToSettings(from: title, in: app)
        }

        openSettingsPage("settings.reminders", title: "提醒与实时活动", in: app)
        let permission = app.descendants(matching: .any)["settings.notification.status"].firstMatch
        XCTAssertTrue(permission.waitForExistence(timeout: 8))
        for id in ["settings.reminder.start", "settings.reminder.end", "settings.live"] {
            reveal(app.switches[id], in: app)
        }
        XCTAssertFalse(app.buttons["试发一条提醒"].exists)
        capture(app, name: "ink-settings-reminders")
        backToSettings(from: "提醒与实时活动", in: app)

        openSettingsPage("settings.widgets", title: "桌面与锁屏", in: app)
        let home = app.staticTexts["添加到主屏幕"]
        let lock = app.staticTexts["添加到锁定屏幕"]
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        XCTAssertFalse(lock.exists)
        let roles = app.descendants(matching: .any)["settings.widgets.role"].firstMatch
        XCTAssertTrue(roles.exists)
        capture(app, name: "ink-settings-widget-home")
        app.buttons["锁屏"].tap()
        XCTAssertTrue(lock.waitForExistence(timeout: 5))
        XCTAssertFalse(home.exists)
        XCTAssertTrue(roles.exists)
        capture(app, name: "ink-settings-widget-lock")
        app.buttons["桌面"].tap()
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        XCTAssertFalse(lock.exists)
        backToSettings(from: "桌面与锁屏", in: app)
    }

    @MainActor func testReleaseStartsEmptyAndHasPrivacyPolicy() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = [:]
        app.launchArguments = ["-appAppearance", "light"]
        app.launch()
        let firstInstall = skipWelcomeIfPresented(in: app)
        XCTAssertTrue(app.buttons["schedule.empty.import"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["还没有课程"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["firstRun.skip"].exists)
        capture(app, name: "release-empty-timetable")
        let calibrate = app.buttons["schedule.empty.calibrate"]
        if firstInstall { XCTAssertTrue(calibrate.waitForExistence(timeout: 8)) }
        if calibrate.exists {
            // Cancel each route without saving the calendar, so the next action still
            // tests an unconfirmed semester and the ordinary simulator store stays empty.
            for entry in ["schedule.empty.calibrate", "schedule.empty.import", "手动添加"] {
                let action = app.buttons[entry]
                reveal(action, in: app)
                action.tap()
                XCTAssertTrue(app.buttons["firstRun.chooseWeek"].waitForExistence(timeout: 8))
                XCTAssertEqual(app.buttons["firstRun.import"].exists, entry != "手动添加")
                XCTAssertEqual(app.buttons["firstRun.manual"].exists, entry != "schedule.empty.import")
                app.buttons["firstRun.skip"].tap()
                XCTAssertTrue(calibrate.waitForExistence(timeout: 8))
            }
        }
        XCTAssertTrue(app.buttons["schedule.empty.import"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        app.tabBars.buttons["设置"].tap()
        openSettingsPage("settings.data", title: "数据与同步", in: app)
        let sync = app.switches["settings.icloud"]
        reveal(sync, in: app)
        XCTAssertTrue(sync.isEnabled)
        capture(app, name: "release-data-and-sync")
        backToSettings(from: "数据与同步", in: app)
        let about = app.buttons["settings.about"]
        reveal(about, in: app)
        about.tap()
        XCTAssertTrue(app.navigationBars["关于课间册"].waitForExistence(timeout: 8))
        capture(app, name: "release-about")
        app.buttons["about.privacy"].tap()
        XCTAssertTrue(app.staticTexts["设备上的数据"].waitForExistence(timeout: 8))
        capture(app, name: "release-privacy")
        app.navigationBars["隐私政策"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["关于课间册"].waitForExistence(timeout: 8))
        let replay = app.buttons["about.firstRun"]
        reveal(replay, in: app)
        replay.tap()
        // A returning user may have explicitly hidden characters or chosen static art.
        assertWelcome(in: app, expectScene: false)
        app.buttons["firstRun.skip"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["firstRun.skip"].exists)
    }

    #if targetEnvironment(simulator)
    // Keep course creation and the restore chooser entirely inside an empty in-memory term.
    @MainActor private func launchWelcome(_ app: XCUIApplication, dark: Bool, accessible: Bool = false) {
        app.launchArguments = ["-appAppearance", dark ? "dark" : "light"]
        app.launchEnvironment = [
            "CAMPUS_PREVIEW_TAB": "week", "CAMPUS_PREVIEW_LAYOUT": "empty", "CAMPUS_UI_FIRST_RUN": "1",
            "CAMPUS_PREVIEW_PERSONA": dark ? "boy" : "girl", "CAMPUS_PREVIEW_DENSITY": "rich"
        ]
        if accessible {
            app.launchEnvironment["CAMPUS_PREVIEW_ACCESSIBILITY"] = "1"
            app.launchEnvironment["CAMPUS_PREVIEW_REDUCE_MOTION"] = "1"
        }
        app.launch()
        assertWelcome(in: app, expectScene: !accessible)
        assertBackground(dark: dark, in: app)
        let suffix = accessible ? "large-text" : (dark ? "dark" : "light")
        capture(app, name: "first-run-welcome-\(suffix)")
    }

    @MainActor private func chooseFirstWeek(_ week: Int, in app: XCUIApplication) {
        let menu = app.buttons["firstRun.chooseWeek"]
        reveal(menu, in: app, towardTop: true)
        menu.tap()
        let title = "第 \(week) 周"
        let item = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "firstRun.week.\(week)", title
        )).firstMatch
        XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 5))
        item.tap()
        let selected = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@", "firstRun.chooseWeek", title
        )).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5), "Week selection did not update to \(title)")
        let parity = week.isMultiple(of: 2) ? "双周" : "单周"
        XCTAssertTrue(app.staticTexts["firstRun.today"].label.contains(parity))
    }

    @MainActor func testFirstRunStudentCanCalibrateAndAddCourse() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        launchWelcome(app, dark: false)
        app.buttons["firstRun.scene"].tap()
        let greeting = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@", "firstRun.scene", "已回应"
        )).firstMatch
        XCTAssertTrue(greeting.waitForExistence(timeout: 4))
        let student = app.buttons["firstRun.student"]
        reveal(student, in: app)
        student.tap()
        let controls = app.descendants(matching: .any)
        XCTAssertTrue(controls["firstRun.week"].firstMatch.waitForExistence(timeout: 8))
        chooseFirstWeek(7, in: app)
        chooseFirstWeek(8, in: app)
        capture(app, name: "first-run-calendar-light")
        for id in ["firstRun.start", "firstRun.weeks", "firstRun.periodCount"] {
            XCTAssertTrue(controls[id].firstMatch.exists, id)
        }
        let nextPeriod = controls.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "firstRun.timePreview", "10:00"
        )).firstMatch
        XCTAssertTrue(nextPeriod.exists)
        let periods = app.buttons["firstRun.periods"]
        reveal(periods, in: app)
        periods.tap()
        let times = app.navigationBars["每节课的时间"]
        XCTAssertTrue(times.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["第 1 节"].exists)
        capture(app, name: "first-run-period-times")
        times.buttons.firstMatch.tap()
        XCTAssertTrue(periods.waitForExistence(timeout: 8))

        let manual = app.buttons["firstRun.manual"]
        for (id, title) in [("firstRun.import", "导入课表"), ("firstRun.manual", "添加课程")] {
            let action = app.buttons[id]
            reveal(action, in: app)
            action.tap()
            let sheet = app.navigationBars[title]
            XCTAssertTrue(sheet.waitForExistence(timeout: 8))
            sheet.buttons["取消"].tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 8))
            XCTAssertTrue(manual.wait(for: \.isEnabled, toEqual: true, timeout: 8))
            XCTAssertFalse(controls["firstRun.issue"].firstMatch.exists)
            XCTAssertFalse(app.buttons["firstRun.complete"].exists)
        }

        reveal(manual, in: app)
        manual.tap()
        saveManualCourse("Physics", teaching: false, in: app)
        let complete = verifyFirstLesson("Physics", teaching: false, in: app)
        capture(app, name: "first-run-course-saved")
        // The preview never asks iOS for permission or writes a notification.
        let reminder = app.buttons["firstRun.enableReminder"]
        reveal(reminder, in: app)
        reminder.tap()
        let selected = controls.matching(NSPredicate(format: "label CONTAINS %@", "已选择上课提醒")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 8))
        XCTAssertTrue(complete.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        capture(app, name: "first-run-reminder-selected")
        for (id, title) in [("firstRun.widgets", "桌面与锁屏"), ("firstRun.reminders", "提醒与实时活动")] {
            let link = app.buttons[id]
            reveal(link, in: app)
            link.tap()
            let destination = app.navigationBars[title]
            XCTAssertTrue(destination.waitForExistence(timeout: 8))
            destination.buttons.firstMatch.tap()
            XCTAssertTrue(complete.wait(for: \.isHittable, toEqual: true, timeout: 8))
        }
        complete.tap()
        checkWeekFocus(["Physics", "14:00", "15:35"], in: app)
        XCTAssertFalse(app.buttons["schedule.empty.import"].exists)
        capture(app, name: "first-run-first-course")
    }

    @MainActor func testAcademicConnectionCanBeClearedAfterStudentTermIsGone() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = ["-appAppearance", "dark"]
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_SHEET": "schedule",
                                 "CAMPUS_UI_ACADEMIC_REVIEW": "removed"]
        app.launch()
        XCTAssertTrue(app.navigationBars["课表管理"].waitForExistence(timeout: 12))
        let control = app.buttons["academic.disconnect"]
        let clear = app.alerts.buttons["关闭并清除会话"]
        XCTAssertTrue(app.buttons["导入授课模板"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["导入课表"].exists)
        reveal(control, in: app)
        XCTAssertTrue(app.staticTexts["找不到绑定的学生学期，教务检查已暂停。"].exists)
        capture(app, name: "academic-orphan-settings")
        control.tap()
        XCTAssertTrue(clear.waitForExistence(timeout: 8))
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 8))
        control.tap()
        XCTAssertTrue(clear.wait(for: \.isHittable, toEqual: true, timeout: 8))
        capture(app, name: "academic-orphan-clear")
        clear.tap()
        XCTAssertTrue(control.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["导入授课模板"].exists)
    }

    @MainActor func testAcademicReviewAndUndo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = ["-appAppearance", "light"]
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_UI_ACADEMIC_REVIEW": "1"]
        app.launch()

        let once = app.buttons["academic.consent.importOnly"]
        let manual = app.buttons["academic.consent.review"]
        let automatic = app.buttons["academic.consent.classrooms"]
        let days = app.buttons["academic.consent.days"].firstMatch
        XCTAssertTrue(once.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertTrue(once.isSelected)
        XCTAssertFalse(days.exists)
        XCTAssertTrue(manual.exists)
        reveal(automatic, in: app)
        automatic.tap()
        XCTAssertTrue(automatic.isSelected)
        XCTAssertFalse(once.isSelected)
        reveal(days, in: app)
        XCTAssertTrue((days.label + (days.value as? String ?? "")).contains("30 天"))
        days.tap()
        let ninety = app.buttons["90 天"].firstMatch
        XCTAssertTrue(ninety.wait(for: \.isHittable, toEqual: true, timeout: 5))
        ninety.tap()
        XCTAssertTrue(days.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue((days.label + (days.value as? String ?? "")).contains("90 天"))
        capture(app, name: "academic-update-options")
        reveal(manual, in: app, towardTop: true)
        manual.tap()
        XCTAssertTrue(manual.isSelected)
        XCTAssertFalse(automatic.isSelected)
        XCTAssertTrue((days.label + (days.value as? String ?? "")).contains("90 天"))
        app.buttons["academic.consent.accept"].tap()

        let change = app.buttons["academic.review.change.0"]
        let apply = app.buttons["academic.review.apply"]
        let ignore = app.buttons["academic.review.ignore"]
        let undo = app.buttons["academic.review.undo"]
        let controls = app.descendants(matching: .any)
        let move = controls.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
            "数学", "第 8 周", "A302", "B205"
        )).firstMatch
        @MainActor func confirm(_ title: String, action: String, feedback: String, screenshot: String? = nil) {
            let sheet = app.navigationBars[title]
            XCTAssertTrue(sheet.waitForExistence(timeout: 8))
            let button = app.buttons["academic.review.confirm"]
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 8))
            XCTAssertTrue(button.isEnabled)
            XCTAssertEqual(button.label, action)
            XCTAssertTrue(move.waitForExistence(timeout: 5))
            if let screenshot { capture(app, name: screenshot) }
            button.tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts[feedback].firstMatch.waitForExistence(timeout: 8))
        }

        // The school splits a series to move just one lesson. Show one decision for both rows.
        XCTAssertTrue(change.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertTrue(controls.matching(NSPredicate(
            format: "label CONTAINS %@ OR value == %@", "变更由我确认", "变更由我确认"
        )).firstMatch.exists)
        XCTAssertFalse(app.buttons["academic.review.change.1"].exists)
        XCTAssertTrue(move.exists)
        XCTAssertTrue(move.label.contains("周一") || move.label.contains("星期一"), move.label)
        XCTAssertFalse(apply.exists || ignore.exists || undo.exists)
        change.tap()
        XCTAssertTrue(apply.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(apply.label, "核对 1 个课次")
        capture(app, name: "academic-review-changes")
        apply.tap()
        confirm("确认更换教室", action: "更新 1 个课次的教室", feedback: "已更新 1 个课次的教室。",
                screenshot: "academic-review-confirmation")
        XCTAssertTrue(undo.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(change.exists)
        capture(app, name: "academic-review-applied")

        undo.tap()
        confirm("撤销上次更新？", action: "撤销上次更新", feedback: "已恢复上次更新前的课表。")
        XCTAssertTrue(change.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(move.exists)
        XCTAssertFalse(change.isSelected || undo.exists)
        capture(app, name: "academic-review-undone")
        change.tap()
        XCTAssertTrue(ignore.wait(for: \.isHittable, toEqual: true, timeout: 5))
        ignore.tap()
        confirm("忽略所选变更？", action: "忽略本次换教室", feedback: "已忽略本次教室调整，本机课表保持原样。")
        XCTAssertTrue(change.waitForNonExistence(timeout: 8))
        XCTAssertFalse(apply.exists || ignore.exists || undo.exists)
    }

    @MainActor func testFirstRunDarkRestoreAndBackPreserveEmptyTerm() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        launchWelcome(app, dark: true)
        let restore = app.buttons["firstRun.restore"]
        reveal(restore, in: app)
        restore.tap()
        let cancel = app.buttons["firstRestore.cancel"]
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 8))
        for id in ["firstRestore.cloud", "firstRestore.file"] {
            let action = app.buttons[id]
            XCTAssertTrue(action.exists)
            XCTAssertFalse(action.isEnabled, "Preview must not access real user data")
        }
        capture(app, name: "first-run-restore-dark")
        cancel.tap()
        let student = app.buttons["firstRun.student"]
        XCTAssertTrue(student.waitForExistence(timeout: 8))
        reveal(student, in: app, towardTop: true)
        student.tap()
        let back = app.buttons["firstRun.back"]
        XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 8))
        capture(app, name: "first-run-calendar-dark")
        back.tap()
        XCTAssertTrue(student.waitForExistence(timeout: 8))
        let teacher = app.buttons["firstRun.teacher"]
        reveal(teacher, in: app)
        teacher.tap()
        XCTAssertTrue(app.navigationBars["授课安排"].waitForExistence(timeout: 8))
        XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 8))
        back.tap()
        XCTAssertTrue(student.waitForExistence(timeout: 8))
        app.buttons["firstRun.skip"].tap()
        XCTAssertTrue(app.buttons["schedule.empty.import"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(app.buttons["schedule.empty.import"].label, "导入课表")
        XCTAssertTrue(app.staticTexts["还没有课程"].exists, "Previewing teacher mode must not change the active calendar")
        XCTAssertFalse(app.buttons["schedule.focus"].exists)
    }

    @MainActor func testFirstRunLargeTextAndReducedMotion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        launchWelcome(app, dark: false, accessible: true)
        XCTAssertFalse(app.buttons["firstRun.scene"].exists)
        let student = app.buttons["firstRun.student"]
        reveal(student, in: app)
        student.tap()
        XCTAssertTrue(app.buttons["firstRun.back"].waitForExistence(timeout: 8))
        capture(app, name: "first-run-calendar-large-text")
        let manual = app.buttons["firstRun.manual"]
        reveal(manual, in: app)
        XCTAssertTrue(manual.isEnabled)
        XCTAssertTrue(app.buttons["firstRun.import"].isHittable)
        capture(app, name: "first-run-actions-large-text")
        manual.tap()
        let editor = app.navigationBars["添加课程"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        editor.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["firstRun.skip"].wait(for: \.isHittable, toEqual: true, timeout: 8))
    }

    @MainActor private func startTeacherSetup(in app: XCUIApplication, importing: Bool = false) {
        launchWelcome(app, dark: importing)
        let teacher = app.buttons["firstRun.teacher"]
        reveal(teacher, in: app)
        teacher.tap()
        let entry = app.buttons[importing ? "firstRun.import" : "firstRun.manual"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        reveal(entry, in: app)
        entry.tap()
    }

    @MainActor private func verifyFirstLesson(_ title: String, teaching: Bool, in app: XCUIApplication) -> XCUIElement {
        let complete = app.buttons["firstRun.complete"]
        XCTAssertTrue(complete.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let nextLesson = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", teaching ? "下一次授课" : "下一节课", title
        )).firstMatch
        XCTAssertTrue(nextLesson.waitForExistence(timeout: 5), "Check next lesson for the selected role")
        return complete
    }

    @MainActor private func finishSetup(_ title: String, teaching: Bool, in app: XCUIApplication) {
        verifyFirstLesson(title, teaching: teaching, in: app).tap()
        XCTAssertTrue(app.buttons["schedule.week.picker"].waitForExistence(timeout: 8))
    }

    @MainActor private func saveManualCourse(_ title: String, teaching: Bool, in app: XCUIApplication) {
        let editor = app.navigationBars["添加课程"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let add = editor.buttons["添加"]
        let name = app.textFields["课程名称"]
        XCTAssertTrue(name.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(add.isEnabled)
        if !teaching {
            // A sheet opened with a stale term ID used to reset both periods to 1
            // and leave Add disabled even with a valid title.
            for (picker, period) in [("开始节次", "第 5 节"), ("结束节次", "第 6 节")] {
                let choice = app.buttons.matching(NSPredicate(
                    format: "label CONTAINS %@ AND label CONTAINS %@", picker, period
                )).firstMatch
                XCTAssertTrue(choice.waitForExistence(timeout: 5), "\(picker) should match the calibrated term")
            }
        }
        name.tap()
        name.typeText(title)
        let typedTitle = app.textFields.matching(NSPredicate(format: "value == %@", title)).firstMatch
        XCTAssertTrue(typedTitle.waitForExistence(timeout: 5))
        if teaching {
            XCTAssertFalse(add.isEnabled, "A new teaching assignment needs a class")
            for (id, text) in [("teacher.groups", "2401/2402"), ("teacher.campus", "East")] {
                let field = app.textFields[id]
                reveal(field, in: app)
                field.tap()
                field.typeText(text)
            }
        } else {
            XCTAssertFalse(app.textFields["teacher.groups"].exists)
            XCTAssertFalse(app.textFields["teacher.campus"].exists)
        }
        XCTAssertTrue(add.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        add.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
    }

    @MainActor private func checkWeekFocus(_ fragments: [String], in app: XCUIApplication) {
        let focus = app.buttons["schedule.focus"]
        XCTAssertTrue(focus.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let label = focus.label
        for part in fragments { XCTAssertTrue(label.contains(part), label) }
    }

    @MainActor func testFirstRunTeacherCanPrepareLesson() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        startTeacherSetup(in: app)
        saveManualCourse("Physics", teaching: true, in: app)
        finishSetup("Physics", teaching: true, in: app)
        checkWeekFocus(["Physics", "2401", "2402", "East", "14:00", "15:35"], in: app)
        capture(app, name: "teacher-week-groups")
        app.buttons["schedule.focus"].tap()
        XCTAssertTrue(app.staticTexts["course.now.title"].waitForExistence(timeout: 8))
        let prepare = app.buttons["teacher.prepare"]
        reveal(prepare, in: app)
        capture(app, name: "teacher-lesson-detail")
        prepare.tap()
        let topic = app.descendants(matching: .any)["teacher.topic"].firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 8))
        reveal(app.switches["teacher.prepared"], in: app)
        enableSwitch("teacher.prepared", in: app)
        reveal(topic, in: app, towardTop: true)
        topic.tap()
        topic.typeText("Optics")
        let save = app.buttons["teacher.savePlan"]
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 5))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        let preview = app.staticTexts["teacher.topicPreview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertTrue(preview.label.contains("Optics"), preview.label)
        capture(app, name: "teacher-lesson-prepared")
        // Reopening the lesson should read both the saved content and its status.
        reveal(prepare, in: app)
        prepare.tap()
        XCTAssertTrue(topic.waitForExistence(timeout: 8))
        XCTAssertEqual(topic.value as? String, "Optics")
        XCTAssertEqual(app.switches["teacher.prepared"].value as? String, "1")
    }

    @MainActor private func previewTeachingTemplate(_ source: String, in app: XCUIApplication,
                                                    dismissKeyboard: Bool = false) {
        let input = app.textViews["teacher.import.text"].firstMatch
        XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let preview = app.buttons["teacher.import.preview"]
        XCTAssertFalse(preview.isEnabled)
        input.tap()
        input.typeText(source)
        XCTAssertTrue(preview.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        if dismissKeyboard {
            let close = app.buttons["teacher.import.dismissKeyboard"]
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
            capture(app, name: "teacher-template-editing")
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertEqual(input.value as? String, source)
            XCTAssertTrue(preview.isEnabled)
        }
        preview.tap()
    }

    @MainActor func testFirstRunTeacherImportsCombinedClassTemplate() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        startTeacherSetup(in: app, importing: true)
        previewTeachingTemplate("Design,2401/2402,2,3,4,1-16,B205,East,T01", in: app)
        let groups = app.staticTexts["teacher.import.groups.0"].firstMatch
        XCTAssertTrue(groups.waitForExistence(timeout: 8))
        XCTAssertEqual(groups.label, "2401 / 2402")
        XCTAssertEqual(app.staticTexts["teacher.import.course.0"].firstMatch.label, "Design")
        capture(app, name: "teacher-template-preview-dark")
        let confirm = app.buttons["teacher.import.confirm"]
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 5))
        confirm.tap()
        finishSetup("Design", teaching: true, in: app)
        checkWeekFocus(["Design", "2401", "2402", "B205", "East", "T01", "10:00", "11:35"], in: app)
        capture(app, name: "teacher-template-week-dark")

        let query = openWeekSearch(in: app)
        let hit = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "schedule.search.course.", "Design"
        )).firstMatch
        query.typeText("T02")
        XCTAssertTrue(hit.waitForNonExistence(timeout: 5))
        query.typeText(XCUIKeyboardKey.delete.rawValue + "1")
        XCTAssertTrue(hit.waitForExistence(timeout: 5))
        XCTAssertTrue(hit.label.contains("2401 / 2402"), hit.label)
        capture(app, name: "teacher-search-task-code")
    }

    @MainActor func testStudentAdjustmentDoesNotOfferTeachingSwap() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_SCENE": "regular",
                                 "CAMPUS_PREVIEW_SHEET": "detail"]
        app.launch()
        let adjust = app.buttons["course.adjustment.open"]
        XCTAssertTrue(adjust.wait(for: \.isHittable, toEqual: true, timeout: 12))
        XCTAssertFalse(app.buttons["teacher.swap.open"].exists)
        adjust.tap()
        XCTAssertTrue(app.textFields["course.adjustment.room"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["teacher.adjustment.swap"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["teacher.adjustment.periods"].firstMatch.exists)
        XCTAssertFalse(app.buttons["按节次选择"].exists)
        app.navigationBars["单次调整"].buttons["取消"].tap()
    }

    @MainActor private func openTeachingLessonForAdjustment(in app: XCUIApplication) {
        startTeacherSetup(in: app, importing: true)
        // The simulated clock starts on Monday of week 8. Only Design repeats next week.
        previewTeachingTemplate("Design,2401,2,3,4,8-9,B205,East,T01\nPhysics,2402,3,5,6,8,C301,East,T02", in: app)
        let confirm = app.buttons["teacher.import.confirm"]
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 8))
        confirm.tap()
        finishSetup("Design", teaching: true, in: app)
        checkWeekFocus(["Design", "2401", "B205", "10:00", "11:35"], in: app)
        app.buttons["schedule.focus"].tap()
        XCTAssertTrue(app.buttons["teacher.swap.open"].wait(for: \.isHittable, toEqual: true, timeout: 8))
    }

    @MainActor func testTeacherSwapPreviewsBothLessonsThenCancelsCommitsAndUndoes() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        openTeachingLessonForAdjustment(in: app)
        let open = app.buttons["teacher.swap.open"]
        let candidate = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@ AND label CONTAINS %@",
            "teaching.swap.candidate.", "Physics", "2402"
        )).firstMatch
        let rooms = app.switches["teaching.swap.rooms"]
        let review = app.buttons["teaching.swap.review"]
        let confirm = app.buttons["teaching.swap.confirm"]
        let undo = app.buttons["teaching.swap.undo"]

        @MainActor func preview(exchangeRooms: Bool) {
            XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 8))
            open.tap()
            XCTAssertTrue(candidate.wait(for: \.isHittable, toEqual: true, timeout: 8))
            XCTAssertTrue(candidate.label.contains("C301"), candidate.label)
            candidate.tap()
            reveal(rooms, in: app)
            XCTAssertEqual(rooms.value as? String, "0")
            if exchangeRooms { enableSwitch("teaching.swap.rooms", in: app) }
            reveal(review, in: app)
            review.tap()
            XCTAssertTrue(confirm.waitForExistence(timeout: 8))
            XCTAssertFalse(undo.exists)
        }

        @MainActor func row(_ id: String, contains parts: [String], excludes otherRoom: String? = nil) {
            let item = app.descendants(matching: .any)["teaching.swap." + id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 8))
            let label = item.label
            for part in parts { XCTAssertTrue(label.contains(part), label) }
            if let otherRoom { XCTAssertFalse(label.contains(otherRoom), label) }
        }

        preview(exchangeRooms: false)
        row("first", contains: ["Design", "2401", "10:00", "14:00", "B205"], excludes: "C301")
        row("second", contains: ["Physics", "2402", "14:00", "10:00", "C301"], excludes: "B205")
        capture(app, name: "teacher-swap-preview-keep-rooms")
        let edit = app.buttons["teaching.swap.back"]
        reveal(edit, in: app)
        edit.tap()
        let close = app.navigationBars.buttons["关闭"].firstMatch
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 8))
        close.tap()
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(app.staticTexts["10:00–11:35"].exists)
        XCTAssertTrue(app.staticTexts["course.now.room"].firstMatch.label.contains("B205"))

        preview(exchangeRooms: true)
        row("first", contains: ["Design", "2401", "B205", "C301", "10:00", "14:00"])
        row("second", contains: ["Physics", "2402", "C301", "B205", "14:00", "10:00"])
        reveal(confirm, in: app)
        confirm.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        row("first", contains: ["Design", "2401", "14:00", "15:35", "C301"], excludes: "B205")
        row("second", contains: ["Physics", "2402", "10:00", "11:35", "B205"], excludes: "C301")
        capture(app, name: "teacher-swap-applied")
        reveal(undo, in: app)
        undo.tap()
        XCTAssertTrue(app.descendants(matching: .any)["teaching.swap.restored"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(undo.exists)
        row("first", contains: ["Design", "2401", "10:00", "11:35", "B205"], excludes: "C301")
        row("second", contains: ["Physics", "2402", "14:00", "15:35", "C301"], excludes: "B205")
        app.buttons["teaching.swap.done"].tap()
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 8))
        // A second exchange checks that closing the result page doesn't lose the two-sided undo.
        preview(exchangeRooms: false)
        reveal(confirm, in: app)
        confirm.tap()
        let done = app.buttons["teaching.swap.done"]
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 8))
        done.tap()
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 8))
        open.tap()
        let restorePair = app.buttons["teaching.swap.undoPrevious"]
        XCTAssertTrue(restorePair.wait(for: \.isHittable, toEqual: true, timeout: 8))
        restorePair.tap()
        let restorePrompt = app.alerts["撤销这次换课？"]
        XCTAssertTrue(restorePrompt.waitForExistence(timeout: 5))
        for group in ["2401", "2402"] {
            XCTAssertTrue(restorePrompt.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", group)).firstMatch.exists)
        }
        restorePrompt.buttons["确认换回"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["teaching.swap.restored"].firstMatch.waitForExistence(timeout: 8))
        row("first", contains: ["Design", "2401", "10:00", "11:35", "B205"])
        row("second", contains: ["Physics", "2402", "14:00", "15:35", "C301"])
        done.tap()
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 8))
        app.navigationBars["课程详情"].buttons["完成"].tap()
        checkWeekFocus(["Design", "2401", "10:00", "11:35", "B205"], in: app)
        XCTAssertFalse(app.buttons["schedule.focus"].label.contains("已调课"))
    }

    @MainActor func testTeacherRescheduleRequiresConfirmationAndPreservesNextWeek() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        openTeachingLessonForAdjustment(in: app)
        app.buttons["course.adjustment.open"].tap()
        let adjustment = app.navigationBars["单次调整"]
        let group = app.descendants(matching: .any)["teacher.adjustment.group"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 8))
        XCTAssertTrue(group.label.contains("2401"), group.label)
        let periods = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "teacher.adjustment.periods", "按节次选择"
        )).firstMatch
        reveal(periods, in: app)
        periods.tap()
        let start = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label BEGINSWITH %@", "teacher.adjustment.start", "开始节次"
        )).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        reveal(start, in: app)
        start.tap()
        let fifth = app.buttons["第 5 节 · 14:00"].firstMatch
        XCTAssertTrue(fifth.wait(for: \.isHittable, toEqual: true, timeout: 5))
        fifth.tap()
        let preview = app.descendants(matching: .any)["teacher.adjustment.preview"].firstMatch
        reveal(preview, in: app, towardTop: true)
        XCTAssertTrue(preview.label.contains("14:00") && preview.label.contains("15:35"), preview.label)
        let room = app.textFields["course.adjustment.room"]
        reveal(room, in: app)
        room.tap()
        room.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "D407")
        let save = adjustment.buttons["保存"]
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        save.tap()
        let confirm = app.alerts.buttons["确认调课"].firstMatch
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 8))
        capture(app, name: "teacher-reschedule-confirm")
        app.alerts.buttons["返回修改"].firstMatch.tap()
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(room.value as? String, "D407")
        save.tap()
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 8))
        confirm.tap()
        XCTAssertTrue(adjustment.waitForNonExistence(timeout: 8))
        let notice = app.descendants(matching: .any)["teacher.notice.preview"].firstMatch
        reveal(notice, in: app)
        notice.tap()
        let body = app.descendants(matching: .any)["teacher.notice.text"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        for field in ["Design", "10:00", "B205", "14:00", "D407"] {
            XCTAssertTrue(body.label.contains(field), body.label)
        }
        for privateField in ["Physics", "2401", "2402", "T01", "T02"] {
            XCTAssertFalse(body.label.contains(privateField), body.label)
        }
        reveal(app.buttons["teacher.notice.share"], in: app)
        app.navigationBars["课程详情"].buttons["完成"].tap()
        checkWeekFocus(["Design", "2401", "已调课", "D407", "14:00", "15:35"], in: app)
        app.buttons["下一周"].tap()
        XCTAssertTrue(app.buttons["schedule.week.picker"].wait(for: \.label, toEqual: "第 9 周", timeout: 8))
        let unchanged = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@ AND label CONTAINS %@",
            "schedule.course.", "Design", "B205"
        )).firstMatch
        XCTAssertTrue(unchanged.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(unchanged.label.contains("2401"))
        XCTAssertTrue(unchanged.label.contains("10:00") && unchanged.label.contains("11:35"))
        XCTAssertFalse(unchanged.label.contains("已调课") || unchanged.label.contains("D407"))
    }

    @MainActor func testTeacherImportExtendsCalendarWithoutLosingDraftOrDuplicatingCourse() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        startTeacherSetup(in: app, importing: true)
        let source = "Design,2401/2402,2,11,12,1-22,B205,East,T01"
        previewTeachingTemplate(source, in: app, dismissKeyboard: true)
        let extend = app.buttons["teacher.import.extend"]
        let input = app.textViews["teacher.import.text"].firstMatch
        let course = app.staticTexts["teacher.import.course.0"].firstMatch
        let confirm = app.buttons["teacher.import.confirm"]
        XCTAssertTrue(extend.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(confirm.exists)
        extend.tap()
        let cancelCalendar = app.buttons["teacher.import.calendar.cancel"]
        XCTAssertTrue(cancelCalendar.wait(for: \.isHittable, toEqual: true, timeout: 8))
        capture(app, name: "teacher-extend-periods")
        cancelCalendar.tap()
        XCTAssertTrue(extend.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(input.value as? String, source)
        XCTAssertFalse(course.exists)

        extend.tap()
        let saveCalendar = app.buttons["teacher.import.calendar.save"]
        XCTAssertTrue(saveCalendar.wait(for: \.isHittable, toEqual: true, timeout: 8))
        saveCalendar.tap()
        XCTAssertTrue(course.waitForExistence(timeout: 10))
        XCTAssertEqual(course.label, "Design")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "第 11–12 节", "20:40–22:15"
        )).firstMatch.exists)
        capture(app, name: "teacher-extended-preview")
        app.buttons["teacher.import.back"].tap()
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        XCTAssertEqual(input.value as? String, source)
        app.buttons["teacher.import.cancel"].tap()

        // Only the calendar was confirmed. Reopening the importer should use the new times.
        let retry = app.buttons["firstRun.import"]
        XCTAssertTrue(retry.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(retry.isEnabled)
        let controls = app.descendants(matching: .any)
        XCTAssertFalse(controls["firstRun.issue"].firstMatch.exists)
        XCTAssertFalse(app.buttons["firstRun.complete"].exists)
        XCTAssertTrue(controls["firstRun.periodCount"].firstMatch.label.contains("12"))
        XCTAssertTrue(controls["firstRun.weeks"].firstMatch.label.contains("22"))
        retry.tap()
        previewTeachingTemplate(source, in: app)
        XCTAssertTrue(course.waitForExistence(timeout: 8))
        XCTAssertFalse(extend.exists)
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 5))
        confirm.tap()
        finishSetup("Design", teaching: true, in: app)
        checkWeekFocus(["Design", "2401", "2402", "20:40", "22:15"], in: app)

        // A second import of the same assignment must not create another course.
        app.tabBars.buttons["设置"].tap()
        openSettingsPage("settings.schedule", title: "课表管理", in: app)
        let open = app.buttons["导入授课模板"]
        reveal(open, in: app)
        open.tap()
        previewTeachingTemplate(source, in: app)
        XCTAssertTrue(controls["teacher.import.duplicate"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(course.exists)
        XCTAssertEqual(confirm.label, "完成")
        capture(app, name: "teacher-template-skipped-duplicate")
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 8))
        app.tabBars.buttons["课表"].tap()
        let query = openWeekSearch(in: app)
        query.typeText("T01")
        let matches = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "schedule.search.course."))
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(matches.count, 1)
    }

    @MainActor private func chooseRole(_ id: String, in app: XCUIApplication) {
        app.tabBars.buttons["设置"].tap()
        openSettingsPage("settings.role", title: "课表身份", in: app)
        let target = app.buttons[id]
        XCTAssertTrue(target.wait(for: \.isHittable, toEqual: true, timeout: 8))
        target.tap()
    }

    @MainActor func testTeachingAndStudyingKeepSameTimeCoursesSeparate() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        startTeacherSetup(in: app)
        saveManualCourse("Physics", teaching: true, in: app)
        finishSetup("Physics", teaching: true, in: app)
        chooseRole("role.student", in: app)
        XCTAssertFalse(app.buttons["role.moveSemester"].exists, "An assigned teaching calendar must stay separate")
        let create = app.buttons["role.create"]
        XCTAssertTrue(create.wait(for: \.isHittable, toEqual: true, timeout: 8))
        create.tap()
        let manual = app.buttons["firstRun.manual"]
        XCTAssertTrue(manual.waitForExistence(timeout: 8))
        reveal(manual, in: app)
        manual.tap()
        // Use identical default times. A leaking teacher term would block the student save.
        saveManualCourse("Calculus", teaching: false, in: app)
        finishSetup("Calculus", teaching: false, in: app)
        checkWeekFocus(["Calculus", "14:00", "15:35"], in: app)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Physics")).firstMatch.exists)
        capture(app, name: "role-student-week")
        chooseRole("role.teacher", in: app)
        XCTAssertTrue(app.buttons["schedule.week.picker"].waitForExistence(timeout: 8))
        checkWeekFocus(["Physics", "2401", "2402", "14:00", "15:35"], in: app)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Calculus")).firstMatch.exists)
        capture(app, name: "role-teacher-week")

        // Combined viewing is an explicit choice. Opening a student row while teaching
        // must still resolve its original term, and switching back hides it again.
        app.tabBars.buttons["今日"].tap()
        let combine = app.buttons["合并查看"].firstMatch
        XCTAssertTrue(combine.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let student = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Calculus")).firstMatch
        let teacher = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Physics")).firstMatch
        XCTAssertTrue(teacher.waitForExistence(timeout: 8))
        XCTAssertFalse(student.exists)
        combine.tap()
        XCTAssertTrue(student.waitForExistence(timeout: 8))
        XCTAssertTrue(student.label.contains("我上课"), student.label)
        XCTAssertTrue(teacher.label.contains("我授课"), teacher.label)
        let focus = app.buttons["today.focus"]
        XCTAssertTrue(focus.label.contains("时间重叠"), focus.label)
        capture(app, name: "role-today-combined")
        reveal(student, in: app)
        student.tap()
        let name = app.staticTexts["course.now.title"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.label, "Calculus")
        XCTAssertFalse(app.buttons["teacher.prepare"].exists)
        let detail = app.navigationBars["课程详情"]
        app.buttons["course.more"].tap()
        app.buttons["单次停课或调课"].tap()
        let adjustment = app.navigationBars["单次调整"]
        let room = app.textFields["course.adjustment.room"]
        XCTAssertTrue(room.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let save = adjustment.buttons["保存"]
        XCTAssertFalse(save.isEnabled, "An unmodified student lesson cannot be saved from the teaching calendar")
        room.tap()
        room.typeText("D301")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        adjustment.buttons["取消"].tap()
        XCTAssertTrue(adjustment.waitForNonExistence(timeout: 8))
        XCTAssertEqual(name.label, "Calculus")
        detail.buttons["完成"].tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 8))
        let teaching = app.buttons["我授课"].firstMatch
        reveal(teaching, in: app, towardTop: true)
        teaching.tap()
        XCTAssertTrue(student.waitForNonExistence(timeout: 8))
        XCTAssertTrue(teacher.exists)
    }
    #endif

    @MainActor func testInkEmptyTodayOffersBothCourseActions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = ["-appAppearance", "light"]
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_SCENE": "empty",
                                 "CAMPUS_PREVIEW_DENSITY": "light", "CAMPUS_PREVIEW_PERSONA": "girl"]
        app.launch()
        XCTAssertTrue(app.staticTexts["开始安排这个学期"].waitForExistence(timeout: 15))
        let importButton = app.buttons["导入课表"]
        let manual = app.buttons["手动添加"]
        XCTAssertTrue(importButton.isHittable && manual.isHittable)
        XCTAssertEqual(importButton.frame.width, manual.frame.width, accuracy: 1)
        XCTAssertEqual(importButton.frame.height, manual.frame.height, accuracy: 1)
        assertBackground(dark: false, in: app)
        capture(app, name: "ink-empty-today-light")

        importButton.tap()
        let sheet = app.navigationBars["导入课表"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 8))
        sheet.buttons["取消"].tap()
        XCTAssertTrue(manual.wait(for: \.isHittable, toEqual: true, timeout: 8))
        manual.tap()
        let editor = app.navigationBars["添加课程"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        editor.buttons["取消"].tap()
        XCTAssertTrue(importButton.wait(for: \.isHittable, toEqual: true, timeout: 8))
    }

    @MainActor func testInkTodayStripReturnsToTheActualDay() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_SCENE": "regular"]
        app.launch()
        let monday = app.buttons["today.day.0"]
        XCTAssertTrue(monday.waitForExistence(timeout: 12))
        XCTAssertTrue(monday.isSelected)
        for index in 0..<7 {
            XCTAssertTrue(app.buttons["today.day.\(index)"].isHittable)
        }
        let focus = app.descendants(matching: .any)["today.focus"].firstMatch
        XCTAssertTrue(focus.exists)
        let character = app.buttons["today.character"]
        XCTAssertTrue(character.isHittable)
        let art = character.frame
        let card = focus.frame
        XCTAssertEqual(art.minX, card.minX, accuracy: 1, "Unexpected left inset on Today's artwork")
        XCTAssertEqual(art.maxX, card.maxX, accuracy: 1, "Unexpected right inset on Today's artwork")
        character.tap()
        let responded = app.buttons.matching(NSPredicate(format: "identifier == %@ AND value == %@",
                                                          "today.character", "已回应")).firstMatch
        XCTAssertTrue(responded.waitForExistence(timeout: 4))
        let back = app.buttons["today.return"]
        XCTAssertFalse(back.exists)
        let tuesday = app.buttons["today.day.1"]
        tuesday.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(tuesday.isSelected)
        XCTAssertFalse(focus.exists)
        let course = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "程序设计")).firstMatch
        XCTAssertTrue(course.waitForExistence(timeout: 5))
        capture(app, name: "ink-day-preview")
        back.tap()
        XCTAssertTrue(back.wait(for: \.exists, toEqual: false, timeout: 5))
        XCTAssertTrue(focus.waitForExistence(timeout: 5))
        XCTAssertTrue(monday.isSelected)
        let finished = app.buttons["today.finished"]
        reveal(finished, in: app)
        finished.tap()
        let previous = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "高等数学")).firstMatch
        XCTAssertTrue(previous.waitForExistence(timeout: 5))
        capture(app, name: "ink-finished-expanded")
    }

    @MainActor func testInkTodayHomeworkCanBeUndone() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_SCENE": "tasks",
                                 "CAMPUS_PREVIEW_PERSONA": "cat", "CAMPUS_PREVIEW_DENSITY": "rich"]
        app.launch()
        let toggle = app.buttons["today.task.toggle.交读书笔记"]
        let undo = app.buttons["today.undo"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        XCTAssertFalse(undo.exists)
        toggle.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(toggle.exists)
        undo.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertFalse(undo.exists)
        capture(app, name: "ink-task-restored")
    }

    @MainActor func testTaskOverviewRequiresAndRetainsItsCourse() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today"]
        app.launch()
        let overview = app.buttons["待办总览"]
        XCTAssertTrue(overview.waitForExistence(timeout: 12))
        overview.tap()
        let add = app.buttons["course-task.overview.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let entry = app.textFields["course-task.title"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        entry.typeText("Practice")
        let save = app.navigationBars["课程待办"].buttons["保存"]
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled)
        app.buttons["course-task.owner"].tap()
        let course = app.buttons["course-task.owner.preview-term.english-mon"]
        XCTAssertTrue(course.waitForExistence(timeout: 8))
        course.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let row = app.buttons["course-task.overview.edit.preview-term.english-mon.Practice"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        capture(app, name: "ink-task-course-assignment")
        row.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertEqual(entry.value as? String, "Practice")
        XCTAssertFalse(app.buttons["course-task.owner"].exists)
    }

    @MainActor func testChangedRoomDeepLinkKeepsBothLocationsDistinct() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_SCENE": "moved",
                                 "CAMPUS_PREVIEW_PERSONA": "boy", "CAMPUS_PREVIEW_DENSITY": "rich"]
        app.launch()
        XCTAssertTrue(app.buttons["today.day.0"].waitForExistence(timeout: 12))
        app.open(try XCTUnwrap(URL(string: "campusschedule://course?id=english-mon&term=preview-term")))
        confirmSystemOpenIfNeeded(app)
        assertSession(app, title: "大学英语", screenshot: "ink-room-change-detail")
        let room = app.staticTexts["course.now.room"].firstMatch
        let original = app.staticTexts["course.now.originalRoom"].firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        XCTAssertTrue(room.label.contains("C406"))
        XCTAssertTrue(original.label.contains("B205"))
        let student = app.buttons["course.now.character"]
        XCTAssertTrue(student.waitForExistence(timeout: 6))
        XCTAssertGreaterThanOrEqual(student.frame.height, 52)
        XCTAssertGreaterThan(room.frame.width, 55)
        XCTAssertTrue(student.isHittable)
        student.tap()
        XCTAssertTrue(room.label.contains("C406"))
    }

    @MainActor func testInkPersonasAndDensitySwitches() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_SHEET": "appearance"]
        app.launch()
        let character = app.buttons["appearance.preview.character"]
        XCTAssertTrue(character.waitForExistence(timeout: 12))
        for persona in ["boy", "cat", "girl"] {
            let option = app.buttons["appearance.persona.\(persona)"]
            reveal(option, in: app)
            option.tap()
            XCTAssertTrue(option.isSelected)
        }
        for label in ["丰富", "关闭", "少量"] {
            let segment = app.buttons[label].firstMatch
            reveal(segment, in: app, towardTop: true)
            segment.tap()
            XCTAssertTrue(segment.isHittable)
            XCTAssertTrue(segment.isSelected)
            reveal(app.staticTexts["appearance.preview.theme"], in: app, towardTop: true)
            XCTAssertEqual(character.exists, label != "关闭")
            capture(app, name: "ink-density-\(label)")
        }
        app.tabBars.buttons["课表"].tap()
        XCTAssertTrue(app.buttons["下一周"].waitForExistence(timeout: 8))
    }

    @MainActor func testAppearanceRehearsalAndStaticMode() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = ["-appAppearance", "light"]
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_SHEET": "appearance"]
        app.launch()

        let theme = app.staticTexts["appearance.preview.theme"]
        XCTAssertTrue(theme.waitForExistence(timeout: 15))
        let character = app.buttons["appearance.preview.character"]
        XCTAssertTrue(character.exists)
        character.tap()
        let response = app.staticTexts["appearance.preview.response"]
        XCTAssertTrue(response.wait(for: \.label, toEqual: "刚刚 · 翻一页", timeout: 6))
        capture(app, name: "appearance-rehearsal-light")

        let boy = app.buttons["appearance.persona.boy"]
        reveal(boy, in: app)
        boy.tap()
        XCTAssertTrue(boy.isSelected)
        for id in ["appearance.theme.chalkboard", "appearance.texture.paper", "appearance.theme.notebook"] {
            let texture = app.buttons[id]
            reveal(texture, in: app, towardTop: id == "appearance.texture.paper")
            texture.tap()
            XCTAssertTrue(texture.isSelected)
        }
        reveal(theme, in: app, towardTop: true)
        XCTAssertEqual(theme.label, "墨间")
        capture(app, name: "appearance-notebook-light")

        let staticMode = app.buttons["静态"]
        reveal(staticMode, in: app)
        staticMode.tap()
        reveal(theme, in: app, towardTop: true)
        XCTAssertFalse(character.exists)
        XCTAssertFalse(response.exists)
    }

    @MainActor func testMilestonePreviewAndPin() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = ["-appAppearance", "dark"]
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "settings", "CAMPUS_PREVIEW_SHEET": "milestones"]
        app.launch()
        let add = app.buttons["milestone.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        app.buttons["milestone.template.relationship"].tap()
        let title = app.textFields["milestone.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.value as? String, "我们的恋爱日")
        XCTAssertEqual(app.staticTexts["milestone.counter"].label, "今天")
        XCTAssertTrue(app.staticTexts["距离百日纪念还有 100 天"].exists)
        capture(app, name: "relationship-editor-dark")
        app.buttons["保存"].tap()

        let item = app.staticTexts["我们的恋爱日"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        item.tap()
        let pin = app.buttons["milestone.pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 8))
        let heart = app.buttons["milestone.heart"]
        XCTAssertTrue(heart.isHittable)
        heart.tap()
        XCTAssertEqual(heart.value as? String, "收到啦")
        pin.tap()
        XCTAssertEqual(pin.label, "取消置顶")
        capture(app, name: "relationship-detail-dark")
        app.tabBars.buttons["今日"].tap()
        let pinned = app.buttons["我们的恋爱日从今天开始"]
        reveal(pinned, in: app)
        capture(app, name: "relationship-today-dark")
        pinned.tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 8))
        pin.tap()
        XCTAssertEqual(pin.label, "置顶到今日页")
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication, towardTop: Bool = false) {
        for _ in 0..<5 {
            if element.exists && element.isHittable { return }
            if towardTop { app.swipeDown() }
            else { app.swipeUp() }
        }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor func testSystemCourseLinksShowReadOnlySession() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.ithtelab.campustimetable")
        defer { app.terminate(); XCUIDevice.shared.appearance = .light }
        XCUIDevice.shared.appearance = .light
        app.terminate()
        app.open(try XCTUnwrap(URL(string: "campusschedule://course?id=removed-course")))
        confirmSystemOpenIfNeeded(app)
        XCTAssertTrue(app.staticTexts["课程安排已更新"].waitForExistence(timeout: 15))
        app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today"]
        app.launch()
        try openRunningCourse("english-mon&term=preview-term", in: app)
        assertSession(app, title: "大学英语", screenshot: "course-now-second-light")

        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            XCUIDevice.shared.appearance = dark ? .dark : .light
            app.terminate()
            // Exercise the real AppStorage appearance preference; the simulator's device override may be ignored.
            app.launchArguments = ["-appAppearance", dark ? "dark" : "light"]
            app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_SHEET": "course"]
            app.launch()
            let editor = app.navigationBars["添加课程"]
            XCTAssertTrue(editor.waitForExistence(timeout: 15))
            let name = app.textFields.firstMatch
            XCTAssertTrue(name.wait(for: \.isHittable, toEqual: true, timeout: 8))
            let original = try XCTUnwrap(name.value as? String)
            name.tap()
            name.typeText("42")
            let draft = try XCTUnwrap(name.value as? String)
            XCTAssertNotEqual(draft, original)
            capture(app, name: "course-now-editor-before-\(suffix)")
            try openRunningCourse("english-mon", in: app)

            // A system link must preserve the unsaved draft until the user dismisses it.
            XCTAssertTrue(editor.waitForExistence(timeout: 8))
            XCTAssertEqual(name.value as? String, draft)
            XCTAssertFalse(app.navigationBars["本次课程"].exists)
            editor.buttons["取消"].tap()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
            let resume = app.buttons["查看刚才点开的日程"]
            XCTAssertTrue(resume.wait(for: \.isHittable, toEqual: true, timeout: 8))
            capture(app, name: "course-now-deferred-\(suffix)")
            resume.tap()
            assertSession(app, title: "大学英语", screenshot: "course-now-from-editor-\(suffix)")
            XCTAssertFalse(resume.exists)
            try openRunningCourse("math-mon", in: app)
            assertSession(app, title: "高等数学", screenshot: "course-now-repeated-\(suffix)")
            try openRunningCourse("removed-course", in: app)
            XCTAssertTrue(app.staticTexts["课程安排已更新"].waitForExistence(timeout: 15))
            capture(app, name: "course-now-unavailable-\(suffix)")
            app.buttons["查看课表"].tap()
        }
    }

    /// XCUIApplication.open launches a fresh instance. System delivery must keep the current scene and draft.
    @MainActor private func openRunningCourse(_ query: String, in app: XCUIApplication) throws {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        let url = try XCTUnwrap(URL(string: "campusschedule://course?id=\(query)"))
        XCUIDevice.shared.system.open(url)
        confirmSystemOpenIfNeeded(app)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }

    @MainActor private func assertSession(_ app: XCUIApplication, title: String, screenshot: String) {
        XCTAssertTrue(app.navigationBars["本次课程"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["course.now.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["course.now.title"].label, title)
        XCTAssertEqual(app.textFields.count, 0, "The system entry must not display a course editor")
        XCTAssertFalse(app.buttons["编辑"].exists)
        XCTAssertFalse(app.buttons["编辑整门课程"].exists)
        capture(app, name: screenshot)
    }

    @MainActor private func confirmSystemOpenIfNeeded(_ app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let open = springboard.alerts.buttons["Open"]
        if open.waitForExistence(timeout: 2) { open.tap() }
        else if app.alerts.buttons["Open"].exists { app.alerts.buttons["Open"].tap() }
    }

    @MainActor private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
