import SwiftUI
import UIKit

// The top of each place in 2.0.1: no navigation bar, as on the 2.0 board. The gear and the magnifier
// float in glass circles; the place's name sits large at the top of its page and scrolls with it,
// and once it has gone under, shows small between the circles over a fade that takes whatever runs
// beneath. The same scrolling tucks the island away into the place you're on, and brings it back
// as you scroll up.

// MARK: - Scrolling

/// How far down the place in front has been scrolled, read from its scroll view (see
/// `PullToSearchProbe`), for its header and for the island.
@Observable
final class PlaceScroll {
    /// The large title has gone under the header: the name shows small there instead.
    private(set) var tucked = false
    /// Something runs under the header, which fades it out.
    private(set) var underHeader = false
    /// Scrolled on down through the place: the island has tucked itself into the place you're on.
    private(set) var collapsed = false

    /// The scroll view of the place in front, for a tap on its place to take it back to the top.
    /// Only this one reports: a list on its way out, still gliding, says nothing.
    @ObservationIgnored weak var view: UIScrollView?
    /// A finger is on the island, which keeps its shape until the finger lifts.
    @ObservationIgnored var pinned = false
    @ObservationIgnored private var lastY: CGFloat = 0
    /// How far the place has moved one way since it last turned.
    @ObservationIgnored private var travel: CGFloat = 0

    /// Near the top the island always stands whole, so a short list never loses it.
    private static let openNear: CGFloat = 60
    /// How far down, and how far back up, before the island tucks away or comes back: further
    /// down than up, so it goes only for real reading and returns at the first sign of turning.
    private static let tuckAfter: CGFloat = 32
    private static let returnAfter: CGFloat = 14

    /// Where the scroll view is: `y` from its top, `end` the furthest it goes, and whether a finger
    /// or the fling after one is moving it, rather than its content changing. `heads`: the page is
    /// a place's own, under its header. A page pushed over a place has the system's bar instead,
    /// and leaves the header of the place beneath it as it was, so going there and back moves
    /// nothing in it.
    func moved(to y: CGFloat, end: CGFloat, byUser: Bool, heads: Bool) {
        let delta = y - lastY
        lastY = y
        if heads {
            let tuck = y > PlaceTitle.tuckAt
            if tuck != tucked { tucked = tuck }
            let under = y > 1
            if under != underHeader { underHeader = under }
        }
        if pinned {
            travel = 0
            return
        }
        // With VoiceOver, the island never tucks away: its places stay where they're found.
        if y < Self.openNear || UIAccessibility.isVoiceOverRunning {
            travel = 0
            if collapsed { collapsed = false }
            return
        }
        // Bouncing at the foot of the list isn't scrolling back up.
        guard byUser, y < end - 1 || delta > 0 else { return }
        if (delta > 0) != (travel > 0) { travel = 0 }
        travel += delta
        if travel > Self.tuckAfter, !collapsed {
            collapsed = true
        } else if travel < -Self.returnAfter, collapsed {
            collapsed = false
        }
    }

    /// A scroll view coming in front takes over the reports, from where it stands: the header
    /// shows at once how far down it is, with nothing to animate from the page before, and the
    /// distance toward tucking the island away counts from here.
    func claim(_ s: UIScrollView, heads: Bool) {
        view = s
        let y = s.contentOffset.y + s.adjustedContentInset.top
        lastY = y
        travel = 0
        if heads { settleHeader(tucked: y > PlaceTitle.tuckAt, under: y > 1) }
    }

    /// The island whole again, from a tap on it or from going somewhere else.
    func expand() {
        travel = 0
        // A list still gliding from a fling stops, as a tap on the list itself would stop it:
        // otherwise it would tuck the island away again a moment later.
        if let v = view, v.isDecelerating { v.setContentOffset(v.contentOffset, animated: false) }
        if collapsed { collapsed = false }
    }

    /// Another place, which starts at its top: its header starts there too, rather than from the
    /// last place's scrolling, and the island stands whole.
    func arrived() {
        settleHeader(tucked: false, under: false)
        expand()
    }

    /// A place with nothing to scroll: its title in full, nothing under the header, the island
    /// whole, and no list for a tap to take back to the top.
    func reset() {
        view = nil
        lastY = 0
        travel = 0
        settleHeader(tucked: false, under: false)
        if collapsed { collapsed = false }
    }

    /// The header as a page comes in front: set at once, since it's the page's own state rather
    /// than a scroll to follow.
    private func settleHeader(tucked t: Bool, under u: Bool) {
        guard t != tucked || u != underHeader else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if t != tucked { tucked = t }
            if u != underHeader { underHeader = u }
        }
    }

    /// Back to the top of the place in front, as a tap on the place you're on asks.
    func scrollToTop() {
        guard let v = view else { return }
        v.setContentOffset(CGPoint(x: v.contentOffset.x, y: -v.adjustedContentInset.top), animated: true)
    }
}

// MARK: - Header

/// A place's header: the gear at the left for Settings and the magnifier at the right for search
/// (or, while chats are being picked, what picking needs), the place's name small between them once
/// the large title has gone under, and a fade over whatever scrolls beneath. It stands in the top
/// safe area, so the page scrolls under it.
struct PlaceHeader<Leading: View, Trailing: View>: View {
    let title: String
    /// The name shows small whatever the scrolling, for a page whose large title says something
    /// else (picking chats, say).
    var alwaysTitled: Bool
    let leading: Leading
    let trailing: Trailing
    @Environment(PlaceScroll.self) private var places
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Tall enough for the circles with a little air, as a navigation bar is.
    static var height: CGFloat { 52 }
    /// How far below the header the fade runs on, so what passes under goes softly.
    static var fadeBelow: CGFloat { 30 }

    init(title: String, alwaysTitled: Bool = false,
         @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.alwaysTitled = alwaysTitled
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        let titled = alwaysTitled || places.tucked
        HStack(spacing: Space.m) {
            leading
            Spacer(minLength: 0)
            trailing
        }
        .overlay {
            Text(title)
                .displayFont { .system(size: 17, weight: .bold, design: $0) }
                .tracking(-0.2)
                .foregroundStyle(Color.qInk)
                .lineLimit(1)
                .padding(.horizontal, 64)
                .opacity(titled ? 1 : 0)
                .offset(y: titled || reduceMotion ? 0 : 5)
                .animation(reduceMotion ? .easeOut(duration: 0.12) : .smooth(duration: 0.24), value: titled)
                // Tapped, the place goes back to its top, as the status bar takes it.
                .frame(height: 44)
                .contentShape(.rect)
                .onTapGesture { places.scrollToTop() }
                // Not while picking chats, whose buttons stand close beside it.
                .allowsHitTesting(titled && !alwaysTitled)
                .accessibilityAddTraits(alwaysTitled ? [] : .isButton)
                .accessibilityHint(alwaysTitled ? "" : "Goes back to the top")
                .accessibilityHidden(!titled)
        }
        .padding(.horizontal, Space.l)
        .frame(height: Self.height)
        // The strip takes its own touches, as a bar does: a row passing under it, hidden by the
        // fade, can't be opened through it.
        .contentShape(.rect)
        .onTapGesture {}
        // The page fades out under the header, up to the very top of the screen, once anything
        // runs beneath it: at the top of a page it stands on the page's own background.
        .background {
            LinearGradient(stops: [
                .init(color: Color.qBase, location: 0),
                .init(color: Color.qBase, location: 0.55),
                .init(color: Color.qBase.opacity(0), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .padding(.bottom, -Self.fadeBelow)
            .ignoresSafeArea(edges: .top)
            .opacity(places.underHeader ? 1 : 0)
            .animation(.easeOut(duration: 0.18), value: places.underHeader)
            .allowsHitTesting(false)
        }
    }
}

extension PlaceHeader where Leading == GearCircle, Trailing == MagnifierCircle {
    /// The usual header: the gear and the magnifier.
    init(title: String) {
        self.init(title: title, leading: { GearCircle() }, trailing: { MagnifierCircle() })
    }
}

/// The gear at the top left of every place: Settings.
struct GearCircle: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HeaderCircle(label: "Settings") {
            Haptics.selection()
            app.openSettings()
        } content: {
            Image(systemName: "gearshape")
                .font(.system(size: 19, weight: .regular))
        }
    }
}

/// The magnifier at the top right: search, also reached by pulling the page down past its top.
struct MagnifierCircle: View {
    @Environment(AppModel.self) private var app
    @Environment(SearchPull.self) private var pull

    var body: some View {
        HeaderCircle(label: "Search", hint: "Finds projects, chats and what was said in them") {
            Haptics.selection()
            app.openSearch()
        } content: {
            MagnifierGlyph(pull: pull)
                .font(.system(size: 19, weight: .regular))
        }
    }
}

/// A round glass button in a place's header, the size of a bar's.
struct HeaderCircle<Content: View>: View {
    let label: String
    var hint: String? = nil
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            content
                .foregroundStyle(Color.qInk)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(hint ?? "")
    }
}

/// A word in a capsule of glass in a header, the height of the circles: what picking chats needs,
/// say. Prominent, it's washed in a colour (the accent, unless asked otherwise), for the way out.
struct HeaderPill: View {
    let label: String
    var prominent = false
    /// A project's colour, say, in place of the accent: white reads on any of them.
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.body.weight(prominent ? .semibold : .regular))
                .foregroundStyle(prominent ? (tint == nil ? Color.qOnAccent : Color.white) : Color.qInk)
                .lineLimit(1)
                .padding(.horizontal, Space.l)
                .frame(height: 44)
                .glassEffect(prominent ? .regular.tint(tint ?? Color.qAccent).interactive() : .regular.interactive(), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// The magnifier, which turns to the accent as the ring round it closes, and says where it is for
/// the ring to be drawn round it and the search field to grow out of it. Its own view, so the ring
/// closing redraws this alone.
struct MagnifierGlyph: View {
    let pull: SearchPull

    var body: some View {
        Image(systemName: "magnifyingglass")
            .foregroundStyle(pull.armed ? Color.qAccent : Color.qInk)
            .animation(Motion.quick, value: pull.armed)
            .onGeometryChange(for: CGPoint.self) { proxy in
                let f = proxy.frame(in: .global)
                return CGPoint(x: f.midX.rounded(), y: f.midY.rounded())
            } action: { centre in
                pull.magnifier = centre
            }
    }
}

extension View {
    /// A place's own header in place of the navigation bar, standing in the top safe area so the
    /// page scrolls under it. Pages pushed over a place keep the bar, for its way back.
    func placeHeader<Header: View>(@ViewBuilder _ header: () -> Header) -> some View {
        self
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) { header() }
    }
}

// MARK: - Title

/// A place's name, large, at the top of its page, set as on the 2.0 board: the title face, bold,
/// drawn a little tight. Scrolled under the header, it shows small there.
struct PlaceTitle: View {
    let text: String

    /// A fiftieth of the size tighter than the face's own spacing.
    static let tracking: CGFloat = -0.02
    /// How far the page scrolls before the title has gone under the header.
    static let tuckAt: CGFloat = 38
    /// Where the title starts in from the screen's edge, a little further than the page's content.
    static let inset: CGFloat = 20

    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34

    var body: some View {
        Text(text)
            .displayFont { .system(size: size, weight: .bold, design: $0) }
            .tracking(size * Self.tracking)
            .foregroundStyle(Color.qInkStrong)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.opacity)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Space.xs)
            .padding(.bottom, Space.s)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A place with nothing in it yet: its title where it always is, and what the place is for in the
/// middle of the space between that and the island, the same on every place.
struct PlaceEmpty<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(PlaceScroll.self) private var places

    var body: some View {
        VStack(spacing: 0) {
            PlaceTitle(text: title)
                .padding(.horizontal, PlaceTitle.inset)
            Spacer(minLength: Space.l)
            content
                .frame(maxWidth: .infinity)
            Spacer(minLength: Space.l)
            // A little more room below than above, so the words sit at the optical middle of
            // what you can see rather than the measured one, which reads as low.
            Color.clear.frame(height: Space.m)
        }
        .onAppear { places.reset() }
    }
}
