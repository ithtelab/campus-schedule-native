import SwiftUI

/// A pair of doors only represents an actual room change for one occurrence.
/// The course following it may be elsewhere without the current course ever moving.
struct CourseRoomChange: View {
    let previous: String
    let current: String
    let appearance: AppearancePreferences
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.campusSuppressMotion) private var suppressMotion
    @State private var stepping = false

    private func code(_ room: String) -> String {
        guard room.hasPrefix("教学楼 ") else { return room }
        return NowStatus.shorten(room).filter { !$0.isWhitespace }
    }

    private var shortLabels: Bool {
        code(previous) != code(current) && [code(previous), code(current)].allSatisfy { room in
            !room.isEmpty && room.count <= 6 && room.allSatisfy { $0.isASCII && !$0.isNewline }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Text("临时换教室")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if shortLabels && typeSize <= .xLarge && appearance.density.showsCharacter {
                ViewThatFits(in: .horizontal) {
                    VStack(spacing: 10) {
                        doors.frame(minWidth: 248, idealWidth: 248, maxWidth: 370)
                            .padding(.vertical, 12)
                            .background { CampusDrawingPaper() }
                            .clipShape(.rect(cornerRadius: 16, style: .continuous))
                        if current != code(current) {
                            Text(current).font(.headline).textSelection(.enabled)
                                .accessibilityHidden(true)
                        }
                    }
                    addressLines
                }
            } else {
                addressLines
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: stepping) {
            guard stepping else { return }
            try? await Task.sleep(for: .milliseconds(720))
            guard !Task.isCancelled else { return }
            stepping = false
        }
    }

    private var addressLines: some View {
        VStack(spacing: 8) {
            Text(current)
                .font(.title2.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("course.now.room")
                .accessibilityLabel("新教室 \(voiceLabel(current))")
                .textSelection(.enabled)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("原教室").accessibilityHidden(true)
                Text(previous).strikethrough().accessibilityIdentifier("course.now.originalRoom")
                    .accessibilityLabel("原教室 \(voiceLabel(previous))")
            }
            .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
        }
        .multilineTextAlignment(.center)
    }

    private var allowsStep: Bool {
        appearance.allowsCharacterInteraction && !reduceMotion && !suppressMotion
    }

    private func voiceLabel(_ room: String) -> String {
        code(room) == room ? room : "\(code(room))，\(room)"
    }

    private var doors: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 0) {
                    doorway(previous, old: true)
                        .frame(width: width * 0.28, height: height * 0.78)
                    ZStack(alignment: .bottom) {
                        Image(systemName: "arrow.right")
                            .font(.title2.weight(.medium))
                            .foregroundStyle(DesignSystem.drawingInk)
                            .frame(maxHeight: .infinity, alignment: .center)
                            .offset(y: -height * 0.17)
                            .accessibilityHidden(true)
                        if allowsStep {
                            Button { stepping = true } label: {
                                student(height: height).frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("走向新教室")
                            .accessibilityIdentifier("course.now.character")
                            .sensoryFeedback(.selection, trigger: stepping) { _, moving in moving }
                        } else {
                            student(height: height)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    doorway(current, old: false)
                        .frame(width: width * 0.39, height: height)
                }
                .padding(.horizontal, width * 0.045)
                Rectangle().fill(DesignSystem.drawingInk).frame(height: 1.25)
                    .accessibilityHidden(true)
            }
            .frame(width: width, height: height, alignment: .bottom)
        }
        // ViewThatFits initially proposes a short height in a self-sizing List.
        // Keep the doorplates legible and use the available width for their spacing.
        .frame(height: 144)
    }

    private func student(height: CGFloat) -> some View {
        InkFigure(persona: appearance.persona, pose: .walk, ink: DesignSystem.drawingInk, paper: DesignSystem.drawingPaper,
                  response: stepping)
            .frame(width: height * 0.31, height: height * 0.51)
            .offset(x: stepping && allowsStep ? height * 0.048 : 0)
            .animation(allowsStep ? .easeInOut(duration: 0.32) : nil, value: stepping)
            .accessibilityHidden(true)
    }

    private func doorway(_ room: String, old: Bool) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let ink = DesignSystem.drawingInk
            let labelColor = ink.opacity(old ? 0.82 : 1)
            ZStack(alignment: .top) {
                DoorArch().fill(ink.opacity(old ? 0.035 : 0.085))
                DoorArch().stroke(ink.opacity(old ? 0.36 : 0.96), lineWidth: old ? 1 : 1.8)
                Text(code(room))
                    .font(.system(size: size.width * 0.25, weight: old ? .medium : .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5).strikethrough(old)
                    .foregroundStyle(labelColor)
                    .frame(width: size.width * 0.84)
                    .position(x: size.width / 2, y: size.height * 0.34)
                    .accessibilityLabel(old ? "原教室 \(voiceLabel(room))" : "新教室 \(voiceLabel(room))")
                    .accessibilitySortPriority(old ? 1 : 2)
                    .accessibilityIdentifier(old ? "course.now.originalRoom" : "course.now.room")
                DoorLeaves().stroke(labelColor.opacity(old ? 0.45 : 0.82), lineWidth: 1)
                    .accessibilityHidden(true)
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

private struct DoorArch: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width / 2, rect.height)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.midX, y: rect.minY + radius),
                 radius: radius, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return p
    }
}

private struct DoorLeaves: Shape {
    func path(in rect: CGRect) -> Path {
        let inner = CGRect(x: rect.minX + rect.width * 0.22, y: rect.minY + rect.height * 0.53,
                           width: rect.width * 0.56, height: rect.height * 0.47)
        var p = DoorArch().path(in: inner)
        p.move(to: CGPoint(x: inner.midX, y: inner.minY))
        p.addLine(to: CGPoint(x: inner.midX, y: inner.maxY))
        for direction: CGFloat in [-1, 1] {
            let center = CGPoint(x: inner.midX + direction * inner.width * 0.09, y: inner.midY + 4)
            p.addEllipse(in: CGRect(x: center.x - 1, y: center.y - 1, width: 2, height: 2))
        }
        return p
    }
}
