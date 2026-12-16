import SwiftUI

// A one-colour outline of the lighthouse (cap, lantern room, tower, beam wedge), drawn as vector paths in a
// 16 x 16 box. It takes whatever foreground colour it is given, so in the menu bar it follows the bar's tint (the
// same job a template image does) and in the popover title it is tinted with the accent purple.
struct LighthouseShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 16
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        // tower: a tapered trapezoid
        path.move(to: p(4.6, 15)); path.addLine(to: p(5.6, 6.2)); path.addLine(to: p(8.4, 6.2)); path.addLine(to: p(9.4, 15)); path.closeSubpath()
        // gallery rail under the lantern room
        path.move(to: p(4.8, 6.2)); path.addLine(to: p(9.2, 6.2))
        // lantern room
        path.addRect(CGRect(x: rect.minX + 5.7 * s, y: rect.minY + 3.6 * s, width: 2.6 * s, height: 2.6 * s))
        // cap
        path.move(to: p(5.2, 3.6)); path.addLine(to: p(7, 1.4)); path.addLine(to: p(8.8, 3.6))
        // beam wedge, opening to the right
        path.move(to: p(8.3, 4.5)); path.addLine(to: p(15.4, 2.2))
        path.move(to: p(8.3, 5.3)); path.addLine(to: p(15.4, 7.4))
        // base line
        path.move(to: p(3.2, 15)); path.addLine(to: p(10.8, 15))
        return path
    }
}

struct LighthouseGlyph: View {
    var size: CGFloat = 14
    var body: some View {
        LighthouseShape().stroke(style: StrokeStyle(lineWidth: max(size / 13, 0.9), lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}
