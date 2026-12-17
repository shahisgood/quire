import SwiftUI

// How hard a chat's model thinks, as the message box shows it: a small dial beside the level's
// name, filled as far round as the level goes, its needle sweeping over the top to a new level
// (never through the gap at its foot). Tapped, a menu of the model's levels, each with its own
// little dial and a few words on what it costs.

/// The levels a chat's model thinks at, in order: Off first where the model can be told not to
/// think, then Auto, which asks for nothing, then the model's own levels; the one in use; and the
/// budget, for a chat that thinks to a token budget instead.
struct ThinkingLevels {
    nonisolated enum Level: Hashable, Identifiable, Sendable {
        case off
        /// Nothing asked for, so the model thinks as its maker set it up, as hard as it likes.
        case auto
        case effort(ReasoningEffort)

        var id: String {
            switch self {
            case .off: "off"
            case .auto: "auto"
            case .effort(let e): e.rawValue
            }
        }

        var name: String {
            switch self {
            case .off: "Off"
            case .auto: "Auto"
            case .effort(let e):
                switch e {
                case .none: "Off"
                case .minimal: "Minimal"
                case .low: "Low"
                case .medium: "Medium"
                case .high: "High"
                case .xhigh: "Max"
                }
            }
        }

        /// What each level costs, in a few words.
        var about: String {
            switch self {
            case .off: "Answers straight away"
            case .auto: "As hard as the model sees fit"
            case .effort(let e):
                switch e {
                case .none: "Answers straight away"
                case .minimal: "A moment's thought"
                case .low: "Thinks briefly"
                case .medium: "Thinks it through"
                case .high: "Thinks hard; costs more"
                case .xhigh: "Longest, and costs most"
                }
            }
        }
    }

    let levels: [Level]
    /// The level in use, or nil on a token budget.
    let selected: Level?
    /// The thinking budget in tokens, for a chat set to one in its settings.
    let budget: Int?

    /// Nil for a model that doesn't think.
    init?(session: ChatSession) {
        guard let model = session.model, model.supportsReasoning else { return nil }
        let style = ReasoningStyle.detect(model)
        let efforts = style.efforts.filter { $0 != ReasoningEffort.none }
        var levels: [Level] = []
        if style.canDisable { levels.append(.off) }
        // Wherever there's a level to choose, so the model's own can be had back once another is
        // picked.
        if efforts.count > 1 { levels.append(.auto) }
        levels += efforts.map(Level.effort)
        guard !levels.isEmpty else { return nil }
        self.levels = levels
        let r = session.effectiveSettings.reasoning
        // Asked not to think, a model that can't be told so keeps its own level: its only one, or
        // whichever it likes.
        let unasked: Level = style.canDisable ? .off : (levels.count == 1 ? levels[0] : .auto)
        if r?.isAuto == true {
            // Nothing asked for: the model's own level, or its only one.
            selected = levels.contains(.auto) ? .auto : levels.last
            budget = nil
        } else if let level = style.alwaysOnLevel(r ?? ReasoningSettings()) {
            // A model that always thinks shows the level it's sent, Off included.
            selected = .effort(level)
            budget = nil
        } else {
            switch r?.mode {
            case .effort?:
                let e = r?.effort ?? .medium
                selected = e == ReasoningEffort.none ? unasked : Self.nearest(e, in: levels)
                budget = nil
            case .budget?:
                selected = nil
                budget = r?.maxTokens ?? style.defaultBudget
            default:
                selected = unasked
                budget = nil
            }
        }
    }

    /// A level kept from another model that this one lacks shows as the nearest it has at or above
    /// it, or its highest, as `ReasoningStyle.alwaysOnLevel` reads one.
    private static func nearest(_ e: ReasoningEffort, in levels: [Level]) -> Level? {
        if levels.contains(.effort(e)) { return .effort(e) }
        let order = ReasoningEffort.allCases
        let rank = order.firstIndex(of: e) ?? 0
        let efforts = levels.compactMap { level -> ReasoningEffort? in
            if case .effort(let x) = level { return x }
            return nil
        }
        let near = efforts.first { (order.firstIndex(of: $0) ?? 0) >= rank } ?? efforts.last
        return near.map(Level.effort)
    }

    /// How far round the dial a level sits: empty is Off, full is the model's most, and Auto
    /// halfway, since the model thinks all the same. Auto isn't a step of its own, so the levels
    /// sit where they would without it. A model with one level sits full.
    func fraction(of level: Level?) -> CGFloat {
        guard let level, levels.contains(level) else { return 0 }
        if level == .auto { return 0.5 }
        let steps = levels.filter { $0 != .auto }
        guard let i = steps.firstIndex(of: level) else { return 0 }
        let n = steps.count
        guard n > 1 else { return 1 }
        return steps.first == .off ? CGFloat(i) / CGFloat(n - 1) : CGFloat(i + 1) / CGFloat(n)
    }

    /// The word beside the dial in the message box.
    var word: String {
        if let budget { return Fmt.tokens(budget) }
        return selected?.name ?? "Auto"
    }
}

/// The dial: an arc from the lower left over the top to the lower right, filled to the level, with
/// a needle turned to it. Animatable, so a new level sweeps round the arc rather than jumping.
struct ThinkingDial: View, Animatable {
    var fraction: CGFloat
    var size: CGFloat = 18

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    /// Where the arc starts, and how far round it runs, leaving its gap at the foot.
    private static let start = 120.0
    private static let sweep = 300.0

    var body: some View {
        Canvas { context, canvas in
            let s = canvas.width / 24
            // The same few points of line at any size: a hair finer on the smallest dials.
            let line: CGFloat = size < 22 ? 1.7 : 2
            let round = StrokeStyle(lineWidth: line, lineCap: .round)
            let centre = CGPoint(x: 12 * s, y: 12.6 * s)
            let r = 8.4 * s
            var track = Path()
            track.addRelativeArc(center: centre, radius: r, startAngle: .degrees(Self.start), delta: .degrees(Self.sweep))
            var faint = context
            faint.opacity = 0.24
            faint.stroke(track, with: .foreground, style: round)
            let f = min(1, max(0, fraction))
            if f > 0.002 {
                var fill = Path()
                fill.addRelativeArc(center: centre, radius: r, startAngle: .degrees(Self.start), delta: .degrees(Self.sweep * Double(f)))
                context.stroke(fill, with: .foreground, style: round)
            }
            let a = Angle.degrees(Self.start + Self.sweep * Double(f)).radians
            var needle = Path()
            needle.move(to: centre)
            needle.addLine(to: CGPoint(x: centre.x + r * 0.6 * cos(a), y: centre.y + r * 0.6 * sin(a)))
            context.stroke(needle, with: .foreground, style: StrokeStyle(lineWidth: line * 1.05, lineCap: .round))
            let hub = line * 0.95
            context.fill(Path(ellipseIn: CGRect(x: centre.x - hub, y: centre.y - hub, width: hub * 2, height: hub * 2)), with: .foreground)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The thinking menu, from the dial in the message box: each of the model's levels with its own
/// little dial, its name and what it costs, the one in use ticked. A chat on a token budget lists
/// the budget last, ticked in place of a level, and changed in the chat's settings.
struct ThinkingMenu: View {
    let session: ChatSession
    let panels: ChatPanels
    let openSettings: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The close a picked level has asked for, a beat away (see `closeSoon`).
    @State private var closing: Task<Void, Never>? = nil

    var body: some View {
        if let t = ThinkingLevels(session: session) {
            // More than four rows and they tighten, and again past six (Off, Auto and five levels),
            // so the longest list still sits in a short window, never under a finger's 44 points.
            let rows = t.levels.count + (t.budget == nil ? 0 : 1)
            let rowHeight: CGFloat = rows > 6 ? 44 : (rows > 4 ? 46 : 50)
            VStack(alignment: .leading, spacing: 0) {
                Text("Thinking")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.qInk2)
                    .padding(.horizontal, Space.m)
                    .padding(.top, Space.s)
                    .padding(.bottom, Space.xs)
                    .accessibilityAddTraits(.isHeader)
                ForEach(t.levels) { level in
                    row(dial: t.fraction(of: level), name: level.name,
                        about: t.levels.count == 1 ? "This model's only level" : level.about,
                        ticked: t.budget == nil && t.selected == level, height: rowHeight) {
                        pick(level)
                    }
                }
                if let budget = t.budget {
                    Rectangle()
                        .fill(Color.qRule)
                        .frame(height: 0.5)
                        .padding(.horizontal, Space.m)
                        .padding(.vertical, Space.xs)
                    row(symbol: "slider.horizontal.3", name: "Token budget",
                        about: "\(Fmt.tokens(budget)) tokens · chat settings", ticked: true, height: rowHeight) {
                        panels.close()
                        openSettings()
                    }
                }
            }
            .padding(6)
            .onChange(of: panels.open) { _, open in
                // A close asked for by a picked level belongs to this window alone.
                if open != .levels { closing?.cancel() }
            }
            .onDisappear { closing?.cancel() }
        }
    }

    private func row(dial: CGFloat? = nil, symbol: String? = nil, name: String, about: String, ticked: Bool,
                     height: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                Group {
                    if let dial {
                        ThinkingDial(fraction: dial, size: 22)
                    } else if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 17))
                    }
                }
                .foregroundStyle(ticked ? Color.qInk : Color.qInk2)
                .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.body.weight(ticked ? .semibold : .regular))
                        .foregroundStyle(Color.qInk)
                    Text(about)
                        .font(.caption)
                        .foregroundStyle(Color.qInk2)
                        .lineLimit(1)
                }
                Spacer(minLength: Space.s)
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.qAccent)
                    .opacity(ticked ? 1 : 0)
            }
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, minHeight: height)
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityAddTraits(ticked ? .isSelected : [])
        .accessibilityHint(about)
    }

    private func pick(_ level: ThinkingLevels.Level) {
        Haptics.selection()
        withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.18)) {
            switch level {
            case .off: session.setThinking(nil)
            case .auto: session.setThinkingAuto()
            case .effort(let e): session.setThinking(e)
            }
        }
        closeSoon()
    }

    /// A level picked (or the one already chosen, tapped again) closes the menu, as a menu closes
    /// once you've chosen: a beat after the tick moves, so you see where it lands before the window
    /// folds back into the dial, which by then has swept round to it.
    private func closeSoon() {
        let beat = reduceMotion ? 60 : 200
        closing?.cancel()
        closing = Task {
            try? await Task.sleep(for: .milliseconds(beat))
            guard !Task.isCancelled, panels.open == .levels else { return }
            panels.close()
        }
    }
}
