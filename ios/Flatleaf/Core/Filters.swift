import Foundation

enum Look: String, CaseIterable, Codable, Sendable {
    case original, clean, shadow, gray, bw, ink
    var label: String {
        switch self {
        case .original: "Original"; case .clean: "Clean"; case .shadow: "No shadows"
        case .gray: "Gray"; case .bw: "Black & white"; case .ink: "Save ink"
        }
    }
}

/// A drawn line. Points are fractions of the page; width is a fraction of the page's shorter side. A see-through colour is a
/// highlighter, which leaves print dark. Without a width it is a filled box between its first and last point. Lines made
/// together share a `group`: above zero for signatures and erasing, below zero for marks.
struct Stroke: Hashable, Codable, Sendable {
    var pts: [Pt]
    var width: Float
    var color: UInt32 = 0
    var group: Int = 0
    var box: Bool { width == 0 }
    /// A highlighter stroke that hardly rises or falls is laid straight along the line of print. `tall` is the page's height in units of its shorter side.
    func level(_ tall: Float) -> Stroke {
        let xs = pts.map(\.x), ys = pts.map(\.y)
        guard pts.count > 1, let y0 = ys.min(), let y1 = ys.max(), (y1 - y0) * tall <= width * 1.2 else { return self }
        var s = self; s.pts = [Pt(xs.min()!, (y0 + y1) / 2), Pt(xs.max()!, (y0 + y1) / 2)]; return s
    }
    var turned: Stroke { var s = self; s.pts = pts.map { Pt(1 - $0.y, $0.x) }; return s }
}

enum Filters {
    static func apply(_ src: Img, _ f: Look, _ bright: Float = 0, _ contrast: Float = 0) -> Img {
        adjust(look(src, f), bright, contrast)
    }

    static func look(_ src: Img, _ f: Look) -> Img { f == .original ? src : paper(src, f) }

    static func adjust(_ base: Img, _ bright: Float, _ contrast: Float) -> Img {
        if bright == 0 && contrast == 0 { return base }
        let k = contrast >= 0 ? 1 + contrast * 1.2 : 1 + contrast * 0.6
        let shift: Float = 128 + bright * 80
        let lut: [Int] = (0..<256).map { (v: Int) -> Int in
            let t: Float = (Float(v) - 128) * k + shift
            return Int(t.rounded()).clamped(0, 255)
        }
        let out = Img(base.w, base.h)
        lut.withUnsafeBufferPointer { l in
            rows(base.h) { y in
                for i in (y * base.w)..<((y + 1) * base.w) { let p = base.px[i]; out.px[i] = rgb(l[p.r], l[p.g], l[p.b]) }
            }
        }
        return out
    }

    /// The colour the bare paper has in each part of the page: a small map, later stretched over the picture.
    struct Light { let gw: Int, gh: Int; var ch: [[Float]]; var white: [Float] }

    static func light(_ s: Img) -> Light {
        let cell = max(8, max(s.w, s.h) / 72)
        let gw = max(2, (s.w + cell - 1) / cell), gh = max(2, (s.h + cell - 1) / cell)
        let step = max(1, cell / 12)
        var all = [Float](repeating: 0, count: 3 * gw * gh)
        all.withUnsafeMutableBufferPointer { buf in
            let to = buf.baseAddress!
            rows(gh) { gy in
                var hist = [Int](repeating: 0, count: 192)
                for gx in 0..<gw {
                    for i in 0..<192 { hist[i] = 0 }
                    var n = 0
                    let y0 = min(gy * cell, s.h - 1), x0 = min(gx * cell, s.w - 1)
                    for y in stride(from: y0, to: min(s.h, y0 + cell), by: step) {
                        for x in stride(from: x0, to: min(s.w, x0 + cell), by: step) {
                            let p = s.px[y * s.w + x]
                            hist[Int(p >> 18 & 63)] += 1; hist[64 + Int(p >> 10 & 63)] += 1; hist[128 + Int(p >> 2 & 63)] += 1; n += 1
                        }
                    }
                    for c in 0..<3 {
                        var left = max(1, n / 6), b = 63
                        while b > 0 { left -= hist[c * 64 + b]; if left <= 0 { break }; b -= 1 }
                        to[c * gw * gh + gy * gw + gx] = Float(b * 4) + 2
                    }
                }
            }
        }
        var ch = (0..<3).map { c in Array(all[(c * gw * gh)..<((c + 1) * gw * gh)]) }
        ignorePictures(&ch, gw, gh)
        var white = [Float](repeating: 0, count: 3)
        for c in 0..<3 {
            // Close over print and handwriting, then smooth, so only the lighting is left.
            var g = spread(ch[c], gw, gh, 3, true)
            g = spread(g, gw, gh, 3, false)
            for _ in 0..<2 { g = box(g, gw, gh, 2) }
            white[c] = g.sorted()[(g.count * 9) / 10]
            // A very dark area is more likely a picture than a shadow: do not bleach it completely.
            for i in g.indices { g[i] = max(g[i], white[c] * 0.34) }
            ch[c] = g
        }
        return Light(gw: gw, gh: gh, ch: ch, white: white)
    }

    /// Strongly coloured or near-black cells are pictures, not lighting: give them the light of the paper around them.
    private static func ignorePictures(_ ch: inout [[Float]], _ w: Int, _ h: Int) {
        let n = w * h
        let lum: [Float] = (0..<n).map { (i: Int) -> Float in
            let r: Float = 0.299 * ch[0][i], g: Float = 0.587 * ch[1][i], b: Float = 0.114 * ch[2][i]
            return r + g + b
        }
        let top = lum.sorted()[(n * 9) / 10]
        let tint = (0..<n).map { i -> Float in let hi = max(ch[0][i], ch[1][i], ch[2][i]); return (hi - min(ch[0][i], ch[1][i], ch[2][i])) / hi }
        let usual = tint.sorted()[n / 2]
        var ok = (0..<n).map { tint[$0] < usual + 0.28 && lum[$0] > top * 0.2 }
        // A page that is mostly picture has no paper to learn from.
        if ok.lazy.filter({ $0 }).count < n / 3 || !ok.contains(true) { return }
        while ok.contains(false) {
            var next = ok
            for y in 0..<h { for x in 0..<w {
                let i = y * w + x
                if ok[i] { continue }
                var k = 0; var s0: Float = 0, s1: Float = 0, s2: Float = 0
                for dy in -1...1 { for dx in -1...1 {
                    let xx = x + dx, yy = y + dy
                    if xx < 0 || yy < 0 || xx >= w || yy >= h || !ok[yy * w + xx] { continue }
                    k += 1; s0 += ch[0][yy * w + xx]; s1 += ch[1][yy * w + xx]; s2 += ch[2][yy * w + xx]
                } }
                if k > 0 { ch[0][i] = s0 / Float(k); ch[1][i] = s1 / Float(k); ch[2][i] = s2 / Float(k); next[i] = true }
            } }
            ok = next
        }
    }

    private static func spread(_ v: [Float], _ w: Int, _ h: Int, _ r: Int, _ up: Bool) -> [Float] {
        func pick(_ a: Float, _ b: Float) -> Float { up ? max(a, b) : min(a, b) }
        var t = v, out = v
        for y in 0..<h { for x in 0..<w {
            var m = v[y * w + x]
            for d in -r...r { m = pick(m, v[y * w + (x + d).clamped(0, w - 1)]) }
            t[y * w + x] = m
        } }
        for y in 0..<h { for x in 0..<w {
            var m = t[y * w + x]
            for d in -r...r { m = pick(m, t[(y + d).clamped(0, h - 1) * w + x]) }
            out[y * w + x] = m
        } }
        return out
    }

    private static func box(_ v: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var t = v, out = v; let n = Float(2 * r + 1)
        for y in 0..<h { for x in 0..<w { var s: Float = 0; for d in -r...r { s += v[y * w + (x + d).clamped(0, w - 1)] }; t[y * w + x] = s / n } }
        for y in 0..<h { for x in 0..<w { var s: Float = 0; for d in -r...r { s += t[(y + d).clamped(0, h - 1) * w + x] }; out[y * w + x] = s / n } }
        return out
    }

    private static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = ((x - a) / (b - a)).clamped(0, 1); return t * t * (3 - 2 * t) }
    @inline(__always) private static func idx(_ t: Float) -> Int { Int((t * 1000).clamped(0, 1200)) }
    @inline(__always) private static func c8(_ v: Float) -> Int { Int((v + 0.5).clamped(0, 255)) }

    // How bright a pixel is compared with the paper around it (0..1.2) -> output level.
    private static let clean: [Float] = (0...1200).map { (i: Int) -> Float in let t: Float = ((Float(i) / 1000 - 0.10) / 0.80).clamped(0, 1); return 255 * t * (0.75 + 0.25 * t) }
    private static let gray: [Float] = (0...1200).map { (i: Int) -> Float in let t: Float = (Float(i) / 1000 - 0.06) / 0.86; return 255 * t.clamped(0, 1) }
    private static let bw: [Float] = (0...1200).map { (i: Int) -> Float in 255 * smooth(0.62, 0.80, Float(i) / 1000) }

    private static func paper(_ s: Img, _ f: Look) -> Img {
        let l = light(s)
        let out = Img(s.w, s.h)
        let lumWhite = 0.299 * l.white[0] + 0.587 * l.white[1] + 0.114 * l.white[2]
        let gw = l.gw, gh = l.gh, size = gw * gh
        let flat = l.ch[0] + l.ch[1] + l.ch[2]
        let table = f == .bw ? bw : f == .gray ? gray : clean
        // Where each column falls on the light map is the same in every row.
        let col: [(at: Int, part: Float)] = (0..<s.w).map { x in let fx = ((Float(x) + 0.5) / Float(s.w) * Float(gw) - 0.5).clamped(0, Float(gw - 1)), i = min(Int(fx), gw - 2); return (i, fx - Float(i)) }
        flat.withUnsafeBufferPointer { g in table.withUnsafeBufferPointer { tone in col.withUnsafeBufferPointer { col in
            rows(s.h) { y in
                let fy = ((Float(y) + 0.5) / Float(s.h) * Float(gh) - 0.5).clamped(0, Float(gh - 1))
                let y0 = min(Int(fy), gh - 2); let ty = fy - Float(y0)
                for x in 0..<s.w {
                    let (x0, tx) = col[x]
                    @inline(__always) func bg(_ c: Int) -> Float {
                        let i = c * size + y0 * gw + x0
                        return (g[i] * (1 - tx) + g[i + 1] * tx) * (1 - ty) + (g[i + gw] * (1 - tx) + g[i + gw + 1] * tx) * ty
                    }
                    let p = s.px[y * s.w + x]
                    let r = Float(p.r), gr = Float(p.g), b = Float(p.b)
                    let br = bg(0), bgr = bg(1), bb = bg(2)
                    var or: Float, og: Float, ob: Float
                    switch f {
                    case .shadow:
                        let k = lumWhite / (0.299 * br + 0.587 * bgr + 0.114 * bb)
                        or = r * k; og = gr * k; ob = b * k
                    case .clean, .ink:
                        or = tone[idx(r / br)]; og = tone[idx(gr / bgr)]; ob = tone[idx(b / bb)]
                        let m = 0.299 * or + 0.587 * og + 0.114 * ob
                        or = m + (or - m) * 1.3; og = m + (og - m) * 1.3; ob = m + (ob - m) * 1.3
                        if f == .ink { or = 255 - (255 - or) * 0.55; og = 255 - (255 - og) * 0.55; ob = 255 - (255 - ob) * 0.55 }
                    default:
                        or = tone[idx(0.299 * r / br + 0.587 * gr / bgr + 0.114 * b / bb)]; og = or; ob = or
                    }
                    out.px[y * s.w + x] = rgb(c8(or), c8(og), c8(ob))
                }
            }
        } } }
        return out
    }

    /// Fills brushed areas from what surrounds them. Works coarse to fine: known pixels are averaged down until every
    /// hole has a colour, then stretched back up. Bright pixels count for more, so holes fill with paper, not print.
    static func erase(_ s: Img, _ strokes: [Stroke]) -> Img {
        if strokes.isEmpty { return s }
        var hole = [Bool](repeating: false, count: s.count)
        let short = Float(min(s.w, s.h))
        for st in strokes {
            let r = max(1, st.width * short / 2)
            let p = st.pts.map { Pt($0.x * Float(s.w), $0.y * Float(s.h)) }
            for i in p.indices {
                let a = p[max(0, i - 1)], b = p[i]
                let y0 = max(0, Int(min(a.y, b.y) - r)), y1 = min(s.h - 1, Int(max(a.y, b.y) + r))
                let x0 = max(0, Int(min(a.x, b.x) - r)), x1 = min(s.w - 1, Int(max(a.x, b.x) + r))
                if y0 > y1 || x0 > x1 { continue }
                let dx = b.x - a.x, dy = b.y - a.y, l2 = dx * dx + dy * dy
                for y in y0...y1 { for x in x0...x1 {
                    let px = Float(x) - a.x, py = Float(y) - a.y
                    let t = l2 == 0 ? 0 : ((px * dx + py * dy) / l2).clamped(0, 1)
                    let ex = px - t * dx, ey = py - t * dy
                    if ex * ex + ey * ey <= r * r { hole[y * s.w + x] = true }
                } }
            }
        }
        final class Level {
            let w: Int, h: Int, v: UnsafeMutablePointer<Float>
            init(_ w: Int, _ h: Int) { self.w = w; self.h = h; v = .allocate(capacity: w * h * 4); v.initialize(repeating: 0, count: w * h * 4) }
            deinit { v.deallocate() }
        }
        // First level is already half size, which keeps memory use low.
        var cur = Level((s.w + 1) / 2, (s.h + 1) / 2)
        // Each row written to is fed by two rows only, so rows can be filled side by side.
        let first = cur, gone = hole
        rows(first.h) { half in for y in (half * 2)..<min(s.h, half * 2 + 2) { for x in 0..<s.w {
            let cur = first, i = y * s.w + x
            if gone[i] { continue }
            let p = s.px[i]
            let r = Float(p.r), g = Float(p.g), b = Float(p.b)
            let lum = (r + g + b) / 765, l2 = lum * lum
            let k = 0.002 + l2 * l2 * l2
            let o = (y / 2 * cur.w + x / 2) * 4
            cur.v[o] += r * k; cur.v[o + 1] += g * k; cur.v[o + 2] += b * k; cur.v[o + 3] += k
        } } }
        var levels = [cur]
        while cur.w > 1 || cur.h > 1 {
            let n = Level((cur.w + 1) / 2, (cur.h + 1) / 2)
            let from = cur
            rows(n.h) { half in for y in (half * 2)..<min(from.h, half * 2 + 2) { for x in 0..<from.w {
                let a = (y * from.w + x) * 4, o = (y / 2 * n.w + x / 2) * 4
                for c in 0..<4 { n.v[o + c] += from.v[a + c] }
            } } }
            levels.append(n); cur = n
        }
        func colour(_ l: Level, _ fx: Float, _ fy: Float) -> (Float, Float, Float) {
            let x0 = Int(fx).clamped(0, l.w - 1), y0 = Int(fy).clamped(0, l.h - 1)
            let x1 = min(x0 + 1, l.w - 1), y1 = min(y0 + 1, l.h - 1)
            let tx = (fx - Float(x0)).clamped(0, 1), ty = (fy - Float(y0)).clamped(0, 1)
            func at(_ c: Int) -> Float {
                func g(_ x: Int, _ y: Int) -> Float { l.v[(y * l.w + x) * 4 + c] }
                return (g(x0, y0) * (1 - tx) + g(x1, y0) * tx) * (1 - ty) + (g(x0, y1) * (1 - tx) + g(x1, y1) * tx) * ty
            }
            return (at(0), at(1), at(2))
        }
        for k in levels.indices.reversed() {
            let l = levels[k], last = k == levels.count - 1, next = levels[last ? k : k + 1]
            rows(l.h) { y in for x in 0..<l.w {
                let o = (y * l.w + x) * 4
                let wgt = l.v[o + 3]
                if last { for c in 0..<3 { l.v[o + c] = wgt > 0 ? l.v[o + c] / wgt : 255 }; continue }
                let t = colour(next, (Float(x) + 0.5) / 2 - 0.5, (Float(y) + 0.5) / 2 - 0.5)
                // The more trusted bright pixels here, the less is taken from the coarser level.
                let trust = min(1, wgt / 1.2)
                l.v[o] = wgt > 0 ? l.v[o] / wgt * trust + t.0 * (1 - trust) : t.0
                l.v[o + 1] = wgt > 0 ? l.v[o + 1] / wgt * trust + t.1 * (1 - trust) : t.1
                l.v[o + 2] = wgt > 0 ? l.v[o + 2] / wgt * trust + t.2 * (1 - trust) : t.2
            } }
        }
        let out = s.copy()
        rows(s.h) { y in for x in 0..<s.w where gone[y * s.w + x] {
            let t = colour(first, (Float(x) + 0.5) / 2 - 0.5, (Float(y) + 0.5) / 2 - 0.5)
            out.px[y * s.w + x] = rgb(c8(t.0), c8(t.1), c8(t.2))
        } }
        return out
    }
}
