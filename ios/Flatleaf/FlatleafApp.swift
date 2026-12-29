import SwiftUI

@main @MainActor
struct FlatleafApp: App {
    @UIApplicationDelegateAdaptor private var porter: Porter
    init() {
        #if DEBUG
        Rehearsal.prepare()
        #endif
        Store.shared.start(); Guard.shared.start()
    }
    var body: some Scene { WindowGroup { Root() } }
}

/// Answers the "Scan" shortcut, shown when the app's icon is held.
final class Porter: NSObject, UIApplicationDelegate {
    func application(_ a: UIApplication, configurationForConnecting s: UISceneSession, options o: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if o.shortcutItem != nil { Nav.shared.shoot() }
        let c = UISceneConfiguration(name: nil, sessionRole: s.role); c.delegateClass = Door.self; return c
    }
    final class Door: NSObject, UIWindowSceneDelegate {
        func windowScene(_ w: UIWindowScene, performActionFor i: UIApplicationShortcutItem, completionHandler done: @escaping (Bool) -> Void) { Nav.shared.shoot(); done(true) }
    }
}

enum Place: Hashable { case doc(String), page(String, String), text(String, String?), settings }

/// The open screens.
@MainActor @Observable
final class Nav {
    static let shared = Nav()
    struct Shoot: Identifiable { let into: String?; var id: String { into ?? "new" } }
    var path: [Place] = []
    var camera: Shoot?
    func go(_ p: Place) { if path.last != p { path.append(p) } }
    /// Opens the camera for a new scan, from wherever the app was left.
    func shoot() { path = []; camera = .init(into: nil) }
    func back() { if !path.isEmpty { path.removeLast() } }
    /// Steps back out of a document or page that is no longer there.
    func tidy() {
        let i = path.firstIndex { p in
            switch p {
            case .doc(let d): Store.shared.doc(d) == nil
            case .page(let d, _): Store.shared.doc(d)?.pages.isEmpty ?? true
            case .text(let d, let p): Store.shared.doc(d) == nil || p.map { Store.shared.page(d, $0) == nil } ?? false
            case .settings: false
            }
        }
        if let i { path.removeSubrange(i...) }
    }
}

struct Root: View {
    @State private var nav = Nav.shared
    @State private var arrived: [URL] = []
    private let store = Store.shared, watch = Guard.shared
    var body: some View {
        NavigationStack(path: $nav.path) {
            HomeScreen().background { SwipeBack() }.screen()
                .navigationDestination(for: Place.self) { place in
                    Group {
                        switch place {
                        case .doc(let d): if let d = store.doc(d) { DocScreen(d: d) }
                        case .page(let d, let p): if let d = store.doc(d), !d.pages.isEmpty { PageScreen(d: d, start: p) }
                        case .text(let d, let p): if let d = store.doc(d) { TextScreen(d: d, page: p) }
                        case .settings: SettingsScreen()
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).screen()
                }
        }
        .overlay(alignment: .bottom) { Notes() }
        .opacity(watch.locked || !store.loaded ? 0 : 1)
        .background(C.back.ignoresSafeArea())
        .foregroundStyle(C.ink).font(.text).tint(C.primary)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .fullScreenCover(item: $nav.camera) { CameraScreen(into: $0.into) }
        .onChange(of: store.docs) { nav.tidy() }
        .onOpenURL { u in
            // Files sent together arrive one by one: wait a moment, so that they become one scan.
            arrived.append(u)
            Task { let n = arrived.count; try? await Task.sleep(for: .seconds(0.6)); if arrived.count == n, n > 0 { let l = arrived; arrived = []; nav.camera = nil; nav.path = [.doc(store.bring(l.map(Incoming.file)))] } }
        }
    }
}

extension View {
    func screen() -> some View { background(C.back.ignoresSafeArea()).toolbar(.hidden, for: .navigationBar) }
}

/// Keeps the swipe from the left edge, which iOS drops when a screen draws its own top bar.
struct SwipeBack: UIViewControllerRepresentable {
    @MainActor static var off = false
    final class Keeper: NSObject, UIGestureRecognizerDelegate {
        weak var nav: UINavigationController?
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { !SwipeBack.off && (nav?.viewControllers.count ?? 0) > 1 && nav?.transitionCoordinator == nil }
    }
    final class Finder: UIViewController {
        let keeper = Keeper()
        override func viewWillAppear(_ a: Bool) {
            super.viewWillAppear(a)
            keeper.nav = navigationController
            navigationController?.interactivePopGestureRecognizer?.delegate = keeper
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            // iOS 26 also goes back from a swipe anywhere, which would get in the way of turning pages and drawing.
            if #available(iOS 26, *), let g = navigationController?.value(forKey: "interactiveContentPopGestureRecognizer") as? UIGestureRecognizer { g.isEnabled = false }
        }
    }
    func makeUIViewController(context: Context) -> Finder { let f = Finder(); f.view.isUserInteractionEnabled = false; f.view.backgroundColor = .clear; return f }
    func updateUIViewController(_ v: Finder, context: Context) {}
}

/// A slip of dark paper that says what just happened and, after a deletion, offers it back.
struct Notes: View {
    @State private var said: String?
    private let store = Store.shared
    var body: some View {
        VStack(spacing: 8) {
            if let said { slip(said) { Color.clear.frame(width: 12, height: 1) } }
            if let u = store.undo { slip(u.text) { Button("Undo") { store.takeBack() }.font(.strong).foregroundStyle(C.sprout).frame(minWidth: 72, minHeight: 50).contentShape(Rectangle()) } }
        }
        .padding(.horizontal, 22).padding(.bottom, 104)
        .animation(.spring(duration: 0.3), value: said).animation(.spring(duration: 0.3), value: store.undo?.text)
        .onChange(of: store.message, initial: true) { if let m = store.message { said = m; store.message = nil; AccessibilityNotification.Announcement(m).post() } }
        .onChange(of: store.undo?.text) { if let t = store.undo?.text { AccessibilityNotification.Announcement(t).post() } }
        .task(id: said) { if said != nil { try? await Task.sleep(for: .seconds(4.5)); if !Task.isCancelled { said = nil } } }
    }
    private func slip(_ t: String, @ViewBuilder _ after: () -> some View) -> some View {
        HStack(spacing: 0) { Text(t).padding(.vertical, 12); after() }
            .padding(.leading, 24).padding(.trailing, 8).frame(minHeight: 54).foregroundStyle(Color(hex: 0xF1F5E8))
            .background(Color(hex: 0x2C2C1E), in: Pebble()).shadow(color: .black.opacity(0.25), radius: 5, y: 3).contentShape(Rectangle()).onTapGesture {}
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// The row at the top of a screen: back, a title, and what else can be done.
struct Bar<Extra: View>: View {
    let title: String
    @ViewBuilder let extra: Extra
    var body: some View {
        HStack(spacing: 0) {
            IconBtn(.back, "Back") { Nav.shared.back() }
            Text(title).font(.title).lineLimit(1).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0); extra
        }.padding(.horizontal, 6).padding(.top, 4)
    }
}

#if DEBUG
/// For tests only, and left out of the published app: starts fresh and brings in files named on the command line.
enum Rehearsal {
    @MainActor static func prepare() {
        let e = ProcessInfo.processInfo.environment
        if e["FLATLEAF_FRESH"] != nil {
            Files.remove(Files.root)
            for k in ["look", "heading", "lock", "format", "drag", "signatures"] { UserDefaults.standard.removeObject(forKey: k) }
        }
        if let l = e["FLATLEAF_BRING"] {
            for set in l.split(separator: ";") { Store.shared.bring(set.split(separator: ",").map { Incoming.file(URL(filePath: String($0))) }) }
        }
        if e["FLATLEAF_STILL"] != nil { UIView.setAnimationsEnabled(false) }
    }
}
#endif
