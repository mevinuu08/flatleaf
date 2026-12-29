import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

extension Incoming {
    static func photo(_ p: PhotosPickerItem) -> Incoming {
        Incoming(name: nil) {
            guard let d = try await p.loadTransferable(type: Data.self) else { throw Pictures.Unreadable() }
            let to = Files.temp("import"); try d.write(to: to); return to
        }
    }
    static func file(_ u: URL) -> Incoming {
        Incoming(name: u.lastPathComponent) {
            try await offMain {
                let open = u.startAccessingSecurityScopedResource(); defer { if open { u.stopAccessingSecurityScopedResource() } }
                let to = Files.temp("import"); var bad: NSError?, worse: Error?
                // Fetches the file first if it is still in iCloud.
                NSFileCoordinator().coordinate(readingItemAt: u, options: .withoutChanges, error: &bad) { do { try FileManager.default.copyItem(at: $0, to: to) } catch { worse = error } }
                if let e = bad ?? worse { throw e }
                if u.path.contains("/Inbox/") { Files.remove(u) }
                return to
            }
        }
    }
}

/// The ways to bring pages in. `into` adds to an existing scan.
struct Importer: ViewModifier {
    @Binding var photos: Bool
    @Binding var files: Bool
    let into: String?, done: (String) -> Void
    @State private var chosen: [PhotosPickerItem] = []
    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $photos, selection: $chosen, maxSelectionCount: 50, selectionBehavior: .ordered, matching: .images)
            .onChange(of: chosen) { if !chosen.isEmpty { let l = chosen; chosen = []; done(Store.shared.bring(l.map(Incoming.photo), into: into)) } }
            .fileImporter(isPresented: $files, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { r in
                if case .success(let l) = r, !l.isEmpty { done(Store.shared.bring(l.map(Incoming.file), into: into)) }
            }
    }
}

struct HomeScreen: View {
    @State private var query = ""
    @State private var picked = Set<String>()
    @State private var importing = false
    @State private var photos = false
    @State private var files = false
    @FocusState private var typing: Bool
    @Environment(\.verticalSizeClass) private var tall
    private let store = Store.shared, nav = Nav.shared
    private var low: Bool { tall == .compact }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let shown = store.docs.filter { d in q.isEmpty || d.title.localizedStandardContains(q) || d.pages.contains { $0.text?.localizedStandardContains(q) == true } }.sorted { $0.modified > $1.modified }
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if picked.isEmpty {
                    Text("Flatleaf").font(.huge).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
                    if low && !store.docs.isEmpty { search.padding(.horizontal, 26) } else { Spacer() }
                    IconBtn(.settings, "Settings") { nav.go(.settings) }
                } else {
                    IconBtn(.close, "Stop selecting") { picked = [] }
                    Text("\(picked.count) picked").font(.huge).lineLimit(1).minimumScaleFactor(0.6).padding(.leading, 4); Spacer()
                }
            }
            .padding(.leading, picked.isEmpty ? 22 : 8).padding(.trailing, 10).padding(.top, low ? 2 : 10)
            if !low && !store.docs.isEmpty { search.padding(.horizontal, 22).padding(.vertical, 4) }
            if store.docs.isEmpty { Empty().frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                ScrollView {
                    if shown.isEmpty { Text("None of your scans say “\(q)”.").foregroundStyle(C.soft).multilineTextAlignment(.center).padding(32) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 26, alignment: .top)], alignment: .leading, spacing: 24) {
                        ForEach(shown) { d in card(d, q) }
                    }
                    .padding(EdgeInsets(top: 14, leading: 22, bottom: 40, trailing: 22)).animation(.default, value: shown.map(\.id))
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !typing { dock } }
        .modifier(Importer(photos: $photos, files: $files, into: nil) { nav.go(.doc($0)) })
        .onChange(of: store.docs.map(\.id)) { picked = picked.filter { store.doc($0) != nil } }
    }

    @ViewBuilder private var dock: some View {
        if !picked.isEmpty {
            Dock {
                Tool(.merge, "Combine") { let o = store.docs.filter { picked.contains($0.id) }.sorted { $0.created < $1.created }.map(\.id); picked = []; store.merge(o) }.disabled(picked.count < 2)
                Tool(.trash, "Delete") { let l = picked; picked = []; store.delete(l) }
            }
        } else if importing { BringIn(photos: { photos = true }, files: { files = true }) { importing = false } }
        else {
            Dock {
                Press("Import", .bring, quiet: true) { importing = true }
                Press("Scan", .camera) { nav.camera = .init(into: nil) }
            }
        }
    }

    private var search: some View {
        HStack(spacing: 10) {
            Icon(.search).foregroundStyle(C.soft)
            TextField("", text: $query, prompt: Text("Find a word or a title").foregroundStyle(C.soft)).focused($typing).autocorrectionDisabled().submitLabel(.search).accessibilityLabel("Find a word or a title")
            if !query.isEmpty { IconBtn(.close, "Clear search") { query = ""; typing = false } }
        }
        .frame(height: 50)
        .background(alignment: .bottom) {
            // A line to write on.
            GeometryReader { g in Path { p in
                let w = g.size.width, y = g.size.height - 5
                p.move(to: CGPoint(x: 0, y: y)); p.addCurve(to: CGPoint(x: w, y: y + 1), control1: CGPoint(x: w * 0.3, y: y + 3), control2: CGPoint(x: w * 0.65, y: y - 2.5))
            }.stroke(C.line, style: StrokeStyle(lineWidth: 1.6, lineCap: .round)) }
        }
        .contentShape(Rectangle()).onTapGesture { typing = true }
    }

    private func card(_ d: Doc, _ q: String) -> some View {
        let on = picked.contains(d.id)
        func flip() { if on { picked.remove(d.id) } else { picked.insert(d.id) }; importing = false }
        func tap() { typing = false; if picked.isEmpty { nav.go(.doc(d.id)) } else { flip() } }
        return VStack(alignment: .leading, spacing: 0) {
            Leaf(doc: d.id, page: d.pages.first, under: d.pages.count - 1).padding(EdgeInsets(top: 8, leading: 4, bottom: 0, trailing: 4)).frame(height: low ? 124 : 182)
                .overlay(alignment: .bottomTrailing) { if on { Ticked() } }.padding(.bottom, 11)
            Text(d.title).font(.strong).lineLimit(2)
            Text("\(count(d.pages.count, "page")), \(ago(d.modified))").font(.note).foregroundStyle(C.soft)
            if !q.isEmpty, let h = hit(d, q) { Text(h).font(.note).lineLimit(3).foregroundStyle(C.soft) }
        }
        .overlay { Touch(tap: tap, hold: flip).accessibilityHidden(true) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, tap).accessibilityAction(named: on ? "Stop selecting" : "Select", flip)
    }

    /// The words around the first match, with the match in bold.
    private func hit(_ d: Doc, _ q: String) -> AttributedString? {
        for p in d.pages {
            guard let t = p.text?.replacingOccurrences(of: "\n", with: " "), let r = t.localizedStandardRange(of: q) else { continue }
            let a = t.index(r.lowerBound, offsetBy: -28, limitedBy: t.startIndex) ?? t.startIndex, e = t.index(r.upperBound, offsetBy: 60, limitedBy: t.endIndex) ?? t.endIndex
            var m = AttributedString(t[r]); m.font = .face15Bold; m.foregroundColor = C.ink; m.backgroundColor = C.quiet
            return AttributedString((a > t.startIndex ? "…" : "") + t[a..<r.lowerBound]) + m + AttributedString(t[r.upperBound..<e])
        }
        return nil
    }

    private func ago(_ t: Date) -> String {
        if -t.timeIntervalSinceNow < 60 { return "just now" }
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .full; return f.localizedString(for: t, relativeTo: Date())
    }
}

/// Takes the place of the usual buttons, so the next tap is right where the last one was.
struct BringIn: View {
    var camera: (() -> Void)?
    let photos: () -> Void, files: () -> Void, close: () -> Void
    var body: some View {
        Dock {
            IconBtn(.close, "Never mind", act: close)
            if let camera { Tool(.camera, "Camera") { close(); camera() } }
            Tool(.photos, "Photos") { close(); photos() }
            Tool(.file, "PDF or files") { close(); files() }
        }
    }
}

private struct Empty: View {
    @Environment(\.verticalSizeClass) private var tall
    var body: some View {
        VStack(spacing: 8) {
            if tall != .compact {
                // The lines of writing are the veins of a leaf, as on the app's icon.
                Canvas { c, s in
                    let w = s.width, h = s.height
                    var p = Path()
                    p.move(to: CGPoint(x: w * 0.52, y: h * 0.14)); p.addQuadCurve(to: CGPoint(x: w * 0.51, y: h * 0.87), control: CGPoint(x: w * 0.47, y: h * 0.5))
                    for y in [0.36, 0.57, 0.78] {
                        let r = y == 0.57 ? 0.32 : 0.26, from = CGPoint(x: w * 0.5, y: h * y)
                        p.move(to: from); p.addQuadCurve(to: CGPoint(x: w * (0.5 - r), y: h * (y - 0.13)), control: CGPoint(x: w * (0.5 - r * 0.6), y: h * (y - 0.04)))
                        p.move(to: from); p.addQuadCurve(to: CGPoint(x: w * (0.51 + r), y: h * (y - 0.13)), control: CGPoint(x: w * (0.5 + r * 0.65), y: h * (y - 0.045)))
                    }
                    c.stroke(p, with: .color(C.leaf), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                }
                .frame(width: 132, height: 172).background { Cut().fill(.white).shadow(color: .black.opacity(0.22), radius: 4, y: 2) }.rotationEffect(.degrees(-4)).padding(.bottom, 22).accessibilityHidden(true)
            }
            Text("Your first page goes here").font(.big).multilineTextAlignment(.center)
            Text("Lay it on a table in good light and tap Scan. Flatleaf never sends it anywhere.").foregroundStyle(C.soft).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 40).frame(maxWidth: 460)
    }
}

struct SettingsScreen: View {
    @State private var store = Store.shared
    @State private var opening = false
    var body: some View {
        let secure = Guard.possible
        VStack(spacing: 0) {
            Bar(title: "Settings") {}
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("How new scans should look").font(.strong).padding(.top, 12).padding(.bottom, 10)
                    Flow { ForEach(Look.allCases, id: \.self) { l in Choice(l.label, store.look == l) { store.look = l } } }.padding(.bottom, 18)
                    Tick(label: "Name scans for me", note: "Uses the biggest line near the top of the first page.", on: $store.nameFromHeading)
                    Tick(label: "Lock Flatleaf", note: secure ? "Asks for your face, fingerprint or passcode, and hides your pages when you switch apps." : "Set up a passcode on this device first.", on: Binding(get: { store.lock && secure }, set: { Guard.shared.trust(); store.lock = $0 })).disabled(!secure)
                    if !store.signatures.isEmpty { Button("Forget \(count(store.signatures.count, "saved signature"))") { store.signatures = [] }.font(.strong).frame(minHeight: 44) }
                    head("Where your scans are")
                    Text("On this device, and in its backups if you make them. Flatleaf itself never goes online, so it can't upload anything. Removing the app removes its scans, so keep a copy of what you can't lose.").foregroundStyle(C.soft)
                    Flow {
                        Small("Back up all scans") { Task { if let u = await store.backUp() { let n = store.docs.filter { !$0.pages.isEmpty }.count; Export.saveAs([u]) { ok in Files.remove(u.deletingLastPathComponent()); if ok { store.message = "Backed up \(count(n, "scan"))." } } } } }.disabled(store.copying != nil || store.docs.allSatisfy(\.pages.isEmpty))
                        Small("Bring back a backup") { opening = true }.disabled(store.copying != nil)
                    }.padding(.top, 14)
                    Text(store.copying ?? "One file with every scan, for this app on any phone, iPhone or Android. It isn't locked: anyone who has the file can see your pages.").font(.note).foregroundStyle(C.soft).padding(.top, 10)
                    head("What it can read")
                    Text("Print in the languages iOS can read, such as English, French, Turkish, Russian, Arabic, Chinese and Japanese. The list grows with newer versions of iOS.").foregroundStyle(C.soft)
                }
                .padding(.horizontal, 22).padding(.bottom, 48).frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
        .fileImporter(isPresented: $opening, allowedContentTypes: [.zip]) { if case .success(let u) = $0 { Task { await store.bringBack(u) } } }
    }
    private func head(_ t: String) -> some View { Text(t).font(.strong).padding(.top, 24).padding(.bottom, 6).accessibilityAddTraits(.isHeader) }
}
