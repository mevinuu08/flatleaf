import SwiftUI

struct PageScreen: View {
    enum Mode { case view, look, erase, mark, sign, crop }
    let d: Doc
    @State private var at: String?
    @State private var mode = Mode.view
    private let store = Store.shared, nav = Nav.shared
    init(d: Doc, start: String) { self.d = d; _at = State(initialValue: start) }

    var body: some View {
        let i = d.pages.firstIndex { $0.id == at } ?? 0, p = d.pages[i]
        Group {
            switch mode {
            case .view: viewer(i, p)
            case .look: LookEditor(d: d, p: p) { mode = .view }
            case .erase: EraseEditor(d: d, p: p) { mode = .view }
            case .mark: MarkEditor(d: d, p: p) { mode = .view }
            case .sign: SignEditor(d: d, p: p) { mode = .view }
            case .crop: CropEditor(d: d, p: p) { mode = .view }
            }
        }
        // While drawing or cropping, a stroke from the edge must not leave the screen.
        .onChange(of: mode) { SwipeBack.off = mode != .view }.onDisappear { SwipeBack.off = false }
    }

    private func viewer(_ i: Int, _ p: Page) -> some View {
        VStack(spacing: 0) {
            Bar(title: d.pages.count == 1 ? d.title : "\(i + 1) of \(d.pages.count)") {
                IconBtn(.words, "Show the words") { nav.go(.text(d.id, p.id)) }
                IconBtn(.trash, "Delete page") {
                    if d.pages.count == 1 { nav.path = [] } else { at = d.pages[i + 1 < d.pages.count ? i + 1 : i - 1].id }
                    store.deletePages(d.id, [p.id])
                }
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) { ForEach(d.pages) { q in Sheet(doc: d.id, p: q).containerRelativeFrame([.horizontal, .vertical]).id(q.id) } }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollPosition(id: $at).scrollIndicators(.hidden)
            // Offered only when there is something to take back.
            HStack(spacing: 20) {
                if let g = p.erase.last?.group { back("Undo erase", p) { store.edit(d.id, p.id, reread: true) { $0.erase.removeAll { $0.group == g } } } }
                if let g = p.ink.last?.group { back(g < 0 ? "Undo mark" : "Remove signature", p) { store.edit(d.id, p.id, reread: p.ink.contains { $0.group == g && $0.box }) { $0.ink.removeAll { $0.group == g } } } }
            }
            Dock {
                Tool(.crop, "Crop") { mode = .crop }
                Tool(.look, "Look") { mode = .look }
                Tool(.turn, "Turn") { store.turn(d.id, p.id) }
                Tool(.erase, "Erase") { mode = .erase }
                Tool(.mark, "Mark") { mode = .mark }
                Tool(.sign, "Sign") { mode = .sign }
            }
        }
    }

    private func back(_ t: String, _ p: Page, act: @escaping () -> Void) -> some View {
        Button(action: act) { HStack(spacing: 6) { Icon(.undo, size: 20); Text(t).font(.strong) }.foregroundStyle(C.primary).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(Soft()).disabled(!p.ready)
    }
}

/// One finished page, which can be pinched and dragged.
private struct Sheet: View {
    let doc: String, p: Page
    var body: some View {
        ZStack {
            Picture(url: p.rev > 0 ? Files.out(doc, p) : nil, side: 2200) { if let pic = $0 { Zoom(pic: pic) } }
            if p.failed { Text("This page could not be cleaned up. Try cropping it again.").multilineTextAlignment(.center).padding(32) } else if !p.ready { ProgressView().controlSize(.large) }
        }
        .accessibilityElement().accessibilityLabel("Scanned page").accessibilityAddTraits(.isImage)
    }
}

private struct Zoom: UIViewRepresentable {
    let pic: UIImage
    func makeUIView(context: Context) -> Desk { Desk() }
    func updateUIView(_ v: Desk, context: Context) { v.show(pic) }

    final class Desk: UIScrollView, UIScrollViewDelegate {
        private let sheet = UIImageView()
        private var fitted = CGSize.zero
        init() {
            super.init(frame: .zero)
            delegate = self; maximumZoomScale = 6; showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false; contentInsetAdjustmentBehavior = .never; backgroundColor = .clear
            sheet.layer.shadowOpacity = 0.22; sheet.layer.shadowRadius = 4; sheet.layer.shadowOffset = CGSize(width: 0, height: 2); addSubview(sheet)
            let twice = UITapGestureRecognizer(target: self, action: #selector(tap)); twice.numberOfTapsRequired = 2; addGestureRecognizer(twice)
        }
        required init?(coder: NSCoder) { nil }

        func show(_ p: UIImage) {
            if sheet.image === p { return }
            if sheet.image?.size != p.size { fitted = .zero; setNeedsLayout() }
            sheet.image = p
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let p = sheet.image, bounds.width > 60, bounds.height > 40, bounds.size != fitted else { return }
            fitted = bounds.size; zoomScale = 1
            let k = min((bounds.width - 44) / p.size.width, (bounds.height - 20) / p.size.height)
            sheet.frame = CGRect(x: 0, y: 0, width: p.size.width * k, height: p.size.height * k)
            sheet.layer.shadowPath = CGPath(rect: sheet.bounds, transform: nil)
            contentSize = sheet.frame.size; centre()
        }
        private func centre() {
            let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
            contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        }
        func viewForZooming(in s: UIScrollView) -> UIView? { sheet }
        func scrollViewDidZoom(_ s: UIScrollView) { centre() }
        @objc private func tap(_ g: UITapGestureRecognizer) {
            if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
            let c = g.location(in: sheet), w = bounds.width / 2.5, h = bounds.height / 2.5
            zoom(to: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h), animated: true)
        }
    }
}

// MARK: Editing

/// The frame around every editor: a bar with Done, the picture, and its controls below, or beside it when the screen is wide and low.
private struct Editor<Pic: View, Controls: View>: View {
    let title: String, can: Bool, cancel: () -> Void
    var undo: (() -> Void)?
    let done: () -> Void
    @ViewBuilder let picture: Pic
    @ViewBuilder let controls: Controls
    @Environment(\.verticalSizeClass) private var tall
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                IconBtn(.close, "Leave without changes", act: cancel)
                Text(title).font(.title).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader); Spacer(minLength: 0)
                if let undo { IconBtn(.undo, "Undo", act: undo).disabled(!can) }
                Small("Done", strong: can, act: done).disabled(!can)
            }.padding(EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 14))
            if tall == .compact {
                HStack(spacing: 0) { picture.frame(maxWidth: .infinity, maxHeight: .infinity); ScrollView { VStack(alignment: .leading, spacing: 4) { controls }.padding(16) }.frame(width: 340).background(C.panel.ignoresSafeArea()) }
            } else {
                picture.frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 4) { controls }.frame(maxWidth: 620, alignment: .leading).padding(.top, 28).padding(.bottom, 10).padding(.horizontal, 20).frame(maxWidth: .infinity).background { Panel() }
            }
        }
    }
}

/// Shows a picture as large as fits and passes on the size it is drawn at.
private struct Fit<Over: View>: View {
    let pic: UIImage?
    @ViewBuilder let over: (CGSize) -> Over
    var body: some View {
        GeometryReader { g in
            ZStack {
                if let pic {
                    let k = min(g.size.width / pic.size.width, g.size.height / pic.size.height), s = CGSize(width: max(1, pic.size.width * k), height: max(1, pic.size.height * k))
                    Image(uiImage: pic).resizable().frame(width: s.width, height: s.height).overlay { over(s) }
                } else { ProgressView().controlSize(.large) }
            }.frame(width: g.size.width, height: g.size.height)
        }.padding(14)
    }
}

/// Redraws a preview in the background. While one is being made, only the newest request waits, so sliding stays smooth.
@MainActor @Observable
private final class Redraw {
    private(set) var pic: UIImage?
    private(set) var mark = 0
    @ObservationIgnored private var next: (() -> UIImage, Int)?
    @ObservationIgnored private var busy = false
    func ask(mark m: Int = 0, _ f: @escaping () -> UIImage) {
        next = (f, m); if busy { return }
        busy = true
        Task { while let (f, m) = next { next = nil; if let u = try? await offMain(f) { pic = u; mark = m } }; busy = false }
    }
}

private struct LookEditor: View {
    let d: Doc, p: Page, close: () -> Void
    @State private var look: Look
    @State private var bright: Float
    @State private var contrast: Float
    @State private var all = false
    @State private var base: Img?
    @State private var minis: [Look: UIImage] = [:]
    @ScaledMetric(relativeTo: .caption) private var cell = 76.0
    @State private var shown = Redraw()
    @State private var made = Made()
    /// The look is worked out once; moving a slider only changes its brightness and contrast.
    private final class Made: @unchecked Sendable { var last: (Look, Img)?
        func pic(_ base: Img, _ l: Look) -> Img { if let last, last.0 == l { return last.1 }; let i = Filters.look(base, l); last = (l, i); return i } }
    private struct Key: Equatable { let look: Look, b: Float, c: Float, ready: Bool }

    init(d: Doc, p: Page, close: @escaping () -> Void) {
        self.d = d; self.p = p; self.close = close
        _look = State(initialValue: p.look); _bright = State(initialValue: p.bright); _contrast = State(initialValue: p.contrast)
    }

    var body: some View {
        Editor(title: "Look", can: all || look != p.look || bright != p.bright || contrast != p.contrast, cancel: close, done: {
            for id in all ? d.pages.map(\.id) : [p.id] { Store.shared.edit(d.id, id, reread: false) { $0.look = look; $0.bright = bright; $0.contrast = contrast } }; close()
        }) { Fit(pic: shown.pic) { _ in Color.clear } } controls: {
            ScrollViewReader { strip in ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) { ForEach(Look.allCases, id: \.self) { o in
                    let on = look == o
                    Button { look = o } label: {
                        VStack(spacing: 5) {
                            ZStack { Cut().fill(C.quiet); if let m = minis[o] { Color.clear.overlay(alignment: .top) { Image(uiImage: m).resizable().scaledToFill() }.clipShape(Cut()) } }
                                .frame(width: 64, height: 82).shadow(color: .black.opacity(on ? 0.3 : 0.15), radius: on ? 4 : 1, y: 1).rotationEffect(.degrees(on ? -2 : 0)).offset(y: on ? -5 : 0)
                            Text(o.label).font(.tiny).fontWeight(on ? .heavy : nil).foregroundStyle(on ? C.primary : C.ink).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                        }.frame(width: min(cell, 112)).contentShape(Rectangle())
                    }.buttonStyle(Soft()).accessibilityAddTraits(on ? .isSelected : [])
                } }.padding(.top, 8)
            }.scrollIndicators(.hidden).scrollClipDisabled().onAppear { strip.scrollTo(look) }.onChange(of: look) { withAnimation { strip.scrollTo(look) } } }
            Slide(label: "Brightness", value: $bright, range: -1...1)
            Slide(label: "Contrast", value: $contrast, range: -1...1)
            if d.pages.count > 1 { Tick(label: "Same for all \(d.pages.count) pages", on: $all) }
        }
        .animation(.spring(duration: 0.25), value: look)
        .task {
            guard let b = try? await Store.preview(d.id, p, 1000) else { close(); return }
            base = b
            minis = (try? await offMain { let s = Geometry.shrink(b, 260); return Dictionary(uniqueKeysWithValues: Look.allCases.map { ($0, UIImage(cgImage: Pictures.cg(Filters.apply(s, $0)))) }) }) ?? [:]
        }
        .onChange(of: Key(look: look, b: bright, c: contrast, ready: base != nil)) {
            guard let base else { return }
            let (l, b, c, ink, m) = (look, bright, contrast, p.ink, made)
            shown.ask { UIImage(cgImage: Pictures.cg(Filters.adjust(m.pic(base, l), b, c), ink: ink)) }
        }
    }
}

private struct EraseEditor: View {
    let d: Doc, p: Page, close: () -> Void
    @State private var size: Float = 0.045
    @State private var done: [Stroke] = []
    @State private var now: [Pt] = []
    @State private var base: Img?
    @State private var shown = Redraw()

    var body: some View {
        Editor(title: "Erase", can: !done.isEmpty, cancel: close, undo: { done.removeLast() }, done: { let l = done; Store.shared.edit(d.id, p.id, reread: true) { $0.erase += l }; close() }) {
            Fit(pic: shown.pic) { s in
                Canvas { c, _ in
                    // The stroke being drawn, and any whose result is not on screen yet.
                    for l in Array(done.dropFirst(shown.mark)) + [Stroke(pts: now, width: size)] where !l.pts.isEmpty {
                        c.stroke(Path(Pictures.line(l.pts, s)), with: .color(Color(hex: 0xB0405F).opacity(0.6)), style: StrokeStyle(lineWidth: CGFloat(l.width) * min(s.width, s.height), lineCap: .round, lineJoin: .round))
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { now.append(Pt(Float($0.location.x / s.width), Float($0.location.y / s.height))) }
                    .onEnded { _ in done.append(Stroke(pts: now, width: size, group: (p.erase.map(\.group).max() ?? 0) + 1)); now = [] })
                .accessibilityElement().accessibilityLabel("Brush over what you want to remove").accessibilityAddTraits(.allowsDirectInteraction)
            }
        } controls: {
            Text("Rub over a stain, a hole or handwriting. Clean paper takes its place.").foregroundStyle(C.soft).fixedSize(horizontal: false, vertical: true)
            Slide(label: "Brush size", value: $size, range: 0.01...0.14)
        }
        .task { if let b = try? await Store.preview(d.id, p, 1400) { base = b; redraw() } else { close() } }
        .onChange(of: done) { redraw() }
    }

    private func redraw() {
        guard let base else { return }
        let l = done, p = p
        shown.ask(mark: l.count) { UIImage(cgImage: Pictures.cg(Filters.apply(Filters.erase(base, l), p.look, p.bright, p.contrast), ink: p.ink)) }
    }
}

private let inks: [(UInt32, String)] = [(0xFF14171A, "Black"), (0xFF1B3A9C, "Blue"), (0xFFB3261E, "Red")]

/// A colour to pick.
private struct Dab: View {
    let color: UInt32, name: String, on: Bool, pick: () -> Void
    var body: some View {
        Button(action: pick) { Pebble().fill(Color(hex: color & 0xFFFFFF)).overlay { Pebble().strokeBorder(C.faint, lineWidth: 2) }.frame(width: on ? 32 : 22, height: on ? 32 : 22).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(Soft()).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct MarkEditor: View {
    enum Pen: CaseIterable {
        case highlight, pen, hide
        var label: String { switch self { case .highlight: "Highlight"; case .pen: "Pen"; case .hide: "Black out" } }
        var note: String {
            switch self {
            case .highlight: "Draw along a line of print. It straightens itself."
            case .pen: "Write or draw with your finger."
            case .hide: "Drag a box over what nobody should see. What you send won't have it, but the photo kept in the app does."
            }
        }
        var colors: [(UInt32, String)] { switch self { case .highlight: [(0x80FFE14D, "Yellow"), (0x80B4EB82, "Green"), (0x80FFB3CC, "Pink")]; case .pen: inks; case .hide: [] } }
    }
    let d: Doc, p: Page, close: () -> Void
    @State private var pen = Pen.highlight
    @State private var tint = 0
    @State private var thick: Float = 1
    @State private var done: [Stroke] = []
    @State private var now: Stroke?

    var body: some View {
        // What is under a box must also go from the words that can be searched, so the page is read again.
        Editor(title: "Mark", can: !done.isEmpty && p.ready, cancel: close, undo: { done.removeLast() }, done: { let l = done; Store.shared.edit(d.id, p.id, reread: l.contains(where: \.box)) { $0.ink += l }; close() }) {
            Picture(url: Files.out(d.id, p), side: 1400) { pic in
                Fit(pic: pic) { s in
                    Canvas { c, _ in
                        let all = done + (now.map { [$0] } ?? [])
                        // The page is drawn here as well, so that the highlighter has something to blend with.
                        c.withCGContext { g in UIGraphicsPushContext(g); pic?.draw(in: CGRect(origin: .zero, size: s)); UIGraphicsPopContext(); Pictures.draw(all, in: g, s) }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { draw($0, s) }.onEnded { _ in lift(s) })
                    .accessibilityElement().accessibilityLabel("Draw on the page").accessibilityAddTraits(.allowsDirectInteraction)
                }
            }
        } controls: {
            Flow { ForEach(Pen.allCases, id: \.self) { o in Choice(o.label, pen == o) { pen = o; tint = 0 } } }
            // Room for the longest of these, and for the row below: the page stays put while switching pens.
            ZStack(alignment: .topLeading) { ForEach(Pen.allCases, id: \.self) { o in Text(o.note).fixedSize(horizontal: false, vertical: true).opacity(o == pen ? 1 : 0).accessibilityHidden(o != pen) } }.foregroundStyle(C.soft).padding(.top, 6)
            HStack(spacing: 4) {
                if pen != .hide {
                    Knob(label: "Thickness", value: $thick, range: 0.4...2.6)
                    ForEach(Array(pen.colors.enumerated()), id: \.offset) { i, c in Dab(color: c.0, name: "\(c.1) \(pen == .pen ? "ink" : "highlighter")", on: tint == i) { tint = i } }
                }
            }.frame(height: 44)
        }
    }

    private func draw(_ g: DragGesture.Value, _ s: CGSize) {
        func at(_ q: CGPoint) -> Pt { Pt(Float(q.x / s.width).clamped(0, 1), Float(q.y / s.height).clamped(0, 1)) }
        if now == nil {
            let colors = pen.colors
            let wide: Float = switch pen { case .highlight: 0.032 * thick; case .pen: 0.006 * thick; case .hide: 0 }
            now = Stroke(pts: [at(g.startLocation)], width: wide, color: colors.isEmpty ? 0xFF14171A : colors[tint].0, group: min(0, p.ink.map(\.group).min() ?? 0) - 1)
        }
        if now!.box { now!.pts = [now!.pts[0], at(g.location)] } else { now!.pts.append(at(g.location)) }
    }
    private func lift(_ s: CGSize) {
        guard let l = now else { return }; now = nil
        if l.box { guard let a = l.pts.first, let b = l.pts.last, CGFloat(abs(a.x - b.x)) * s.width >= 3, CGFloat(abs(a.y - b.y)) * s.height >= 3 else { return } }
        done.append(pen == .highlight ? l.level(Float(s.height / min(s.width, s.height))) : l)
    }
}

private struct SignEditor: View {
    let d: Doc, p: Page, close: () -> Void
    @State private var writing = Store.shared.signatures.isEmpty
    @State private var sig = Store.shared.signatures.last
    @State private var color = inks[0].0
    @State private var at = CGPoint(x: 0.66, y: 0.82)
    @State private var wide: Float = 0.34
    @State private var from: CGPoint?
    @State private var pinch: Float?
    private let store = Store.shared

    /// Signature points are stored in units of its own width, so only position and width are needed to place it.
    private func placed(_ s: CGSize) -> [Stroke] {
        let r = Float(s.width / s.height), short = Float(s.width / min(s.width, s.height)), g = max(0, p.ink.map(\.group).max() ?? 0) + 1
        return (sig ?? []).map { l in Stroke(pts: l.pts.map { Pt(Float(at.x) + ($0.x - 0.5) * wide, Float(at.y) + $0.y * wide * r) }, width: l.width * wide * short, color: color, group: g) }
    }

    var body: some View {
        if writing {
            SignPad(cancel: { if sig == nil { close() } else { writing = false } }) { s in store.signatures = (store.signatures + [s]).suffix(5); sig = s; writing = false }
        } else { placing }
    }

    private var placing: some View {
        Editor(title: "Sign", can: sig != nil && p.ready, cancel: close, done: { let l = placed(CGSize(width: p.w, height: p.h)); store.edit(d.id, p.id, reread: false) { $0.ink += l }; close() }) {
            Picture(url: Files.out(d.id, p), side: 1400) { pic in
                Fit(pic: pic) { s in
                    Canvas { c, _ in
                        c.withCGContext { Pictures.draw(placed(s), in: $0, s) }
                        let up = CGFloat((sig ?? []).flatMap(\.pts).map { abs($0.y) }.max() ?? 0) * CGFloat(wide) * s.width, w = CGFloat(wide) * s.width
                        c.stroke(Path(roundedRect: CGRect(x: at.x * s.width - w / 2 - 10, y: at.y * s.height - up - 10, width: w + 20, height: 2 * up + 20), cornerRadius: 8), with: .color(C.leaf), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                        let o = from ?? at; from = o
                        at = CGPoint(x: (o.x + g.translation.width / s.width).clamped(0, 1), y: (o.y + g.translation.height / s.height).clamped(0, 1))
                    }.onEnded { _ in from = nil }.simultaneously(with: MagnifyGesture().onChanged { g in let o = pinch ?? wide; pinch = o; wide = (o * Float(g.magnification)).clamped(0.08, 0.95) }.onEnded { _ in pinch = nil }))
                    .accessibilityElement().accessibilityLabel("Drag the signature into place").accessibilityAddTraits(.allowsDirectInteraction)
                }
            }
        } controls: {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Array(store.signatures.enumerated()), id: \.offset) { i, s in
                        let on = s == sig
                        Button { sig = s } label: {
                            Canvas { c, z in
                                let up = CGFloat(max(0.05, s.flatMap(\.pts).map { abs($0.y) }.max() ?? 0)), k = min(z.width * 0.8, z.height * 0.4 / up), short = min(z.width, z.height)
                                let l = s.map { t in Stroke(pts: t.pts.map { Pt(Float(0.5 + (CGFloat($0.x) - 0.5) * k / z.width), Float(0.5 + CGFloat($0.y) * k / z.height)) }, width: t.width * Float(k / short), color: color) }
                                c.withCGContext { Pictures.draw(l, in: $0, z) }
                            }
                            .frame(width: 92, height: 48).background(.white, in: Pebble()).overlay { Pebble().strokeBorder(on ? C.primary : C.faint, lineWidth: on ? 3 : 1) }.contentShape(Pebble())
                        }.buttonStyle(Soft()).accessibilityLabel("Signature \(i + 1)").accessibilityAddTraits(on ? .isSelected : [])
                    }
                    Small("Write a new one") { writing = true }
                }
            }.scrollIndicators(.hidden).scrollClipDisabled()
            HStack(spacing: 4) {
                Knob(label: "Signature size", value: $wide, range: 0.08...0.95)
                ForEach(inks, id: \.0) { c, n in Dab(color: c, name: "\(n) ink", on: color == c) { color = c } }
            }
            Text("Drag it into place. Pinch or slide to change its size.").foregroundStyle(C.soft)
        }
    }
}

private struct SignPad: View {
    let cancel: () -> Void, done: ([Stroke]) -> Void
    @State private var lines: [[CGPoint]] = []
    @State private var now: [CGPoint] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                IconBtn(.close, "Leave without changes", act: cancel)
                Text("Sign with your finger").font(.title).lineLimit(1).minimumScaleFactor(0.7); Spacer(minLength: 0)
                IconBtn(.undo, "Undo") { lines.removeLast() }.disabled(lines.isEmpty)
                Small("Done", strong: !lines.isEmpty, act: finish).disabled(lines.isEmpty)
            }.padding(EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 14))
            GeometryReader { g in
                Canvas { c, s in
                    c.stroke(Path { p in p.move(to: CGPoint(x: s.width * 0.08, y: s.height * 0.7)); p.addQuadCurve(to: CGPoint(x: s.width * 0.92, y: s.height * 0.695), control: CGPoint(x: s.width * 0.5, y: s.height * 0.72)) }, with: .color(Color(hex: 0xB9C6A6)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    for l in lines + [now] where !l.isEmpty { c.stroke(Path { p in p.move(to: l[0]); for q in l.dropFirst() { p.addLine(to: q) }; p.addLine(to: CGPoint(x: l.last!.x + 0.1, y: l.last!.y)) }, with: .color(Color(hex: 0x14171A)), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)) }
                }
                .background { Cut().fill(.white).shadow(color: .black.opacity(0.2), radius: 3, y: 1.5) }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { now.append($0.location) }.onEnded { _ in lines.append(now); now = [] })
                .accessibilityElement().accessibilityLabel("Signature area").accessibilityAddTraits(.allowsDirectInteraction)
                .frame(height: min(g.size.height, max(180, g.size.height * 0.62))).frame(maxHeight: .infinity)
            }.padding(16)
        }
    }

    private func finish() {
        let all = lines.flatMap { $0 }, xs = all.map(\.x), ys = all.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return }
        // Kept in the middle of its own width, however narrow it is.
        let w = max(x1 - x0, (y1 - y0) * 0.5, 20), mx = (x0 + x1) / 2, my = (y0 + y1) / 2
        done(lines.map { l in Stroke(pts: l.map { Pt(Float(($0.x - mx) / w + 0.5), Float(($0.y - my) / w)) }, width: 0.016) })
    }
}

private struct CropEditor: View {
    let d: Doc, p: Page, close: () -> Void
    @State private var pic: UIImage?
    @State private var q: Quad
    @State private var held: Int?
    @State private var last = CGPoint.zero
    @State private var warn = false
    @State private var looking = false

    init(d: Doc, p: Page, close: @escaping () -> Void) { self.d = d; self.p = p; self.close = close; _q = State(initialValue: p.quad) }

    private func apply() { Store.shared.edit(d.id, p.id, reread: true) { $0.quad = q; $0.erase = []; $0.ink = [] }; close() }

    var body: some View {
        Editor(title: "Crop", can: q != p.quad || p.failed, cancel: close, done: { if p.erase.isEmpty && p.ink.isEmpty { apply() } else { warn = true } }) {
            Fit(pic: pic) { s in
                // Room around the picture, so corners at its very edge can still be taken hold of.
                Canvas { c, _ in draw(c, s) }.frame(width: s.width + 28, height: s.height + 28).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag($0, s) }.onEnded { _ in held = nil })
                    .accessibilityElement().accessibilityLabel("Drag the corners onto the page corners").accessibilityAddTraits(.allowsDirectInteraction)
            }
        } controls: {
            HStack {
                Tool(.find, "Find the page") {
                    guard let c = pic?.cgImage else { return }
                    looking = true
                    Task { let f = try? await offMain { EdgeFinder.find(Pictures.img(c, side: 840)) }; looking = false; if let f = f ?? nil { q = f.trimmed() } else { Store.shared.message = "Couldn't make out the page. Drag the corners onto it." } }
                }.disabled(pic == nil || looking)
                Tool(.photos, "Whole photo") { q = .full }
            }
        }
        .task { let u = Files.src(d.id, p.id); pic = try? await offMain { UIImage(cgImage: try Pictures.decode(u, 1600)) } }
        .alert("Change the crop?", isPresented: $warn) { Button("Cancel", role: .cancel) {}; Button("Change crop", action: apply) } message: { Text("What you erased, marked, blacked out or signed on this page will be undone, because it would no longer line up.") }
    }

    /// Handles 0-3 are corners; 4-7 are the middles of the sides and move both of their corners.
    private func drag(_ g: DragGesture.Value, _ s: CGSize) {
        if held == nil {
            let c = q.list, spots = c + (0..<4).map { Pt((c[$0].x + c[($0 + 1) % 4].x) / 2, (c[$0].y + c[($0 + 1) % 4].y) / 2) }
            func far(_ i: Int) -> CGFloat { hypot(CGFloat(spots[i].x) * s.width + 14 - g.startLocation.x, CGFloat(spots[i].y) * s.height + 14 - g.startLocation.y) * (i < 4 ? 0.8 : 1) }
            let k = spots.indices.min { far($0) < far($1) }!
            held = far(k) > 44 ? -1 : k; last = g.startLocation
        }
        guard let k = held, k >= 0 else { return }
        let dx = Float((g.location.x - last.x) / s.width), dy = Float((g.location.y - last.y) / s.height); last = g.location
        var n = q
        for i in k < 4 ? [k] : [k - 4, (k - 3) % 4] { n = n.with(i, Pt((n.list[i].x + dx).clamped(0, 1), (n.list[i].y + dy).clamped(0, 1))) }
        if n.convex && n.area > 0.004 { q = n }
    }

    private func draw(_ c: GraphicsContext, _ s: CGSize) {
        var c = c; c.translateBy(x: 14, y: 14)
        let at = q.list.map { CGPoint(x: CGFloat($0.x) * s.width, y: CGFloat($0.y) * s.height) }
        let page = Path { p in p.addLines(at); p.closeSubpath() }
        var shade = page; shade.addRect(CGRect(origin: .zero, size: s))
        c.fill(shade, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
        c.stroke(page, with: .color(C.sprout), lineWidth: 2.5)
        func dot(_ p: CGPoint, _ r: CGFloat, _ k: Color) { c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(k)) }
        for i in 0..<4 {
            let m = CGPoint(x: (at[i].x + at[(i + 1) % 4].x) / 2, y: (at[i].y + at[(i + 1) % 4].y) / 2)
            dot(m, 7, C.soil); dot(m, 5, C.sprout); dot(at[i], 12, C.soil); dot(at[i], 9.5, C.sprout)
        }
        guard let h = held, (0..<4).contains(h), let pic else { return }
        // Magnifier in the opposite top corner, so a finger never covers the spot being placed.
        let r: CGFloat = 58, o = q.list[h], mid = CGPoint(x: o.x < 0.5 ? s.width - r - 6 : r + 6, y: r + 6), k = r / (pic.size.width * 0.07)
        let ring = Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: 2 * r, height: 2 * r))
        var l = c; l.clip(to: ring); l.fill(ring, with: .color(.black))
        l.draw(Image(uiImage: pic), in: CGRect(x: mid.x - CGFloat(o.x) * pic.size.width * k, y: mid.y - CGFloat(o.y) * pic.size.height * k, width: pic.size.width * k, height: pic.size.height * k))
        for j in [(h + 1) % 4, (h + 3) % 4] { let t = q.list[j]; l.stroke(Path { p in p.move(to: mid); p.addLine(to: CGPoint(x: mid.x + CGFloat(t.x - o.x) * pic.size.width * k, y: mid.y + CGFloat(t.y - o.y) * pic.size.height * k)) }, with: .color(C.sprout), lineWidth: 2) }
        c.stroke(ring, with: .color(C.sprout), lineWidth: 3)
    }
}
