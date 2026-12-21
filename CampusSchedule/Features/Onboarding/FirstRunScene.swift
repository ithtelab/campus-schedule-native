import SwiftUI

/// Desk and cat share a true baseline. The cat's tail hangs over the edge,
/// leaving the full lower part of the illustration inside the paper.
struct FirstRunScene: View {
    let appearance: AppearancePreferences
    @Environment(PreviewStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.campusSuppressMotion) private var suppressMotion
    @State private var greeting = 0
    @State private var pageTurned = false
    @State private var catListening = false

    private var interactive: Bool {
        appearance.allowsCharacterInteraction && !reduceMotion && !suppressMotion
    }

    var body: some View {
        if interactive {
            Button { greeting += 1 } label: { illustration.contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityLabel("和校园小猫打招呼")
                .accessibilityValue(greeting == 0 ? "" : "已回应")
                .accessibilityIdentifier("firstRun.scene")
                .task(id: greeting) {
                    pageTurned = false
                    catListening = false
                    do {
                        try await Task.sleep(for: .milliseconds(greeting == 0 ? 450 : 60))
                        pageTurned = true
                        try await Task.sleep(for: .milliseconds(180))
                        catListening = true
                        try await Task.sleep(for: .milliseconds(360))
                        pageTurned = false
                        try await Task.sleep(for: .milliseconds(480))
                        catListening = false
                    } catch { return }
                }
        } else {
            illustration.accessibilityHidden(true)
        }
    }

    private var illustration: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                ReadingRoom(now: store.now, detailed: appearance.density.showsExtras)
                InkFigure(persona: appearance.persona == .boy ? .boy : .girl, pose: .reading,
                          ink: DesignSystem.drawingInk, paper: DesignSystem.drawingPaper,
                          response: interactive && pageTurned)
                    .frame(width: 54, height: 90)
                    .position(x: 110, y: 38.8)
                InkFigure(persona: .cat, pose: .seated, ink: DesignSystem.drawingInk,
                          paper: DesignSystem.drawingPaper, response: interactive && catListening)
                    .frame(width: 31.2, height: 52)
                    .scaleEffect(x: -1, y: 1)
                    .position(x: 157, y: 76.8)
            }
            .frame(width: 260, height: 108)
            .scaleEffect(geometry.size.width / 260, anchor: .topLeading)
        }
        .aspectRatio(260.0 / 108, contentMode: .fit)
        .background(DesignSystem.drawingPaper)
        .clipped()
    }
}

private struct ReadingRoom: View {
    let now: Date
    let detailed: Bool

    var body: some View {
        let ink = DesignSystem.drawingInk
        let paper = DesignSystem.drawingPaper
        let time = ScheduleRules.calendar.dateComponents([.hour, .minute], from: now)
        let minute = Double(time.minute ?? 0) / 60
        let hour = (Double((time.hour ?? 0) % 12) + minute) / 12
        Canvas { context, _ in
            // The arched windows stay quiet behind the two black silhouettes.
            var panes = Path()
            for x: CGFloat in [2, 66, 130, 194] {
                panes.move(to: CGPoint(x: x, y: 75))
                panes.addLine(to: CGPoint(x: x, y: 34))
                panes.addArc(center: CGPoint(x: x + 31, y: 34), radius: 31,
                             startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                panes.addLine(to: CGPoint(x: x + 62, y: 75))
                panes.closeSubpath()
                panes.move(to: CGPoint(x: x + 31, y: 3))
                panes.addLine(to: CGPoint(x: x + 31, y: 75))
                panes.move(to: CGPoint(x: x, y: 34))
                panes.addLine(to: CGPoint(x: x + 62, y: 34))
            }
            context.stroke(panes, with: .color(ink.opacity(0.16)), lineWidth: 0.7)
            context.fill(Path(CGRect(x: 0, y: 74, width: 260, height: 1)), with: .color(ink.opacity(0.22)))

            let clock = Path(ellipseIn: CGRect(x: 212, y: 22, width: 26, height: 26))
            context.fill(clock, with: .color(paper))
            context.stroke(clock, with: .color(ink), lineWidth: 1.4)
            var hands = Path()
            for (fraction, length) in [(hour, 6.4), (minute, 9.8)] {
                let angle = fraction * 2 * Double.pi
                hands.move(to: CGPoint(x: 225, y: 35))
                hands.addLine(to: CGPoint(x: 225 + length * sin(angle), y: 35 - length * cos(angle)))
            }
            context.stroke(hands, with: .color(ink), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))

            if detailed {
                var swifts = Path()
                for p in [CGPoint(x: 23, y: 26), CGPoint(x: 44, y: 19)] {
                    swifts.move(to: CGPoint(x: p.x - 6, y: p.y - 3))
                    swifts.addQuadCurve(to: p, control: CGPoint(x: p.x - 1, y: p.y - 3))
                    swifts.addQuadCurve(to: CGPoint(x: p.x + 5, y: p.y - 4),
                                        control: CGPoint(x: p.x + 1, y: p.y - 4))
                }
                context.stroke(swifts, with: .color(ink), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
            }

            for rect in [CGRect(x: 54, y: 76, width: 24, height: 6),
                         CGRect(x: 57, y: 71, width: 23, height: 5),
                         CGRect(x: 54, y: 66, width: 22, height: 5)] {
                let book = Path(roundedRect: rect, cornerRadius: 1.25)
                context.fill(book, with: .color(paper))
                context.stroke(book, with: .color(ink), lineWidth: 1)
                let spine = CGRect(x: rect.minX, y: rect.minY, width: 4, height: rect.height)
                context.fill(Path(roundedRect: spine, cornerRadius: 1), with: .color(ink))
            }

            var desk = Path()
            desk.addRoundedRect(in: CGRect(x: 41, y: 81.6, width: 169, height: 3.4),
                                cornerSize: CGSize(width: 1, height: 1))
            desk.addRect(CGRect(x: 48, y: 84, width: 3, height: 24))
            desk.addRect(CGRect(x: 200, y: 84, width: 3, height: 24))
            context.fill(desk, with: .color(ink))
        }
    }
}
