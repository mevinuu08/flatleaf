import SwiftUI

// MARK: Colour and type

private func pair(_ light: UInt32, _ dark: UInt32) -> Color { Color(UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) }) }
extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

/// Moss, bark and paper.
enum C {
    static let primary = pair(0x3B6A2F, 0xA9CE8B), onPrimary = pair(0xFBFDF5, 0x16290F)
    static let quiet = pair(0xC6D8AF, 0x3A4A2E), onQuiet = pair(0x24401B, 0xDCEBC9)
    static let back = pair(0xDCE6CD, 0x1B1D14), ink = pair(0x26261A, 0xE8EADB), soft = pair(0x515B43, 0xB4BAA0)
    static let panel = pair(0xF1F5E8, 0x282B1F), line = pair(0x7C876B, 0x8A917A), faint = pair(0xBAC8A7, 0x454A39)
    /// Drawn over photos: the page outline and crop handles.
    static let sprout = Color(hex: 0xC4E59B), soil = Color(hex: 0x26261A), leaf = Color(hex: 0x3B6A2F)
}

extension Font {
    private static func face(_ w: String, _ s: CGFloat, _ t: TextStyle) -> Font { .custom("AlegreyaSans-" + w, size: s, relativeTo: t) }
    static let huge = face("ExtraBold", 38, .largeTitle), big = face("ExtraBold", 27, .title), title = face("Bold", 23, .title2)
    static let strong = face("Bold", 18, .headline), chip = face("Bold", 16, .subheadline)
    static let text = face("Regular", 18, .body), note = face("Regular", 15.5, .subheadline)
    static let face15Bold = face("Bold", 15.5, .subheadline)
    static let label = face("Medium", 15, .footnote), tiny = face("Medium", 14, .caption)
}

// MARK: Shapes

/// A river pebble: rounded, but no two corners alike. Used for everything that can be pressed.
struct Pebble: InsettableShape {
    var inset: CGFloat = 0
    func inset(by amount: CGFloat) -> Pebble { Pebble(inset: inset + amount) }
    func path(in box: CGRect) -> Path {
        let q = box.insetBy(dx: inset, dy: inset), w = q.width, h = q.height, r = min(w, h) / 2
        let a = min(r, w / 2), b = w - min(r * 1.12, w / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: q.minX + x, y: q.minY + y) }
        return Path { s in
            s.move(to: p(a, h * 0.02))
            s.addQuadCurve(to: p(b, h * 0.015), control: p((a + b) / 2, -h * 0.012))
            s.addCurve(to: p(w, h * 0.46), control1: p(w - r * 0.38, h * 0.03), control2: p(w, h * 0.19))
            s.addCurve(to: p(b - (b - a) * 0.02, h * 0.985), control1: p(w, h * 0.8), control2: p(w - r * 0.5, h * 0.985))
            s.addQuadCurve(to: p(a + (b - a) * 0.03, h * 0.98), control: p((a + b) / 2, h * 1.012))
            s.addCurve(to: p(0, h * 0.55), control1: p(r * 0.42, h * 0.955), control2: p(0, h * 0.83))
            s.addCurve(to: p(a, h * 0.02), control1: p(0, h * 0.23), control2: p(r * 0.44, h * 0.035))
            s.closeSubpath()
        }
    }
}

/// The panel at the foot of a screen. Its top edge rises and falls like a low hill.
struct Hill: Shape {
    func path(in q: CGRect) -> Path {
        let w = q.width, k = min(q.height, 18)
        return Path { s in
            s.move(to: CGPoint(x: 0, y: k * 0.8))
            s.addCurve(to: CGPoint(x: w * 0.6, y: k * 0.08), control1: CGPoint(x: w * 0.2, y: k * 0.25), control2: CGPoint(x: w * 0.4, y: 0))
            s.addCurve(to: CGPoint(x: w, y: k * 0.5), control1: CGPoint(x: w * 0.78, y: k * 0.16), control2: CGPoint(x: w * 0.9, y: k * 0.55))
            s.addLine(to: CGPoint(x: w, y: q.height)); s.addLine(to: CGPoint(x: 0, y: q.height)); s.closeSubpath()
        }
    }
}

/// A sheet of paper, cut by hand: its edges bow by a hair.
struct Cut: Shape {
    func path(in q: CGRect) -> Path {
        let w = q.width, h = q.height, d = min(w, h) * 0.007
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        return Path { s in
            s.move(to: p(0, d)); s.addQuadCurve(to: p(w, d * 0.4), control: p(w * 0.4, -d * 0.6))
            s.addQuadCurve(to: p(w - d * 0.2, h), control: p(w - d * 1.3, h * 0.55))
            s.addQuadCurve(to: p(d * 0.3, h - d * 0.3), control: p(w * 0.6, h - d * 1.3))
            s.addQuadCurve(to: p(0, d), control: p(d * 1.3, h * 0.4)); s.closeSubpath()
        }
    }
}

// MARK: Icons

/// A line icon on a 24-unit grid. Straight lines are bent a touch as they are read, so they look drawn by hand.
struct Glyph: Shape {
    private let art: Path
    init(_ d: String) { art = Glyph.read(d) }
    func path(in q: CGRect) -> Path { art.applying(CGAffineTransform(scaleX: q.width / 24, y: q.height / 24)) }

    private static func read(_ d: String) -> Path {
        var out = Path(), at = CGPoint.zero, start = CGPoint.zero, side: CGFloat = 1
        func line(_ t: CGPoint) {
            let dx = t.x - at.x, dy = t.y - at.y, len = hypot(dx, dy), from = at
            at = t
            if len < 3 { out.addLine(to: t); return }
            side = -side
            let o = min(len * 0.055, 0.62) * side
            out.addQuadCurve(to: t, control: CGPoint(x: from.x + dx * 0.45 - dy / len * o * 2, y: from.y + dy * 0.45 + dx / len * o * 2))
        }
        /// A circular arc, drawn as short curves.
        func arc(_ r: CGFloat, large: Bool, sweep: Bool, _ t: CGPoint) {
            let dx = t.x - at.x, dy = t.y - at.y, half = hypot(dx, dy) / 2
            let up = max(0, r * r - half * half).squareRoot() * (large == sweep ? -1 : 1)
            let c = CGPoint(x: (at.x + t.x) / 2 - dy / (2 * half) * up, y: (at.y + t.y) / 2 + dx / (2 * half) * up)
            let a0 = atan2(at.y - c.y, at.x - c.x)
            var turn = atan2(t.y - c.y, t.x - c.x) - a0
            if sweep && turn <= 0 { turn += 2 * .pi } else if !sweep && turn >= 0 { turn -= 2 * .pi }
            let n = max(1, Int((abs(turn) / (.pi / 2)).rounded(.up))), step = turn / CGFloat(n), k = 4 / 3 * tan(step / 4) * r
            for i in 0..<n {
                let a = a0 + step * CGFloat(i), b = a + step
                out.addCurve(to: CGPoint(x: c.x + r * cos(b), y: c.y + r * sin(b)), control1: CGPoint(x: c.x + r * cos(a) - k * sin(a), y: c.y + r * sin(a) + k * cos(a)), control2: CGPoint(x: c.x + r * cos(b) + k * sin(b), y: c.y + r * sin(b) - k * cos(b)))
            }
            at = t
        }
        let scan = Scanner(string: d); scan.charactersToBeSkipped = CharacterSet(charactersIn: " ,")
        func n() -> CGFloat { CGFloat(scan.scanDouble() ?? 0) }
        func pt() -> CGPoint { let x = n(); return CGPoint(x: x, y: n()) }
        while let c = scan.scanCharacter() {
            switch c {
            case "M": at = pt(); start = at; out.move(to: at)
            case "L": line(pt())
            case "H": line(CGPoint(x: n(), y: at.y))
            case "V": line(CGPoint(x: at.x, y: n()))
            case "C": let a = pt(), b = pt(); at = pt(); out.addCurve(to: at, control1: a, control2: b)
            case "A": let r = n(); _ = n(); _ = n(); let l = n() == 1, s = n() == 1; arc(r, large: l, sweep: s, pt())
            case "Z": line(start); out.closeSubpath()
            default: break
            }
        }
        return out
    }

    static let back = Glyph("M19.5,12 H5 M10.5,6 L4.8,12 L10.8,18")
    static let close = Glyph("M6,6 L18,18 M18,6 L6,18")
    static let plus = Glyph("M12,5 V19 M5,12 H19")
    static let camera = Glyph("M3.8,8.2 H7.6 L9.2,5.4 H14.8 L16.4,8.2 H20.2 V18.8 H3.8 Z M15.6,13.2 A3.6,3.6 0 1 1 8.4,13.2 A3.6,3.6 0 1 1 15.6,13.2")
    static let photos = Glyph("M3.8,5.5 H20.2 V18.5 H3.8 Z M4,16 L9,11 L13.2,15.4 L16,12.8 L20,16.4 M16.3,8.8 V8.9")
    static let file = Glyph("M6,3.8 H14 L18.5,8.4 V20.2 H6 Z M13.8,4 V8.8 H18.2")
    static let bring = Glyph("M4,14.5 V19.5 H20 V14.5 M12,4 V14.5 M7.5,10.3 L12,15 L16.5,10.3")
    static let send = Glyph("M3.8,11.2 L20.4,4 L14.6,20 L11.2,13.2 Z M11.2,13.2 L20,4.4")
    static let search = Glyph("M16.5,10.5 A6,6 0 1 1 4.5,10.5 A6,6 0 1 1 16.5,10.5 M15,15 L20,20")
    static let trash = Glyph("M4.5,7 H19.5 M9.2,6.8 V4.2 H14.8 V6.8 M6.3,7.2 L7.4,20 H16.6 L17.7,7.2 M10.3,11 V16 M13.7,11 V16")
    static let crop = Glyph("M7,3 V17 H21 M3,7 H17 V21")
    static let look = Glyph("M12,3.6 C15.4,8 18.4,11 18.4,14.6 A6.4,6.4 0 0 1 5.6,14.6 C5.6,11 8.6,8 12,3.6 M9,15 C9.2,16.6 10.2,17.6 11.8,17.8")
    static let turn = Glyph("M19,12.2 A7,7 0 1 1 16.4,6.6 M17.2,2.8 V7 H13")
    static let erase = Glyph("M9,19 L4,14 L13.5,4.5 L20,11 L12,19 Z M8.7,9.3 L15.2,15.8 M12,19 H20")
    static let sign = Glyph("M3,17 C6,17 9,5 11,5 C13.5,5 8,16 10.5,16 C12.5,16 13,11 14.5,11 C16,11 14.5,16 16.5,16 C18,16 19,15 21,14 M4,20.5 H20")
    static let words = Glyph("M4,6 H20 M4,10.7 H17.5 M4,15.4 H20 M4,20 H12")
    static let settings = Glyph("M4,7 H12 M18,7 H20 M4,17 H6 M12,17 H20 M17.5,7 A2.5,2.5 0 1 1 12.5,7 A2.5,2.5 0 1 1 17.5,7 M11.5,17 A2.5,2.5 0 1 1 6.5,17 A2.5,2.5 0 1 1 11.5,17")
    static let copy = Glyph("M9,9 H19 V20 H9 Z M6,15 H5 V4 H15 V6")
    static let undo = Glyph("M8,5 L4,9 L8,13 M4,9 H14.5 A5,5 0 0 1 14.5,19 H8")
    static let save = Glyph("M12,3.5 V14 M7.8,10 L12,14.4 L16.2,10 M5,19.5 H19")
    static let find = Glyph("M4,9 V4 H9 M15,4 H20 V9 M20,15 V20 H15 M9,20 H4 V15")
    static let check = Glyph("M5,12.5 L10,17.5 L19,7")
    static let pen = Glyph("M4.5,19.5 L5.6,15 L16,4.6 L19.6,8.2 L9.2,18.4 Z")
    static let lock = Glyph("M6,11 H18 V20 H6 Z M8.5,11 V8 A3.5,3.5 0 0 1 15.5,8 V11")
    static let sheet = Glyph("M5,3.8 H19 V20.2 H5 Z M8,7.2 H16 V10.6 H8 Z M8,13.4 H16 V16.8 H8 Z")
    static let mark = Glyph("M8.5,14.5 L16.5,4 L20.5,7 L12.8,17.6 L8,18.8 Z M3.5,20.5 H20.5")
    static let print = Glyph("M7,9 V3.8 H17 V9 M7,17 H4 V9 H20 V17 H17 M7,14 H17 V20.2 H7 Z")
    static let split = Glyph("M4,4 H12 V14 H4 Z M15,12 H20 V20 H12 V17 M15,4.5 H19.5 V9 M19.3,4.7 L15.5,8.5")
    static let merge = Glyph("M4,5 H11 V14 H4 Z M13,10 H20 V19 H13 Z M14,5.5 H17.5 V8 M10,18.5 H6.5 V16")
}

struct Icon: View {
    let glyph: Glyph
    var size: CGFloat = 26
    init(_ g: Glyph, size: CGFloat = 26) { glyph = g; self.size = size }
    var body: some View { glyph.stroke(style: StrokeStyle(lineWidth: 1.9 * size / 24, lineCap: .round, lineJoin: .round)).frame(width: size, height: size).accessibilityHidden(true) }
}

// MARK: Buttons

/// Gives a little under the finger.
struct Soft: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.72 : 1).scaleEffect(c.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.15), value: c.isPressed) }
}

struct IconBtn: View {
    let glyph: Glyph, label: String, act: () -> Void
    @Environment(\.isEnabled) private var on
    init(_ g: Glyph, _ l: String, act: @escaping () -> Void) { glyph = g; label = l; self.act = act }
    var body: some View {
        Button(action: act) { Icon(glyph).frame(width: 48, height: 48).contentShape(Rectangle()).opacity(on ? 1 : 0.35) }
            .buttonStyle(Soft()).accessibilityLabel(label)
    }
}

/// The one main action of a screen, or a quieter second choice beside it.
struct Press: View {
    let label: String
    var icon: Glyph?, quiet = false, busy = false, wide = true
    let act: () -> Void
    @Environment(\.isEnabled) private var on
    init(_ l: String, _ icon: Glyph? = nil, quiet: Bool = false, busy: Bool = false, wide: Bool = true, act: @escaping () -> Void) { label = l; self.icon = icon; self.quiet = quiet; self.busy = busy; self.wide = wide; self.act = act }
    var body: some View {
        Button(action: act) {
            HStack(spacing: 9) {
                if busy { ProgressView().tint(quiet ? C.onQuiet : C.onPrimary) } else {
                    if let icon { Icon(icon) }
                    Text(label).font(.strong).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .padding(.horizontal, wide ? 12 : 26).padding(.vertical, 10).frame(maxWidth: wide ? .infinity : nil, minHeight: 56)
            .foregroundStyle(quiet ? C.onQuiet : C.onPrimary).background(quiet ? C.quiet : C.primary, in: Pebble()).contentShape(Pebble())
        }
        .buttonStyle(Soft()).opacity(on || busy ? 1 : 0.45).accessibilityLabel(busy ? "Working" : label)
    }
}

/// A toolbar button with its name under the icon.
struct Tool: View {
    let glyph: Glyph, label: String, act: () -> Void
    @Environment(\.isEnabled) private var on
    init(_ g: Glyph, _ l: String, act: @escaping () -> Void) { glyph = g; label = l; self.act = act }
    var body: some View {
        Button(action: act) {
            VStack(spacing: 2) { Icon(glyph); Text(label).font(.label).lineLimit(1).minimumScaleFactor(0.7) }
                .padding(.horizontal, 2).frame(maxWidth: .infinity, minHeight: 60).contentShape(Rectangle())
        }
        .buttonStyle(Soft()).opacity(on ? 1 : 0.35)
    }
}

/// One of several choices.
struct Choice: View {
    let label: String, on: Bool, pick: () -> Void
    init(_ l: String, _ on: Bool, pick: @escaping () -> Void) { label = l; self.on = on; self.pick = pick }
    var body: some View { Small(label, strong: on, act: pick).accessibilityAddTraits(on ? .isSelected : []) }
}

/// A small button.
struct Small: View {
    let label: String, strong: Bool, act: () -> Void
    @Environment(\.isEnabled) private var on
    init(_ l: String, strong: Bool = false, act: @escaping () -> Void) { label = l; self.strong = strong; self.act = act }
    var body: some View {
        Button(action: act) {
            Text(label).font(.chip).padding(.horizontal, 17).padding(.vertical, 8).frame(minHeight: 46)
                .foregroundStyle(strong ? C.onPrimary : C.onQuiet).background(strong ? C.primary : C.quiet, in: Pebble()).contentShape(Pebble())
        }
        .buttonStyle(Soft()).opacity(on ? 1 : 0.5)
    }
}

/// The panel holding a screen's actions, within reach of a thumb.
struct Dock<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.verticalSizeClass) private var tall
    var body: some View {
        HStack(spacing: 8) { content }
            .frame(maxWidth: 620).padding(.horizontal, 14).padding(.top, tall == .compact ? 14 : 24).padding(.bottom, tall == .compact ? 2 : 6)
            .frame(maxWidth: .infinity).background { Panel() }
    }
}

/// The hill behind a dock. Takes taps itself, so an empty part of it never opens what lies behind.
struct Panel: View {
    var body: some View { Hill().fill(C.panel).ignoresSafeArea(edges: [.bottom, .horizontal]).contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true) }
}

/// A slider with a pebble for a thumb. Ranges that go below zero start from the middle and rest there.
struct Knob: View {
    let label: String
    @Binding var value: Float
    var range: ClosedRange<Float> = 0...1
    private var signed: Bool { range.lowerBound < 0 }
    private func put(_ v: Float) { let v = min(max(v, range.lowerBound), range.upperBound); value = signed && abs(v) < 0.05 ? 0 : v }
    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 26, at = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) * w + 13, y = g.size.height / 2, from = signed ? g.size.width / 2 : 13
            ZStack {
                Path { p in p.move(to: CGPoint(x: 13, y: y)); p.addQuadCurve(to: CGPoint(x: w + 13, y: y - 1), control: CGPoint(x: w * 0.4, y: y + 2)) }.stroke(C.faint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                Path { p in p.move(to: CGPoint(x: from, y: y)); p.addLine(to: CGPoint(x: at, y: y)) }.stroke(C.primary, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                if signed { Circle().fill(C.line).frame(width: 8, height: 8).position(x: from, y: y) }
                Pebble().fill(C.primary).frame(width: 27, height: 26).position(x: at, y: y)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { put(range.lowerBound + Float(($0.location.x - 13) / max(1, w)) * (range.upperBound - range.lowerBound)) })
        }
        .frame(height: 44)
        .accessibilityRepresentation { Slider(value: Binding(get: { value }, set: put), in: range) { Text(label) } }
    }
}

/// A slider with its name in front of it, or above it when the type is large.
struct Slide: View {
    let label: String
    @Binding var value: Float
    var range: ClosedRange<Float> = 0...1
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let l = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
        l { Text(label).font(.label).lineLimit(1).frame(minWidth: 84, alignment: .leading); Knob(label: label, value: $value, range: range) }
    }
}

struct Tick: View {
    let label: String
    var note: String?
    @Binding var on: Bool
    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading, spacing: 2) { Text(label).font(.strong); if let note { Text(note).font(.note).foregroundStyle(C.soft) } }.padding(.trailing, 10)
        }
        .tint(C.primary).padding(.vertical, 9)
    }
}

/// Lays things out like words on a line, starting a new line when one is full.
struct Flow: Layout {
    var gap: CGFloat = 8
    private func place(_ width: CGFloat, _ v: Subviews) -> (CGSize, [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, wide: CGFloat = 0, at: [CGPoint] = []
        for s in v {
            let z = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + z.width > width + 0.5 { x = 0; y += row + gap; row = 0 }
            at.append(CGPoint(x: x, y: y)); x += z.width + gap; row = max(row, z.height); wide = max(wide, x - gap)
        }
        return (CGSize(width: wide, height: y + row), at)
    }
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(p.width ?? .infinity, subviews).0 }
    func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, at) in zip(subviews, place(b.width, subviews).1) { s.place(at: CGPoint(x: b.minX + at.x, y: b.minY + at.y), proposal: ProposedViewSize(width: b.width, height: nil)) }
    }
}

// MARK: Pages as paper

@MainActor private let shelf: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 80 << 20; return c }()

/// Loads a saved picture in the background. Keeps showing the last one until the next is ready.
struct Picture<Content: View>: View {
    let url: URL?, side: Int
    @ViewBuilder let content: (UIImage?) -> Content
    @State private var pic: UIImage?
    private var key: String? { url.map { "\($0.path)@\(side)" } }
    var body: some View {
        // The clear layer matters: work attached to a view with nothing in it never starts.
        ZStack { Color.clear; content(pic ?? key.flatMap { shelf.object(forKey: $0 as NSString) }) }.task(id: key) {
            guard let url, let key else { return }
            if let c = shelf.object(forKey: key as NSString) { pic = c; return }
            guard let c = try? await offMain({ UIImage(cgImage: try Pictures.decode(url, side)) }) else { return }
            shelf.setObject(c, forKey: key as NSString, cost: Int(c.size.width * c.size.height) * 4)
            if !Task.isCancelled { pic = c }
        }
    }
}

extension Optional where Wrapped == Page {
    /// The page's own shape, kept within reason so a till receipt still fits on a shelf.
    var shape: CGFloat { guard let p = self, p.rev > 0 else { return 0.72 }; return (CGFloat(p.w) / CGFloat(p.h)).clamped(0.45, 1.7) }
}

/// A page as a sheet of paper lying on the desk, as large as fits. `under` more sheets peek out from behind it.
struct Leaf: View {
    let doc: String, page: Page?
    var under = 0, align = Alignment.bottomLeading
    var body: some View {
        GeometryReader { g in
            let r = page.shape, w = max(1, min(g.size.width, g.size.height * r))
            ZStack {
                // The tilt comes from the scan's id, so each stack keeps its own look.
                let seed = doc.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFFFF }
                ForEach(Array((1...2).reversed()), id: \.self) { i in
                    if under >= i {
                        let lean = 1.6 + Double(seed >> (i * 4) & 7) * 0.22, way: Double = ((seed >> i) & 1 == 0 ? 1 : -1) * (i == 2 ? -1 : 1)
                        Cut().fill(Color(hex: i == 2 ? 0xE9EBDF : 0xF6F7F0)).shadow(color: .black.opacity(0.18), radius: 1.5, y: 1).rotationEffect(.degrees(lean * way))
                    }
                }
                Cut().fill(.white).shadow(color: .black.opacity(0.22), radius: 2.5, y: 1.5)
                Picture(url: page.flatMap { $0.rev > 0 ? Files.thumb(doc, $0) : nil }, side: 520) { pic in
                    if let pic { Color.clear.overlay(alignment: .top) { Image(uiImage: pic).resizable().scaledToFill() }.clipShape(Cut()) }
                }
                if page?.failed == true { Text("Could not process").font(.tiny).foregroundStyle(C.soil).multilineTextAlignment(.center).padding(8) }
                else if let page, !page.ready { ProgressView().tint(C.leaf) }
            }
            .frame(width: w, height: w / r).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: align)
        }
    }
}

/// The mark on something picked.
struct Ticked: View {
    var body: some View { Icon(.check, size: 24).foregroundStyle(C.onPrimary).frame(width: 36, height: 36).background(C.primary, in: Pebble()) }
}

func count(_ n: Int, _ one: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(one)s" }

/// Taps and holds by the system's own recognisers, which leave scrolling alone and never mistake one for the other.
struct Touch: UIViewRepresentable {
    let tap: () -> Void, hold: () -> Void
    final class Hand: NSObject {
        var t: Touch
        init(_ t: Touch) { self.t = t }
        @objc func tap() { t.tap() }
        @objc func hold(_ g: UILongPressGestureRecognizer) { if g.state == .began { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); t.hold() } }
    }
    func makeCoordinator() -> Hand { Hand(self) }
    func makeUIView(context: Context) -> UIView {
        let v = UIView(), h = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Hand.hold)); h.minimumPressDuration = 0.35
        let t = UITapGestureRecognizer(target: context.coordinator, action: #selector(Hand.tap)); t.require(toFail: h)
        v.addGestureRecognizer(h); v.addGestureRecognizer(t); return v
    }
    func updateUIView(_ v: UIView, context: Context) { context.coordinator.t = self }
}
