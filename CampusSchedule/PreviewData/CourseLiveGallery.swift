#if targetEnvironment(simulator)
import SwiftUI
import UIKit
@preconcurrency import ActivityKit

/// 直接复用扩展视图。这里的边框仅模拟系统容器，不代表真机锁屏的可用高度或实际刷新时间。
struct CourseLiveGallery: View {
    // 对齐截图脚本设置的状态栏时钟，避免 CI 当地时间导致板上时间互相矛盾。
    private let now = ScheduleRules.date(day: Date(), time: "09:41") ?? Date()
    private let appearance = AppearancePreferences.simulatorPreview
    private let mode = ProcessInfo.processInfo.environment["CAMPUS_LIVE_PREVIEW"] ?? "1"

    private enum Sample: String, CaseIterable {
        case upcoming, inClass, changed, transfer, ended, stale, long
        case teachingSoon, teachingNow, teachingEnded, teachingStale
    }

    private func example(_ sample: Sample) -> CourseLiveDisplay {
        let started = sample == .inClass || sample == .transfer || sample == .teachingNow
        let ended = sample == .ended || sample == .teachingEnded
        let start = now.addingTimeInterval(ended ? -6060 : started ? -3060 : 1140)
        let adjusted = sample == .changed || sample == .teachingSoon
        let teaching = [Sample.teachingSoon, .teachingNow, .teachingEnded, .teachingStale].contains(sample)
        let transfer = sample == .transfer || sample == .teachingNow
        let long = sample == .long
        let course = CourseOccurrence(
            id: "preview-\(sample.rawValue)", courseID: "preview-english",
            title: long ? "大学英语视听说与学术交流" : "大学英语",
            room: long ? "第二教学楼北区 1205" : adjusted ? "C406" : "B205",
            teacher: teaching ? "" : long ? "李老师、周老师" : "李老师",
            start: start, end: start.addingTimeInterval(5700),
            nextTitle: transfer ? "设计基础" : nil,
            nextRoom: transfer ? "艺术楼 401" : nil,
            wasRescheduled: adjusted, originalRoom: adjusted ? "B205" : nil,
            isTeaching: teaching ? true : nil
        )
        var display = CourseLiveDisplay(course: course, appearance: appearance, now: now,
                                        isStale: sample == .stale || sample == .teachingStale || ended)
        display.previewDate = now
        return display
    }

    private var samples: (Sample, Sample) {
        switch mode {
        case "teaching": (.teachingSoon, .teachingNow)
        case "change": (.changed, .transfer)
        case "ended": (.ended, .stale)
        default: (.upcoming, .inClass)
        }
    }

    var body: some View {
        let first = example(samples.0)
        let second = example(samples.1)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("锁屏 · 浅色与深色").font(.headline)
                    card(first, scheme: .light)
                    card(second, scheme: .dark)
                    Text("灵动岛 · 紧凑与最小").font(.headline)
                    compact(first)
                    compact(second)
                    Text("长按展开").font(.headline)
                    expanded(mode == "1" || mode == "teaching" ? second : first)
                    if mode == "ended" {
                        Text("长课名与大字").font(.headline)
                        card(example(.long), scheme: .light).environment(\.dynamicTypeSize, .accessibility1)
                    }
                    Text("复用扩展内容，系统容器为模拟示意。").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("实时活动").navigationBarTitleDisplayMode(.inline)
            .task { if mode == "1" { verifyLayout() } }
        }
    }

    private func card(_ display: CourseLiveDisplay, scheme: ColorScheme) -> some View {
        CourseLiveCard(display: display)
            .background(scheme == .dark ? Color(white: 0.09) : .white, in: .rect(cornerRadius: 24))
            .environment(\.colorScheme, scheme)
            .allowsHitTesting(false)
    }

    private func compact(_ display: CourseLiveDisplay) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                CourseIslandMark(display: display)
                Spacer().frame(width: 88)
                CourseIslandTrailing(display: display).frame(width: 36)
            }
            .padding(.horizontal, 12).frame(height: 36).background(.black, in: Capsule())
            CourseIslandMark(display: display).frame(width: 36, height: 36).background(.black, in: Circle())
            Text(display.timeLabel).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func expanded(_ display: CourseLiveDisplay) -> some View {
        VStack(spacing: 8) {
            HStack {
                CourseIslandHeading(display: display)
                Spacer()
                CourseLiveRelativeTime(display: display)
                    .font(.caption.weight(.semibold)).multilineTextAlignment(.trailing)
                    .frame(width: 84, alignment: .trailing)
            }
            CourseIslandExpanded(display: display)
        }
        .padding(16)
        .foregroundStyle(.white)
        .background(.black, in: .rect(cornerRadius: 28))
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
    }

    @MainActor private func verifyLayout() {
        var results: [String] = []
        do {
            var item = example(.teachingSoon).content.course
            item.teacher = "旧学期教师"
            let attributes = CourseActivityAttributes(course: item, termID: "teacher-semester")
            let state = CourseActivityAttributes.ContentState(course: item, appearance: appearance, scheduledAt: now, now: now)
            let restored = try JSONDecoder().decode(CourseActivityAttributes.ContentState.self, from: JSONEncoder().encode(state))
            let display = CourseLiveDisplay(attributes: attributes, state: restored, stale: false)
            let teachingOK = attributes.teacher.isEmpty && display.content.course.teacher.isEmpty
                && display.content.isTeaching && display.content.course.termID == "teacher-semester"
                && restored.scheduledStart == now && restored.originalRoom == "B205"
            results.append("\(teachingOK ? "PASS" : "FAIL"): teaching activity keeps role without private details")
            let old = try JSONDecoder().decode(CourseActivityAttributes.ContentState.self, from: Data(#"{"end":0}"#.utf8))
            results.append("\(old.isTeaching == nil ? "PASS" : "FAIL"): old activity has no teaching flag")
        } catch { results.append("FAIL: activity state could not be decoded") }
        for sample in Sample.allCases {
            for size in [DynamicTypeSize.large, .accessibility1] {
                let view = CourseLiveCard(display: example(sample)).environment(\.dynamicTypeSize, size)
                let host = UIHostingController(rootView: view)
                let measured = host.sizeThatFits(in: CGSize(width: 292, height: 1000))
                let fits = measured.height > 0 && measured.height <= 154 && measured.width <= 293
                results.append("\(fits ? "PASS" : "FAIL"): \(sample.rawValue) \(size), \(measured)")
            }
        }
        try? results.joined(separator: "\n").write(
            to: URL.documentsDirectory.appendingPathComponent("live-layout-smoke.txt"),
            atomically: true, encoding: .utf8
        )
    }
}
#endif
