import Foundation
import Network
import Observation
import UIKit

/// Online/offline, from the system's network path monitor.
@Observable
final class Connectivity {
    private(set) var online = true
    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor [weak self] in
                if self?.online != ok { self?.online = ok }
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.quire.network"))
    }
}

/// Haptics, gated by the user's setting. Each call is one short, specific signal.
enum Haptics {
    static var enabled = true

    // Kept, not made per call, so a haptic warmed at the start of a gesture lands on the very
    // frame it's meant for (a fresh generator can lag its first tap).
    private static let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private static let softImpact = UIImpactFeedbackGenerator(style: .soft)
    private static let picker = UISelectionFeedbackGenerator()
    private static let notice = UINotificationFeedbackGenerator()

    /// Warms the engine as a gesture begins, ahead of the moment it commits.
    static func prepare() {
        guard enabled else { return }
        lightImpact.prepare()
        picker.prepare()
    }

    /// A commit: a swipe that opens or closes something, a pull let go of past its mark.
    static func tap() {
        guard enabled else { return }
        lightImpact.impactOccurred()
    }

    static func soft() {
        guard enabled else { return }
        softImpact.impactOccurred(intensity: 0.7)
    }

    /// A step: a choice changed, a button pressed, a pull reaching its mark.
    static func selection() {
        guard enabled else { return }
        picker.selectionChanged()
    }

    static func success() {
        guard enabled else { return }
        notice.notificationOccurred(.success)
    }

    static func warning() {
        guard enabled else { return }
        notice.notificationOccurred(.warning)
    }
}

/// Short confirmations at the top of the screen, with an optional action ("Undo").
@Observable
final class ToastCenter {
    nonisolated struct Toast: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var symbol: String?
        var actionLabel: String?
        /// Tapping the toast itself runs the action ("Open"). For Undo it only dismisses, so a tap
        /// meant for something else can't undo by accident.
        var tapRunsAction: Bool
        /// How long it stays, in seconds, if left alone.
        var duration: Double
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    private(set) var current: Toast? = nil
    /// When the current toast leaves, unless it's held.
    private(set) var endsAt = Date.distantFuture
    /// Time left while it's held (dragged), so the countdown stops where it was.
    private(set) var heldRemaining: Double? = nil
    @ObservationIgnored private var action: (() -> Void)? = nil
    @ObservationIgnored private var dismissTask: Task<Void, Never>? = nil

    var isHeld: Bool { heldRemaining != nil }

    func show(_ text: String, symbol: String? = nil, action: (label: String, run: () -> Void)? = nil,
              tapRunsAction: Bool = false) {
        dismissTask?.cancel()
        self.action = action?.run
        // Anything you can act on stays long enough to read and reach; longer with VoiceOver.
        var seconds: Double = action == nil ? 2.4 : 6
        if UIAccessibility.isVoiceOverRunning { seconds *= 2 }
        current = Toast(text: text, symbol: symbol, actionLabel: action?.label, tapRunsAction: tapRunsAction, duration: seconds)
        heldRemaining = nil
        endsAt = Date().addingTimeInterval(seconds)
        UIAccessibility.post(notification: .announcement, argument: action.map { "\(text). \($0.label) available." } ?? text)
        schedule(seconds)
    }

    /// Seconds left before it goes.
    func remaining(at date: Date) -> Double {
        heldRemaining ?? max(0, endsAt.timeIntervalSince(date))
    }

    func hold() {
        guard current != nil, heldRemaining == nil else { return }
        dismissTask?.cancel()
        heldRemaining = max(0, endsAt.timeIntervalSinceNow)
    }

    func release() {
        guard let left = heldRemaining else { return }
        heldRemaining = nil
        // Never snatch it away the moment you let go.
        let seconds = max(left, 1.2)
        endsAt = Date().addingTimeInterval(seconds)
        schedule(seconds)
    }

    func runAction() {
        let run = action
        let undo = current?.actionLabel == "Undo"
        dismiss()
        run?()
        if undo { show("Undone", symbol: "arrow.uturn.backward") }
    }

    func dismiss() {
        dismissTask?.cancel()
        action = nil
        heldRemaining = nil
        current = nil
    }

    /// Dismisses that toast only if it's still the one showing, for a finish that lands later
    /// (the end of a fling), so it can never take a newer toast with it.
    func dismiss(_ id: UUID) {
        if current?.id == id { dismiss() }
    }

    private func schedule(_ seconds: Double) {
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }
}
