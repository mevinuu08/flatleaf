import Foundation
import Dispatch

/// An ARGB picture. Everything in Geometry, EdgeFinder, Filters and Pdf is plain Swift, matching the Android app step for step.
final class Img: @unchecked Sendable {
    let w: Int, h: Int
    let px: UnsafeMutablePointer<UInt32>
    var count: Int { w * h }

    init(_ w: Int, _ h: Int) {
        self.w = w; self.h = h
        px = .allocate(capacity: max(1, w * h)); px.initialize(repeating: 0, count: max(1, w * h))
    }
    convenience init(_ w: Int, _ h: Int, _ fill: (Int) -> UInt32) { self.init(w, h); for i in 0..<count { px[i] = fill(i) } }
    deinit { px.deallocate() }

    func copy() -> Img { let o = Img(w, h); o.px.update(from: px, count: count); return o }
}

@inline(__always) func rgb(_ r: Int, _ g: Int, _ b: Int) -> UInt32 { 0xFF000000 | UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b) }
extension UInt32 {
    @inline(__always) var r: Int { Int(self >> 16 & 255) }
    @inline(__always) var g: Int { Int(self >> 8 & 255) }
    @inline(__always) var b: Int { Int(self & 255) }
}
extension Comparable {
    @inline(__always) func clamped(_ lo: Self, _ hi: Self) -> Self { self < lo ? lo : self > hi ? hi : self }
}

struct Pt: Hashable, Codable, Sendable { var x: Float, y: Float; init(_ x: Float, _ y: Float) { self.x = x; self.y = y } }

/// Page corners as fractions of the photo, clockwise from the top left.
struct Quad: Hashable, Codable, Sendable {
    var list: [Pt]
    init(_ tl: Pt, _ tr: Pt, _ br: Pt, _ bl: Pt) { list = [tl, tr, br, bl] }
    var tl: Pt { list[0] }; var tr: Pt { list[1] }; var br: Pt { list[2] }; var bl: Pt { list[3] }

    static let full = Quad(Pt(0, 0), Pt(1, 0), Pt(1, 1), Pt(0, 1))

    func with(_ i: Int, _ p: Pt) -> Quad { var q = self; q.list[i] = p; return q }

    var area: Float {
        var s = 0.0
        for i in 0..<4 { let a = list[i], b = list[(i + 1) % 4]; s += Double(a.x * b.y - b.x * a.y) }
        return Float(abs(s)) / 2
    }

    /// True when the corners go round clockwise without crossing or folding in.
    var convex: Bool {
        (0..<4).allSatisfy { i in
            let a = list[i], b = list[(i + 1) % 4], d = list[(i + 2) % 4]
            return (b.x - a.x) * (d.y - b.y) - (b.y - a.y) * (d.x - b.x) > 1e-5
        }
    }

    func distance(_ o: Quad) -> Float { zip(list, o.list).map { hypot($0.x - $1.x, $0.y - $1.y) }.max()! }

    /// Pulls every corner a little towards the middle, so no sliver of table shows along the rim.
    func trimmed(_ by: Float = 0.006) -> Quad {
        let mx = list.map(\.x).reduce(0, +) / 4, my = list.map(\.y).reduce(0, +) / 4
        var q = self
        q.list = list.map { Pt($0.x + (mx - $0.x) * by, $0.y + (my - $0.y) * by) }
        return q
    }
}

/// Runs `body` for every row, spread over the processor's cores.
func rows(_ n: Int, _ body: (Int) -> Void) {
    if n < 32 { for y in 0..<n { body(y) }; return }
    let parts = min(n, 4 * max(1, ProcessInfo.processInfo.activeProcessorCount))
    DispatchQueue.concurrentPerform(iterations: parts) { k in for y in (n * k / parts)..<(n * (k + 1) / parts) { body(y) } }
}

enum Geometry {
    /// Solves the 8 numbers of the projective map that takes each `from` point to its `to` point. Nil when corners are in a line.
    static func homography(_ from: [Pt], _ to: [Pt]) -> [Double]? {
        var m = [[Double]]()
        for i in 0..<4 {
            let x = Double(from[i].x), y = Double(from[i].y), u = Double(to[i].x), v = Double(to[i].y)
            m.append([x, y, 1, 0, 0, 0, -u * x, -u * y, u])
            m.append([0, 0, 0, x, y, 1, -v * x, -v * y, v])
        }
        for c in 0..<8 {
            let p = (c..<8).max { abs(m[$0][c]) < abs(m[$1][c]) }!
            m.swapAt(c, p)
            let d = m[c][c]
            if abs(d) <= 1e-12 { return nil }
            for k in c...8 { m[c][k] /= d }
            for r in 0..<8 where r != c {
                let f = m[r][c]
                if f != 0 { for k in c...8 { m[r][k] -= f * m[c][k] } }
            }
        }
        return (0..<8).map { m[$0][8] }
    }

    /// True width/height of a flat rectangle seen in perspective (Zhang and He's whiteboard method).
    /// The focal length is worked out from the corners when the tilt allows, else a typical phone value is used.
    static func aspect(_ q: Quad, _ w: Int, _ h: Int) -> Double {
        let W = Double(w), H = Double(h)
        func v(_ p: Pt) -> [Double] { [Double(p.x) * W - W / 2, Double(p.y) * H - H / 2, 1] }
        func cross(_ a: [Double], _ b: [Double]) -> [Double] { [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]] }
        func dot(_ a: [Double], _ b: [Double]) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
        let m1 = v(q.tl), m2 = v(q.tr), m3 = v(q.bl), m4 = v(q.br)
        let c14 = cross(m1, m4)
        let k2 = dot(c14, m3) / dot(cross(m2, m4), m3)
        let k3 = dot(c14, m2) / dot(cross(m3, m4), m2)
        let n2 = (0..<3).map { k2 * m2[$0] - m1[$0] }, n3 = (0..<3).map { k3 * m3[$0] - m1[$0] }
        let diag = hypot(W, H)
        var f2 = 0.0
        if abs(n2[2]) > 0.05 && abs(n3[2]) > 0.05 { f2 = -(n2[0] * n3[0] + n2[1] * n3[1]) / (n2[2] * n3[2]) }
        if !(f2 >= (0.45 * diag) * (0.45 * diag) && f2 <= (2 * diag) * (2 * diag)) { f2 = (0.65 * diag) * (0.65 * diag) }
        func len(_ n: [Double]) -> Double { ((n[0] * n[0] + n[1] * n[1]) / f2 + n[2] * n[2]).squareRoot() }
        let r = len(n2) / len(n3)
        return r.isFinite && r >= 0.05 && r <= 20 ? r : 1
    }

    /// Cuts the page out and flattens it.
    static func warp(_ src: Img, _ q: Quad, _ maxSide: Int = 3000) -> Img {
        let c = q.list.map { Pt($0.x * Float(src.w), $0.y * Float(src.h)) }
        func d(_ a: Pt, _ b: Pt) -> Double { Double(hypot(a.x - b.x, a.y - b.y)) }
        let full = q.distance(.full) < 0.004
        if full && max(src.w, src.h) <= maxSide { return src }
        let ratio = full ? Double(src.w) / Double(src.h) : aspect(q, src.w, src.h)
        var oh = max(max(d(c[0], c[3]), d(c[1], c[2])), max(d(c[0], c[1]), d(c[3], c[2])) / ratio)
        var ow = oh * ratio
        let s = min(1, Double(maxSide) / max(ow, oh))
        ow *= s; oh *= s
        let w = max(16, Int(ow.rounded())), h = max(16, Int(oh.rounded()))
        guard let m = homography([Pt(0, 0), Pt(Float(w), 0), Pt(Float(w), Float(h)), Pt(0, Float(h))], c) else { return src }
        let out = Img(w, h)
        let (m0, m1, m2, m3, m4, m5, m6, m7) = (m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7])
        rows(h) { y in
            let yy = Double(y) + 0.5
            for x in 0..<w {
                let xx = Double(x) + 0.5
                let z = m6 * xx + m7 * yy + 1
                out.px[y * w + x] = sample(src, (m0 * xx + m1 * yy + m2) / z - 0.5, (m3 * xx + m4 * yy + m5) / z - 0.5)
            }
        }
        return out
    }

    @inline(__always) private static func sample(_ s: Img, _ x: Double, _ y: Double) -> UInt32 {
        let cx = x.clamped(0, Double(s.w - 1)), cy = y.clamped(0, Double(s.h - 1))
        let x0 = Int(cx), y0 = Int(cy)
        let x1 = min(x0 + 1, s.w - 1), y1 = min(y0 + 1, s.h - 1)
        let fx = UInt32((cx - Double(x0)) * 256), fy = UInt32((cy - Double(y0)) * 256)
        let a = s.px[y0 * s.w + x0], b = s.px[y0 * s.w + x1], c = s.px[y1 * s.w + x0], d = s.px[y1 * s.w + x1]
        let wa = (256 - fx) * (256 - fy), wb = fx * (256 - fy), wc = (256 - fx) * fy, wd = fx * fy
        @inline(__always) func ch(_ sh: UInt32) -> UInt32 {
            ((a >> sh & 255) * wa + (b >> sh & 255) * wb + (c >> sh & 255) * wc + (d >> sh & 255) * wd + 32768) >> 16
        }
        return 0xFF000000 | ch(16) << 16 | ch(8) << 8 | ch(0)
    }

    /// Turns the picture clockwise by a number of quarter turns.
    static func rotate(_ s: Img, _ quarter: Int) -> Img {
        let q = ((quarter % 4) + 4) % 4
        if q == 0 { return s }
        let out = q == 2 ? Img(s.w, s.h) : Img(s.h, s.w)
        rows(s.h) { y in
            for x in 0..<s.w {
                let i = q == 1 ? x * out.w + (s.h - 1 - y) : q == 2 ? (s.h - 1 - y) * out.w + (s.w - 1 - x) : (s.w - 1 - x) * out.w + y
                out.px[i] = s.px[y * s.w + x]
            }
        }
        return out
    }

    /// Shrinks by averaging whole blocks of pixels. Returns the picture itself if it is already small enough.
    static func shrink(_ s: Img, _ maxSide: Int) -> Img {
        let big = max(s.w, s.h)
        if big <= maxSide { return s }
        let k = Double(big) / Double(maxSide)
        let w = max(1, Int(Double(s.w) / k)), h = max(1, Int(Double(s.h) / k))
        let out = Img(w, h)
        rows(h) { y in
            let y0 = Int(Double(y) * k), y1 = min(s.h, max(y0 + 1, Int(Double(y + 1) * k)))
            for x in 0..<w {
                let x0 = Int(Double(x) * k), x1 = min(s.w, max(x0 + 1, Int(Double(x + 1) * k)))
                var r = 0, g = 0, b = 0
                for yy in y0..<y1 { for xx in x0..<x1 { let p = s.px[yy * s.w + xx]; r += p.r; g += p.g; b += p.b } }
                let n = (y1 - y0) * (x1 - x0)
                out.px[y * w + x] = rgb(r / n, g / n, b / n)
            }
        }
        return out
    }
}
