#if targetEnvironment(simulator)
import SwiftUI
import WidgetKit

/// 画廊和生产扩展复用同一内容视图。这里的边距及外框仅近似系统宿主。
struct WidgetGalleryView: View {
    private let mode = ProcessInfo.processInfo.environment["CAMPUS_WIDGET_PREVIEW"] ?? "home"
    private let appearance = AppearancePreferences.simulatorPreview
    private let calendar = ScheduleRules.calendar
    private var day: Date { calendar.date(from: DateComponents(year: 2026, month: 10, day: 26))! }
    private func at(_ clock: String, offset: Int = 0) -> Date {
        let date = calendar.date(byAdding: .day, value: offset, to: day)!
        return ScheduleRules.date(day: date, time: clock)!
    }

    private var english: CourseOccurrence {
        CourseOccurrence(id: "english", courseID: "english", title: "大学英语", room: "B205",
                         start: at("10:00"), end: at("11:35"))
    }

    private var changed: CourseOccurrence {
        var item = english
        item.room = "C406"
        item.originalRoom = "B205"
        item.wasRescheduled = true
        return item
    }

    private var mathematics: CourseOccurrence {
        CourseOccurrence(id: "math", courseID: "math", title: "高等数学", room: "A302",
                         start: at("08:00", offset: 1), end: at("09:35", offset: 1))
    }

    private var courses: [CourseOccurrence] {
        var next = english
        next.teacher = "陈老师"
        let design = CourseOccurrence(id: "design", courseID: "design", title: "设计基础", room: "艺术楼 401",
                                      start: at("14:00"), end: at("15:35"))
        let lab = CourseOccurrence(id: "lab", courseID: "lab", title: "物理实验", room: "实验楼 308",
                                   start: at("16:00"), end: at("17:35"))
        return [next, design, lab, mathematics]
    }

    private var exam: ExamSession {
        let item = Exam(courseTitle: "大学物理", date: day, startTime: "10:30", endTime: "12:30",
                        room: "教学楼 A · 302", seatNumber: "17")
        return ExamSession(exam: item, termID: "preview-term")!
    }

    private var relationship: Milestone {
        Milestone(title: "我们的恋爱日", date: at("00:00", offset: -365), direction: .countUp,
                  category: .relationship, pinned: true)
    }

    private var task: AgendaTask {
        AgendaTask(id: "report", courseID: "literature", courseTitle: "现代文学",
                   title: "交读书笔记", due: at("20:00"))
    }

    private var title: String {
        switch mode {
        case "lock": "锁屏组件"
        case "exam": "最近考试"
        case "smart-agenda": "智能课间"
        case "milestone": "纪念事件"
        case "large": "课程与后续安排"
        case "long": "长标题与大字"
        case "empty": "空状态"
        case "accented": "着色布局"
        default: "桌面课表"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    switch mode {
                    case "lock": lockExamples
                    case "exam": examExamples
                    case "smart-agenda": smartExamples
                    case "milestone": milestoneExamples
                    case "large": largeExamples
                    case "long": longExamples
                    case "empty": emptyExamples
                    default: homeExamples
                    }
                    Text("内容布局预览 · 系统边距、着色及交互需在组件宿主验证")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 16).frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGray4))
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        }
        .environment(\.timeZone, calendar.timeZone)
    }

    private var homeExamples: some View {
        Group {
            schedule(.systemMedium, [changed])
            HStack(spacing: 16) {
                schedule(.systemSmall, [mathematics])
                smart(.systemSmall, courses: [], tasks: [task], now: "18:05")
            }
            schedule(.systemMedium, [english], now: "10:42")
            schedule(.systemMedium, courses, now: "09:55", responding: true)
        }
    }

    private var largeExamples: some View {
        Group {
            schedule(.systemLarge, courses)
            HStack(spacing: 16) {
                schedule(.systemSmall, [english], now: "09:55")
                schedule(.systemSmall, [english], now: "09:55", responding: true)
            }
            schedule(.systemMedium, [english], now: "17:50")
        }
    }

    private var smartExamples: some View {
        Group {
            smart(.systemMedium, courses: [changed], tasks: [task])
            HStack(spacing: 16) {
                smart(.systemSmall, courses: courses, exams: [exam])
                smart(.systemSmall, courses: [], milestones: [relationship])
            }
            smart(.systemMedium, courses: courses, tasks: [task], now: "10:40")
            smart(.systemMedium, courses: [], tasks: [task], milestones: [relationship], now: "18:30")
        }
    }

    private var lockExamples: some View {
        VStack(spacing: 18) {
            schedule(.accessoryInline, [changed])
            HStack(spacing: 10) {
                schedule(.accessoryRectangular, [changed])
                schedule(.accessoryRectangular, [english], now: "10:42")
            }
            HStack(spacing: 14) {
                schedule(.accessoryCircular, [mathematics])
                examination(.accessoryCircular)
                smart(.accessoryCircular, courses: courses, now: "10:55")
                milestone(.accessoryCircular, relationship)
            }
            HStack(spacing: 10) {
                examination(.accessoryRectangular)
                milestone(.accessoryRectangular, relationship)
            }
            HStack(spacing: 10) {
                smart(.accessoryRectangular, courses: courses, tasks: [task])
                schedule(.accessoryRectangular, [])
            }
            examination(.accessoryInline)
            milestone(.accessoryInline, relationship)
            smart(.accessoryInline, courses: [], tasks: [task], now: "18:15")
        }
    }

    private var examExamples: some View {
        Group {
            examination(.systemMedium)
            HStack(spacing: 16) {
                examination(.systemSmall, now: "08:10")
                examination(.systemSmall, now: "11:05")
            }
            examination(.systemMedium, now: "11:05")
            HStack(spacing: 16) {
                examination(.accessoryRectangular)
                examination(.accessoryCircular)
            }
            examination(.accessoryInline)
        }
    }

    private var milestoneExamples: some View {
        let upcoming = Milestone(title: "回家", date: at("00:00", offset: 3))
        let birthday = Milestone(title: "今天我生日", date: day, category: .birthday)
        let graduation = Milestone(title: "毕业典礼", date: at("00:00", offset: 210), category: .graduation)
        return Group {
            milestone(.systemMedium, relationship)
            HStack(spacing: 16) {
                milestone(.systemSmall, upcoming)
                milestone(.systemSmall, birthday)
            }
            milestone(.systemMedium, graduation)
            HStack(spacing: 16) {
                milestone(.accessoryRectangular, relationship)
                milestone(.accessoryCircular, upcoming)
            }
            milestone(.accessoryInline, graduation)
        }
    }

    private var longExamples: some View {
        var item = changed
        item.title = "面向对象的软件工程基础与项目实践"
        item.room = "南校区综合实验中心西楼 402"
        let exam = Exam(courseTitle: "思想道德与法治课程期末考试", date: day,
                        startTime: "10:30", endTime: "12:30", room: "综合教学楼北区 501", seatNumber: "23")
        let session = ExamSession(exam: exam, termID: "preview")
        return VStack(spacing: 16) {
            schedule(.systemMedium, [item])
            HStack(spacing: 16) {
                schedule(.systemSmall, [item])
                smart(.systemSmall, courses: [], exams: session.map { [$0] } ?? [])
            }
            HStack(spacing: 16) {
                schedule(.accessoryRectangular, [item])
                smart(.accessoryRectangular, courses: [], exams: session.map { [$0] } ?? [])
            }
            schedule(.systemMedium, courses, now: "10:30")
        }
        .environment(\.dynamicTypeSize, .xxLarge)
    }

    private var emptyExamples: some View {
        Group {
            schedule(.systemMedium, [])
            HStack(spacing: 16) {
                examination(.systemSmall, now: "15:00")
                milestone(.systemSmall, nil, selected: true)
            }
            smart(.systemMedium, courses: [])
            HStack(spacing: 14) {
                schedule(.accessoryCircular, [])
                examination(.accessoryCircular, now: "15:00")
                smart(.accessoryCircular, courses: [])
                milestone(.accessoryCircular, nil)
            }
            HStack(spacing: 16) {
                schedule(.systemSmall, [], hasSavedCourses: true)
                schedule(.systemSmall, [], hasSavedCourses: nil)
            }
        }
    }

    private func schedule(_ family: WidgetFamily, _ values: [CourseOccurrence],
                          now: String = "09:41", responding: Bool = false, hasSavedCourses: Bool? = false) -> some View {
        let date = at(now)
        let context = CampusScheduleContext.make(items: values, now: date, leadMinutes: 10)
        let state = CampusWidgetCharacterPlan.toggled(context: context, now: date, previous: nil)
        let entry = ScheduleEntry(date: date, courses: values, interaction: responding ? state : nil, appearance: appearance,
                                  hasSavedCourses: values.isEmpty ? hasSavedCourses : true)
        return preview(family, featured: entry.inkHighlightsChange) {
            ScheduleWidgetContent(family: family, entry: entry)
        }
    }

    private func examination(_ family: WidgetFamily, now: String = "09:55") -> some View {
        let date = at(now)
        let session = ExamPlan.nextSession([exam], now: date)
        let view = ExamWidgetContent(family: family, session: session, date: date, appearance: appearance)
        return preview(family, featured: view.featured) { view }
    }

    private func smart(_ family: WidgetFamily, courses: [CourseOccurrence], exams: [ExamSession] = [],
                       tasks: [AgendaTask] = [], milestones: [Milestone] = [], now: String = "09:55") -> some View {
        let selection = SmartAgenda.select(courses: courses, exams: exams, tasks: tasks, milestones: milestones,
                                           now: at(now), leadMinutes: 10,
                                           options: .init(allowTasks: true, allowMilestones: true))
        let view = SmartAgendaWidgetContent(family: family, selection: selection, appearance: appearance)
        return preview(family, featured: view.featured) { view }
    }

    private func milestone(_ family: WidgetFamily, _ item: Milestone?, selected: Bool = false) -> some View {
        preview(family) {
            InkMilestoneWidgetContent(family: family, item: item, date: at("09:41"),
                                      wasSelected: selected, appearance: appearance)
        }
    }

    private func preview<Content: View>(_ family: WidgetFamily, featured: Bool = false,
                                        @ViewBuilder content: () -> Content) -> some View {
        let size: CGSize
        switch family {
        case .systemSmall: size = CGSize(width: 162, height: 162)
        case .systemMedium: size = CGSize(width: 340, height: 162)
        case .systemLarge: size = CGSize(width: 340, height: 342)
        case .accessoryInline: size = CGSize(width: 326, height: 30)
        case .accessoryCircular: size = CGSize(width: 66, height: 66)
        default: size = CGSize(width: 156, height: 70)
        }
        let rendering: WidgetRenderingMode = family.isInkAccessory ? .vibrant : mode == "accented" ? .accented : .fullColor
        let corners = family == .accessoryCircular ? 33.0 : family.isInkAccessory ? 14.0 : 24.0
        return content()
            .environment(\.widgetRenderingMode, rendering)
            .padding(family.isInkAccessory ? 5 : 16)
            .frame(width: size.width, height: size.height, alignment: .leading)
            .background {
                if rendering == .fullColor {
                    InkWidgetBackground(family: family, featured: featured)
                } else {
                    Color(uiColor: .secondarySystemBackground)
                }
            }
            .clipShape(.rect(cornerRadius: corners))
            .allowsHitTesting(false)
    }
}
#endif
