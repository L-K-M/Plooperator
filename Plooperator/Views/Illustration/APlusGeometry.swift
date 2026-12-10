import SwiftUI

/// Top-down drawing of the Ploopy A+ in abstract units (the body is 100 × 110), traced from the
/// keymap card Ploopy ships with it: a large ball in the middle, two small buttons above it,
/// tall buttons on both upper sides, buttons beside its lower half, and two wheels below it.
enum APlusGeometry {
    static let body = CGRect(x: 0, y: 0, width: 100, height: 110)
    static let bodyCornerRadius: CGFloat = 17
    static let innerInset: CGFloat = 3
    static let ballCenter = CGPoint(x: 50, y: 52)
    static let ballRadius: CGFloat = 25
    static let wheelRadius: CGFloat = 14.5
    static let leftWheelCenter = CGPoint(x: 34.5, y: 91)
    static let rightWheelCenter = CGPoint(x: 65.5, y: 91)
    /// Clearance between neighbouring parts.
    static let gap: CGFloat = 1.6

    enum CalloutSide { case left, right, top, bottom }

    struct Part {
        let path: Path
        /// Where the leader line starts, inside the part.
        let anchor: CGPoint
        /// The point of the label the leader line runs to, and which side of the body it is on.
        let labelPoint: CGPoint
        let side: CalloutSide
    }

    /// Distance between the body and the labels around it.
    static let labelMargin: CGFloat = 8
    /// Label sizes, in units.
    static let sideLabelSize = CGSize(width: 76, height: 42)
    static let topLabelSize = CGSize(width: 56, height: 34)
    static let bottomLabelSize = CGSize(width: 56, height: 40)

    /// The drawing including all labels.
    static let contentBounds = CGRect(
        x: -(labelMargin + sideLabelSize.width),
        y: -(labelMargin + topLabelSize.height),
        width: body.width + 2 * (labelMargin + sideLabelSize.width),
        height: body.height + 2 * labelMargin + topLabelSize.height + bottomLabelSize.height)

    static func part(for position: MatrixPosition) -> Part? {
        guard position.row == 0 else { return nil }
        let left = -labelMargin, right = body.width + labelMargin
        let top = -labelMargin, bottom = body.height + labelMargin
        switch position.column {
        case 1: // upper left, tall
            return Part(path: upperLeft, anchor: CGPoint(x: 15, y: 22), labelPoint: CGPoint(x: left, y: 22), side: .left)
        case 2: // top left, small
            return Part(path: topLeft, anchor: CGPoint(x: 38, y: 13), labelPoint: CGPoint(x: 22, y: top), side: .top)
        case 3: // top right, small
            return Part(path: mirrored(topLeft), anchor: CGPoint(x: 62, y: 13), labelPoint: CGPoint(x: 78, y: top), side: .top)
        case 4: // upper right, tall
            return Part(path: mirrored(upperLeft), anchor: CGPoint(x: 85, y: 22), labelPoint: CGPoint(x: right, y: 22), side: .right)
        case 0: // lower left
            return Part(path: lowerLeft, anchor: CGPoint(x: 13, y: 70), labelPoint: CGPoint(x: left, y: 70), side: .left)
        case 5: // lower right
            return Part(path: mirrored(lowerLeft), anchor: CGPoint(x: 87, y: 70), labelPoint: CGPoint(x: right, y: 70), side: .right)
        case 6: // left wheel
            return Part(path: circle(leftWheelCenter, wheelRadius), anchor: CGPoint(x: 31, y: 97),
                        labelPoint: CGPoint(x: 22, y: bottom), side: .bottom)
        case 7: // right wheel
            return Part(path: circle(rightWheelCenter, wheelRadius), anchor: CGPoint(x: 69, y: 97),
                        labelPoint: CGPoint(x: 78, y: bottom), side: .bottom)
        default:
            return nil
        }
    }

    static var bodyPath: Path {
        Path(roundedRect: body, cornerRadius: bodyCornerRadius, style: .continuous)
    }

    static var innerBodyPath: Path {
        Path(roundedRect: body.insetBy(dx: innerInset, dy: innerInset),
             cornerRadius: bodyCornerRadius - innerInset, style: .continuous)
    }

    static var ballPath: Path { circle(ballCenter, ballRadius) }

    static func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    // MARK: Button shapes

    /// The slanted edge between a tall upper button and the small top button next to it:
    /// x = 25 + (y - 4) / 4 on the left side.
    private static func slantX(atY y: CGFloat) -> CGFloat { 25 + (y - 4) / 4 }

    private static var clearance: Path {
        circle(ballCenter, ballRadius + gap)
            .union(circle(leftWheelCenter, wheelRadius + gap))
            .union(circle(rightWheelCenter, wheelRadius + gap))
    }

    private static var upperLeft: Path {
        let shape = Path(roundedRect: CGRect(x: 4.5, y: 4.5, width: 31, height: 45.2), cornerRadius: 9, style: .continuous)
        var keep = Path()
        keep.addLines([CGPoint(x: -10, y: -10), CGPoint(x: slantX(atY: -10) - gap / 2, y: -10),
                       CGPoint(x: slantX(atY: 60) - gap / 2, y: 60), CGPoint(x: -10, y: 60)])
        keep.closeSubpath()
        return shape.intersection(keep).subtracting(clearance)
    }

    private static var topLeft: Path {
        let shape = Path(roundedRect: CGRect(x: 22, y: 4.5, width: 50 - gap / 2 - 22, height: 40), cornerRadius: 6, style: .continuous)
        var keep = Path()
        keep.addLines([CGPoint(x: slantX(atY: -10) + gap / 2, y: -10), CGPoint(x: 60, y: -10),
                       CGPoint(x: 60, y: 60), CGPoint(x: slantX(atY: 60) + gap / 2, y: 60)])
        keep.closeSubpath()
        return shape.intersection(keep).subtracting(clearance)
    }

    private static var lowerLeft: Path {
        Path(roundedRect: CGRect(x: 4.5, y: 51.3, width: 31, height: 40.7), cornerRadius: 8, style: .continuous)
            .subtracting(clearance)
    }

    /// The same shape on the other side of the vertical centre line.
    private static func mirrored(_ path: Path) -> Path {
        path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: body.width, ty: 0))
    }
}
