#if targetEnvironment(simulator)
import Foundation

extension PreviewStore {
    /// The native UI suite exercises the actual store and screens without seeding personal data.
    func configureInkPreview(_ scene: String) {
        guard isPreview, var term = termContents[activeTermID] else { return }
        func classOn(_ weekday: Int, _ title: String) -> DemoCourse {
            DemoCourse(id: "reference-\(weekday)", title: title, room: "实验楼 102", teacher: "",
                       weekday: weekday, startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35", color: .green)
        }
        switch scene {
        case "empty": term.courses = []
        case "tasks", "done":
            term.courses.removeAll { $0.weekday == 1 }
            let literature = classOn(3, "现代文学")
            term.courses.append(literature)
            term.courseTasks = [CourseTask(courseID: literature.id, title: "交读书笔记",
                                           due: ScheduleRules.date(day: now, time: "20:00"), isCompleted: scene == "done")]
        case "regular", "moved", "active":
            let lab = classOn(4, "物理实验")
            term.courses.append(lab)
            term.courseTasks = [CourseTask(courseID: lab.id, title: "交实验报告", due: ScheduleRules.date(day: now, time: "18:00"))]
            if scene == "moved", let i = term.courses.firstIndex(where: { $0.id == "english-mon" }) {
                term.courses[i] = DemoCourse(id: "english-mon", title: "大学英语", room: "B205", teacher: "林老师",
                                            weekday: 0, startPeriod: 3, endPeriod: 4, startTime: "10:00", endTime: "11:35", color: .purple)
                let day = date(week: 8)
                term.exceptions.append(CourseException(courseID: "english-mon", day: day,
                    start: ScheduleRules.date(day: day, time: "10:00"), end: ScheduleRules.date(day: day, time: "11:35"), room: "C406"))
            }
        default: return
        }
        termContents[activeTermID] = term
    }
}
#endif
