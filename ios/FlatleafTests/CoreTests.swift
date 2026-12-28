import XCTest
@testable import Flatleaf
#if canImport(ImageIO)
import ImageIO
#endif

/// The same checks the Android app has, on the same drawn photos.
final class CoreTests: XCTestCase {
    static let photos = ["wood", "pale", "tiles", "dark"]
    static let res = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/src/test/resources").standardizedFileURL

    private func load(_ n: String) throws -> Img {
        #if canImport(ImageIO)
        return try Pictures.img(Pictures.decode(Self.res.appendingPathComponent("\(n).jpg"), 4000))
        #else
        // Away from a Mac there is no JPEG reader: use plain PPM copies.
        let d = try Data(contentsOf: URL(fileURLWithPath: "/ppm/\(n).ppm"))
        let head = String(decoding: d.prefix(20), as: UTF8.self).split(separator: "\n"), wh = head[1].split(separator: " ").map { Int($0)! }
        let at = head[0].count + head[1].count + head[2].count + 3, b = [UInt8](d)
        return Img(wh[0], wh[1]) { rgb(Int(b[at + $0 * 3]), Int(b[at + $0 * 3 + 1]), Int(b[at + $0 * 3 + 2])) }
        #endif
    }
    private func truth(_ n: String) throws -> Quad {
        let all = try JSONDecoder().decode([String: [[Float]]].self, from: Data(contentsOf: Self.res.appendingPathComponent("truth.json")))
        let p = all[n]!.map { Pt($0[0], $0[1]) }
        return Quad(p[0], p[1], p[2], p[3])
    }

    // Finding the page

    func testFindsPagesOnDifferentTables() throws {
        for n in Self.photos {
            let img = try load(n), t = Date()
            let q = EdgeFinder.find(img), err = q?.distance(try truth(n))
            print("\(n): worst corner error \((err ?? 9) * 100)% in \(Int(-t.timeIntervalSinceNow * 1000)) ms")
            XCTAssertLessThan(err ?? 9, 0.012, "\(n) \(String(describing: q))")
        }
    }

    func testUsesPhotoEdgeWhenPageRunsOut() throws {
        let q = try XCTUnwrap(EdgeFinder.find(load("cutoff")))
        XCTAssert(abs(q.tl.y - 0.12) < 0.02 && abs(q.tl.x - 0.10) < 0.02 && q.br.y > 0.97 && q.bl.y > 0.97, "\(q)")
    }

    func testFindsNothingOnAnEmptyTable() throws { XCTAssertNil(EdgeFinder.find(try load("nopage"))) }

    /// Finished scans, and photos where the page fills the frame, hold pictures and tables that must not be taken for the page.
    func testLeavesAlreadyFlatPagesWhole() throws {
        for n in Self.photos {
            let flat = Geometry.warp(try load(n), try truth(n).trimmed(0.02))
            for f in Look.allCases { for turn in 0...1 {
                let i = Geometry.rotate(Filters.apply(flat, f), turn)
                if let q = EdgeFinder.find(i) { XCTAssertGreaterThan(q.area, 0.9, "\(n) \(f) turn \(turn)") }
            } }
        }
    }

    func testStillFindsADarkCardOnAWhiteTable() {
        var r = Dice(3)
        let i = Img(1500, 2000) { k in
            let x = k % 1500, y = k / 1500, n = Int(r.next() % 17) - 8
            let card = (350...1149).contains(x) && (700...1203).contains(y)
            let print = card && (20...32).contains(y % 60) && (420...900).contains(x) && x / 14 % 3 != 0
            let c = print ? (230, 230, 235) : card ? (40, 70, 130) : (238, 238, 234)
            return rgb(c.0 + n, c.1 + n, c.2 + n)
        }
        let want = Quad(Pt(350 / 1500, 0.35), Pt(1150 / 1500, 0.35), Pt(1150 / 1500, 0.602), Pt(350 / 1500, 0.602))
        XCTAssertLessThan(EdgeFinder.find(i)?.distance(want) ?? 9, 0.01)
    }

    // Flattening, looks and erasing

    func testRecoversTheTruePageShape() {
        for (ax, ay) in [(0.0, 0.0), (0.5, 0.0), (0.0, 0.5), (0.5, 0.35), (-0.6, 0.3)] {
            func p(_ x: Double, _ y: Double) -> Pt {
                let x1 = x * cos(ay), z1 = -x * sin(ay)
                let y2 = y * cos(ax) - z1 * sin(ax), z2 = y * sin(ax) + z1 * cos(ax) + 900
                return Pt(Float((x1 / z2 * 1600 + 750) / 1500), Float((y2 / z2 * 1600 + 1000) / 2000))
            }
            let q = Quad(p(-105, -148.5), p(105, -148.5), p(105, 148.5), p(-105, 148.5))
            XCTAssertEqual(Geometry.aspect(q, 1500, 2000), 210.0 / 297, accuracy: 0.025, "tilt \(ax),\(ay)")
        }
    }

    func testFlattensAndCleans() throws {
        for n in ["wood", "pale", "dark"] {
            let c = Filters.apply(Geometry.warp(try load(n), try truth(n)), .clean)
            // Blank margins on the lit and the shaded side both end up white.
            for (x, y) in [(0.04, 0.05), (0.5, 0.985), (0.96, 0.95)] {
                var s = 0, k = 0
                for dy in -6...6 { for dx in -6...6 { s += c.px[(Int(y * Double(c.h)) + dy) * c.w + Int(x * Double(c.w)) + dx].g; k += 1 } }
                XCTAssertGreaterThan(s / k, 240, "\(n) margin \(x),\(y)")
            }
        }
    }

    func testEraseFillsWithPaper() throws {
        let flat = Geometry.warp(try load("wood"), try truth("wood"))
        let c = Filters.apply(Filters.erase(flat, [Stroke(pts: [Pt(0.07, 0.082), Pt(0.72, 0.082)], width: 0.085)]), .gray)
        let y = Int(0.082 * Double(c.h))
        let low = (Int(0.1 * Double(c.w))..<Int(0.7 * Double(c.w))).map { c.px[y * c.w + $0].b }.min()!
        XCTAssertGreaterThan(low, 215)
    }

    func testFourQuarterTurnsChangeNothing() {
        let a = Img(3, 2) { UInt32($0 + 1) }, r = Geometry.rotate(a, 1)
        func all(_ i: Img) -> [UInt32] { (0..<i.count).map { i.px[$0] } }
        XCTAssertEqual(all(r), [4, 1, 5, 2, 6, 3]); XCTAssertEqual(r.w, 2)
        XCTAssertEqual(all(Geometry.rotate(r, 3)), all(a))
        XCTAssertEqual(all(Geometry.rotate(r, 1)), all(Geometry.rotate(a, 2)))
    }

    // Titles, names and PDFs

    func testTitleIsTheTallestLineNearTheTop() {
        let w = [Word(text: "12/04", x: 0.1, y: 0.02, w: 0.1, h: 0.05, line: 0), Word(text: "Garden", x: 0.1, y: 0.1, w: 0.2, h: 0.04, line: 1), Word(text: "Club", x: 0.3, y: 0.1, w: 0.2, h: 0.04, line: 1),
                 Word(text: "small", x: 0.1, y: 0.2, w: 0.1, h: 0.02, line: 2), Word(text: "FOOTER", x: 0.1, y: 0.9, w: 0.1, h: 0.09, line: 3)]
        XCTAssertEqual(suggestTitle(w, 0.7), "Garden Club")
        // The same page lying on its side: boxes swap width and height, and no title should be guessed.
        XCTAssertNil(suggestTitle(w.map { Word(text: $0.text, x: 1 - $0.y - $0.h, y: $0.x, w: $0.h, h: $0.w, line: $0.line) }, 1 / 0.7))
        XCTAssertNil(suggestTitle([], 0.7))
    }

    func testFileNamesFitAndAreSafe() {
        XCTAssertEqual(fileName("a/b:c"), "a-b-c"); XCTAssertEqual(fileName(" ... "), "Scan"); XCTAssertEqual(fileName(""), "Scan")
        for t in [String(repeating: "පාඩම් සටහන් ", count: 12), String(repeating: "😀", count: 90), String(repeating: "x", count: 400)] {
            XCTAssert((100...180).contains(fileName(t).utf8.count), fileName(t))
        }
    }

    func testPdfOffsetsPointAtTheirObjects() throws {
        var o = Data()
        let pdf = try Pdf { o.append($0) }
        for i in 0..<12 { try pdf.page(Data(repeating: 7, count: 500), 100 + i, 200, Paper.allCases[i % 3], [Word(text: "a(b)\\", x: 0.1, y: 0.1, w: 0.2, h: 0, line: 0)]) }
        try pdf.finish("සටහන (1)")
        let s = o.map { Character(UnicodeScalar($0)) }
        func text(_ r: Range<Int>) -> String { String(s[r.clamped(to: 0..<s.count)]) }
        let tail = text((s.count - 40)..<s.count), at = Int(tail.components(separatedBy: "startxref\n")[1].components(separatedBy: "\n")[0])!
        let rows = text(at..<s.count).components(separatedBy: "\n").dropFirst(3).prefix { $0.hasSuffix(" n ") }
        XCTAssertEqual(rows.count, 7 + 36)
        for (i, r) in rows.enumerated() { let p = Int(r.prefix(10))!, want = "\(i + 1) 0 obj"; XCTAssertEqual(text(p..<(p + want.count)), want) }
    }

    // Odd input that must never crash or hang

    struct Dice { var s: UInt64; init(_ n: UInt64) { s = n &* 0x9E3779B97F4A7C15 | 1 }; mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s >> 8 }
        mutating func f() -> Float { Float(next() % 100_000) / 100_000 } }
    private func noise(_ w: Int, _ h: Int, _ seed: UInt64 = 1) -> Img { var r = Dice(seed); return Img(w, h) { _ in 0xFF000000 | UInt32(r.next() & 0xFFFFFF) } }
    private func plain(_ w: Int, _ h: Int, _ c: UInt32) -> Img { Img(w, h) { _ in c } }

    func testEveryLookHandlesTinyLongAndPlainPictures() {
        for (w, h) in [(1, 1), (2, 3), (7, 1), (1, 900), (2500, 3), (63, 64), (300, 200)] {
            for i in [noise(w, h), plain(w, h, 0xFF000000), plain(w, h, 0xFFFFFFFF), plain(w, h, 0xFFFF0000)] {
                for f in Look.allCases { for v: Float in [-1, 0, 1] {
                    let o = Filters.apply(i, f, v, v)
                    XCTAssertEqual(o.count, w * h); XCTAssert((0..<o.count).allSatisfy { o.px[$0] >> 24 == 255 })
                } }
            }
        }
    }

    func testEraseHandlesEdgesDotsAndEmptyStrokes() {
        for (w, h) in [(1, 1), (3, 2), (101, 77)] {
            let s = [Stroke(pts: [], width: 0.1), Stroke(pts: [Pt(0, 0)], width: 0.1), Stroke(pts: [Pt(-0.5, 2), Pt(1.5, -1)], width: 0.2), Stroke(pts: [Pt(1, 1)], width: 0), Stroke(pts: [Pt(4, 4)], width: 0.1)]
            XCTAssertEqual(Filters.erase(noise(w, h), s).count, w * h)
        }
        // Everything erased: nothing left to copy from, so the page turns white.
        let o = Filters.erase(plain(40, 40, 0xFF000000), [Stroke(pts: [Pt(0, 0.5), Pt(1, 0.5)], width: 3)])
        XCTAssert((0..<o.count).allSatisfy { o.px[$0] == 0xFFFFFFFF })
    }

    func testDetectionHandlesPlainNoisyAndTinyPictures() {
        for i in [plain(400, 300, 0xFFFFFFFF), plain(400, 300, 0xFF000000), noise(1, 1), noise(39, 500), noise(3000, 41)] { _ = EdgeFinder.find(i) }
        for s in 1...6 { XCTAssertNil(EdgeFinder.find(noise(420, 560, UInt64(s))), "noise \(s)") }
    }

    func testFlatteningAcceptsAnyCropTheEditorAllows() {
        var r = Dice(5), n = 0; let src = noise(300, 400)
        while n < 300 {
            let q = Quad(Pt(r.f(), r.f()), Pt(r.f(), r.f()), Pt(r.f(), r.f()), Pt(r.f(), r.f()))
            if !q.convex || q.area <= 0.004 { continue }
            let o = Geometry.warp(src, q, 500); n += 1
            XCTAssert((16...500).contains(o.w) && (16...500).contains(o.h), "\(q) -> \(o.w)x\(o.h)")
        }
    }
}
