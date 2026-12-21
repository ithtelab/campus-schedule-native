import SwiftUI
import WidgetKit

struct ExamWidgetContent: View {
    let family: WidgetFamily
    let session: ExamSession?
    let date: Date
    let appearance: AppearancePreferences
    var role: ScheduleRole? = nil
    var termID: String? = nil

    var featured: Bool {
        guard let session else { return false }
        let remaining = session.start.timeIntervalSince(date)
        return remaining > 0 && remaining <= SmartAgenda.examLead
    }

    var body: some View {
        Group {
            if let session { content(session) }
            else { empty }
        }
        .inkWidgetContrast(family: family, featured: featured)
        .containerBackground(for: .widget) {
            InkWidgetBackground(family: family, featured: featured)
        }
        .widgetURL(ExamDeepLink.url(examID: session?.id, termID: session?.termID ?? termID))
    }

    @ViewBuilder private func content(_ exam: ExamSession) -> some View {
        let active = exam.start <= date
        let day = exam.dateLabel(relativeTo: date)
        let time = ScheduleRules.time(active ? exam.end : exam.start)
        let teaching = role == .teacher ? WidgetTeachingClock(exam: exam, now: date) : nil
        let when = teaching?.status ?? (active ? "考试中 · \(time) 结束" : "\(day) \(time) 开考")
        let voice = [when, exam.title, exam.location].filter { !$0.isEmpty }.joined(separator: "，")
        let story = InkWidgetStory(
            status: when, headline: exam.title, detail: NowStatus.shorten(exam.room),
            scene: active ? .desk : .exam, symbol: "graduationcap",
            seat: exam.seat.isEmpty ? nil : "座位 \(exam.seat)", spoken: voice, compactStatus: teaching?.compact
        )
        switch family {
        case .accessoryInline:
            Text("\(teaching?.compact ?? when) · \(exam.title)").accessibilityLabel(voice)
        case .accessoryCircular:
            let label = active ? "结束" : day == "今天" ? "开考" : day
            InkWidgetDial(label: teaching?.dialAction ?? label, value: time, voice: voice,
                          badge: appearance.density.showsCharacter ? .exam : nil, roleLabel: teaching?.dialRole)
        case .accessoryRectangular:
            InkWidgetLockRow(story: story, appearance: appearance)
        default:
            InkWidgetDesktop(small: family == .systemSmall, story: story, appearance: appearance)
        }
    }

    @ViewBuilder private var empty: some View {
        let message = InkWidgetStory(status: role == .teacher ? "授课 · 最近考试" : "最近考试",
                                     headline: "暂无考试安排", detail: "轻点查看考试列表", scene: .empty)
        switch family {
        case .accessoryInline:
            Text(role == .teacher ? "授课 · 暂无考试" : message.headline)
        case .accessoryCircular:
            if role == .teacher {
                InkWidgetDial(label: "授课考试", value: "暂无", voice: message.voice)
            } else {
                Image(systemName: "graduationcap").font(.headline).accessibilityLabel(message.headline)
            }
        case .accessoryRectangular:
            InkWidgetLockRow(story: message, appearance: appearance)
        default:
            InkWidgetDesktop(small: family == .systemSmall, story: message, appearance: appearance)
        }
    }
}
