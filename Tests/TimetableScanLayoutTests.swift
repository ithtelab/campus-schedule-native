import Foundation
import Testing
@testable import ScheduleCore

struct TimetableScanLayoutTests {
    private typealias Block = TimetableScanLayout.Block

    private func block(_ text: String, _ x: CGFloat, _ y: CGFloat, width: CGFloat = 60) -> Block {
        Block(text: text, bounds: CGRect(x: x - width / 2, y: y - 6, width: width, height: 12))
    }

    private var header: [Block] {
        [block("节次", 50, 280), block("周一", 150, 280), block("周二", 250, 279), block("周三", 350, 281)]
    }

    @Test func sparseGridPreservesEmptyColumnsAndRunsThroughStudentParser() throws {
        let body = [
            block("第1-2节", 50, 230), block("高等数学", 348, 243),
            block("陈老师", 347, 230), block("A302", 334, 217, width: 28),
            block("1-8周", 366, 217, width: 30),
            block("3-4", 50, 150), block("大学英语", 149, 152), block("物理实验", 346, 149)
        ]
        let page = TimetableScanLayout.page(Array((header + body).reversed()))
        #expect(page.restoredColumns)
        #expect(page.original.contains("周一 周二 周三"))
        let parsed = TimetableTextParser.parseLines(page.text, totalWeeks: 16)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.courses.map(\.title) == ["高等数学", "大学英语", "物理实验"])
        #expect(parsed.courses.map(\.weekday) == [2, 0, 2])
        #expect(parsed.courses.map(\.endPeriod) == [2, 4, 4])
        let math = try #require(parsed.courses.first)
        #expect(math.teacher == "陈老师")
        #expect(math.room == "A302")
        #expect(math.weeks == Set(1...8))
    }

    @Test func ambiguousTablesKeepEveryWordForManualCorrection() {
        let row = [block("第1-2节", 50, 200), block("物理实验", 350, 200)]
        let inputs: [[Block]] = [
            header + row + [block("跨列课程", 200, 200, width: 100)],
            header + row + [block("第3-4节", 50, 160), block("跨行课程", 150, 180)],
            header + row + [block("第2-3节", 50, 160)],
            header + row + [block("周二", 450, 280)],
            [block("周一 第5节 体育", 190, 350)] + header + row,
            header + row + [Block(text: "缺少定位", bounds: .zero)],
            [header[0], header[1], header[3]] + row,
            header + [block("缺少节次", 150, 200)],
            header + [block("第1、3节", 50, 200), row[1]],
            header + [block("第1节", 50, 200), block("周一 第2节 英语", 350, 200)]
        ]
        for blocks in inputs {
            let page = TimetableScanLayout.page(blocks)
            #expect(!page.restoredColumns)
            #expect(page.text == page.original)
            #expect(blocks.allSatisfy { page.text.contains($0.text) })
        }
    }

    @Test func flatOCRRowsAreReadTopToBottomAndLeftToRightWithoutInventingDays() {
        let page = TimetableScanLayout.page([
            block("大学英语", 200, 100), block("第3-4节", 110, 101),
            block("周一", 30, 160), block("高等数学", 200, 161), block("第1节", 110, 160),
            block("周二", 30, 99)
        ])
        #expect(page.text == "周一 第1节 高等数学\n周二 第3-4节 大学英语")
        #expect(!page.restoredColumns)
        #expect(TimetableTextParser.parseLines(page.text).courses.map(\.weekday) == [0, 1])
        let anotherPage = TimetableScanLayout.page([block("第5节", 50, 120), block("物理", 250, 120)])
        #expect(TimetableTextParser.parseLines(anotherPage.text).courses.isEmpty)
    }

    @Test func pdfWithoutUsableCoordinatesPreservesTheOriginalLineBreaks() {
        let raw = "周三\t第1-2节 高等数学\n周四 第3节 大学英语"
        #expect(TimetableScanLayout.hasScheduleText(raw))
        #expect(!TimetableScanLayout.hasScheduleText("2026 年秋季学期课表\n第 2 页 / 共 5 页"))
        #expect(!TimetableScanLayout.hasScheduleText("第 3 周课表\n周一鸣\n第 2 页"))
        let page = TimetableScanLayout.page([], original: raw)
        #expect(page.text == raw.replacingOccurrences(of: "\t", with: " "))
        #expect(TimetableTextParser.parseLines(page.text).courses.map(\.weekday) == [2, 3])
    }

    @Test func mixedPDFWithOnlyHeadersAndMetadataScansTheVisiblePage() {
        let image = TimetableScanLayout.page([], original: "周四 第3-4节 线性代数")
        for raw in ["", "打印日期：周三", "打印日期：周三 第1节", "星期五", "第3-4节",
                    "节次 周一 周二 周三\n第1-2节\n第3-4节",
                    "周一周二周三周四周五", "周二 第1节 课程名称", "周一 周二 第1节"] {
            #expect(!TimetableScanLayout.hasScheduleText(raw))
            let chosen = TimetableScanLayout.readPDFPage(asImage: false) {
                TimetableScanLayout.page([], original: raw)
            } recognize: { image }
            #expect(chosen.usedVision)
            #expect(chosen.page.text == image.text)
        }
    }

    @Test func automaticPDFFavorsUsableTextAndResolvedGridsWithoutRunningVision() {
        let rows = TimetableScanLayout.page([], original: "打印日期：周三\n周五 第1节 物理实验 1-12周")
        let grid = TimetableScanLayout.page([block("打印日期：周三", 230, 315)] + header
            + [block("第1节", 50, 180), block("物理实验", 350, 180)])
        #expect(grid.restoredColumns)
        for native in [rows, grid] {
            var requestedOCR = false
            let chosen = TimetableScanLayout.readPDFPage(asImage: false) { native } recognize: {
                requestedOCR = true
                return TimetableScanLayout.page([])
            }
            #expect(!requestedOCR)
            #expect(!chosen.usedVision)
            #expect(chosen.page.text == native.text)
        }
    }

    @Test func forcedRescanBypassesNativeContentAndBlankResultsNeverMasqueradeAsNewText() {
        let old = TimetableScanLayout.page([], original: "周三 第2节 大学英语")
        let new = TimetableScanLayout.page([], original: "周三 第2节 大学英语\n周五 第4节 高等数学")
        var readNative = false
        let scanned = TimetableScanLayout.readPDFPage(asImage: true) {
            readNative = true
            return old
        } recognize: { new }
        #expect(!readNative)
        #expect(scanned.usedVision)
        #expect(scanned.page.text == new.text)
        let blank = TimetableScanLayout.readPDFPage(asImage: true) { old } recognize: { TimetableScanLayout.page([]) }
        #expect(blank.page.text.isEmpty)
        let incomplete = TimetableScanLayout.page([], original: "第1节 实验设计")
        let fallback = TimetableScanLayout.readPDFPage(asImage: false) { incomplete } recognize: { TimetableScanLayout.page([]) }
        #expect(!fallback.usedVision)
        #expect(fallback.page.text == incomplete.text)
    }

    @Test func cropRoundsInwardAndNeverFallsBackToUncroppedContent() {
        let size = CGSize(width: 501, height: 1001)
        #expect(TimetableScanCrop().rect(in: size) == CGRect(origin: .zero, size: size))
        let crop = TimetableScanCrop(top: 10, bottom: 20, left: 5, right: 10)
        #expect(crop.rect(in: size) == CGRect(x: 26, y: 101, width: 424, height: 699))
        #expect(TimetableScanCrop(top: 90, bottom: 10).rect(in: size) == nil)
        #expect(TimetableScanCrop(left: -1).rect(in: size) == nil)
        #expect(TimetableScanCrop(right: .nan).rect(in: size) == nil)
        #expect(crop.rect(in: .zero) == nil)
    }

    @Test func onlySelectedPDFPagesInSourceOrderAndBoundedImagesAreAccepted() {
        #expect(TimetableScanLimit.pageOrder([5, 0, 2], count: 8) == [0, 2, 5])
        #expect(TimetableScanLimit.pageOrder([], count: 2) == nil)
        #expect(TimetableScanLimit.pageOrder([-1, 1], count: 2) == nil)
        #expect(TimetableScanLimit.pageOrder([0, 2], count: 2) == nil)
        #expect(TimetableScanLimit.pageOrder([0], count: TimetableScanLimit.pages + 1) == nil)
        #expect(TimetableScanLimit.acceptsImage(width: 10_000, height: 5_000))
        #expect(!TimetableScanLimit.acceptsImage(width: 10_000, height: 5_001))
        #expect(!TimetableScanLimit.acceptsImage(width: 16_001, height: 5))
        #expect(!TimetableScanLimit.acceptsImage(width: Int.max, height: Int.max))
        #expect(!TimetableScanLimit.acceptsImage(width: 0, height: 1))
    }
}
