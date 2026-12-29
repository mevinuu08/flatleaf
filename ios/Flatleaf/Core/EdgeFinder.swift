import Foundation
import Dispatch

/// Finds the page in a photo without a trained model:
/// edges -> straight lines (Hough vote) -> every sensible four-line frame -> the frame best backed by real edges.
enum EdgeFinder {
    /// x*cos + y*sin = rho. `frame` marks an edge of the photo itself, for pages that run out of shot.
    private struct Line { var cos: Double, sin: Double, rho: Double, frame = false }

    /// Strength and direction of the brightness change at every pixel, and which pixels lie on a ridge of it.
    private struct Edges {
        let w: Int, h: Int
        var gx: [Float], gy: [Float], mag: [Float], edge: [Bool]
    }

    static func find(_ img: Img) -> Quad? {
        let s = Geometry.shrink(img, 420)
        let planes = [UInt32(16), 8, 0].map { sh in (0..<s.count).map { Float(s.px[$0] >> sh & 255) } }
        return find(s.w, s.h, planes)
    }

    static func find(_ w: Int, _ h: Int, _ planes: [[Float]]) -> Quad? {
        if w < 40 || h < 40 { return nil }
        let zero = [Float](repeating: 0, count: w * h)
        var grown = Edges(w: w, h: h, gx: zero, gy: zero, mag: zero, edge: [Bool](repeating: false, count: w * h))
        for plane in planes {
            let p = blur(w, h, plane)
            for y in 1..<(h - 1) { for x in 1..<(w - 1) {
                let i = y * w + x
                let right = p[i - w + 1] + 2 * p[i + 1] + p[i + w + 1], left = p[i - w - 1] + 2 * p[i - 1] + p[i + w - 1]
                let below = p[i + w - 1] + 2 * p[i + w] + p[i + w + 1], above = p[i - w - 1] + 2 * p[i - w] + p[i - w + 1]
                let dx = (right - left) / 8, dy = (below - above) / 8
                let m = (dx * dx + dy * dy).squareRoot()
                if m > grown.mag[i] { grown.mag[i] = m; grown.gx[i] = dx; grown.gy[i] = dy }
            } }
        }
        // Keep only ridge pixels, above a floor that adapts to how busy the picture is.
        let floor = max(1.6, percentile(grown.mag, 0.80) * 0.9)
        for y in 2..<(h - 2) { for x in 2..<(w - 2) {
            let i = y * w + x, m = grown.mag[i]
            if m < floor { continue }
            let o = Int((grown.gy[i] / m).rounded()) * w + Int((grown.gx[i] / m).rounded())
            grown.edge[i] = m >= grown.mag[i + o] && m > grown.mag[i - o]
        } }

        let lines = hough(grown)
        // sin large: the line's normal points up/down, so the line runs across the picture.
        let across = lines.filter { abs($0.sin) >= 0.64 }.prefix(11) + [Line(cos: 0, sin: 1, rho: 0, frame: true), Line(cos: 0, sin: 1, rho: Double(h - 1), frame: true)]
        let down = lines.filter { abs($0.cos) >= 0.64 }.prefix(11) + [Line(cos: 1, sin: 0, rho: 0, frame: true), Line(cos: 1, sin: 0, rho: Double(w - 1), frame: true)]

        // Every pair of lines across the picture is tried by itself, then the best of the best is taken, first come first.
        let e = grown, A = Array(across), D = Array(down)
        let pairs = A.indices.flatMap { a in (a + 1..<max(a + 1, A.count)).map { (A[a], A[$0]) } }
        var tries = [(score: Float, frame: [Line]?)](repeating: (0, nil), count: pairs.count)
        tries.withUnsafeMutableBufferPointer { buf in
            nonisolated(unsafe) let to = buf
            DispatchQueue.concurrentPerform(iterations: pairs.count) { n in
                let (top, foot) = pairs[n]
                var best: [Line]?, bestScore: Float = 0
                for c in D.indices { for d in (c + 1)..<max(c + 1, D.count) {
                    if (top.frame ? 1 : 0) + (foot.frame ? 1 : 0) + (D[c].frame ? 1 : 0) + (D[d].frame ? 1 : 0) > 1 { continue }
                    guard let o = order(w, h, top, foot, D[c], D[d]), let q = corners(o), sane(q, w, h) else { continue }
                    let area = q.area / Float(w * h)
                    if area < 0.10 { continue }
                    var total: Float = 0, low: Float = 1
                    for i in 0..<4 {
                        let s: Float = o[i].frame ? 0.35 : support(e, q.list[i], q.list[(i + 1) % 4])
                        total += s; if !o[i].frame { low = min(low, s) }
                    }
                    if low < 0.30 || total / 4 < 0.52 { continue }
                    var score = (total / 4 * 0.7 + low * 0.3) * (0.45 + 0.55 * area.squareRoot())
                    if score <= bestScore { continue }
                    // At a true corner both sides stop. If a side carries on, this is a line printed inside the page.
                    for i in 0..<4 where !o[i].frame {
                        let s = q.list[i], t = q.list[(i + 1) % 4]
                        if runsOn(e, s, t) { score *= 0.85 }
                        if runsOn(e, t, s) { score *= 0.85 }
                    }
                    if score > bestScore { bestScore = score; best = o }
                } }
                to[n] = (bestScore, best)
            }
        }
        var best: [Line]?, bestScore: Float = 0
        for t in tries where t.frame != nil && t.score > bestScore { bestScore = t.score; best = t.frame }
        guard let o = best, let rough = corners(o) else { return nil }
        let fine = o.enumerated().map { i, l in l.frame ? l : refine(e, rough.list[i], rough.list[(i + 1) % 4]) ?? l }
        var q = rough
        if let f = corners(fine), sane(f, w, h) { q = f }
        if onPaper(e, planes, q) { return nil }
        func n(_ p: Pt) -> Pt { Pt(((p.x + 0.5) / Float(w)).clamped(0, 1), ((p.y + 0.5) / Float(h)).clamped(0, 1)) }
        let r = Quad(n(q.tl), n(q.tr), n(q.br), n(q.bl))
        return r.convex ? r : nil
    }

    /// Is this frame only a picture or table printed on a page that fills the photo? Then what lies outside it is
    /// as bright as what lies inside, and is itself covered in print. A table top is darker, or plain.
    private static func onPaper(_ e: Edges, _ planes: [[Float]], _ q: Quad) -> Bool {
        let c = q.list, w = e.w, h = e.h, gap = Float(max(w, h)) * 0.025
        var inside = [Int](repeating: 0, count: 256), outside = inside, marks = 0
        for y in 2..<(h - 2) { for x in 2..<(w - 2) {
            var d = Float.greatestFiniteMagnitude
            for i in 0..<4 {
                let a = c[i], b = c[(i + 1) % 4]
                d = min(d, ((b.x - a.x) * (Float(y) - a.y) - (b.y - a.y) * (Float(x) - a.x)) / hypot(b.x - a.x, b.y - a.y))
            }
            if d >= -gap && d <= gap { continue }
            let i = y * w + x
            var l: Float = 0; for p in planes { l += p[i] }
            let v = Int(l / Float(planes.count)).clamped(0, 255)
            if d > 0 { inside[v] += 1 } else { outside[v] += 1; if e.edge[i] && e.mag[i] > 7 { marks += 1 } }
        } }
        func paper(_ hist: [Int]) -> Float { var left = Float(hist.reduce(0, +)) * 0.15; for i in stride(from: 255, through: 0, by: -1) { left -= Float(hist[i]); if left <= 0 { return Float(i) } }; return 0 }
        let n = Float(outside.reduce(0, +))
        return n > Float(w * h) * 0.03 && Float(marks) > n * 0.015 && paper(outside) >= paper(inside) * 0.93
    }

    private static func blur(_ w: Int, _ h: Int, _ src: [Float]) -> [Float] {
        var t = src, out = src
        for y in 0..<h { for x in 0..<w {
            let r = y * w, a = src[r + max(0, x - 2)], b = src[r + max(0, x - 1)], d = src[r + min(w - 1, x + 1)], e = src[r + min(w - 1, x + 2)]
            t[r + x] = (a + 4 * b + 6 * src[r + x] + 4 * d + e) / 16
        } }
        for y in 0..<h { for x in 0..<w {
            let a = t[max(0, y - 2) * w + x], b = t[max(0, y - 1) * w + x], d = t[min(h - 1, y + 1) * w + x], e = t[min(h - 1, y + 2) * w + x]
            out[y * w + x] = (a + 4 * b + 6 * t[y * w + x] + 4 * d + e) / 16
        } }
        return out
    }

    private static func percentile(_ v: [Float], _ p: Float) -> Float {
        var hist = [Int](repeating: 0, count: 512)
        for x in v { hist[Int(x * 4).clamped(0, 511)] += 1 }
        var left = Int(Float(v.count) * p)
        for i in hist.indices { left -= hist[i]; if left <= 0 { return Float(i) / 4 } }
        return 128
    }

    private static let COS = (0..<180).map { cos(Double($0) * .pi / 180) }
    private static let SIN = (0..<180).map { sin(Double($0) * .pi / 180) }

    private static func hough(_ e: Edges) -> [Line] {
        let w = e.w, h = e.h
        let half = Int(hypot(Double(w), Double(h))) + 2
        let nr = 2 * half + 1
        var acc = [Float](repeating: 0, count: 180 * nr)
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            if !e.edge[i] { continue }
            let t0 = Int((Double(atan2(e.gy[i], e.gx[i])) * 180 / .pi).rounded())
            let vote = 1 + min(e.mag[i], 24) / 12
            for d in -4...4 {
                let t = ((t0 + d) % 180 + 180) % 180
                acc[t * nr + Int((Double(x) * COS[t] + Double(y) * SIN[t]).rounded()) + half] += vote
            }
        } }
        var out: [Line] = []
        var nAcross = 0, nDown = 0
        let need = Float(min(w, h)) * 0.14
        let gap = max(5, max(w, h) / 60)
        for _ in 0..<60 {
            if nAcross >= 11 && nDown >= 11 { return out }
            var bi = 0
            for i in acc.indices where acc[i] > acc[bi] { bi = i }
            if acc[bi] < need { return out }
            let t = bi / nr, r = bi % nr - half
            // Skip further lines in a direction that already has plenty, so rows of text cannot crowd out the page sides.
            let isAcross = SIN[t] >= 0.707
            if isAcross ? nAcross < 11 : nDown < 11 {
                out.append(Line(cos: COS[t], sin: SIN[t], rho: Double(r)))
                if isAcross { nAcross += 1 } else { nDown += 1 }
            }
            for dt in -6...6 {
                var tt = t + dt, rr = r
                if tt < 0 { tt += 180; rr = -r } else if tt >= 180 { tt -= 180; rr = -r }
                for dr in -gap...gap { let k = rr + dr + half; if k >= 0 && k < nr { acc[tt * nr + k] = 0 } }
            }
        }
        return out
    }

    /// Puts four lines in the order top, right, bottom, left.
    private static func order(_ w: Int, _ h: Int, _ a: Line, _ b: Line, _ c: Line, _ d: Line) -> [Line]? {
        func yAt(_ l: Line) -> Double { (l.rho - l.cos * Double(w) / 2) / l.sin }
        func xAt(_ l: Line) -> Double { (l.rho - l.sin * Double(h) / 2) / l.cos }
        if abs(yAt(a) - yAt(b)) < Double(h) * 0.12 || abs(xAt(c) - xAt(d)) < Double(w) * 0.12 { return nil }
        let (top, bottom) = yAt(a) < yAt(b) ? (a, b) : (b, a)
        let (left, right) = xAt(c) < xAt(d) ? (c, d) : (d, c)
        return [top, right, bottom, left]
    }

    private static func cross(_ a: Line, _ b: Line) -> Pt? {
        let det = a.cos * b.sin - a.sin * b.cos
        if abs(det) < 0.5 { return nil }
        return Pt(Float((a.rho * b.sin - b.rho * a.sin) / det), Float((a.cos * b.rho - b.cos * a.rho) / det))
    }

    private static func corners(_ o: [Line]) -> Quad? {
        guard let a = cross(o[3], o[0]), let b = cross(o[0], o[1]), let c = cross(o[1], o[2]), let d = cross(o[2], o[3]) else { return nil }
        return Quad(a, b, c, d)
    }

    private static func sane(_ q: Quad, _ w: Int, _ h: Int) -> Bool {
        let W = Float(w), H = Float(h)
        return q.list.allSatisfy { $0.x > -0.04 * W && $0.x < 1.04 * W && $0.y > -0.04 * H && $0.y < 1.04 * H } && q.convex
    }

    private static let OFFSETS: [Float] = [0, 1, -1, 2, -2]

    /// Share of a side that has an edge under it, all changing brightness in the same direction.
    private static func support(_ e: Edges, _ a: Pt, _ b: Pt) -> Float {
        let len = hypot(b.x - a.x, b.y - a.y)
        if len < 10 { return 0 }
        let nx = -(b.y - a.y) / len, ny = (b.x - a.x) / len
        var up = 0, dn = 0
        let n = 36
        for k in 0..<n {
            let t = (Float(k) + 0.5) / Float(n)
            let cx = a.x + (b.x - a.x) * t, cy = a.y + (b.y - a.y) * t
            for o in OFFSETS {
                let x = Int((cx + nx * o).rounded()), y = Int((cy + ny * o).rounded())
                if x < 0 || y < 0 || x >= e.w || y >= e.h { continue }
                let i = y * e.w + x
                if !e.edge[i] { continue }
                let along = (e.gx[i] * nx + e.gy[i] * ny) / e.mag[i]
                if along > 0.88 { up += 1; break }
                if along < -0.88 { dn += 1; break }
            }
        }
        return Float(max(up, dn)) / Float(n)
    }

    /// Does the edge from a to b continue past b?
    private static func runsOn(_ e: Edges, _ a: Pt, _ b: Pt) -> Bool {
        let len = hypot(b.x - a.x, b.y - a.y), ux = (b.x - a.x) / len, uy = (b.y - a.y) / len
        func at(_ d: Float) -> Pt { Pt(b.x + ux * d, b.y + uy * d) }
        let end = at(18)
        if end.x < 0 || end.y < 0 || end.x >= Float(e.w) || end.y >= Float(e.h) { return false }
        return support(e, at(4), end) > 0.7
    }

    /// Refits a side to the strongest edge points near it, for better than one-pixel accuracy.
    private static func refine(_ e: Edges, _ a: Pt, _ b: Pt) -> Line? {
        let len = hypot(b.x - a.x, b.y - a.y)
        let nx = -(b.y - a.y) / len, ny = (b.x - a.x) / len
        var pts: [Pt] = []
        let n = Int(len)
        for k in 0..<max(0, n) {
            let t = 0.04 + 0.92 * Float(k) / Float(n)
            let cx = a.x + (b.x - a.x) * t, cy = a.y + (b.y - a.y) * t
            var sw: Float = 0, so: Float = 0
            for o in -4...4 {
                let x = Int((cx + nx * Float(o)).rounded()), y = Int((cy + ny * Float(o)).rounded())
                if x < 0 || y < 0 || x >= e.w || y >= e.h { continue }
                let i = y * e.w + x
                let along = abs(e.gx[i] * nx + e.gy[i] * ny)
                if along > 1.2 && along > 0.85 * e.mag[i] { let q = along * along; sw += q; so += q * ((Float(x) - cx) * nx + (Float(y) - cy) * ny) }
            }
            if sw > 0 { pts.append(Pt(cx + nx * so / sw, cy + ny * so / sw)) }
        }
        var use = pts
        var line: Line?
        for _ in 0..<3 {
            if use.count < 12 { return line }
            let mx = use.reduce(0) { $0 + Double($1.x) } / Double(use.count), my = use.reduce(0) { $0 + Double($1.y) } / Double(use.count)
            var xx = 0.0, yy = 0.0, xy = 0.0
            for p in use { let dx = Double(p.x) - mx, dy = Double(p.y) - my; xx += dx * dx; yy += dy * dy; xy += dx * dy }
            let dir = 0.5 * atan2(2 * xy, xx - yy)
            let l = Line(cos: -sin(dir), sin: cos(dir), rho: -sin(dir) * mx + cos(dir) * my)
            line = l
            use = pts.filter { abs(Double($0.x) * l.cos + Double($0.y) * l.sin - l.rho) < 1.2 }
        }
        return line
    }
}
