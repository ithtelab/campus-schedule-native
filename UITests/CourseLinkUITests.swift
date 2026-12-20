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
        enableSwitch("course-task.has-due", in: app)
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
        // The accessibility frame includes the row's label. Aim at the switch
        // inside its trailing edge, independent of the form's available width.
        option.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -min(42, option.frame.width / 2), dy: 0)).tap()
        // Match the live hierarchy after SwiftUI inserts the conditional row.
        // Waiting on the previous row can time out even with the picker visible.
        let enabled = app.switches.matching(NSPredicate(format: "identifier == %@ AND value == %@", id, "1"))
            .firstMatch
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
        let menu = app.buttons["课表显示选项"]
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        menu.tap()
        let search = app.buttons["搜索课程"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        let query = app.searchFields.firstMatch
        XCTAssertTrue(query.waitForExistence(timeout: 8))
        query.tap()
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

    @MainActor func testAppearanceSwitchesAndDarkImport() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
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
        let settings = app.tabBars.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        XCTAssertTrue(app.buttons["settings.appearance"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["人物与主题"].isHittable)
        XCTAssertFalse(app.buttons["全部学期"].exists)
        XCTAssertFalse(app.switches["settings.icloud"].exists)
        XCTAssertFalse(app.buttons["试发一条提醒"].exists)
        capture(app, name: "ink-settings-home")

        openSettingsPage("settings.schedule", title: "课表管理", in: app)
        XCTAssertTrue(app.buttons["全部学期"].isHittable)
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
        capture(app, name: "ink-settings-widget-home")
        app.buttons["锁屏"].tap()
        XCTAssertTrue(lock.waitForExistence(timeout: 5))
        XCTAssertFalse(home.exists)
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
        XCTAssertTrue(app.staticTexts["还没有课程"].waitForExistence(timeout: 15))
        capture(app, name: "release-empty-timetable")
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
    }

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
        app.open(try XCTUnwrap(URL(string: "campusschedule://course?id=english-mon&term=preview-term")))
        confirmSystemOpenIfNeeded(app)
        assertSession(app, title: "大学英语", screenshot: "course-now-second-light")

        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            XCUIDevice.shared.appearance = dark ? .dark : .light
            app.terminate()
            // Exercise the real AppStorage appearance preference; the simulator's device override may be ignored.
            app.launchArguments = ["-appAppearance", dark ? "dark" : "light"]
            app.launchEnvironment = ["CAMPUS_PREVIEW_TAB": "today", "CAMPUS_PREVIEW_SHEET": "course"]
            app.launch()
            XCTAssertTrue(app.navigationBars["添加课程"].waitForExistence(timeout: 15))
            capture(app, name: "course-now-editor-before-\(suffix)")
            app.open(try XCTUnwrap(URL(string: "campusschedule://course?id=english-mon")))
            confirmSystemOpenIfNeeded(app)
            assertSession(app, title: "大学英语", screenshot: "course-now-from-editor-\(suffix)")
            app.open(try XCTUnwrap(URL(string: "campusschedule://course?id=math-mon")))
            confirmSystemOpenIfNeeded(app)
            assertSession(app, title: "高等数学", screenshot: "course-now-repeated-\(suffix)")
            app.open(try XCTUnwrap(URL(string: "campusschedule://course?id=removed-course")))
            confirmSystemOpenIfNeeded(app)
            XCTAssertTrue(app.staticTexts["课程安排已更新"].waitForExistence(timeout: 15))
            capture(app, name: "course-now-unavailable-\(suffix)")
            app.buttons["查看课表"].tap()
        }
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
