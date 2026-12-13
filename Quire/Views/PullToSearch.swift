import SwiftUI
import UIKit

// Pull a place down past its top and a ring closes round the magnifier in its corner, with a word
// beside it; let go once the ring has closed and search opens, its field growing out of the
// magnifier. Ease back before it closes and nothing happens.

/// How far the place in front has been pulled down past its top, and where its magnifier is. Its
/// own small model, so a pull redraws the ring alone and not the page under it on every frame.
@Observable
final class SearchPull {
    /// How far past the top the ring takes to close.
    static let reach: CGFloat = 92

    /// 0 at rest, 1 with the ring closed.
    private(set) var progress: CGFloat = 0
    /// Closed under a finger: let go now, and it searches.
    private(set) var armed = false
    /// The middle of the magnifier in the corner of the place in front, in the window.
    var magnifier: CGPoint? = nil
    @ObservationIgnored private var holding = false

    func began() {
        holding = true
        Haptics.prepare()
    }

    func moved(_ pulled: CGFloat) {
        let p = min(1, max(0, pulled / Self.reach))
        // Only real changes, so a list at rest doesn't keep redrawing its ring.
        if abs(p - progress) > 0.004 || (p == 0) != (progress == 0) || (p == 1) != (progress == 1) {
            progress = p
        }
        guard holding else { return }
        if p >= 1, !armed {
            armed = true
            // The ring catching shut: a step, felt as it's seen.
            Haptics.selection()
        } else if p < 0.8, armed {
            // Eased back off it: no search after all. A little room, so it doesn't flicker on the mark.
            armed = false
        }
    }

    /// The list it was pulled on has gone, say for another place chosen as it bounced back: nothing
    /// is pulled now, whatever it last said.
    func reset() {
        holding = false
        if armed { armed = false }
        if progress != 0 { progress = 0 }
    }

    /// The finger has lifted. Whether the ring was closed as it did.
    func ended() -> Bool {
        holding = false
        let searches = armed
        armed = false
        return searches
    }
}

/// The ring round the magnifier and the word beside it, drawn over everything at the magnifier's
/// place, since a bar's button can't draw outside itself.
struct SearchRingLayer: View {
    let pull: SearchPull
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            if let centre = pull.magnifier, pull.progress > 0.02 {
                let origin = geo.frame(in: .global).origin
                let c = CGPoint(x: centre.x - origin.x, y: centre.y - origin.y)
                let shown = min(1, pull.progress * 2)
                ZStack(alignment: .topLeading) {
                    ZStack {
                        Circle()
                            .stroke(Color.qInk.opacity(0.12), lineWidth: 2.4)
                        Circle()
                            .trim(from: 0, to: pull.progress)
                            .stroke(Color.qAccent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 52, height: 52)
                    .scaleEffect(pull.armed ? 1.08 : 1)
                    .animation(reduceMotion ? nil : Motion.bouncy, value: pull.armed)
                    .position(c)
                    Text(pull.armed ? "Let go to search" : "Pull to search")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(pull.armed ? Color.qAccent : Color.qInk2)
                        .contentTransition(.opacity)
                        .padding(.horizontal, 13)
                        .frame(height: 30)
                        .glassEffect(.regular, in: .capsule)
                        .fixedSize()
                        .opacity(Double(shown))
                        .offset(x: reduceMotion ? 0 : (1 - shown) * 14)
                        .animation(Motion.quick, value: pull.armed)
                        // Its right edge a little short of the ring, level with the magnifier.
                        .frame(width: max(0, c.x - 38), height: 30, alignment: .trailing)
                        .offset(y: c.y - 15)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Watches the scroll view it's set behind (a list, or a page that scrolls) for a pull past its
/// top, and tells `SearchPull` how far, and whether the finger let go with the ring closed. A probe
/// on the scroll view itself rather than SwiftUI's scroll geometry, which a `List` doesn't always
/// report.
struct PullToSearchProbe: UIViewRepresentable {
    let pull: SearchPull?
    /// How far down the page is, for its header and the island.
    let places: PlaceScroll?
    let enabled: Bool
    let onSearch: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        context.coordinator.pull = pull
        context.coordinator.places = places
        context.coordinator.enabled = enabled
        context.coordinator.onSearch = onSearch
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ProbeView: UIView {
        weak var coordinator: Coordinator?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                coordinator?.detach()
                return
            }
            // Once laid out, so its frame can be matched to the scroll view's.
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        private func attach() {
            guard let window else { return }
            let frame = convert(bounds, to: window)
            coordinator?.attach(to: Self.scrollView(near: self, matching: frame, in: window))
        }

        /// The scroll view this sits behind: the page's own, as wide as this and covering its
        /// middle, whether SwiftUI has set this inside it or beside it. Its height isn't compared,
        /// since a page that scrolls under the bars reaches past the safe area this keeps to.
        private static func scrollView(near view: UIView, matching frame: CGRect, in window: UIWindow) -> UIScrollView? {
            var up = view.superview
            while let v = up {
                if let s = v as? UIScrollView, !(s is UITextView), covers(s, frame, window) { return s }
                up = v.superview
            }
            var level = view.superview
            var depth = 0
            while let l = level, depth < 8 {
                if let found = search(l, frame: frame, window: window) { return found }
                level = l.superview
                depth += 1
            }
            return nil
        }

        private static func covers(_ s: UIScrollView, _ frame: CGRect, _ window: UIWindow) -> Bool {
            let f = s.convert(s.bounds, to: window)
            return abs(f.width - frame.width) < 2 && f.contains(CGPoint(x: frame.midX, y: frame.midY))
        }

        private static func search(_ root: UIView, frame: CGRect, window: UIWindow) -> UIScrollView? {
            var queue: [UIView] = [root]
            var seen = 0
            while !queue.isEmpty, seen < 600 {
                let v = queue.removeFirst()
                seen += 1
                if let s = v as? UIScrollView, !(s is UITextView) {
                    if covers(s, frame, window) { return s }
                    // Not inside another scroll view: a row's code or a strip of pictures isn't the page.
                    continue
                }
                queue += v.subviews
            }
            return nil
        }
    }

    final class Coordinator: NSObject {
        var pull: SearchPull?
        var places: PlaceScroll?
        var enabled = true
        var onSearch: () -> Void = {}
        private weak var scroll: UIScrollView?
        private var watching: NSKeyValueObservation?
        /// A place's own page, under its header: the one with a pull to search. A page pushed over
        /// a place has the system's bar, and only tucks the island.
        private var heads: Bool { pull != nil }

        func attach(to s: UIScrollView?) {
            guard let s, s !== scroll else { return }
            detach()
            scroll = s
            places?.claim(s, heads: heads)
            // From the start, so a list that has just appeared says at once that it isn't pulled.
            watching = s.observe(\.contentOffset, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.moved(view) }
            }
            s.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
        }

        func detach() {
            watching?.invalidate()
            watching = nil
            if let scroll {
                scroll.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
                pull?.reset()
                if places?.view === scroll { places?.view = nil }
            }
            scroll = nil
        }

        private func moved(_ s: UIScrollView) {
            let inset = s.adjustedContentInset
            let y = s.contentOffset.y + inset.top
            // Only the page in front tells the header and the island: one on its way out, still
            // gliding, would otherwise speak for the page that replaced it.
            if let places, places.view === s {
                let end = max(0, s.contentSize.height + inset.top + inset.bottom - s.bounds.height)
                places.moved(to: y, end: end, byUser: s.isTracking || s.isDecelerating, heads: heads)
            }
            guard enabled else { return }
            pull?.moved(-y)
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began:
                // A page left without its reports takes them back as soon as it's scrolled: the
                // page under it, put back in the window by a swipe back that was then let go,
                // took them, and gave them up again as it left.
                if let scroll, let places, places.view !== scroll { places.claim(scroll, heads: heads) }
                if enabled { pull?.began() }
            case .ended, .cancelled, .failed:
                if pull?.ended() == true, enabled {
                    Haptics.tap()
                    onSearch()
                }
            default:
                break
            }
        }
    }
}

extension View {
    /// Pull this place's scroll view down past its top to search. Its scrolling also tells the
    /// header and the island how far down the place is (see `PlaceScroll`).
    func pullsToSearch(_ pull: SearchPull, enabled: Bool = true, onSearch: @escaping () -> Void) -> some View {
        modifier(PlaceScrollProbe(pull: pull, enabled: enabled, onSearch: onSearch))
    }

    /// Only the scrolling, for a page over a place with no pull of its own (a project's, the
    /// archive), so the island tucks away there too.
    func tracksPlaceScroll() -> some View {
        modifier(PlaceScrollProbe(pull: nil, enabled: false, onSearch: {}))
    }
}

private struct PlaceScrollProbe: ViewModifier {
    let pull: SearchPull?
    let enabled: Bool
    let onSearch: () -> Void
    @Environment(PlaceScroll.self) private var places: PlaceScroll?

    func body(content: Content) -> some View {
        content.background { PullToSearchProbe(pull: pull, places: places, enabled: enabled, onSearch: onSearch) }
    }
}
