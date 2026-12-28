import SwiftUI
import LocalAuthentication

/// The app's lock. It covers everything, windows opened on top included, in a window of its own.
@MainActor @Observable
final class Guard {
    static let shared = Guard()
    private var open = false
    @ObservationIgnored private var left: Date?
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var cover: UIWindow?

    static var possible: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
    var locked: Bool { Store.shared.lock && !open }

    func start() {
        let c = NotificationCenter.default
        c.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { if Store.shared.lock { Guard.shared.show() } } }
        c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Guard.shared.left = Date() } }
        c.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Guard.shared.back() } }
    }

    /// Switching the lock on takes effect the next time the app is opened, not on the spot.
    func trust() { open = true }

    private func back() {
        // Ask again only after a minute away, so sharing a file or picking a photo does not lock the app.
        if let left, -left.timeIntervalSinceNow > 60 { open = false; asked = false }
        left = nil
        // Without a passcode there is nothing to ask for.
        if locked && !Guard.possible { open = true }
        if !locked { hide(); return }
        show(); if !asked { ask() }
    }

    func ask() {
        asked = true
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open your scans") { ok, _ in Task { @MainActor in if ok { self.open = true; self.hide() } } }
    }

    private func show() {
        guard cover == nil, let s = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let w = UIWindow(windowScene: s); w.windowLevel = .alert + 1
        w.rootViewController = UIHostingController(rootView: LockScreen()); w.isHidden = false; cover = w
    }
    private func hide() { cover?.isHidden = true; cover = nil }
}

struct LockScreen: View {
    private let watch = Guard.shared
    var body: some View {
        VStack(spacing: 12) {
            if watch.locked {
                Icon(.lock, size: 40); Text("Flatleaf is locked").font(.title).padding(.bottom, 8)
                Press("Unlock", wide: false) { watch.ask() }
            }
        }
        .foregroundStyle(C.ink).frame(maxWidth: .infinity, maxHeight: .infinity).background(C.back.ignoresSafeArea())
    }
}
