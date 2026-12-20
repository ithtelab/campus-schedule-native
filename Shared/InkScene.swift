#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit

/// The same horizon serves as a corridor, a writing desk or a seat.
/// Geometry is deterministic so an archived WidgetKit view can render it without a timer.
enum InkSceneKind: String, Sendable, CaseIterable {
    case corridor, stairs, desk, homework, bench, reading, exam, sunrise, books
    case celebration, love, birthday, countdown, empty

    static func course(_ course: CourseOccurrence, now: Date) -> Self {
        if now >= course.end { return .bench }
        if now >= course.start { return .desk }
        if CourseLivePlan.changedFrom(course) != nil { return .stairs }
        return course.start.timeIntervalSince(now) > 90 * 60 ? .reading : .corridor
    }
}

struct InkScene: View {
    let kind: InkSceneKind
    let persona: CampusPersona
    let density: DecorationDensity
    var ink: Color = .primary
    var paper: Color = Color(uiColor: .systemBackground)
    var response = false
    var compact = false

    var body: some View {
        GeometryReader { frame in
            if density.showsCharacter && frame.size.width > 1 && frame.size.height > 1 {
                let unit = min(frame.size.height / 100, frame.size.width / 88)
                let width = frame.size.width / unit
                InkStage(kind: kind, persona: persona, rich: density.showsExtras, ink: ink, paper: paper,
                         response: response, narrow: compact || width < 178, w: width)
                    .frame(width: width, height: 100)
                    .scaleEffect(unit, anchor: .topLeading)
                    .offset(y: (frame.size.height - 100 * unit) / 2)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct InkStage: View {
    let kind: InkSceneKind
    let persona: CampusPersona
    let rich: Bool
    let ink: Color
    let paper: Color
    let response: Bool
    let narrow: Bool
    let w: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch kind {
            case .corridor: corridor
            case .stairs: stairs
            case .desk, .homework, .reading, .exam: desk
            case .bench: bench
            case .books, .empty: shelf
            case .sunrise: sunrise
            case .love, .birthday, .celebration, .countdown: occasion
            }
        }
    }

    private func figure(_ pose: InkPose, x: CGFloat, bottom: CGFloat, height: CGFloat) -> some View {
        InkFigure(persona: persona, pose: pose, ink: ink, paper: paper, response: response)
            .frame(width: height * 0.6, height: height)
            .position(x: x, y: bottom - height / 2)
    }

    private func arch(_ x: CGFloat, _ base: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Path {
        let r = width / 2
        return Path { p in
            p.move(to: CGPoint(x: x - r, y: base))
            p.addLine(to: CGPoint(x: x - r, y: base - height + r))
            p.addArc(center: CGPoint(x: x, y: base - height + r), radius: r,
                     startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            p.addLine(to: CGPoint(x: x + r, y: base))
            p.closeSubpath()
        }
    }

    private func rule(_ pts: [(CGFloat, CGFloat)], width: CGFloat = 1.3) -> some View {
        Path { p in
            p.addLines(pts.map { CGPoint(x: $0.0, y: $0.1) })
        }.stroke(ink, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func disc(_ centerX: CGFloat, _ centerY: CGFloat, _ diameter: CGFloat) -> some View {
        Circle().fill(ink).frame(width: diameter, height: diameter).position(x: centerX, y: centerY)
    }

    private func glow(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat) -> some View {
        Circle().fill(RadialGradient(colors: [ink.opacity(0.24), ink.opacity(0)],
                                    center: .center, startRadius: 1, endRadius: size / 2))
            .frame(width: size, height: size).position(x: x, y: y)
    }

    private var corridor: some View {
        let doorway = w * (narrow ? 0.82 : 0.87)
        let doorWidth = min(32, w * 0.235)
        let bays = max(2, min(9, Int((w / 78).rounded())))
        let span = w / CGFloat(bays)
        return ZStack(alignment: .topLeading) {
            if !narrow {
                // Even-odd cutouts keep the colonnade part of the silhouette.
                Path { path in
                    path.addRect(CGRect(x: 0, y: 0, width: w, height: 94))
                    for i in 0..<bays {
                        let x = (CGFloat(i) + 0.5) * span
                        path.addPath(arch(x, 94, span * 0.935, 89))
                    }
                }.fill(ink.opacity(rich ? 0.09 : 0.055), style: FillStyle(eoFill: true))
                if rich {
                    ForEach(1..<bays, id: \.self) { i in
                        Capsule().fill(ink.opacity(0.16)).frame(width: span * 0.115, height: 2)
                            .position(x: CGFloat(i) * span, y: 5 + span * 0.47)
                    }
                }
            }
            if rich || !narrow { disc(span * 0.52, 28, narrow ? 9 : 16).opacity(0.95) }
            if rich { glow(doorway, 57, 115) }
            arch(doorway, 94, doorWidth, narrow ? 56 : 70).fill(ink)
            Path { path in
                path.addLines([.init(x: doorway - doorWidth / 2, y: 89),
                               .init(x: doorway - min(w * 0.24, 74), y: 94),
                               .init(x: doorway + doorWidth / 2, y: 94)])
                path.closeSubpath()
            }.fill(ink.opacity(0.38))
            rule([(0,94), (w,94)])
            figure(.walk, x: w * (narrow ? (response ? 0.44 : 0.32) : (response ? 0.63 : 0.49)),
                   bottom: 94, height: narrow ? 69 : 57)
        }
    }

    private var stairs: some View {
        let step = min(22, w * 0.106)
        let door = w * (narrow ? 0.85 : 0.88)
        let x = door - 3.7 * step
        return ZStack(alignment: .topLeading) {
            if rich { glow(door, 42, 82) }
            arch(door, 70, min(32, w * 0.24), narrow ? 56 : 65).fill(ink)
            rule([(1,94), (x,94), (x,86), (x+step,86), (x+step,78),
                  (x+2*step,78), (x+2*step,70), (door,70)])
            if !narrow {
                let post = x - 44
                rule([(post,94), (post,60)])
                RoundedRectangle(cornerRadius: 2).stroke(ink, lineWidth: 1.5)
                    .frame(width: 26, height: 14).position(x: post, y: 53)
                rule([(post - 6,53),(post + 6,53)])
                rule([(post + 2,49),(post + 6,53),(post + 2,57)])
                if rich {
                    disc(post - 40,34,11)
                    disc(post - 55,19,2)
                }
            }
            let start = x - 20
            figure(.walk, x: response && !narrow ? x + 2*step + 19 : start,
                   bottom: response && !narrow ? 70 : 94, height: narrow ? 60 : 65)
        }
    }

    private func bookStack(x: CGFloat, bottom: CGFloat, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<3, id: \.self) { i in
                let right = i != 1
                let y = bottom - (CGFloat(i) + 0.5) * width * 0.176
                let left = x + (right ? 0 : width * 0.09)
                let length = width * (i == 2 ? 0.88 : 1)
                RoundedRectangle(cornerRadius: width * 0.07).fill(ink)
                    .frame(width: length, height: width * 0.176)
                    .position(x: left + length / 2, y: y)
                RoundedRectangle(cornerRadius: width * 0.04).fill(paper)
                    .frame(width: length * 0.42, height: width * 0.116)
                    .position(x: left + length * (right ? 0.76 : 0.24), y: y)
            }
        }
    }

    private func lamp(x: CGFloat, y: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            rule([(x-9,y), (x+9,y)], width: 3)
            rule([(x,y), (x-12,y-32), (x+12,y-48)], width: 2)
            disc(x-12,y-32,5)
            disc(x+12,y-48,4)
            Path { p in
                p.addLines([.init(x: x+11,y: y-47),.init(x: x+16,y: y-52),
                            .init(x: x+27,y: y-45),.init(x: x+16,y: y-37)])
                p.closeSubpath()
            }.fill(ink)
            Path { p in
                p.addLines([.init(x: x+16,y: y-37), .init(x: x+24,y:y),
                            .init(x:x+80,y:y),.init(x:x+27,y:y-45)])
                p.closeSubpath()
            }.fill(LinearGradient(colors: [ink.opacity(0.28), ink.opacity(0.01)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    private var desk: some View {
        let writing = kind != .reading
        let center = w * (narrow ? 0.46 : 0.52)
        let lit = kind == .desk
        return ZStack(alignment: .topLeading) {
            if kind == .exam {
                wallClock(x: w * (narrow ? 0.82 : 0.76), y: 22, radius: narrow ? 11 : 16)
            } else if !lit && (rich || !narrow) {
                let x = w * (narrow ? 0.66 : 0.68)
                disc(x, 40, 70).opacity(0.065)
                if rich {
                    rule([(x+30,19),(x+13,26),(x+4,36),(x-7,37)], width: 1).opacity(0.72)
                    ForEach(0..<3, id: \.self) { i in
                        Ellipse().fill(ink.opacity(0.62)).frame(width: 6, height: 12)
                            .rotationEffect(.degrees(i == 1 ? 20 : -45))
                            .position(x: x + 15 - 10 * CGFloat(i), y: i == 0 ? 20 : (i == 1 ? 38 : 31))
                    }
                }
            }
            if lit && !narrow { lamp(x: center - 64, y: 88) }
            if !narrow && (rich || !lit) {
                bookStack(x: center + 37, bottom: 88, width: 32)
                if rich && !lit { mug(x: center - 54, bottom: 88) }
            }
            if lit && narrow && rich { glow(center, 56, 86) }
            figure(writing ? .writing : .reading, x: center, bottom: 90, height: 92)
            rule([(0,88),(w,88)])
        }
    }

    private func wallClock(x: CGFloat, y: CGFloat, radius: CGFloat) -> some View {
        ZStack {
            Circle().stroke(ink, lineWidth: 1.6).frame(width: radius*2, height: radius*2)
                .position(x: x,y: y)
            rule([(x,y-radius*0.68),(x,y),(x+radius*0.5,y+radius*0.2)], width: 1.6)
        }
    }

    private func mug(x: CGFloat, bottom: CGFloat) -> some View {
        ZStack {
            Circle().stroke(ink, lineWidth: 1.4).frame(width: 10,height: 10).position(x: x+8, y: bottom-9)
            RoundedRectangle(cornerRadius: 3).fill(paper)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(ink, lineWidth: 1.5))
                .frame(width: 16,height: 17).position(x: x, y: bottom-8.5)
        }
    }

    private var bench: some View {
        let x = w * (narrow ? 0.51 : 0.47)
        return ZStack(alignment: .topLeading) {
            let moon = narrow ? w * 0.17 : x + 51
            Path { path in
                path.addArc(center: .init(x: moon, y: 14), radius: 10,
                            startAngle: .degrees(0), endAngle: .degrees(270), clockwise: false)
                path.addQuadCurve(to: .init(x: moon+10, y: 14), control: .init(x: moon-2, y: 17))
                path.closeSubpath()
            }.fill(ink)
            if rich {
                disc(moon+12,6,2.2)
                disc(moon+20,14,1.6)
                if !narrow {
                    Ellipse().fill(ink).frame(width: 11, height: 5)
                        .rotationEffect(.degrees(-30)).position(x: x-52, y: 58)
                }
            }
            rule([(0,61),(w,61)], width: 1.15)
            figure(.seated, x: x, bottom: 95, height: 85)
        }
    }

    private var shelf: some View {
        // Reserve a separate span for the figure. Small widget widths cannot
        // fit a cup between a stack of books and a backpack as well.
        let person = kind == .empty
        let cup = person ? (rich && w >= 210) : (rich || !narrow)
        let size = min(w * (person ? 0.31 : 0.49), person ? 73 : 92)
        let blockWidth = size * 1.09 + (cup ? 38 : 0)
        let figureWidth: CGFloat = person ? 42 : 0
        let gap: CGFloat = person ? min(26, w * 0.09) : 0
        let x = max(1, (w - blockWidth - gap - figureWidth) / 2)
        return ZStack(alignment: .topLeading) {
            bookStack(x: x, bottom: 88, width: size)
            if cup { mug(x: x + blockWidth - 18, bottom: 88) }
            rule([(0,88), (w,88)])
            if person {
                figure(.standing, x: x + blockWidth + gap + figureWidth / 2, bottom: 88, height: 67)
            }
        }
    }

    private var sunrise: some View {
        let x = w * 0.52
        let radius: CGFloat = response ? 17 : 13
        return ZStack(alignment: .topLeading) {
            arch(x, 89, 73, 82).fill(ink)
            Path { path in
                path.addArc(center: .init(x: x, y: 89), radius: radius, startAngle: .degrees(180),
                            endAngle: .degrees(360), clockwise: false)
                path.closeSubpath()
            }.fill(paper)
            ForEach(1..<8, id: \.self) { n in
                let angle = Double(n) * .pi / 8
                let dx = CGFloat(cos(angle)), dy = CGFloat(sin(angle))
                Path { p in
                    p.move(to: .init(x:x+dx*(radius+5),y:89-dy*(radius+5)))
                    p.addLine(to: .init(x:x+dx*(radius+12),y:89-dy*(radius+12)))
                }.stroke(paper, lineWidth: 1.65)
            }
            rule([(0,89),(w,89)])
        }
    }

    private var occasion: some View {
        let x = w * (narrow ? 0.66 : 0.61)
        let icon: String = switch kind {
        case .birthday: "birthday.cake.fill"
        case .countdown: "hourglass.bottomhalf.filled"
        case .love: "heart.fill"
        default: "sparkles"
        }
        return ZStack(alignment: .topLeading) {
            rule([(0,90),(w,90)])
            figure(response ? .stretch : .standing, x: w * (narrow ? 0.29 : 0.40), bottom: 90, height: 67)
            if kind == .love || kind == .celebration {
                Path { p in
                    p.move(to: .init(x: x, y: 40))
                    p.addCurve(to: .init(x: x-7,y: 90), control1: .init(x: x-7,y: 64), control2: .init(x:x+9,y:73))
                }.stroke(ink, lineWidth: 1.1)
            }
            let y: CGFloat = (kind == .birthday || kind == .countdown) ? 73 : 28
            Image(systemName: icon).resizable().scaledToFit()
                .foregroundStyle(ink).frame(width: 32,height: 32).position(x: x, y: y)
            if rich {
                disc(x-17,y-21,3)
                disc(x+16,y-18,2.5)
                disc(x+23,y-8,2)
            }
        }
    }
}
#endif
