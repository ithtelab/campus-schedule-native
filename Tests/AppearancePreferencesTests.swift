import Foundation
import Testing
@testable import ScheduleCore

struct AppearancePreferencesTests {
    @Test(arguments: CampusTheme.allCases)
    func legacyStickerThemeRecoversTextureAndKeepsPreferences(_ texture: CampusTheme) throws {
        let data = Data("""
        {"persona":"boy","theme":"blueStickers","monochromeTexture":"\(texture.rawValue)","density":"rich","effects":"staticOnly"}
        """.utf8)
        let restored = try JSONDecoder().decode(AppearancePreferences.self, from: data)
        #expect(restored == AppearancePreferences(persona: .boy, theme: texture, density: .rich, effects: .staticOnly))
        let encoded = try JSONEncoder().encode(restored)
        let fields = try JSONDecoder().decode([String: String].self, from: encoded)
        #expect(fields["theme"] == texture.rawValue)
        #expect(fields["monochromeTexture"] == nil)
        let reloaded = try JSONDecoder().decode(AppearancePreferences.self, from: encoded)
        #expect(reloaded == restored)
    }

    @Test(arguments: [
        #"{"theme":"blueStickers","density":"off"}"#,
        #"{"theme":"blueStickers","density":"off","monochromeTexture":"blueStickers"}"#,
        #"{"theme":"blueStickers","density":"off","monochromeTexture":7}"#
    ])
    func incompleteLegacyPreferencesKeepIndependentChoices(_ input: String) throws {
        let decoded = try JSONDecoder().decode(AppearancePreferences.self, from: Data(input.utf8))
        #expect(decoded == AppearancePreferences(theme: .paper, density: .off))
    }

    @Test func explicitTextureWinsOverLegacyChoice() throws {
        let json = #"{"persona":"cat","theme":"notebook","monochromeTexture":"chalkboard"}"#
        let decoded = try JSONDecoder().decode(AppearancePreferences.self, from: Data(json.utf8))
        #expect(decoded == AppearancePreferences(persona: .cat, theme: .notebook))
        #expect(CampusTheme.allCases == [.paper, .notebook, .chalkboard])
    }

    @Test func interactionRespectsEffectsAndDensity() {
        var restored = AppearancePreferences(effects: .staticOnly)
        #expect(!restored.allowsCharacterInteraction)
        restored.effects = .followSchedule
        #expect(restored.allowsCharacterInteraction)
        restored.density = .off
        #expect(!restored.allowsCharacterInteraction)
    }

    @Test func defaultsToStudentAndPaper() {
        let preferences = AppearancePreferences()
        #expect(preferences.theme == .paper)
        #expect(preferences.density == .light)
        #expect(preferences.effects == .followSchedule)
    }

    @Test func roundTripsThroughJSON() throws {
        let preferences = AppearancePreferences(persona: .boy, theme: .notebook,
                                               density: .off, effects: .staticOnly)
        let data = try JSONEncoder().encode(preferences)
        let decoded = try JSONDecoder().decode(AppearancePreferences.self, from: data)
        #expect(decoded == preferences)
    }

    @Test func unknownEnumFallsBackInsteadOfFailing() throws {
        // 未来版本写入了当前不认识的枚举值，不能整份外观偏好失效。
        let json = """
        {"persona":"mecha","theme":"paper2","density":"light","effects":"followSchedule"}
        """
        let decoded = try JSONDecoder().decode(AppearancePreferences.self, from: Data(json.utf8))
        #expect(decoded.persona == .fallback)
        #expect(decoded.theme == .fallback)
    }

    @Test func missingFieldsUseDefaults() throws {
        let json = "{}"
        let decoded = try JSONDecoder().decode(AppearancePreferences.self, from: Data(json.utf8))
        #expect(decoded == AppearancePreferences())
    }

    @Test func unavailablePersonaIsNormalized() throws {
        let json = """
        {"persona":"teacher","theme":"paper","density":"light","effects":"followSchedule"}
        """
        let decoded = try JSONDecoder().decode(AppearancePreferences.self, from: Data(json.utf8))
        #expect(decoded.persona == .fallback)
    }

    @Test func onlyDrawnPersonasAreSelectable() {
        #expect(CampusPersona.girl.isAvailable)
        #expect(CampusPersona.boy.isAvailable)
        #expect(!CampusPersona.teacher.isAvailable)
        #expect(CampusPersona.cat.isAvailable)
    }

    @Test func simulatorPreviewsResolveAllFourSettings() {
        let preview = AppearancePreferences.preview(environment: [
            "CAMPUS_PREVIEW_PERSONA": "cat",
            "CAMPUS_PREVIEW_THEME": "chalkboard",
            "CAMPUS_PREVIEW_DENSITY": "rich",
            "CAMPUS_PREVIEW_EFFECTS": "staticOnly"
        ])
        #expect(preview == AppearancePreferences(persona: .cat, theme: .chalkboard, density: .rich, effects: .staticOnly))
        let unavailable = AppearancePreferences.preview(environment: ["CAMPUS_PREVIEW_PERSONA": "teacher"])
        #expect(unavailable == AppearancePreferences())
    }

    @Test func densityOffHidesCharacterButKeepsContent() {
        #expect(!DecorationDensity.off.showsCharacter)
        #expect(DecorationDensity.light.showsCharacter)
        #expect(DecorationDensity.rich.showsCharacter)
    }
}

struct MilestoneFormatTests {
    func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        MilestoneCounter.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 9))!
    }

    @Test func todaySaysJustToday() {
        let item = Milestone(title: "毕业", date: day(2027, 6, 20))
        let reading = MilestoneCounter.read(item, now: day(2027, 6, 20))
        #expect(MilestoneFormat.primary(item, reading: reading) == "就是今天")
        #expect(MilestoneFormat.number(reading) == "今天")
        #expect(MilestoneFormat.sentence(item, reading: reading) == "毕业就是今天")
    }

    @Test func countdownWording() {
        let item = Milestone(title: "毕业", date: day(2027, 6, 20))
        let reading = MilestoneCounter.read(item, now: day(2027, 6, 10))
        #expect(MilestoneFormat.primary(item, reading: reading) == "10 天")
        #expect(MilestoneFormat.counterCaption(item, reading: reading) == "还有")
        #expect(MilestoneFormat.number(reading) == "10 天")
        #expect(MilestoneFormat.sentence(item, reading: reading) == "距毕业还有 10 天")
    }

    @Test func countUpWording() {
        let item = Milestone(title: "相识", date: day(2026, 6, 20), direction: .countUp)
        let reading = MilestoneCounter.read(item, now: day(2027, 6, 20))
        #expect(MilestoneFormat.sentence(item, reading: reading) == "相识第 365 天")
    }

    @Test func archivedWordingUsesPastTense() {
        let item = Milestone(title: "入学", date: day(2024, 9, 1))
        let reading = MilestoneCounter.read(item, now: day(2027, 9, 2))
        #expect(MilestoneFormat.sentence(item, reading: reading).contains("已过去"))
    }

    @Test func dateTextAddsYearWhenNotThisYear() {
        let text = MilestoneFormat.dateText(day(2028, 3, 15), relativeTo: day(2027, 1, 1))
        #expect(text == "2028 年 3 月 15 日")
        let sameYear = MilestoneFormat.dateText(day(2027, 3, 15), relativeTo: day(2027, 1, 1))
        #expect(sameYear == "3 月 15 日")
    }

    @Test func emptyTitleGetsReadableFallback() {
        let item = Milestone(title: "", date: day(2027, 6, 20))
        let reading = MilestoneCounter.read(item, now: day(2027, 6, 19))
        #expect(MilestoneFormat.sentence(item, reading: reading) == "距这件事还有 1 天")
    }

    @Test func relationshipHighlightUsesElapsedDaysAndHonorsEventMode() {
        let start = day(2025, 1, 1)
        var item = Milestone(title: "我们的恋爱日", date: start, direction: .countUp, category: .relationship)
        let calendar = MilestoneCounter.calendar
        func reading(after days: Int) -> MilestoneReading {
            MilestoneCounter.read(item, now: calendar.date(byAdding: .day, value: days, to: start)!)
        }
        #expect(MilestoneFormat.relationshipHighlight(item, reading: reading(after: -1)) == nil)
        #expect(MilestoneFormat.relationshipHighlight(item, reading: reading(after: 99)) == "距离百日纪念还有 1 天")
        #expect(MilestoneFormat.relationshipHighlight(item, reading: reading(after: 100)) == "今天是百日纪念")
        #expect(MilestoneFormat.relationshipHighlight(item, reading: reading(after: 520)) == "今天是520 天纪念")
        #expect(MilestoneFormat.relationshipHighlight(item, reading: reading(after: 1315)) == nil)
        item.repeatsAnnually = true
        #expect(MilestoneFormat.relationshipHighlight(item, reading: reading(after: 100)) == nil)
    }

    @Test func relationshipCounterKeepsTheUnitWithTheNumber() {
        let item = Milestone(title: "我们的恋爱日", date: day(2026, 11, 4), direction: .countUp, category: .relationship)
        let reading = MilestoneCounter.read(item, now: day(2026, 11, 5))
        #expect(MilestoneFormat.counterCaption(item, reading: reading) == "一起走过")
        #expect(MilestoneFormat.number(reading) == "1 天")
        #expect(MilestoneFormat.sentence(item, reading: reading) == "我们的恋爱日，一起走过 1 天")
    }
}
