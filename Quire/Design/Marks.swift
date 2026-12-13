import SwiftUI

// Quire's own marks, drawn on one 24-point grid with round ends, as the 2.0 board drew them: the
// island's three (two bubbles for Chats, a tray with sheets behind it for Projects, two cards with a
// stroke across the front one for Images), the single bubble a chat wears in lists, New chat's
// bubble with a plus, and the ghost that marks incognito. Where one shape stands in front of
// another, the one behind is cut back round it, so a sliver of the page shows between them, as the
// board's masks did. Every mark is one filled outline, built once for each size of line it's asked
// for, so it takes the colour around it and changes colour smoothly.

/// One of Quire's marks.
nonisolated enum Mark: Hashable, Sendable {
    case chats, projects, images, bubble, newChat, ghost
}

/// A mark at a size in points. Filled, as the island's tabs are, or in line; a line keeps the
/// width it's given whatever the size.
struct MarkView: View {
    let mark: Mark
    var size: CGFloat
    var filled: Bool
    var line: CGFloat

    init(_ mark: Mark, size: CGFloat = 22, filled: Bool = false, line: CGFloat = 1.5) {
        self.mark = mark
        self.size = size
        self.filled = filled
        self.line = line
    }

    var body: some View {
        MarkShape(mark: mark, filled: filled, gridLine: line * 24 / max(size, 1))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The mark's outline, scaled from its grid to the square it's given.
struct MarkShape: Shape {
    let mark: Mark
    let filled: Bool
    /// The line's width on the 24-point grid: the width drawn, times 24 over the size.
    let gridLine: CGFloat

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let outline = MarkGeometry.outline(mark, filled: filled, line: gridLine)
        return outline.applying(CGAffineTransform(a: s, b: 0, c: 0, d: s,
                                                  tx: rect.midX - 12 * s, ty: rect.midY - 12 * s))
    }
}

/// The marks' shapes on their grid, and each mark put together from them.
nonisolated enum MarkGeometry {
    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// One mark's outline for a width of line, made once and kept: the cut-outs are boolean
    /// operations on paths, too dear to repeat on every frame.
    static func outline(_ mark: Mark, filled: Bool, line: CGFloat) -> Path {
        // A hundredth of a grid unit is far below a pixel at any size a mark is drawn.
        let w = max(0.2, (line * 100).rounded() / 100)
        return cache.path(MarkKey(mark: mark, filled: filled, line: w)) { build(mark, filled: filled, line: w) }
    }

    private static func build(_ mark: Mark, filled: Bool, line w: CGFloat) -> Path {
        let stroke = StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)
        // The gap left round a shape in front: as wide as the board's mask stroke.
        let cut = StrokeStyle(lineWidth: w * 2.2 + 1.3, lineCap: .round, lineJoin: .round)
        func inFront(_ back: Path, _ front: Path, outline: Path) -> Path {
            back.subtracting(outline.union(outline.strokedPath(cut))).union(front)
        }
        switch mark {
        case .chats:
            if filled { return inFront(pairBack, pairFront, outline: pairFront) }
            return inFront(pairBack.strokedPath(stroke), pairFront.strokedPath(stroke), outline: pairFront)
        case .images:
            let wave = cardWave.strokedPath(StrokeStyle(lineWidth: w, lineCap: .round))
            if filled { return inFront(backCard, frontCard.subtracting(wave), outline: frontCard) }
            return inFront(backCard.strokedPath(stroke), frontCard.strokedPath(stroke).union(wave), outline: frontCard)
        case .projects:
            let lines = trayLines.strokedPath(stroke)
            return (filled ? tray : tray.strokedPath(stroke)).union(lines)
        case .bubble:
            return filled ? bubble : bubble.strokedPath(stroke)
        case .newChat:
            let plusLines = plus.strokedPath(stroke)
            return filled ? bubble.subtracting(plusLines) : bubble.strokedPath(stroke).union(plusLines)
        case .ghost:
            // Glancing: both eyes a little up and to the right.
            if filled { return ghost.subtracting(eyes(radius: 1.35)) }
            return ghost.strokedPath(stroke).union(eyes(radius: 1.2))
        }
    }

    private static func eyes(radius r: CGFloat) -> Path {
        var p = Path()
        for x in [10.4, 15.5] as [CGFloat] {
            p.addEllipse(in: CGRect(x: x - r, y: 11.3 - r, width: 2 * r, height: 2 * r))
        }
        return p
    }

    /// A card of the Images mark: a rounded rectangle turned about its middle.
    private static func card(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ degrees: CGFloat) -> Path {
        let turn = CGAffineTransform(translationX: cx, y: cy)
            .rotated(by: degrees * .pi / 180)
            .translatedBy(x: -cx, y: -cy)
        return Path(roundedRect: CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h), cornerRadius: r, style: .circular)
            .applying(turn)
    }

    static let frontCard = card(7.7, 13.9, 10.4, 14, 2.7, -5)
    static let backCard = card(15.8, 10.1, 10.4, 14, 2.7, 9)

    // The rest were written out from the board's own drawing by a script, which drew them again
    // beside the board's to check by eye.

    /// A round speech bubble, its tail at the lower left.
    static let bubble: Path = {
        var p = Path()
        p.move(to: pt(5.2, 15.5))
        p.addCurve(to: pt(7.31, 4.89), control1: pt(3.14, 11.94), control2: pt(4.04, 7.4))
        p.addCurve(to: pt(18.1, 5.6), control1: pt(10.57, 2.39), control2: pt(15.19, 2.69))
        p.addCurve(to: pt(18.81, 16.39), control1: pt(21.01, 8.51), control2: pt(21.31, 13.13))
        p.addCurve(to: pt(8.2, 18.5), control1: pt(16.3, 19.66), control2: pt(11.76, 20.56))
        p.addLine(to: pt(4, 19.7))
        p.closeSubpath()
        return p
    }()

    /// Chats' larger bubble, behind, its tail to the lower left.
    static let pairBack: Path = {
        var p = Path()
        p.move(to: pt(2.5, 9.6))
        p.addCurve(to: pt(9.4, 2.7), control1: pt(2.5, 5.789), control2: pt(5.589, 2.7))
        p.addCurve(to: pt(16.3, 9.6), control1: pt(13.211, 2.7), control2: pt(16.3, 5.789))
        p.addCurve(to: pt(9.4, 16.5), control1: pt(16.3, 13.411), control2: pt(13.211, 16.5))
        p.addCurve(to: pt(3.6, 17.43), control1: pt(7.47, 16.5), control2: pt(5.61, 16.74))
        p.addQuadCurve(to: pt(2.57, 16.91), control: pt(2.6, 17.81))
        p.addCurve(to: pt(2.5, 9.6), control1: pt(2.78, 14.78), control2: pt(2.5, 12.22))
        p.closeSubpath()
        return p
    }()

    /// Chats' smaller bubble, in front, its tail to the lower right.
    static let pairFront: Path = {
        var p = Path()
        p.move(to: pt(16.7, 20.8))
        p.addCurve(to: pt(11.7, 15.8), control1: pt(13.939, 20.8), control2: pt(11.7, 18.561))
        p.addCurve(to: pt(16.7, 10.8), control1: pt(11.7, 13.039), control2: pt(13.939, 10.8))
        p.addCurve(to: pt(21.7, 15.8), control1: pt(19.461, 10.8), control2: pt(21.7, 13.039))
        p.addCurve(to: pt(21.65, 21.1), control1: pt(21.7, 17.7), control2: pt(21.5, 19.55))
        p.addQuadCurve(to: pt(20.9, 21.48), control: pt(21.62, 21.75))
        p.addCurve(to: pt(16.7, 20.8), control1: pt(19.45, 20.98), control2: pt(18.1, 20.8))
        p.closeSubpath()
        return p
    }()

    /// The Projects tray, narrowing a little towards its foot.
    static let tray: Path = {
        var p = Path()
        p.move(to: pt(5.65, 10.8))
        p.addLine(to: pt(18.35, 10.8))
        p.addQuadCurve(to: pt(19.14, 11.69), control: pt(19.25, 10.8))
        p.addLine(to: pt(18.28, 18.61))
        p.addQuadCurve(to: pt(16.15, 20.5), control: pt(18.05, 20.5))
        p.addLine(to: pt(7.85, 20.5))
        p.addQuadCurve(to: pt(5.72, 18.61), control: pt(5.95, 20.5))
        p.addLine(to: pt(4.86, 11.69))
        p.addQuadCurve(to: pt(5.65, 10.8), control: pt(4.75, 10.8))
        p.closeSubpath()
        return p
    }()

    /// The two sheets stacked behind the tray.
    static let trayLines: Path = {
        var p = Path()
        p.move(to: pt(5.5, 7))
        p.addLine(to: pt(18.5, 7))
        p.move(to: pt(7.6, 3.5))
        p.addLine(to: pt(16.4, 3.5))
        return p
    }()

    /// A round-headed ghost with a hem of three scallops.
    static let ghost: Path = {
        var p = Path()
        p.move(to: pt(4.25, 17.2))
        p.addLine(to: pt(4.25, 11.25))
        p.addCurve(to: pt(12, 3.5), control1: pt(4.25, 6.97), control2: pt(7.72, 3.5))
        p.addCurve(to: pt(19.75, 11.25), control1: pt(16.28, 3.5), control2: pt(19.75, 6.97))
        p.addLine(to: pt(19.75, 17.2))
        p.addCurve(to: pt(17.65, 20.3), control1: pt(19.75, 19.2), control2: pt(18.95, 20.3))
        p.addCurve(to: pt(14.6, 18.45), control1: pt(16.4, 20.3), control2: pt(15.55, 19.5))
        p.addCurve(to: pt(12, 20.3), control1: pt(13.95, 19.6), control2: pt(13.1, 20.3))
        p.addCurve(to: pt(9.4, 18.45), control1: pt(10.9, 20.3), control2: pt(10.05, 19.6))
        p.addCurve(to: pt(6.35, 20.3), control1: pt(8.45, 19.5), control2: pt(7.6, 20.3))
        p.addCurve(to: pt(4.25, 17.2), control1: pt(5.05, 20.3), control2: pt(4.25, 19.2))
        p.closeSubpath()
        return p
    }()

    /// New chat's plus, set in the bubble.
    static let plus: Path = {
        var p = Path()
        p.move(to: pt(12.25, 8.45))
        p.addLine(to: pt(12.25, 13.95))
        p.move(to: pt(9.5, 11.2))
        p.addLine(to: pt(15, 11.2))
        return p
    }()

    /// The stroke drawn across the front card of Images, in the card's own slant.
    static let cardWave: Path = {
        var p = Path()
        p.move(to: pt(4.56, 16.99))
        p.addCurve(to: pt(7.58, 15.92), control1: pt(5.35, 14.61), control2: pt(6.65, 14.49))
        p.addCurve(to: pt(11.23, 15.2), control1: pt(8.51, 17.35), control2: pt(9.84, 17.73))
        return p
    }()

    // MARK: Cache

    nonisolated private struct MarkKey: Hashable {
        let mark: Mark
        let filled: Bool
        let line: CGFloat
    }

    /// Outlines already made, shared by every view drawing a mark. Paths are asked for while views
    /// are drawn, so the store is locked rather than tied to the main actor.
    nonisolated private final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [MarkKey: Path] = [:]

        func path(_ key: MarkKey, make: () -> Path) -> Path {
            lock.lock()
            defer { lock.unlock() }
            if let p = paths[key] { return p }
            let p = make()
            paths[key] = p
            return p
        }
    }

    private static let cache = Store()
}
