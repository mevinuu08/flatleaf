import XCTest
import PDFKit
@testable import Flatleaf

/// Import, reading, saving and export, run inside the app.
@MainActor
final class AppTests: XCTestCase {
    private let store = Store.shared
    private func photo(_ n: String) -> URL { CoreTests.res.appendingPathComponent("\(n).jpg") }
    private func temp(_ n: String) -> URL { URL.temporaryDirectory.appending(path: UUID().uuidString + n) }
    private func wait(_ what: String, _ seconds: Double = 60, _ ok: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !ok() { if Date() > end { XCTFail("timed out: \(what)"); throw CancellationError() }; try await Task.sleep(for: .milliseconds(50)) }
    }
    private func finished(_ id: String, _ n: Int) async throws -> Doc {
        try await wait("\(n) pages ready and read") { self.store.doc(id)?.pages.count == n && self.store.doc(id)!.pages.allSatisfy { $0.ready && ($0.text != nil || $0.unread) } }
        return store.doc(id)!
    }
    override func setUp() async throws { try await wait("start") { self.store.loaded }; store.nameFromHeading = true; store.look = .clean }
    override func tearDown() async throws { store.delete(Set(store.docs.map(\.id))); store.settle() }

    func testImportsCropsReadsAndNamesAPhoto() async throws {
        let d = try await finished(store.bring([.file(photo("wood"))]), 1), p = d.pages[0]
        XCTAssertLessThan(p.quad.distance(Quad(Pt(0.16, 0.12), Pt(0.85, 0.1), Pt(0.93, 0.88), Pt(0.07, 0.9)).trimmed()), 0.012)
        XCTAssertFalse(p.unread, "text recognition failed")
        print("read: \(p.text ?? "nil")\ntitle: \(d.title)")
        XCTAssertGreaterThan((p.text ?? "").count, 100); XCTAssertFalse(d.autoTitle, "no title found in \(p.text ?? "")")
        // The boxes sit on the words: dark ink inside them, and all within the page.
        let words = Files.words(d.id, p); XCTAssertGreaterThan(words.count, 20)
        XCTAssert(words.allSatisfy { $0.x >= -0.01 && $0.y >= -0.01 && $0.x + $0.w <= 1.01 && $0.y + $0.h <= 1.01 && $0.w > 0 && $0.h > 0 })
        let i = Pictures.img(try Pictures.decode(Files.out(d.id, p), 3200))
        let inked = words.filter { w in stride(from: 0.1, to: 0.95, by: 0.02).contains { t in i.px[Int((w.y + w.h / 2) * Float(i.h)) * i.w + Int((w.x + w.w * Float(t)) * Float(i.w))].g < 140 } }
        XCTAssertGreaterThan(inked.count, words.count * 8 / 10)
    }

    func testEveryExportOpens() async throws {
        let d = try await finished(store.bring([.file(photo("wood")), .file(photo("pale"))]), 2)
        for paper in Paper.allCases { for small in [false, true] {
            let u = try await Export.make(d, d.pages, .pdf, paper, small: small)[0], pdf = try XCTUnwrap(PDFDocument(url: u))
            XCTAssertEqual(pdf.pageCount, 2)
            let read = d.pages[0].text ?? "", word: String = try XCTUnwrap(read.components(separatedBy: .whitespacesAndNewlines).first { $0.count > 5 })
            XCTAssert(pdf.string?.contains(word) == true, "“\(word)” is not in the PDF: \(pdf.string?.prefix(200) ?? "nil")")
            if paper == .a4 { XCTAssertEqual(pdf.page(at: 0)!.bounds(for: .mediaBox).width, 595.28, accuracy: 0.1) }
            // Searching finds the word where it is on the page.
            let hit = try XCTUnwrap(pdf.findString(word, withOptions: .caseInsensitive).first), box = hit.bounds(for: hit.pages[0]), w = Files.words(d.id, d.pages[0]).first { $0.text == word }!
            if paper == .auto { let m = pdf.page(at: 0)!.bounds(for: .mediaBox); XCTAssertEqual(Float(box.midX / m.width), w.x + w.w / 2, accuracy: 0.03); XCTAssertEqual(Float(1 - box.midY / m.height), w.y + w.h / 2, accuracy: 0.03) }
        } }
        let pics = try await Export.make(d, d.pages, .images, .auto, small: true); XCTAssertEqual(pics.count, 2); XCTAssert(pics.allSatisfy { UIImage(contentsOfFile: $0.path) != nil })
        let long = try await Export.make(d, d.pages, .long, .auto, small: false)[0], l = try XCTUnwrap(UIImage(contentsOfFile: long.path))
        XCTAssertEqual(l.size.height / l.size.width, d.pages.reduce(0) { $0 + CGFloat($1.h) / CGFloat($1.w) }, accuracy: 0.01)
        let txt = try await Export.make(d, d.pages, .text, .auto, small: false)[0]
        XCTAssertEqual(try String(contentsOf: txt, encoding: .utf8), Export.text(d.pages))
    }

    /// Red at the top left, blue at the bottom right, however the file says it should be turned.
    private func marked(_ w: Int, _ h: Int) throws -> CGImage { try Pictures.sheet(w, h) { c in
        c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w / 3, height: h / 3))
        c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: w * 2 / 3, y: h * 2 / 3, width: w / 3, height: h / 3)) } }
    private func isUpright(_ i: Img, _ what: String) {
        let a = i.px[i.h / 8 * i.w + i.w / 8], b = i.px[i.h * 7 / 8 * i.w + i.w * 7 / 8], c = i.px[i.h / 8 * i.w + i.w * 7 / 8]
        XCTAssert(a.r > 200 && a.g < 60 && b.b > 200 && b.g < 60 && c.g > 200, "\(what): \(String(a, radix: 16)) \(String(b, radix: 16)) \(String(c, radix: 16))")
    }

    func testTurnedPhotosComeInUpright() async throws {
        for (type, ext) in [("public.heic", "heic"), ("public.jpeg", "jpg"), ("public.png", "png")] {
            // Stored on its side with a tag saying so, as an iPhone does.
            let side = Pictures.cg(Geometry.rotate(Pictures.img(try marked(300, 400)), 3)), u = temp("." + ext)
            guard let to = CGImageDestinationCreateWithURL(u as CFURL, type as CFString, 1, nil) else { XCTFail("no writer for \(type)"); continue }
            CGImageDestinationAddImage(to, side, [kCGImagePropertyOrientation: 6] as CFDictionary); XCTAssert(CGImageDestinationFinalize(to))
            let i = Pictures.img(try Pictures.decode(u, 3200)); XCTAssert(i.w == 300 && i.h == 400, "\(ext) \(i.w)x\(i.h)"); isUpright(i, ext)
        }
    }

    func testTurnedPdfPagesComeInUpright() async throws {
        for turn in [0, 90, 180, 270] {
            let page = try XCTUnwrap(PDFPage(image: UIImage(cgImage: Pictures.cg(Geometry.rotate(Pictures.img(try marked(300, 400)), 4 - turn / 90)))))
            page.rotation = turn
            let pdf = PDFDocument(); pdf.insert(page, at: 0); let u = temp(" Lease.pdf"); XCTAssert(pdf.write(to: u))
            let d = try await finished(store.bring([.file(u)]), 1); XCTAssert(d.pages[0].h > d.pages[0].w, "turn \(turn)")
            isUpright(Pictures.img(try Pictures.decode(Files.out(d.id, d.pages[0]), 800)), "PDF turned \(turn)")
            XCTAssert(d.title.hasSuffix("Lease"), d.title)
        }
    }

    func testBadFilesAreReportedAndLeaveNothing() async throws {
        let u = temp(".jpg"), locked = temp(".pdf"); try Data("not a picture".utf8).write(to: u)
        let pdf = PDFDocument(); pdf.insert(PDFPage(image: UIImage(cgImage: try marked(30, 40)))!, at: 0); XCTAssert(pdf.write(to: locked, withOptions: [.userPasswordOption: "x", .ownerPasswordOption: "y"]))
        store.message = nil
        let id = store.bring([.file(u), .file(locked), .file(temp("gone.jpg"))])
        try await wait("import ends") { self.store.importing == 0 }
        XCTAssertNil(store.doc(id)); try await Task.sleep(for: .milliseconds(300)); XCTAssertFalse(FileManager.default.fileExists(atPath: Files.dir(id).path))
    }

    func testDeletingWhileImportingAndTakingItBackKeepsEveryPage() async throws {
        let id = store.bring(["wood", "pale", "tiles", "dark", "wood", "pale"].map { .file(photo($0)) })
        try await wait("some pages") { (self.store.doc(id)?.pages.count ?? 0) >= 2 }
        store.delete([id]); XCTAssertNil(store.doc(id))
        try await Task.sleep(for: .milliseconds(400)); store.takeBack()
        _ = try await finished(id, 6)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Files.gone(id).path))
    }

    func testDeletedPagesComeBackInPlaceOrGoForGood() async throws {
        let d = try await finished(store.bring(["wood", "pale", "tiles"].map { .file(photo($0)) }), 3), ids = d.pages.map(\.id)
        store.deletePages(d.id, [ids[1]]); XCTAssertEqual(store.doc(d.id)?.pages.map(\.id), [ids[0], ids[2]])
        store.takeBack(); XCTAssertEqual(store.doc(d.id)?.pages.map(\.id), ids)
        store.deletePages(d.id, [ids[1]]); store.settle()
        try await wait("files removed", 5) { !Files.list(Files.dir(d.id)).contains { Files.page($0) == ids[1] } }
        XCTAssertEqual(Files.list(Files.dir(d.id)).filter { Files.page($0) == ids[0] }.count, 4)
    }

    func testEditsAreAppliedSavedAndReversible() async throws {
        var d = try await finished(store.bring([.file(photo("wood"))]), 1); let id = d.pages[0].id, before = d.pages[0]
        store.edit(d.id, id, reread: false) { $0.look = .bw; $0.ink = [Stroke(pts: [Pt(0.2, 0.9), Pt(0.8, 0.9)], width: 0.03, color: 0xFFFF0000)] }
        store.turn(d.id, id)
        d = try await finished(d.id, 1); let p = d.pages[0]
        XCTAssert(p.w == before.h && p.h == before.w && p.turn == 1 && p.rev > before.rev)
        // Turned a quarter clockwise, the line near the foot stands near the left.
        let i = Pictures.img(try Pictures.decode(Files.out(d.id, p), 1000)), c = i.px[i.h / 2 * i.w + i.w / 10]
        XCTAssert(c.r > 200 && c.g < 80, String(c, radix: 16))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(try JSONDecoder().decode(Doc.self, from: Data(contentsOf: Files.json(d.id))).pages, d.pages)
    }

    func testCombiningKeepsEveryPageAndItsText() async throws {
        let a = try await finished(store.bring([.file(photo("wood"))]), 1), b = try await finished(store.bring([.file(photo("pale")), .file(photo("dark"))]), 2)
        XCTAssertEqual(Set(store.docs.map(\.id)).count, store.docs.count)
        store.merge([a.id, b.id]); try await wait("combined") { self.store.doc(b.id) == nil }
        let d = try await finished(a.id, 3); XCTAssertEqual(d.pages.map(\.id), (a.pages + b.pages).map(\.id))
        XCTAssert(d.pages.allSatisfy { FileManager.default.fileExists(atPath: Files.out(d.id, $0).path) && !Files.words(d.id, $0).isEmpty })
    }

    func testScannerPagesAndSheet() async throws {
        let shot = UIImage(cgImage: Pictures.cg(Geometry.rotate(Pictures.img(try marked(300, 400)), 3)), scale: 1, orientation: .right); store.look = .original
        let d = try await finished(store.scanned(2, into: nil) { _ in shot }, 2)
        isUpright(Pictures.img(try Pictures.decode(Files.out(d.id, d.pages[0]), 800)), "scanner page")
        store.sheet(d.id, Set(d.pages.map(\.id))); let all = try await finished(d.id, 3)
        XCTAssertEqual(Double(all.pages[2].h) / Double(all.pages[2].w), 297.0 / 210, accuracy: 0.01)
    }

    func testStrokesAreDrawnTheRightWayUp() {
        let i = Pictures.img(Pictures.cg(Img(100, 200) { _ in 0xFFFFFFFF }, ink: [Stroke(pts: [Pt(0.1, 0.1), Pt(0.9, 0.1)], width: 0.1, color: 0xFF0000FF)]))
        XCTAssert(i.px[20 * 100 + 50].r < 60 && i.px[20 * 100 + 50].b > 200 && i.px[180 * 100 + 50].g > 240)
    }

    func testFontsAndIconsAreThere() {
        for f in ["Regular", "Medium", "Bold", "ExtraBold"] { XCTAssertNotNil(UIFont(name: "AlegreyaSans-" + f, size: 12), f) }
        XCTAssertNotNil(Bundle.main.url(forResource: "FONT-LICENSE-OFL", withExtension: "txt"))
        // Arcs come out as arcs: the search glass is a circle around 10.5, 10.5 with a handle.
        let b = Glyph.search.path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).boundingRect
        XCTAssertEqual(b.minX, 4.5, accuracy: 0.1); XCTAssertEqual(b.minY, 4.5, accuracy: 0.1); XCTAssertEqual(b.maxX, 20, accuracy: 0.1)
    }
}
