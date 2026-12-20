#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit

enum InkPose: Sendable, Equatable {
    case walk, reading, writing, seated, stretch, standing
}

/// Shared by the app and the widget extension. Each response is another drawing
/// of the same pose, so an interaction cannot swap the student's identity.
struct InkFigure: View {
    let persona: CampusPersona
    let pose: InkPose
    var ink: Color = .primary
    var paper: Color = Color(uiColor: .systemBackground)
    var response: Bool = false

    var body: some View {
        let drawing = FigurePrint(persona: persona, pose: pose, response: response)
        ZStack {
            FigureLayer(plate: drawing.base).fill(ink)
            FigureLayer(plate: drawing.cut).fill(paper)
            FigureLayer(plate: drawing.detail).fill(ink)
            FigureLayer(plate: drawing.trim).fill(paper)
        }
        .accessibilityHidden(true)
    }
}

/// The ground, seat and desk sit at y = 100, 60 and 98 in a 60 × 100 drawing.
/// Fit the whole figure without stretching, anchoring the bottom of the frame.
private struct FigureLayer: Shape {
    let plate: Path

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width / 60, rect.height / 100)
        return plate.applying(CGAffineTransform(a: s, b: 0, c: 0, d: s,
                                                tx: rect.midX - 30 * s, ty: rect.maxY - 100 * s))
    }
}

/// All parts of one color pass are batched together. Clockwise contours merge
/// with nonzero winding, and the next pass cuts e.g. a sleeve out of a bag.
private struct FigurePrint {
    private(set) var base = Path()
    private(set) var cut = Path()
    private(set) var detail = Path()
    private(set) var trim = Path()

    private init() {}

    init(persona: CampusPersona, pose: InkPose, response: Bool) {
        if persona == .cat {
            cat(pose, response: response)
            return
        }
        let boy = persona == .boy
        switch pose {
        case .walk, .standing:
            upright(boy: boy, walking: pose == .walk, response: response)
        case .stretch:
            stretch(boy: boy, response: response)
        case .seated:
            seated(boy: boy, response: response)
        case .reading, .writing:
            atDesk(boy: boy, reading: pose == .reading, response: response)
        }
    }

    private mutating func place(_ part: Self, x: CGFloat, y: CGFloat, scale: CGFloat = 1,
                                angle: CGFloat = 0, anchorY: CGFloat = 18) {
        let transform = CGAffineTransform(translationX: x, y: y)
            .rotated(by: angle * .pi / 180)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -30, y: -anchorY)
        base.addPath(part.base, transform: transform)
        cut.addPath(part.cut, transform: transform)
        detail.addPath(part.detail, transform: transform)
        trim.addPath(part.trim, transform: transform)
    }

    // MARK: - Students

    private mutating func portrait(boy: Bool, x: CGFloat, y: CGFloat, scale: CGFloat = 1, angle: CGFloat) {
        var head = Self()
        if boy {
            head.base.contour(26, 22, .line(27, 19), .curve(22, 18, 21, 15, 22, 13), .quad(17, 12, 21, 9),
                .curve(18, 8, 19, 5, 23, 6), .quad(19, 2, 26, 3), .quad(24, 0, 30, 2), .quad(34, -1, 35, 3),
                .curve(39, 1, 40, 4, 39, 6), .quad(45, 5, 40, 10), .line(38.7, 10), .line(38.9, 13), .line(41, 15),
                .line(39, 16), .quad(39, 20, 35, 19), .line(34, 19), .line(34, 23))
            head.cut.contour(20, 13, .quad(26, 19, 26, 10), .curve(25, 3, 30, 0, 35, 3), .quad(29, 2, 28.5, 10),
                .quad(32.4, 11, 31, 15), .quad(30, 18, 26, 17), .quad(21, 17, 20, 13))
            head.cut.contour(32, 10, .quad(33, 12, 35, 9), .quad(36, 11, 37.5, 10), .line(37.8, 13.7),
                .line(39, 14.8), .line(37.6, 15), .quad(38, 18, 35, 18), .line(33, 17.6), .line(32.8, 21),
                .line(29, 20), .line(29, 18), .quad(33, 16, 32, 10))
            head.detail.addEllipse(in: CGRect(x: 35.3, y: 12, width: 1.6, height: 1.6))
            head.detail.addEllipse(in: CGRect(x: 25, y: 10.9, width: 4.4, height: 5.2))
        } else {
            head.base.contour(22, 11, .curve(21, 5, 24, 2, 30, 2), .quad(35, 1, 38, 8), .line(44, 7),
                .quad(46, 7, 45, 9), .line(38, 11), .line(38, 13), .line(40, 15), .line(38, 16),
                .quad(38, 20, 35, 19), .line(33, 19), .line(33, 23), .line(26, 20), .line(27, 17),
                .quad(22, 16, 22, 11))
            head.base.contour(27.4, 2.6, .quad(27.4, 0.7, 29, 0.7), .quad(30.6, 0.7, 30.6, 2.6))
            head.cut.contour(22, 11, .quad(30, 8, 38, 8), .line(39, 9), .quad(29, 10, 23, 13))
            head.cut.contour(30, 15, .curve(27, 13, 29, 12, 31, 13), .line(33, 11), .line(36.8, 10.4),
                .line(36.9, 13.4), .line(38.5, 14.8), .line(37, 15.1), .quad(37, 18, 35.2, 18), .line(33, 17.5),
                .quad(31.7, 19, 32, 21), .line(28.7, 19.7), .line(30.7, 15.6))
            head.detail.addEllipse(in: CGRect(x: 34.5, y: 12.5, width: 1.4, height: 1.4))
        }
        place(head, x: x, y: y, scale: scale, angle: angle)
    }

    private mutating func hoodie() {
        base.contour(21, 27, .line(17, 22), .quad(19, 16, 28, 19), .line(35, 22), .quad(38, 23, 39, 27),
            .line(39, 52), .line(16, 52))
        cut.contour(17, 21, .line(31, 25), .quad(33, 25, 36, 20), .line(37, 21), .quad(34, 29, 29, 27),
            .line(20, 24))
    }

    private mutating func longHair() {
        base.contour(29, 12, .line(23, 32), .quad(17, 42, 10, 39), .curve(14, 39, 17, 36, 19, 29),
            .curve(19, 34, 12, 42, 5, 32), .curve(8, 34, 13, 34, 13, 27), .curve(13, 16, 26, 18, 26, 7))
        cut.contour(24, 12, .curve(23, 21, 17, 22, 16, 31), .curve(14, 20, 20, 20, 24, 12))
    }

    private mutating func standingLegs() {
        base.contour(19, 49, .line(36, 49), .quad(39, 55, 39, 68), .line(44, 93), .line(32, 94), .line(28, 63),
            .line(23, 94), .line(12, 93), .quad(18, 62, 19, 49))
        base.contour(15, 92, .line(22, 92), .line(22, 95), .quad(32, 97, 29, 100), .line(13, 100))
        base.contour(34, 91, .line(42, 91), .line(43, 95), .quad(52, 96, 51, 100), .line(34, 100))
        cut.contour(12, 92, .line(24, 92), .line(24, 94), .line(11, 94))
        cut.contour(30, 92, .line(44, 91), .line(45, 93), .line(30, 94.5))
    }

    private mutating func upright(boy: Bool, walking: Bool, response: Bool) {
        if !walking {
            standingLegs()
        } else if response {
            base.contour(21, 49, .line(35, 49), .line(48, 64), .quad(50, 65, 48, 72), .line(41, 91), .line(31, 88),
                .line(37, 70), .line(30, 64), .quad(30, 75, 25, 94), .line(14, 94))
            base.contour(16, 93, .line(23, 93), .line(24, 95), .quad(33, 96, 31, 100), .line(15, 100),
                .quad(14, 96, 16, 93))
            base.contour(34, 88, .line(40, 88), .line(41, 91), .quad(51, 95, 48, 97), .line(32, 94))
            cut.contour(28, 60, .line(31, 65), .line(29, 81))
            cut.contour(14, 92, .line(26, 92), .line(26, 93.3), .line(14, 93.3))
            cut.contour(31, 86.5, .line(42, 89.5), .line(41, 91), .line(31, 88))
        } else {
            base.contour(22, 49, .line(35, 49), .quad(37, 63, 49, 90), .line(39, 94), .line(28, 68),
                .quad(18, 83, 10, 90), .line(2, 84), .quad(19, 66, 22, 49))
            base.contour(6, 84, .line(10, 88), .line(7, 91), .quad(7, 93, 11, 97), .curve(14, 100, 10, 100, 8, 99),
                .line(1, 92), .quad(0, 91, 1, 90))
            base.contour(41, 91, .line(47, 89), .line(48, 92), .line(55, 91), .quad(59, 91, 58, 94),
                .line(44, 100), .quad(41, 96, 41, 91))
            cut.contour(25, 60, .line(30, 73), .line(26, 72))
            cut.contour(3.3, 85, .line(10, 90), .line(9, 91), .line(2.3, 86))
            cut.contour(38, 92.5, .line(49, 88), .line(50, 90.5), .line(39, 95))
        }

        base.contour(33, 20, .quad(40, 26, 38, 36), .quad(37, 43, 38, 52), .line(18, 52), .line(21, 30),
            .quad(23, 23, 27, 18))
        cut.contour(32, 19, .line(35, 22), .quad(31, 24, 26, 21), .line(28, 19))
        if boy {
            hoodie()
            base.contour(13, 30, .quad(10, 29, 14, 27), .quad(16, 23, 22, 24), .line(27, 25), .line(23, 52),
                .line(10, 51), .quad(6, 51, 7, 46), .line(9, 34), .quad(9, 31, 13, 30))
            cut.contour(23, 22, .quad(25, 33, 19, 53), .line(17, 52), .quad(23, 26, 21, 23))
            cut.contour(9, 40, .line(15, 40), .line(14, 41.5), .line(9, 41))
            cut.contour(22, 25, .quad(27, 24, 29, 31), .line(24, 44), .line(21, 45), .quad(25, 36, 27, 32),
                .quad(25, 27, 22, 27))
        } else {
            if walking {
                base.contour(29, 16, .quad(27, 23, 24, 26), .quad(16, 40, 3, 37), .quad(12, 36, 16, 29),
                    .curve(10, 37, 7, 32, 1, 34), .curve(3, 26, 5, 31, 9, 25), .curve(13, 18, 21, 19, 23, 8))
                cut.contour(24, 13, .quad(19, 25, 7, 29), .quad(18, 22, 24, 13))
                cut.contour(26, 17, .curve(21, 22, 21, 29, 12, 32), .quad(19, 29, 26, 17))
            } else {
                longHair()
            }
            base.contour(13, 37, .line(33, 41), .line(30, 59), .quad(30, 61, 27, 60), .line(11, 57),
                .quad(9, 56, 10, 54))
            base.contour(15, 40, .curve(17, 28, 20, 19, 29, 21), .quad(33, 24, 29, 43), .line(27, 43),
                .quad(32, 20, 25, 24), .quad(20, 25, 17, 40))
            cut.contour(13, 36, .line(34, 40), .line(32, 61), .line(26, 62), .quad(30, 59, 30, 58), .line(32, 42),
                .line(10, 38))
            cut.contour(17, 37, .curve(18, 18, 34, 14, 29, 39), .line(27.8, 39), .quad(31, 19, 23, 26),
                .quad(20, 31, 19, 37))
            cut.contour(17, 42, .line(14, 48), .line(15, 42))
        }
        portrait(boy: boy, x: 30, y: 18, angle: walking ? 0 : (response ? 20 : 14))

        if walking {
            if response {
                cut.contour(25, 26, .curve(29, 21, 34, 23, 37, 28), .line(43, 38), .line(53, 35), .line(55, 43),
                    .line(41, 47), .quad(36, 49, 30, 39))
                detail.contour(26, 30, .curve(25, 23, 32, 23, 35, 28), .line(42, 40), .line(51, 38),
                    .quad(53, 34, 56, 36), .quad(60, 39, 56, 41), .line(41, 45), .quad(39, 45, 36, 42))
                trim.contour(50, 37, .line(52, 43), .line(51, 43), .line(49, 37))
            } else {
                cut.contour(24, 26, .quad(34, 24, 35, 30), .line(35, 39), .line(44, 47), .line(39, 53),
                    .line(24, 44), .quad(22, 40, 24, 26))
                detail.contour(27, 25, .quad(34, 24, 33, 30), .line(32.8, 39), .line(43, 49),
                    .quad(48, 51, 45, 54), .quad(41, 55, 40, 51), .line(26, 43), .quad(24, 39, 27, 25))
                trim.contour(37, 49, .line(41, 45), .line(42, 46), .line(38, 50))
            }
        } else if response {
            // Check the timetable on a phone.
            cut.contour(23, 24, .quad(35, 24, 35, 32), .line(34, 38), .line(43, 29), .line(49, 36), .line(35, 49),
                .quad(30, 57, 21, 43))
            detail.contour(26, 26, .quad(29, 23, 32, 28), .line(32, 42), .line(44, 32), .quad(48, 29, 50, 32),
                .quad(51, 35, 47, 36), .line(35, 46), .quad(31, 50, 27, 46), .line(24, 31))
            detail.contour(40, 31, .line(47, 21), .quad(48, 19, 50, 20), .line(54, 23), .line(48, 35))
            trim.contour(42, 30, .line(48, 21), .line(52, 23), .line(46, 32))
            trim.contour(40, 34, .line(45, 39), .line(44, 40), .line(39, 35))
            trim.contour(47, 31, .line(49, 32), .line(48, 33), .line(46, 32))
        } else {
            base.contour(38, 32, .line(39, 43), .line(46, 36), .line(52, 39), .line(44, 48), .quad(41, 50, 36, 49),
                .line(35, 39))
            base.contour(42, 30, .line(55, 25), .quad(57, 25, 57, 27), .line(53, 42), .line(44, 46), .line(36, 40),
                .line(33, 23))
            cut.contour(34, 24, .line(43, 31), .line(55, 26), .line(53, 28), .line(43, 32), .line(41, 40),
                .line(40, 39), .line(41, 31))
            cut.contour(24, 25, .quad(31, 21, 34, 28), .line(33, 38), .line(45, 35), .line(46, 43),
                .quad(33, 50, 25, 48), .curve(21, 46, 20, 32, 24, 25))
            detail.contour(26, 26, .quad(31, 24, 32, 29), .line(31, 40), .line(40, 38), .quad(43, 34, 47, 37),
                .quad(49, 41, 44, 42), .line(28, 46), .quad(24, 46, 24, 40))
            trim.contour(39, 37, .line(40, 44), .line(39, 45), .line(38, 37))
            trim.contour(46, 34, .line(51, 32), .line(51, 33), .line(46, 35))
        }
    }

    private mutating func stretch(boy: Bool, response: Bool) {
        // Scale from the soles to make room for raised arms. The bag stays off.
        var student = Self()
        student.standingLegs()
        student.base.contour(34, 21, .line(38, 29), .line(41, 54), .quad(30, 52, 17, 54), .line(20, 32),
            .quad(21, 24, 29, 20))
        student.cut.contour(20, 48, .line(40, 49), .line(40, 51), .line(20, 50))
        if boy { student.hoodie() } else { student.longHair() }
        if response {
            student.base.contour(34, 25, .quad(42, 17, 44, 10), .line(36, -10), .quad(30, -18, 34, -19),
                .quad(38, -20, 41, -14), .line(53, 7), .quad(54, 13, 39, 33))
            student.base.contour(22, 32, .quad(15, 25, 11, 6), .line(21, -12), .quad(26, -22, 32, -19),
                .line(33, -14), .line(27, -10), .line(21, 8), .line(30, 25))
            student.cut.contour(34, -15, .line(38, -13), .line(32, -13), .line(27, -14))
            student.cut.contour(40, 0, .line(48, -3), .line(49, -1), .line(41, 2))
            student.cut.contour(14, -3, .line(23, 0), .line(23, 2), .line(14, -1))
            student.cut.contour(16, 21, .line(23, 16), .line(24, 18), .line(17, 23))
            student.cut.contour(36, 24, .line(44, 28), .line(43, 30), .line(35, 26))
        } else {
            // The far hand supports the raised elbow.
            student.base.contour(31, 27, .quad(48, 15, 47, 1), .line(21, -7), .quad(13, -7, 14, -12),
                .quad(15, -17, 22, -14), .line(51, -6), .quad(57, -4, 56, 2), .quad(55, 21, 38, 34))
            student.base.contour(24, 31, .line(9, -7), .quad(7, -12, 13, -12), .quad(17, -12, 21, -7),
                .line(29, 2), .line(24, 8), .line(19, 1), .line(29, 24))
            student.cut.contour(27, 0, .line(25, -2), .quad(17, -11, 12, -11), .quad(14, -14, 20, -10))
            student.cut.contour(35, 25, .line(44, 29), .line(43, 31), .line(34, 27))
            student.cut.contour(22, -6, .line(25, -14), .line(26, -13), .line(23, -5))
            student.cut.contour(15, 22, .line(21, 17), .line(22, 19), .line(16, 24))
        }
        student.portrait(boy: boy, x: 30, y: 18, angle: response ? -15 : -8)
        place(student, x: 30, y: 100, scale: 0.81, anchorY: 100)
    }

    private mutating func seated(boy: Bool, response: Bool) {
        base.contour(20, 50, .line(42, 48), .quad(50, 49, 51, 55), .line(56, 88), .line(45, 90), .line(40, 62),
            .line(22, 60))
        base.contour(47, 88, .line(54, 87), .line(54, 91), .quad(60, 92, 59, 96), .line(46, 96))
        base.contour(16, 47, .quad(23, 43, 38, 48), .quad(45, 50, 43, 60), .line(39, 92), .line(26, 92),
            .line(31, 60), .line(20, 60), .quad(14, 59, 16, 47))
        base.contour(29, 91, .line(37, 91), .line(37, 95), .quad(46, 96, 45, 100), .line(28, 100))
        cut.contour(32, 48, .quad(47, 45, 45, 64), .line(42, 80), .line(41, 74), .line(43, 58),
            .quad(44, 49, 32, 48))
        cut.contour(31, 59, .quad(36, 57, 36, 53), .line(32, 63))
        cut.contour(44, 88, .line(57, 86), .line(57, 88), .line(45, 90))
        cut.contour(26, 90, .line(40, 91), .line(40, 93), .line(26, 92))
        base.contour(23, 22, .quad(31, 22, 31, 31), .line(36, 45), .quad(32, 54, 15, 51), .quad(19, 38, 13, 32),
            .quad(10, 23, 23, 22))
        cut.contour(21, 25, .quad(28, 29, 10, 57), .line(2, 51), .line(10, 39), .curve(15, 33, 15, 20, 13, 24))
        detail.contour(12, 26, .quad(17, 21, 20, 27), .line(16, 41), .line(10, 53), .line(11, 56),
            .quad(17, 57, 15, 60), .line(2, 60), .line(8, 38))
        trim.contour(2, 50, .line(11, 55), .line(11, 57), .line(2, 52))
        if boy {
            var collar = Self()
            collar.hoodie()
            place(collar, x: 22, y: 23, scale: 0.65, angle: 10, anchorY: 21)
        } else {
            base.contour(21, 16, .line(16, 30), .curve(17, 41, 4, 44, 2, 37), .curve(5, 39, 10, 38, 9, 30),
                .curve(6, 23, 13, 20, 17, 9))
            cut.contour(17, 16, .quad(12, 26, 11, 33), .curve(9, 22, 14, 22, 17, 16))
        }
        portrait(boy: boy, x: 22, y: 21, angle: response ? -38 : -22)
        if response {
            // Catch a star in the open palm.
            base.contour(26, 25, .line(39, 36), .line(46, 24), .line(45, 21), .quad(45, 19, 47, 20), .line(50, 22),
                .quad(54, 23, 58, 20), .curve(60, 22, 56, 26, 52, 27), .line(44, 43), .quad(42, 46, 39, 45),
                .line(34, 40))
            cut.contour(44, 26, .line(51, 29), .line(50, 31), .line(43, 28))
            cut.contour(25, 46, .quad(33, 44, 36, 47), .quad(31, 46, 24, 48), .line(16, 50))
            base.contour(51, 3, .quad(52, 9, 57, 10), .quad(52, 11, 51, 17), .quad(50, 11, 45, 10),
                .quad(50, 9, 51, 3))
        } else {
            base.contour(27, 25, .quad(33, 29, 35, 40), .line(43, 46), .quad(46, 49, 43, 51), .line(31, 47))
            cut.contour(26, 46, .quad(36, 44, 42, 49), .quad(33, 45, 24, 48), .line(15, 49))
            cut.contour(31, 31, .line(34, 42), .line(31, 39))
        }
    }

    private mutating func atDesk(boy: Bool, reading: Bool, response: Bool) {
        base.contour(4, 98, .quad(5, 84, 6, 73), .quad(8, 61, 20, 54), .line(28, 58), .quad(30, 62, 31, 70),
            .line(32, 98))
        if boy {
            base.contour(9, 68, .line(2, 60), .quad(0, 54, 10, 53), .line(20, 52), .line(28, 56), .line(31, 65))
            cut.contour(5, 57, .quad(26, 62, 29, 64), .line(24, 65), .quad(17, 61, 5, 59))
            cut.contour(26, 66, .line(29, 73), .line(27, 74))
        } else {
            base.contour(25, 52, .quad(20, 61, 18, 70), .curve(13, 78, 7, 99, 0.6, 88), .quad(3, 89, 7, 83),
                .quad(4, 84, 1, 82), .curve(8, 79, 0, 65, 10, 56), .quad(17, 51, 20, 40))
            cut.contour(22, 48, .quad(20, 57, 13, 62), .quad(8, 66, 7, 77), .curve(6, 55, 13, 64, 22, 48))
            cut.contour(18, 56, .quad(22, 68, 29, 64), .quad(20, 71, 16, 58))
        }
        portrait(boy: boy, x: 24, y: 55, scale: 1.63, angle: response ? 9 : 23)
        if reading {
            base.contour(40, 74, .line(58, 66), .line(56, 88), .line(41, 96), .line(24, 83), .line(22, 71))
            if response {
                base.contour(39, 75, .quad(39, 67, 44, 60), .line(51, 87), .line(42, 91))
                cut.contour(21, 69, .line(40, 73), .line(42, 61), .line(43, 60), .line(41, 75), .line(39, 88),
                    .line(37, 86), .line(39, 75), .line(22, 72))
                cut.contour(47, 63, .line(53, 88), .line(51, 89), .line(45, 63))
                cut.contour(20, 67, .quad(22, 68, 25, 78), .line(43, 67), .quad(53, 67, 47, 78), .line(24, 96),
                    .quad(17, 100, 12, 94), .quad(8, 77, 11, 69))
                detail.contour(13, 67, .curve(23, 62, 24, 76, 22, 85), .line(36, 72), .quad(40, 67, 46, 70),
                    .quad(49, 75, 44, 77), .line(41, 77), .line(24, 94), .quad(16, 99, 13, 93),
                    .quad(9, 75, 13, 67))
                trim.contour(33, 74, .line(39, 81), .line(37, 83), .line(31, 75))
                trim.contour(13, 88, .quad(16, 83, 23, 84), .quad(15, 87, 13, 90))
            } else {
                cut.contour(21, 69, .line(40, 73), .line(58, 65), .line(58, 67), .line(41, 75), .line(39, 88),
                    .line(37, 86), .line(39, 75), .line(22, 72))
                cut.contour(45, 77, .line(54, 73), .line(54, 75), .line(45, 79))
                cut.contour(45, 81, .line(50, 79), .line(50, 80), .line(45, 82))
                cut.contour(20, 67, .quad(23, 70, 24, 77), .line(30, 74), .quad(42, 72, 38, 84), .line(24, 96),
                    .quad(17, 100, 12, 94), .quad(8, 77, 11, 69))
                detail.contour(13, 67, .curve(23, 62, 24, 78, 22, 85), .line(26, 82), .quad(26, 76, 31, 76),
                    .quad(39, 77, 36, 83), .quad(25, 96, 18, 96), .curve(9, 97, 10, 72, 13, 67))
                trim.contour(26, 81, .line(32, 88), .line(30, 90), .line(24, 82))
                trim.contour(12, 86, .line(22, 84), .line(22, 85), .line(12, 88))
            }
        } else {
            base.contour(25, 93, .quad(34, 89, 45, 94), .quad(51, 91, 59, 93), .line(59, 98), .line(22, 98))
            if response {
                base.contour(47, 65, .quad(49, 64, 50, 66), .line(46, 87), .line(44, 89))
                cut.contour(30, 93, .quad(39, 93, 45, 96), .quad(51, 93, 57, 94), .line(57, 95),
                    .quad(50, 95, 46, 97), .quad(41, 95, 31, 95))
                cut.contour(21, 69, .quad(24, 74, 25, 85), .line(32, 83), .line(32, 90), .quad(21, 101, 12, 94),
                    .quad(10, 77, 12, 67))
                detail.contour(13, 67, .quad(18, 66, 21, 75), .line(22, 86), .line(38, 76), .quad(40, 71, 48, 72),
                    .quad(55, 76, 49, 79), .line(42, 81), .line(23, 95), .quad(16, 99, 12, 90),
                    .quad(9, 73, 13, 67))
                trim.contour(34, 78, .quad(39, 81, 39, 86), .line(37, 88), .quad(36, 81, 32, 79))
                trim.contour(14, 91, .quad(16, 85, 23, 85), .quad(18, 87, 14, 93))
            } else {
                base.contour(39, 76, .quad(39, 74, 42, 74), .line(54, 95), .line(51, 94))
                cut.contour(35, 94, .quad(40, 94, 45, 96), .quad(51, 93, 57, 94), .line(57, 95),
                    .quad(50, 95, 46, 97), .quad(42, 95, 36, 95))
                cut.contour(20, 70, .quad(25, 74, 24, 84), .line(32, 85), .line(43, 84), .line(43, 94),
                    .line(33, 95), .line(16, 97), .curve(8, 98, 8, 80, 11, 69))
                detail.contour(13, 67, .quad(18, 66, 21, 75), .quad(23, 85, 24, 86), .line(37, 87), .line(43, 83),
                    .quad(49, 81, 51, 88), .quad(51, 92, 47, 91), .line(42, 92), .line(34, 93), .line(18, 95),
                    .quad(12, 95, 12, 90), .quad(9, 73, 13, 67))
                trim.contour(33, 86, .quad(36, 89, 35, 94), .line(32, 95), .quad(34, 90, 31, 86))
                trim.contour(15, 87, .quad(19, 83, 25, 86), .quad(18, 86, 15, 89))
            }
        }
    }

    // MARK: - Campus cat

    private mutating func catFace(x: CGFloat, y: CGFloat, scale: CGFloat, angle: CGFloat) {
        var head = Self()
        head.base.contour(18, 13, .line(16, 1), .quad(17, -2, 26, 5), .quad(31, 3, 36, 5), .line(43, 0),
            .quad(45, 1, 42, 14), .line(45, 18), .quad(44, 22, 39, 23), .quad(31, 30, 20, 25),
            .quad(14, 21, 18, 13))
        head.cut.contour(19, 5, .line(24, 8), .line(20, 11))
        head.cut.addEllipse(in: CGRect(x: 34.3, y: 12.1, width: 3.4, height: 3.8))
        head.cut.contour(40, 16, .line(44, 16), .line(44, 17), .line(42, 18))
        head.cut.contour(23, 17, .line(30, 18), .line(24, 19))
        head.cut.contour(24, 21, .line(31, 19), .line(26, 22))
        place(head, x: x, y: y, scale: scale, angle: angle)
    }

    private mutating func tail(raised: Bool) {
        if raised {
            base.contour(16, 80, .curve(4, 83, 1, 66, 3, 58), .curve(6, 48, 17, 52, 15, 57), .quad(14, 59, 11, 57),
                .curve(4, 54, 7, 79, 16, 75))
            cut.contour(3, 59, .line(8, 61), .line(8, 64), .line(2, 62))
        } else {
            base.contour(15, 81, .quad(3, 82, 2, 71), .quad(3, 66, 9, 63), .curve(20, 59, 3, 53, 10, 51),
                .curve(18, 49, 21, 64, 11, 67), .quad(1, 75, 16, 76))
            cut.contour(10, 59, .line(16, 56), .line(17, 59), .line(11, 62))
        }
    }

    private mutating func cat(_ pose: InkPose, response: Bool) {
        switch pose {
        case .walk:
            base.contour(12, 80, .quad(12, 71, 26, 72), .quad(38, 74, 45, 68), .line(49, 78),
                .quad(47, 91, 32, 87), .quad(22, 84, 16, 90), .line(11, 88))
            cut.contour(22, 74, .line(22, 79), .line(19, 74))
            cut.contour(28, 74, .line(28, 79), .line(25, 74))
            cut.contour(42, 71, .quad(44, 77, 50, 78), .line(49, 80), .quad(40, 78, 40, 72))
            tail(raised: !response)
            if response {
                base.contour(20, 84, .line(13, 91), .line(16, 92), .quad(18, 95, 15, 95), .line(10, 94),
                    .quad(6, 93, 8, 90), .line(14, 78))
                base.contour(20, 79, .line(27, 80), .line(22, 90), .line(26, 97), .quad(33, 98, 30, 100),
                    .line(22, 100), .line(16, 89))
                base.contour(42, 77, .line(47, 79), .line(48, 95), .curve(55, 96, 55, 100, 51, 100),
                    .line(43, 100))
                base.contour(35, 81, .line(40, 83), .line(34, 92), .quad(40, 93, 39, 96), .line(29, 95),
                    .line(29, 91))
                cut.contour(39, 84, .line(44, 85), .line(40, 87))
            } else {
                base.contour(21, 85, .line(10, 96), .quad(15, 98, 12, 100), .quad(3, 100, 4, 96), .line(11, 84),
                    .line(13, 75))
                base.contour(16, 79, .line(26, 82), .line(26, 95), .quad(33, 98, 30, 100), .line(22, 100),
                    .line(20, 90), .quad(13, 88, 16, 79))
                base.contour(35, 81, .line(40, 83), .line(35, 96), .quad(42, 97, 39, 100), .line(30, 100),
                    .line(31, 90))
                base.contour(42, 81, .line(52, 95), .curve(55, 95, 58, 98, 56, 100), .line(49, 100), .line(36, 86))
                cut.contour(39, 85, .line(43, 91), .line(36, 86))
            }
            catFace(x: 47, y: 71, scale: 0.69, angle: response ? -10 : 3)
        case .seated, .standing:
            // Bring the same sitting posture to ground level when off the bench.
            var kitten = Self()
            kitten.base.contour(12, 53, .quad(10, 40, 19, 33), .quad(26, 29, 28, 18), .line(45, 21),
                .quad(38, 32, 42, 55), .quad(49, 56, 47, 60), .line(17, 60), .quad(12, 60, 12, 53))
            kitten.cut.contour(27, 24, .quad(37, 28, 44, 23), .line(44, 26), .quad(36, 31, 26, 27))
            kitten.cut.contour(16, 40, .line(21, 42), .line(15, 43))
            kitten.cut.contour(14, 47, .line(19, 49), .line(14, 50))
            kitten.cut.contour(22, 40, .quad(33, 38, 30, 51), .quad(36, 53, 34, 60), .line(31, 60),
                .quad(34, 54, 28, 52), .quad(31, 39, 22, 40))
            if pose == .standing {
                kitten.base.contour(18, 60, .curve(1, 60, -3, 40, 2, 33), .quad(7, 32, 6, 37),
                    .curve(4, 46, 10, 57, 17, 51))
                kitten.cut.contour(0, 40, .line(8, 37), .line(9, 40), .line(0, 43))
                if response {
                    kitten.base.contour(36, 36, .quad(54, 46, 54, 31), .quad(57, 27, 59, 32),
                        .quad(60, 51, 39, 46))
                    kitten.base.contour(54, 10, .quad(55, 16, 59, 17), .quad(55, 18, 54, 24),
                        .quad(53, 18, 49, 17), .quad(53, 16, 54, 10))
                    kitten.cut.contour(35, 36, .quad(37, 44, 44, 45), .line(43, 47), .quad(35, 45, 35, 36))
                }
                kitten.catFace(x: 36, y: 21.5, scale: 0.9, angle: response ? -15 : 0)
            } else {
                if response {
                    kitten.base.contour(20, 60, .curve(1, 57, 14, 76, 24, 77), .curve(38, 78, 37, 96, 27, 95),
                        .quad(22, 94, 25, 90), .curve(33, 89, 28, 83, 21, 83), .curve(0, 80, -3, 48, 20, 53))
                    kitten.cut.contour(28, 76, .line(25, 85), .line(22, 85), .line(24, 74))
                } else {
                    kitten.base.contour(19, 59, .curve(7, 56, 24, 99, 5, 90), .quad(2, 87, 4, 84),
                        .curve(16, 89, 1, 52, 16, 53))
                    kitten.cut.contour(8, 73, .line(16, 76), .line(16, 80), .line(8, 77))
                }
                kitten.catFace(x: 36, y: 21.5, scale: 0.9, angle: response ? -30 : -10)
            }
            place(kitten, x: 30, y: pose == .seated ? 60 : 100, anchorY: 60)
        case .stretch:
            tail(raised: !response)
            if response {
                base.contour(12, 71, .curve(20, 49, 36, 46, 45, 71), .line(46, 79), .line(42, 97),
                    .quad(51, 96, 48, 100), .line(36, 100), .line(36, 83), .curve(33, 72, 23, 70, 21, 82),
                    .line(18, 96), .quad(24, 97, 22, 100), .line(12, 100))
                cut.contour(27, 56, .line(25, 65), .line(23, 57))
                cut.contour(34, 57, .line(31, 62), .line(30, 56))
                cut.contour(37, 70, .quad(40, 73, 44, 78), .line(43, 81), .quad(36, 76, 37, 70))
                catFace(x: 47, y: 77, scale: 0.73, angle: 12)
            } else {
                base.contour(11, 78, .curve(12, 63, 26, 67, 31, 76), .quad(34, 84, 45, 88), .line(55, 96),
                    .quad(61, 98, 57, 100), .line(40, 100), .quad(29, 86, 20, 86), .line(14, 96),
                    .quad(20, 96, 19, 100), .line(7, 100))
                cut.contour(22, 70, .line(21, 77), .line(18, 70))
                cut.contour(27, 72, .line(26, 76), .line(24, 71))
                cut.contour(38, 95, .quad(49, 94, 49, 100), .line(46, 100), .quad(46, 96, 38, 95))
                catFace(x: 45, y: 83, scale: 0.75, angle: 17)
            }
        case .reading, .writing:
            base.contour(3, 89, .quad(4, 68, 16, 62), .line(37, 63), .quad(38, 81, 48, 87), .line(42, 98),
                .line(3, 98))
            cut.contour(12, 69, .quad(24, 76, 37, 68), .line(38, 71), .quad(28, 80, 11, 72))
            cut.contour(6, 78, .line(11, 80), .line(6, 81))
            cut.contour(6, 85, .line(12, 87), .line(6, 88))
            cut.contour(14, 84, .quad(19, 83, 19, 98), .line(17, 98), .quad(17, 83, 14, 84))
            catFace(x: 26, y: 57, scale: 1.39, angle: response ? 4 : 15)
            if pose == .reading {
                cut.contour(6, 84, .line(21, 89), .line(28, 82), .line(36, 86), .line(42, 74), .line(45, 95),
                    .line(37, 98), .line(8, 98))
                detail.contour(5, 86, .quad(19, 85, 30, 92), .quad(47, 84, 59, 87), .line(59, 98), .line(5, 98))
                trim.contour(7, 88, .quad(18, 87, 30, 94), .quad(43, 89, 57, 89), .line(56, 91),
                    .quad(43, 90, 30, 96), .quad(18, 91, 7, 91))
                if response {
                    detail.contour(31, 93, .quad(33, 80, 45, 74), .line(52, 90))
                    trim.contour(32, 92, .quad(36, 83, 45, 78), .line(45, 80), .quad(37, 86, 34, 93))
                    detail.contour(25, 77, .quad(41, 80, 44, 77), .quad(48, 78, 44, 82), .line(29, 85))
                } else {
                    detail.contour(16, 77, .line(29, 83), .quad(35, 91, 26, 90), .line(17, 86))
                    trim.contour(26, 86, .line(27, 89), .line(26, 89), .line(25, 86))
                }
            } else if response {
                base.contour(36, 76, .quad(45, 90, 51, 82), .curve(54, 81, 56, 85, 54, 87), .quad(45, 92, 41, 86))
                cut.contour(27, 82, .quad(35, 92, 48, 90), .line(45, 94), .quad(32, 97, 27, 82))
                base.contour(45, 98, .line(54, 73), .quad(57, 68, 59, 74), .line(50, 96))
                cut.contour(53, 73, .line(59, 75), .line(58, 77), .line(52, 75))
            } else {
                base.contour(26, 96, .line(54, 86), .quad(59, 85, 58, 89), .line(34, 98), .line(28, 98))
                cut.contour(32, 80, .quad(35, 83, 42, 91), .line(41, 96), .curve(29, 96, 24, 90, 24, 76))
                detail.contour(29, 77, .quad(33, 85, 42, 85), .quad(48, 87, 43, 92), .line(35, 92),
                    .quad(27, 91, 27, 83))
                trim.contour(39, 89, .line(39, 92), .line(38, 93), .line(37, 88))
            }
        }
    }
}

/// Absolute end points, with controls first in the curve cases.
private enum FigureEdge {
    case line(CGFloat, CGFloat)
    case quad(CGFloat, CGFloat, CGFloat, CGFloat)
    case curve(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
}

private extension Path {
    mutating func contour(_ x: CGFloat, _ y: CGFloat, _ edges: FigureEdge...) {
        move(to: CGPoint(x: x, y: y))
        for edge in edges {
            switch edge {
            case let .line(x, y):
                addLine(to: CGPoint(x: x, y: y))
            case let .quad(cx, cy, x, y):
                addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
            case let .curve(ax, ay, bx, by, x, y):
                addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: ax, y: ay), control2: CGPoint(x: bx, y: by))
            }
        }
        closeSubpath()
    }
}
#endif
