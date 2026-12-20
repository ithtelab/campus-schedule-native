#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI

/// 拱廊和图心共用一条镂空路径。锁屏和着色组件即使只剩一种颜色，图形也不会糊成实心块。
struct InkBadge: View {
    let symbol: InkSymbol
    var size: CGFloat = 32
    var inverted = false
    var ink: Color = .primary

    var body: some View {
        InkStencil(symbol: symbol, compact: size < 20)
            .fill(inverted ? Color.white : ink, style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct InkStencil: Shape {
    let symbol: InkSymbol
    let compact: Bool

    func path(in rect: CGRect) -> Path {
        var drawing = InkDrawing()
        drawing.draw(symbol, compact: compact)
        var path = drawing.path
        if !compact {
            path.move(to: CGPoint(x: 2, y: 32))
            path.addArc(center: CGPoint(x: 16, y: 14), radius: 14, startAngle: .degrees(180),
                        endAngle: .degrees(360), clockwise: false)
            path.addLine(to: CGPoint(x: 30, y: 32))
            path.closeSubpath()
        }
        // 灵动岛和小号行内图标省去门框，将图心单独放大、居中。
        let bounds = compact ? path.boundingRect : CGRect(x: 0, y: 0, width: 32, height: 32)
        let scale = min(rect.width, rect.height) / max(1, max(bounds.width, bounds.height))
        return path.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: scale).translatedBy(x: -bounds.midX, y: -bounds.midY))
    }
}

/// 32 × 32 设计网格，弧顶圆心 (16, 14)，较重的图形稍向下偏移以平衡拱门。
private struct InkDrawing {
    typealias Point = (CGFloat, CGFloat)
    var path = Path()

    mutating func polygon(_ points: [Point]) {
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
    }

    mutating func stroke(_ width: CGFloat, _ points: [Point]) {
        var line = Path()
        line.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        path.addPath(line.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)))
    }

    mutating func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    mutating func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ r: CGFloat = 0.5) {
        path.addRoundedRect(in: CGRect(x: x, y: y, width: width, height: height),
                            cornerSize: CGSize(width: r, height: r))
    }

    mutating func sparkle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        let s = radius * 0.32
        polygon([(x, y-radius), (x+s, y-s), (x+radius, y), (x+s, y+s),
                 (x, y+radius), (x-s, y+s), (x-radius, y), (x-s, y-s)])
    }

    mutating func draw(_ symbol: InkSymbol, compact: Bool) {
        switch symbol {
        case .design:
            // 钢笔笔尖的开缝连接透气孔，尾端延伸到门槛。
            path.move(to: CGPoint(x: 15.5, y: 8))
            path.addLine(to: CGPoint(x: 10, y: 20.5))
            path.addLine(to: CGPoint(x: 12.8, y: 27.8))
            path.addLine(to: CGPoint(x: 19.2, y: 27.8))
            path.addLine(to: CGPoint(x: 22, y: 20.5))
            path.addLine(to: CGPoint(x: 16.5, y: 8))
            path.addLine(to: CGPoint(x: 16.5, y: 18))
            path.addCurve(to: CGPoint(x: 15.5, y: 18), control1: CGPoint(x: 20.2, y: 22.2),
                          control2: CGPoint(x: 11.8, y: 22.2))
            path.closeSubpath()
            box(12.2, 28.7, 7.6, 3.3)
        case .laboratory:
            polygon([(12, 9), (20, 9), (20, 10.6), (19, 10.6), (19, 16.2),
                     (24.5, 26), (24, 27), (8, 27), (7.5, 26), (13, 16.2), (13, 10.6), (12, 10.6)])
            polygon([(14.5, 10.6), (17.5, 10.6), (17.5, 16.5), (20.3, 21.6),
                     (16.8, 21.7), (14.7, 20.8), (11.8, 21.4), (14.5, 16.5)])
            dot(14.4, 23.7, 1)
            if !compact { dot(18.8, 24.6, 0.8); dot(16.2, 18.7, 0.8) }
        case .math:
            polygon([(9, 10), (23, 10), (23, 13.6), (21.5, 13.6), (21, 12.1), (13.4, 12.1),
                     (18.6, 18.3), (13, 25), (21, 25), (21.5, 23.3), (23, 23.3), (23, 27),
                     (9, 27), (9, 25.7), (15.1, 18.5), (9, 11.3)])
        case .language:
            box(6.5, 10.5, 19, 13.5, 5)
            polygon([(10, 23.9), (10, 27.7), (14.7, 23.9)])
            for x in [11, 16, 21] { dot(CGFloat(x), 17, 1.2) }
        case .computing:
            stroke(2.2, [(11.5, 13), (6.8, 18), (11.5, 23)])
            stroke(2.2, [(20.5, 13), (25.2, 18), (20.5, 23)])
            stroke(2, [(17.6, 10.7), (14.4, 25.3)])
        case .physics:
            let ring = Path(ellipseIn: CGRect(x: -10.5, y: -4.6, width: 21, height: 9.2))
                .strokedPath(StrokeStyle(lineWidth: compact ? 1.9 : 1.4))
            for angle in [-CGFloat.pi / 4, CGFloat.pi / 4] {
                path.addPath(ring, transform: CGAffineTransform(translationX: 16, y: 18).rotated(by: angle))
            }
            dot(16, 18, 2)
        case .sport:
            dot(16, 18, 9.4)
            box(15.25, 8.6, 1.5, 18.8)
            for sign in [CGFloat(-1), 1] {
                var seam = Path()
                seam.move(to: CGPoint(x: 16 + sign * 6.4, y: 12.1))
                seam.addQuadCurve(to: CGPoint(x: 16 + sign * 6.4, y: 23.9),
                                  control: CGPoint(x: 16 + sign * 1.1, y: 18))
                path.addPath(seam.strokedPath(StrokeStyle(lineWidth: 1.5)))
            }
        case .music:
            path.move(to: CGPoint(x: 15, y: 8))
            path.addCurve(to: CGPoint(x: 22.5, y: 20), control1: CGPoint(x: 17.4, y: 12),
                          control2: CGPoint(x: 26.7, y: 11.8))
            path.addQuadCurve(to: CGPoint(x: 17.7, y: 14.5), control: CGPoint(x: 22.5, y: 16.8))
            path.addLine(to: CGPoint(x: 17.7, y: 23.2))
            path.addCurve(to: CGPoint(x: 8.5, y: 25.5), control1: CGPoint(x: 17.7, y: 27.8),
                          control2: CGPoint(x: 10.5, y: 29))
            path.addCurve(to: CGPoint(x: 15, y: 21), control1: CGPoint(x: 6.9, y: 22.5),
                          control2: CGPoint(x: 11.3, y: 19.6))
            path.closeSubpath()
        case .literature:
            path.move(to: CGPoint(x: 11.5, y: 23))
            path.addQuadCurve(to: CGPoint(x: 23.3, y: 7), control: CGPoint(x: 10, y: 10))
            path.addQuadCurve(to: CGPoint(x: 20.5, y: 16), control: CGPoint(x: 23, y: 13))
            path.addLine(to: CGPoint(x: 16, y: 18))
            path.addLine(to: CGPoint(x: 20, y: 17.8))
            path.addQuadCurve(to: CGPoint(x: 12.4, y: 23.8), control: CGPoint(x: 18, y: 22.5))
            path.addLine(to: CGPoint(x: 9.4, y: 28.4))
            path.addLine(to: CGPoint(x: 8, y: 27.6))
            path.addLine(to: CGPoint(x: 18.3, y: 13.4))
            path.closeSubpath()
        case .economics:
            stroke(1.9, [(7.5, 17), (13.5, 12), (17.7, 14.4), (24, 8.8)])
            for i in 0..<3 {
                let offset = CGFloat(i) * 3.5
                box(8 + CGFloat(i) * 6, 21 - offset, 4, 6 + offset, 0.8)
            }
        case .engineering:
            var gear: [Point] = []
            for i in 0..<8 {
                for j in 0..<4 {
                    let angle = CGFloat(i * 4 + j) * .pi / 16
                    let radius: CGFloat = j == 0 || j == 3 ? 7.4 : 10.1
                    gear.append((16 + radius * cos(angle), 18 + radius * sin(angle)))
                }
            }
            polygon(gear)
            dot(16, 18, 3.6)
        case .medicine:
            polygon([(13, 9), (19, 9), (19, 15), (25, 15), (25, 21), (19, 21),
                     (19, 27), (13, 27), (13, 21), (7, 21), (7, 15), (13, 15)])
        case .art:
            path.move(to: CGPoint(x: 17, y: 27.4))
            path.addCurve(to: CGPoint(x: 8, y: 12), control1: CGPoint(x: 7.7, y: 27.6),
                          control2: CGPoint(x: 3.9, y: 18.1))
            path.addCurve(to: CGPoint(x: 26, y: 16), control1: CGPoint(x: 13, y: 4.6),
                          control2: CGPoint(x: 25.1, y: 7.7))
            path.addCurve(to: CGPoint(x: 19.5, y: 20.5), control1: CGPoint(x: 27, y: 21),
                          control2: CGPoint(x: 21.9, y: 19.4))
            path.addCurve(to: CGPoint(x: 17, y: 27.4), control1: CGPoint(x: 16.1, y: 22.1),
                          control2: CGPoint(x: 22.7, y: 27.4))
            path.closeSubpath()
            dot(10.1, 18.3, 1.7)
            dot(14.5, 12.7, 1.8)
            dot(21.1, 14.9, 1.6)
        case .law:
            dot(16, 8.7, 1.6)
            polygon([(7, 11.3), (25, 11.3), (25, 13), (17.1, 13), (17.1, 25.1),
                     (21, 25.1), (21, 27), (11, 27), (11, 25.1), (14.9, 25.1), (14.9, 13), (7, 13)])
            for x in [CGFloat(9.8), 22.2] {
                polygon([(x, 13.1), (x+4.1, 21), (x+2, 23), (x-2, 23), (x-4.1, 21)])
                polygon([(x, 16.1), (x+2.2, 20.5), (x-2.2, 20.5)])
            }
        case .history:
            polygon([(16, 7.5), (25, 13), (25, 14.5), (7, 14.5), (7, 13)])
            for x in [9, 14.5, 20] { box(CGFloat(x), 15.8, 3, 8) }
            box(7, 25, 18, 2.2)
        case .course:
            for sign in [CGFloat(-1), 1] {
                let edge = 16 + sign * 0.75
                path.move(to: CGPoint(x: edge, y: 12.6))
                path.addQuadCurve(to: CGPoint(x: 16 + sign * 9.4, y: 10.6),
                                  control: CGPoint(x: 16 + sign * 5, y: 9.4))
                path.addLine(to: CGPoint(x: 16 + sign * 9.4, y: 24.4))
                path.addQuadCurve(to: CGPoint(x: edge, y: 26.5),
                                  control: CGPoint(x: 16 + sign * 5, y: 23.3))
                path.closeSubpath()
            }
        case .biology:
            path.move(to: CGPoint(x: 8, y: 24))
            path.addQuadCurve(to: CGPoint(x: 24, y: 8), control: CGPoint(x: 6, y: 10))
            path.addQuadCurve(to: CGPoint(x: 9.5, y: 25), control: CGPoint(x: 26, y: 23.2))
            path.addLine(to: CGPoint(x: 20.8, y: 11.5))
            path.closeSubpath()
            stroke(1.5, [(7.6, 26), (6.4, 27.6)])
        case .geography:
            dot(19.5, 11, 3.2)
            polygon([(5.1, 26), (13.2, 13), (18.2, 21), (21, 17), (27.2, 26)])
            polygon([(10.7, 20), (13.2, 16), (15.7, 20), (13.2, 19.1)])
        case .psychology:
            path.move(to: CGPoint(x: 11, y: 27.5))
            path.addLine(to: CGPoint(x: 11, y: 22))
            path.addCurve(to: CGPoint(x: 23.5, y: 15), control1: CGPoint(x: 0.6, y: 11.3),
                          control2: CGPoint(x: 21.1, y: 1.4))
            path.addLine(to: CGPoint(x: 25.5, y: 19.5))
            path.addLine(to: CGPoint(x: 23.5, y: 19.5))
            path.addLine(to: CGPoint(x: 23, y: 24))
            path.addLine(to: CGPoint(x: 18, y: 24))
            path.addLine(to: CGPoint(x: 18, y: 27.5))
            path.closeSubpath()
            sparkle(15.4, 15.9, 5)
        case .architecture:
            polygon([(7.7, 27), (7.7, 12), (18, 7.7), (18, 27)])
            polygon([(19.5, 27), (19.5, 13), (24.5, 16), (24.5, 27)])
            for y in [14, 18, 22] { box(10.7, CGFloat(y), 4.8, 1.7) }
        case .exam:
            polygon([(9, 8.2), (18.1, 8.2), (18.1, 14.5), (23.5, 14.5), (23.5, 27.7), (9, 27.7)])
            polygon([(19.6, 8.4), (23.5, 13), (19.6, 13)])
            box(11.5, 17.6, 9.5, 1.7)
            box(11.5, 22.2, 6, 1.7)
        case .task:
            box(8, 10.4, 16, 17.4, 2.5)
            box(12, 7, 8, 2.3, 1)
            stroke(2.2, [(11.7, 19), (14.8, 22.1), (20.7, 16.2)])
        case .milestone:
            sparkle(14, 18, 9.2)
            sparkle(22, 11, 3.3)
            dot(22.4, 24.4, 1.4)
        case .love:
            path.move(to: CGPoint(x: 16, y: 26.8))
            path.addCurve(to: CGPoint(x: 7, y: 13.4), control1: CGPoint(x: 14.5, y: 25.5),
                          control2: CGPoint(x: 5.3, y: 18.8))
            path.addCurve(to: CGPoint(x: 16, y: 12.3), control1: CGPoint(x: 8, y: 9.2),
                          control2: CGPoint(x: 13, y: 7.8))
            path.addCurve(to: CGPoint(x: 25, y: 13.4), control1: CGPoint(x: 19, y: 7.8),
                          control2: CGPoint(x: 24, y: 9.2))
            path.addCurve(to: CGPoint(x: 16, y: 26.8), control1: CGPoint(x: 26.7, y: 18.8),
                          control2: CGPoint(x: 17.5, y: 25.5))
            path.closeSubpath()
        case .birthday:
            for x in [CGFloat(11), 16, 21] {
                polygon([(x-1.2, 14.5), (x-1.2, 11.5), (x, 8.4), (x+1.2, 11.5), (x+1.2, 14.5)])
            }
            box(8, 16, 16, 8.7, 1.6)
            stroke(1.2, [(10, 20), (13, 21.4), (16, 20), (19, 21.4), (22, 20)])
            box(6, 26, 20, 1.7)
        case .countdown:
            polygon([(9, 8), (23, 8), (23, 12), (17.5, 18), (23, 24), (23, 28),
                     (9, 28), (9, 24), (14.5, 18), (9, 12)])
            polygon([(11, 10), (21, 10), (18.8, 13), (13.2, 13)])
            polygon([(16, 20), (21, 25.8), (11, 25.8)])
        case .enrollment:
            dot(16, 16, 6.5)
            polygon([(16, 13), (20.1, 17), (18.4, 17), (18.4, 20.3), (13.6, 20.3), (13.6, 17), (11.9, 17)])
            box(6.8, 24, 18.4, 2)
        case .graduation:
            polygon([(5.8, 14), (16, 9.3), (26.2, 14), (16, 18.7)])
            polygon([(9.7, 17.5), (16, 20.4), (22.3, 17.5), (22.3, 23.5),
                     (16, 26), (9.7, 23.5)])
            box(24.1, 16.6, 1.8, 6.1)
        case .classroom:
            box(6.4, 10, 19.2, 13.8, 1.6)
            box(8.4, 12, 15.2, 9.8)
            box(17, 19, 4.5, 1.4)
            box(12, 25, 8, 2)
        case .moved:
            // 箭头与箭杆使用同一轮廓，否则奇偶填充会在相交处打孔。
            path.move(to: CGPoint(x: 6.2, y: 25.7))
            path.addLine(to: CGPoint(x: 6.2, y: 18.7))
            path.addQuadCurve(to: CGPoint(x: 11.5, y: 13.5), control: CGPoint(x: 6.2, y: 13.5))
            path.addLine(to: CGPoint(x: 20.2, y: 13.5))
            path.addLine(to: CGPoint(x: 16.4, y: 9.8))
            path.addLine(to: CGPoint(x: 18.5, y: 7.7))
            path.addLine(to: CGPoint(x: 26, y: 15))
            path.addLine(to: CGPoint(x: 18.5, y: 22.3))
            path.addLine(to: CGPoint(x: 16.4, y: 20.2))
            path.addLine(to: CGPoint(x: 20.2, y: 16.5))
            path.addLine(to: CGPoint(x: 11.5, y: 16.5))
            path.addQuadCurve(to: CGPoint(x: 9.2, y: 18.7), control: CGPoint(x: 9.2, y: 16.5))
            path.addLine(to: CGPoint(x: 9.2, y: 25.7))
            path.closeSubpath()
        case .done:
            polygon([(6.6, 18.3), (8.9, 16), (13.5, 20.6), (23.2, 10.6),
                     (25.6, 12.9), (13.5, 25.3)])
        case .free:
            path.move(to: CGPoint(x: 15.3, y: 8.9))
            path.addCurve(to: CGPoint(x: 24.9, y: 21.1), control1: CGPoint(x: 3.5, y: 9.2),
                          control2: CGPoint(x: 4.9, y: 34.8))
            path.addCurve(to: CGPoint(x: 15.3, y: 8.9), control1: CGPoint(x: 16.9, y: 23.2),
                          control2: CGPoint(x: 11.1, y: 16))
            path.closeSubpath()
            sparkle(21.8, 13.6, 3.7)
        }
    }
}
#endif
