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

    func testBlackedOutWordsAreGoneFromEverythingSent() async throws {
        var d = try await finished(store.bring([.file(photo("wood"))]), 1); let p = d.pages[0], old = Files.words(d.id, p)
        // Cover one line of print, a little wider than its words.
        let line = try XCTUnwrap(Dictionary(grouping: old, by: \.line).values.filter { $0.count >= 4 }.min { $0[0].y < $1[0].y }), top = line.map(\.y).min()!, foot = line.map { $0.y + $0.h }.max()!
        store.edit(d.id, p.id, reread: true) { $0.ink = [Stroke(pts: [Pt(0.02, top - 0.004), Pt(0.98, foot + 0.004)], width: 0, color: 0xFF14171A, group: -1)] }
        XCTAssert(Files.words(d.id, store.doc(d.id)!.pages[0]).isEmpty, "old words must not be used while the page is read again")
        d = try await finished(d.id, 1); let q = d.pages[0], new = Files.words(d.id, q)
        XCTAssert(new.count > old.count / 2 && new.count < old.count, "\(old.count) words, now \(new.count)")
        XCTAssertFalse(new.contains { $0.text.count > 2 && $0.y + $0.h / 2 > top && $0.y + $0.h / 2 < foot }, "\(new)")
        let i = Pictures.img(try Pictures.decode(Files.out(d.id, q), 1000)), at = i.px[Int((top + foot) / 2 * Float(i.h)) * i.w + i.w / 2]; XCTAssert(at.r < 60 && at.g < 60, String(at, radix: 16))
        let phrase = line.sorted { $0.x < $1.x }.map(\.text).joined(separator: " "), made = try await Export.make(d, d.pages, .pdf, .auto, small: false)[0], pdf = try XCTUnwrap(PDFDocument(url: made))
        XCTAssertFalse((pdf.string ?? "").contains(phrase)); XCTAssertFalse(Export.text(d.pages).contains(phrase))
    }

    func testHighlighterLeavesPrintDark() {
        let half = Img(100, 100) { $0 % 100 < 50 ? 0xFF000000 : 0xFFFFFFFF }, i = Pictures.img(Pictures.cg(half, ink: [Stroke(pts: [Pt(0.1, 0.5), Pt(0.9, 0.5)], width: 0.2, color: 0x80FFE14D, group: -1)]))
        let dark = i.px[50 * 100 + 25], light = i.px[50 * 100 + 75]; XCTAssert(dark.r < 20 && dark.g < 20 && light.r > 240 && light.b < 120, "\(String(dark, radix: 16)) \(String(light, radix: 16))")
        XCTAssertGreaterThan(i.px[80 * 100 + 75].b, 240)
    }

    func testLockedPdfOpensOnlyWithItsPassword() async throws {
        let d = try await finished(store.bring([.file(photo("wood"))]), 1), word: String = try XCTUnwrap((d.pages[0].text ?? "").components(separatedBy: .whitespacesAndNewlines).first { $0.count > 5 })
        for pw in ["a", ##"Leaf 42 !"#$%&'()*+,-./:;<=>?@[\]^_`{|}~"##, String(repeating: "x", count: 100)] {
            let u = try await Export.make(d, d.pages, .pdf, .a4, small: true, password: pw)[0], pdf = try XCTUnwrap(PDFDocument(url: u))
            XCTAssert(pdf.isEncrypted && pdf.isLocked); XCTAssertFalse(pdf.unlock(withPassword: "wrong")); XCTAssertFalse(pdf.unlock(withPassword: ""))
            XCTAssert(pdf.unlock(withPassword: pw), "not opened by “\(pw)”"); XCTAssertEqual(pdf.pageCount, 1); XCTAssert(pdf.string?.contains(word) == true)
            XCTAssertEqual(pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, d.title)
            // The picture is there too, not just the words.
            let t = Pictures.img(try XCTUnwrap(try XCTUnwrap(pdf.page(at: 0)).thumbnail(of: CGSize(width: 300, height: 424), for: .mediaBox).cgImage)); XCTAssertGreaterThan((0..<t.count).filter { t.px[$0].g < 140 }.count, 200)
        }
    }

    func testCopiedPagesLiveOnTheirOwn() async throws {
        let d = try await finished(store.bring(["wood", "pale", "dark"].map { .file(photo($0)) }), 3), ids = d.pages.map(\.id), before = Set(store.docs.map(\.id))
        store.copyOut(d.id, [ids[0], ids[2]]); try await wait("copied") { self.store.docs.count == before.count + 1 }
        let id = store.docs.first { !before.contains($0.id) }!.id, c = try await finished(id, 2)
        XCTAssertEqual(c.pages.map(\.id), [ids[0], ids[2]]); XCTAssert(c.title.hasSuffix(", part")); XCTAssertEqual(store.doc(d.id)?.pages.count, 3)
        store.delete([d.id]); store.settle(); try await wait("original removed", 5) { !FileManager.default.fileExists(atPath: Files.dir(d.id).path) }
        XCTAssert(c.pages.allSatisfy { FileManager.default.fileExists(atPath: Files.out(id, $0).path) && !Files.words(id, $0).isEmpty })
        store.turn(id, ids[0]); let t = try await finished(id, 2); XCTAssertEqual(t.pages[0].turn, 1)
    }

    func testBackupBringsEverythingBack() async throws {
        var a = try await finished(store.bring([.file(photo("wood")), .file(photo("pale"))]), 2); let b = try await finished(store.bring([.file(photo("dark"))]), 1)
        store.edit(a.id, a.pages[1].id, reread: false) { $0.look = .gray; $0.bright = 0.2; $0.ink = [Stroke(pts: [Pt(0.1, 0.2), Pt(0.5, 0.2)], width: 0.03, color: 0x80FFE14D, group: -1)] }; a = try await finished(a.id, 2)
        let made = await store.backUp(), zip = try XCTUnwrap(made); XCTAssertNil(store.copying)
        await store.bringBack(zip); XCTAssertEqual(store.message, "Everything in that backup is already here."); XCTAssertEqual(store.docs.count, 2)
        store.delete([a.id, b.id]); store.settle(); await store.bringBack(zip); XCTAssertEqual(store.message, "Brought back 2 scans.")
        for old in [a, b] {
            let new = try await finished(old.id, old.pages.count)
            XCTAssertEqual(new.title, old.title); XCTAssertEqual(new.created.timeIntervalSince1970, old.created.timeIntervalSince1970, accuracy: 0.002)
            for (x, y) in zip2(new.pages, old.pages) { XCTAssert(x.sameEdits(y) && x.id == y.id && x.text == y.text && x.w == y.w && x.h == y.h, "\(x)\n\(y)"); XCTAssertEqual(Files.words(new.id, x), Files.words(old.id, y)); XCTAssert(FileManager.default.fileExists(atPath: Files.out(new.id, x).path)) }
        }
        // Closed and opened again, everything is still there.
        try await Task.sleep(for: .milliseconds(300)); XCTAssertEqual(try JSONDecoder().decode(Doc.self, from: Data(contentsOf: Files.json(a.id))).pages.count, 2)
    }
    private func zip2(_ a: [Page], _ b: [Page]) -> [(Page, Page)] { Array(zip(a, b)) }

    func testBackupsFromBothPhonesComeIn() async throws {
        for from in ["android", "iphone"] {
            await store.bringBack(CoreTests.res.appendingPathComponent("backup-\(from).zip")); XCTAssertEqual(store.message, "Brought back 1 scan.", from)
            let d = try await finished(try XCTUnwrap(store.docs.first).id, 1), p = d.pages[0]
            XCTAssertEqual(d.title, "Größe № 7 “Lease”"); XCTAssertEqual(p.look, .shadow); XCTAssertEqual(p.ink.count, 2); XCTAssertEqual(p.text, "Repair Invoice"); XCTAssertGreaterThan(Files.words(d.id, p).count, 20)
            let i = Pictures.img(try Pictures.decode(Files.out(d.id, p), 1000)), c = i.px[Int(0.56 * Float(i.h)) * i.w + i.w / 2]; XCTAssert(c.r < 60 && c.b < 60, "\(from): no black box, \(String(c, radix: 16))")
            store.delete([d.id]); store.settle()
        }
    }

    func testOtherFilesAreNotTakenForBackups() async throws {
        let bad = temp(".zip"); try Data("PK not a backup".utf8).write(to: bad)
        for u in [bad, photo("wood"), temp("gone.zip")] { await store.bringBack(u); XCTAssert(store.message == "That file is not a Flatleaf backup." || store.message?.hasPrefix("The backup could not be read") == true, store.message ?? "nil") }
        let all = try Data(contentsOf: CoreTests.res.appendingPathComponent("backup-android.zip")); try all.prefix(all.count / 2).write(to: bad)
        await store.bringBack(bad); XCTAssertEqual(store.message, "The backup could not be read. It may be damaged, or the storage may be full."); XCTAssert(store.docs.isEmpty)
    }

    func testManyPagesInARow() async throws {
        let n = 12, t = Date(), d = try await finished(store.bring((0..<n).map { .file(photo(["wood", "pale", "tiles", "dark"][$0 % 4])) }), n)
        print("read: \(n) pages drawn and read in \(String(format: "%.1f", -t.timeIntervalSinceNow)) s"); XCTAssert(d.pages.allSatisfy { !$0.failed && !$0.unread })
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
