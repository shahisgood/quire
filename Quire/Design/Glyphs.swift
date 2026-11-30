import SwiftUI

// Quire's own line glyphs for the places it lists (a chat, a project, the images), drawn on one
// 24-point grid with one stroke and round ends, so they sit together as a set the way a row of
// system symbols of different makes doesn't. Each is a few lines and curves, no arcs, set out once
// and checked by eye as a drawing before being put here.

/// A place's mark in a list.
enum Glyph {
    case chat, project, images
}

/// One of Quire's glyphs, at the size given, in the foreground style around it.
struct GlyphView: View {
    let glyph: Glyph
    /// The side of the square it's drawn in.
    var size: CGFloat = 22
    /// How thick its line is, in points, whatever the size.
    var line: CGFloat = 1.5

    init(_ glyph: Glyph, size: CGFloat = 22, line: CGFloat = 1.5) {
        self.glyph = glyph
        self.size = size
        self.line = line
    }

    var body: some View {
        GlyphShape(glyph: glyph)
            .stroke(style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The glyph's outline, scaled from its 24-point grid to the rectangle it's given.
struct GlyphShape: Shape {
    let glyph: Glyph

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let o = CGPoint(x: rect.midX - 12 * s, y: rect.midY - 12 * s)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        var p = Path()
        switch glyph {
        case .chat:
            // A round speech bubble, its tail at the lower left.
            p.move(to: pt(5.2, 15.5))
            p.addCurve(to: pt(7.31, 4.89), control1: pt(3.14, 11.94), control2: pt(4.04, 7.4))
            p.addCurve(to: pt(18.1, 5.6), control1: pt(10.57, 2.39), control2: pt(15.19, 2.69))
            p.addCurve(to: pt(18.81, 16.39), control1: pt(21.01, 8.51), control2: pt(21.31, 13.13))
            p.addCurve(to: pt(8.2, 18.5), control1: pt(16.3, 19.66), control2: pt(11.76, 20.56))
            p.addLine(to: pt(4, 19.7))
            p.closeSubpath()
        case .project:
            // A folder.
            p.move(to: pt(3.5, 7))
            p.addQuadCurve(to: pt(5.75, 4.75), control: pt(3.5, 4.75))
            p.addLine(to: pt(8.7, 4.75))
            p.addQuadCurve(to: pt(10.2, 5.4), control: pt(9.6, 4.75))
            p.addLine(to: pt(11.3, 6.6))
            p.addQuadCurve(to: pt(12.8, 7.25), control: pt(11.9, 7.25))
            p.addLine(to: pt(18.25, 7.25))
            p.addQuadCurve(to: pt(20.5, 9.5), control: pt(20.5, 7.25))
            p.addLine(to: pt(20.5, 17))
            p.addQuadCurve(to: pt(18.25, 19.25), control: pt(20.5, 19.25))
            p.addLine(to: pt(5.75, 19.25))
            p.addQuadCurve(to: pt(3.5, 17), control: pt(3.5, 19.25))
            p.closeSubpath()
        case .images:
            // A frame, a sun and a line of hills.
            p.addRoundedRect(in: CGRect(x: o.x + 3.5 * s, y: o.y + 4.75 * s, width: 17 * s, height: 14.5 * s),
                             cornerSize: CGSize(width: 3.2 * s, height: 3.2 * s), style: .circular)
            p.addEllipse(in: CGRect(x: o.x + 7.05 * s, y: o.y + 8.05 * s, width: 3.1 * s, height: 3.1 * s))
            p.move(to: pt(3.9, 16.4))
            p.addLine(to: pt(7.6, 12.9))
            p.addQuadCurve(to: pt(9.6, 12.9), control: pt(8.6, 12))
            p.addLine(to: pt(11.4, 14.6))
            p.addLine(to: pt(13.9, 12.1))
            p.addQuadCurve(to: pt(15.9, 12.1), control: pt(14.9, 11.2))
            p.addLine(to: pt(20.1, 16))
        }
        return p
    }
}
