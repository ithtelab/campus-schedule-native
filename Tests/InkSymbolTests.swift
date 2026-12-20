import Foundation
import Testing
@testable import ScheduleCore

struct InkSymbolTests {
    @Test func courseBadgesFollowSubjectAndNotClassNumber() {
        let examples: [(String, InkSymbol)] = [
            ("设计基础", .design), ("大学物理实验（上）", .laboratory),
            ("高等数学A（2）", .math), ("大学英语（3）", .language),
            ("C 语言程序设计", .computing), ("大学物理", .physics),
            ("体育选项·游泳", .sport), ("西方音乐鉴赏", .music),
            ("现代文学", .literature), ("微观经济学", .economics),
            ("机械设计原理", .engineering), ("临床医学", .medicine),
            ("中国美术史", .art), ("宪法学", .law), ("中国近现代史纲要", .history),
            ("细胞生物学", .biology), ("世界地理", .geography),
            ("大学生心理健康教育", .psychology), ("建筑设计", .architecture)
        ]
        for (title, expected) in examples {
            #expect(InkSymbol.course(title) == expected)
        }
    }

    @Test func importedNamesHandleWhitespaceCaseAndFullWidthCharacters() {
        #expect(InkSymbol.course("  高 等\n数　学［上］") == .math)
        #expect(InkSymbol.course("Ｃ语言") == .computing)
        #expect(InkSymbol.course("Ｐｙｔｈｏｎ基础") == .computing)
        #expect(InkSymbol.course("DESIGN Fundamentals") == .design)
        #expect(InkSymbol.course("Applied Physics Lab 101") == .laboratory)
        #expect(InkSymbol.course("高數 / Calculus II") == .math)
    }

    @Test func unknownAndPartialWordsUseNeutralBook() {
        for name in ["", "\t　", "班会", "A302", "Smart Cities", "Open Seminar", "Clubwork", "Training"] {
            #expect(InkSymbol.course(name) == .course)
        }
    }

    @Test func eventGlyphUsesCategoryEvenWhenTitleCouldBeAClassName() {
        var event = Milestone(title: "大学英语", date: Date(timeIntervalSince1970: 0))
        let expected: [Milestone.Category: InkSymbol] = [
            .exam: .exam, .birthday: .birthday, .enrollment: .enrollment,
            .graduation: .graduation, .relationship: .love, .personal: .countdown, .custom: .countdown
        ]
        for category in Milestone.Category.allCases {
            event.category = category
            event.direction = .countdown
            #expect(InkSymbol.milestone(event) == expected[category])
            event.direction = .countUp
            let result: InkSymbol? = category == .personal || category == .custom ? .milestone : expected[category]
            #expect(InkSymbol.milestone(event) == result)
        }
    }
}
