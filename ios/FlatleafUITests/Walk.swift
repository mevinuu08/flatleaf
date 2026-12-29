import XCTest

/// Uses the app the way a person would, and takes a picture of every screen on the way.
@MainActor
final class Walk: XCTestCase {
    private let app = XCUIApplication()
    private static let res = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/src/test/resources").standardizedFileURL.path
    private var shots: String { ProcessInfo.processInfo.environment["SHOTS"] ?? "/tmp/shots" }

    override func setUp() async throws { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }
    override func tearDown() async throws { if testRun?.hasSucceeded == false { shot("FAILED-" + name.filter(\.isLetter)) } }

    private func start(_ sets: [[String]] = [], fresh: Bool = true, _ args: [String] = []) {
        var e: [String: String] = [:]
        if fresh { e["FLATLEAF_FRESH"] = "1" }
        if !sets.isEmpty { e["FLATLEAF_BRING"] = sets.map { $0.map { "\(Self.res)/\($0).jpg" }.joined(separator: ",") }.joined(separator: ";") }
        app.launchEnvironment = e; app.launchArguments = args; app.launch()
    }
    private func shot(_ n: String) {
        usleep(450_000)
        try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(shots)/\(n).png"))
    }
    private func see(_ e: XCUIElement, _ s: Double = 20, _ f: StaticString = #filePath, _ l: UInt = #line) { XCTAssert(e.waitForExistence(timeout: s), "not seen: \(e)", file: f, line: l) }
    private func gone(_ e: XCUIElement, _ s: Double = 20, _ f: StaticString = #filePath, _ l: UInt = #line) { XCTAssert(e.waitForNonExistence(timeout: s), "still there: \(e)", file: f, line: l) }
    private func b(_ n: String) -> XCUIElement { app.buttons[n].firstMatch }
    private func has(_ t: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", t)).firstMatch }
    private func tap(_ n: String, _ f: StaticString = #filePath, _ l: UInt = #line) { see(b(n), 20, f, l); b(n).tap() }
    private func card(_ t: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch }
    private func page(_ n: Int) -> XCUIElement { b("Page \(n)") }

    func testFirstLookAndSettings() {
        start(); see(app.staticTexts["Your first page goes here"]); shot("01-empty")
        tap("Scan"); see(has("You can still import photos")); shot("02-no-camera"); tap("Close camera")
        tap("Import"); see(b("PDF or files")); shot("03-import"); tap("Never mind")
        tap("Settings"); see(b("Gray")); b("Gray").tap(); XCTAssert(b("Gray").isSelected); XCTAssertFalse(b("Clean").isSelected)
        let s = app.switches["Name scans for me, Uses the biggest line near the top of the first page."].firstMatch
        let sw = s.exists ? s : app.switches.firstMatch; see(sw); XCTAssertEqual(sw.value as? String, "1")
        sw.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); XCTAssertEqual(sw.value as? String, "0"); shot("04-settings")
        // The swipe from the left edge goes back.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        see(b("Scan"))
    }

    func testEditingAPage() {
        start([["wood"]]); let c = card("1 page"); see(c, 40); sleep(3); shot("10-home"); drawn(c); c.tap()
        see(page(1)); shot("11-scan"); page(1).tap(); see(b("Look")); see(app.images["Scanned page"]); usleep(700_000); drawn(app.images["Scanned page"].firstMatch); shot("12-page")
        app.images["Scanned page"].doubleTap(); shot("13-zoomed"); app.images["Scanned page"].doubleTap()
        tap("Look"); see(b("Save ink")); XCTAssertFalse(b("Done").isEnabled); b("Black & white").tap(); XCTAssert(b("Done").isEnabled)
        let s = app.sliders["Brightness"].firstMatch; see(s); let old = s.value as? String
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: s.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))); XCTAssertNotEqual(s.value as? String, old); shot("14-look"); tap("Done")
        tap("Erase"); let area = has("Brush over"); see(area)
        let from = area.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.08)), to = area.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.08))
        XCTAssertFalse(b("Done").isEnabled); from.press(forDuration: 0.05, thenDragTo: to); XCTAssert(b("Done").isEnabled); shot("15-erase")
        tap("Undo"); XCTAssertFalse(b("Done").isEnabled); from.press(forDuration: 0.05, thenDragTo: to); tap("Done"); see(b("Undo erase"))
        tap("Sign"); let pad = has("Signature area"); see(pad)
        for (x, y, u, v) in [(0.2, 0.6, 0.45, 0.35), (0.45, 0.35, 0.5, 0.65), (0.5, 0.65, 0.8, 0.45)] { pad.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).press(forDuration: 0.05, thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: u, dy: v))) }
        shot("16-sign-pad"); tap("Done")
        let place = has("Drag the signature"); see(place); b("Blue ink").tap()
        place.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: 0.82)).press(forDuration: 0.05, thenDragTo: place.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        see(b("Done")); shot("17-sign"); expectEnabled(b("Done")); tap("Done"); see(b("Remove signature")); shot("18-signed")
        tap("Turn"); usleep(800_000); expectEnabled(b("Undo erase")); shot("19-turned")
        tap("Crop"); let q = has("Drag the corners"); see(q)
        XCTAssertFalse(b("Done").isEnabled)
        q.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.15)).press(forDuration: 0.05, thenDragTo: q.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.3)))
        shot("20-crop"); tap("Find the page"); usleep(600_000); tap("Whole photo"); expectEnabled(b("Done")); tap("Done")
        see(app.alerts.firstMatch); shot("21-crop-warning"); app.alerts.buttons["Change crop"].tap(); see(b("Look")); gone(b("Remove signature"))
        tap("Show the words"); see(app.textViews.firstMatch, 30); let read = expectation(for: NSPredicate(format: "value.length > 50"), evaluatedWith: app.textViews.firstMatch); wait(for: [read], timeout: 40); shot("22-words")
        tap("Copy all text"); see(has("Copied.")); tap("Back"); tap("Delete page"); see(b("Undo")); see(b("Scan")); shot("23-undo"); b("Undo").tap(); see(card("1 page"))
    }
    private func expectEnabled(_ e: XCUIElement) { let x = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: e); wait(for: [x], timeout: 15) }

    /// The page numbers follow the pages, so the pictures tell which page went where.
    private func looks() -> [Data] { (1...4).map { page($0).screenshot().pngRepresentation } }

    func testMovingPickingAndDeletingPages() {
        start([["pale", "wood", "tiles", "dark"]]); see(card("4 pages"), 60); card("4 pages").tap(); see(page(4)); sleep(4); shot("30-pages"); for n in 1...4 { drawn(page(n)) }; XCTAssertFalse(alike(page(1).screenshot().image, page(4).screenshot().image), "the pages all look the same")
        let first = page(1).screenshot().image, hint = has("Hold a page to pick it"); see(hint)
        // Drop the first page on the empty space after the last: it goes last.
        let end = page(4).frame, zero = app.coordinate(withNormalizedOffset: .zero)
        page(1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.6, thenDragTo: zero.withOffset(CGVector(dx: end.midX, dy: min(end.maxY + 30, app.frame.maxY - 150))), withVelocity: .slow, thenHoldForDuration: 0.4)
        gone(hint); shot("31-moved"); XCTAssertEqual(alike(first, page(4).screenshot().image), true, "the first page should now be last")
        page(2).press(forDuration: 0.6); see(app.staticTexts["1 picked"]); page(3).tap(); see(app.staticTexts["2 picked"]); shot("32-picked")
        XCTAssert(page(2).isSelected && page(3).isSelected && !page(1).isSelected)
        tap("One sheet"); see(page(5)); see(has("Added as the last page")); shot("33-sheet")
        app.swipeUp(); usleep(600_000)
        page(5).press(forDuration: 0.6); tap("Delete"); gone(page(5)); see(b("Undo")); b("Undo").tap(); see(page(5))
        // An empty part of the panel does not open the page behind it.
        zero.withOffset(CGVector(dx: 8, dy: b("Add pages").frame.midY)).tap(); usleep(500_000); XCTAssert(b("Add pages").exists)
        tap("Add pages"); see(b("Camera")); shot("34-add"); tap("Never mind")
        app.swipeDown(); usleep(600_000)
        page(1).tap(); see(app.staticTexts["1 of 5"]); app.images["Scanned page"].firstMatch.swipeLeft(); see(app.staticTexts["2 of 5"])
        tap("Delete page"); see(app.staticTexts["2 of 4"]); b("Undo").tap(); see(has("of 5")); shot("35-pager")
    }
    /// A page is really on screen, not just blank paper: a fair part of it is dark.
    private func drawn(_ e: XCUIElement, _ f: StaticString = #filePath, _ l: UInt = #line) {
        var n = 0
        for _ in 0..<20 {
            let i = e.screenshot().image.cgImage!; var px = [UInt8](repeating: 0, count: 200 * 200); let c = CGContext(data: &px, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 200, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            c.draw(i, in: CGRect(x: 0, y: 0, width: 200, height: 200)); n = px[(40 * 200)..<(150 * 200)].filter { $0 < 170 }.count
            if n > 300 { return }; sleep(1)
        }
        XCTFail("blank page: \(e), \(n)", file: f, line: l)
    }
    private func alike(_ a: UIImage, _ b: UIImage) -> Bool {
        func small(_ i: UIImage) -> [Int] {
            var px = [UInt8](repeating: 0, count: 16 * 20 * 4); let c = CGContext(data: &px, width: 16, height: 20, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.interpolationQuality = .high; c.draw(i.cgImage!, in: CGRect(x: 0, y: 0, width: 16, height: 20)); var l: [Int] = []; for i in 0..<px.count where i % 4 < 3 { l.append(Int(px[i])) }; return l
        }
        let x: [Int] = small(a), y: [Int] = small(b); var sum = 0
        for i in 0..<min(x.count, y.count) { sum += abs(x[i] - y[i]) }
        let d = sum / (16 * 20 * 3); print("difference \(d)"); return d < 6
    }

    func testSendingAndSaving() {
        start([["wood", "pale"]]); see(card("2 pages"), 60); card("2 pages").tap(); see(page(2)); sleep(4)
        tap("Send or save"); see(b("Send")); shot("40-send"); b("Long image").tap(); see(has("One tall picture")); shot("41-long"); b("PDF").tap(); see(b("A4")); b("A4").tap(); XCTAssert(b("A4").isSelected)
        expectEnabled(b("Send")); b("Send").tap(); usleep(2_500_000); shot("42-share-window")
        let x = app.buttons["header.closeButton"].firstMatch, copy = app.staticTexts["Copy"].firstMatch
        if x.waitForExistence(timeout: 4) { x.tap() }
        // Newer systems have no close button there: tap beside it, or pull it down.
        for n in 0..<6 where !copy.waitForNonExistence(timeout: 3) {
            if n % 2 == 0 { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap() }
            else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)), withVelocity: .fast, thenHoldForDuration: 0) }
        }
        gone(copy); shot("42b-closed")
        // Closed without sending: the choices are still there.
        see(b("Save")); expectEnabled(b("Save")); b("Save").tap(); 
        let save = app.navigationBars.buttons["Save"].firstMatch; see(save, 40); shot("43-files"); save.tap(); see(has("Saved."), 15); gone(b("A4")); shot("44-saved")
    }

    func testMarkingAPage() {
        start([["wood"]]); let c = card("1 page"); see(c, 40); c.tap(); see(page(1)); sleep(3); page(1).tap(); see(b("Look")); drawn(app.images["Scanned page"].firstMatch)
        tap("Mark"); let area = has("Draw on the page"); see(area); usleep(600_000); XCTAssertFalse(b("Done").isEnabled)
        func pull(_ x: Double, _ y: Double, _ u: Double, _ v: Double) { area.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).press(forDuration: 0.05, thenDragTo: area.coordinate(withNormalizedOffset: CGVector(dx: u, dy: v))) }
        pull(0.12, 0.2, 0.7, 0.205); XCTAssert(b("Done").isEnabled); shot("80-highlight"); let place = area.frame
        tap("Pen"); tap("Red ink"); pull(0.7, 0.75, 0.85, 0.8); tap("Black out"); usleep(300_000); XCTAssertEqual(area.frame.minY, place.minY, accuracy: 1); XCTAssertEqual(area.frame.height, place.height, accuracy: 1)
        pull(0.05, 0.4, 0.95, 0.5); shot("81-black-out"); tap("Undo"); pull(0.05, 0.4, 0.95, 0.5); tap("Done")
        see(b("Undo mark")); expectEnabled(b("Undo mark")); sleep(1); shot("82-marked"); tap("Undo mark"); gone(b("Undo mark")); shot("83-unmarked")
    }

    func testLockingPrintingCopyingAndBackingUp() {
        start([["wood", "pale", "dark"]]); see(card("3 pages"), 60); card("3 pages").tap(); see(page(3)); sleep(4)
        page(1).press(forDuration: 0.6); see(app.staticTexts["1 picked"]); page(2).tap(); see(app.staticTexts["2 picked"]); shot("84-picked"); tap("New scan"); see(has("Copied to a new scan"))
        tap("Send or save"); see(b("PDF")); b("PDF").tap(); let lock = app.switches.matching(NSPredicate(format: "label CONTAINS 'Lock it with a password'")).firstMatch; see(lock)
        expectEnabled(b("Send")); lock.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); let field = app.textFields["Password"].firstMatch; see(field); XCTAssertFalse(b("Send").isEnabled)
        field.tap(); field.typeText("é"); see(has("Use only plain letters")); XCTAssertFalse(b("Send").isEnabled); shot("84b-accent"); field.typeText(XCUIKeyboardKey.delete.rawValue)
        field.typeText("Leaf42"); shot("85-password"); field.typeText("\n"); usleep(500_000); expectEnabled(b("Send")); shot("86-locked")
        tap("Print"); sleep(4); shot("87-print")
        for n in ["Cancel", "Close", "close", "header.closeButton"] where app.buttons[n].firstMatch.exists && app.buttons[n].firstMatch.isHittable { app.buttons[n].firstMatch.tap(); break }
        usleep(900_000); shot("88-print-closed"); app.terminate(); start(fresh: false); see(card("2 pages")); see(card("3 pages"))
        tap("Settings"); for _ in 0..<3 where !b("Back up all scans").isHittable { app.swipeUp() }
        shot("89-backup"); tap("Back up all scans"); let save = app.navigationBars.buttons["Save"].firstMatch; see(save, 40); shot("90-backup-files"); save.tap(); see(has("Backed up 2 scans"), 20)
        tap("Bring back a backup"); sleep(3); shot("91-choose")
    }

    func testFindingAndCombining() {
        start([["wood"], ["pale"]]); expect2(); sleep(4); shot("50-two")
        let f = app.textFields["Find a word or a title"]; see(f); f.tap(); f.typeText("zzzz"); see(has("None of your scans")); shot("51-none"); tap("Clear search")
        f.tap(); f.typeText("the"); usleep(500_000); shot("52-found"); tap("Clear search")
        let all = app.buttons.matching(NSPredicate(format: "label CONTAINS '1 page'")); all.element(boundBy: 0).press(forDuration: 0.6); see(app.staticTexts["1 picked"]); all.element(boundBy: 1).tap(); see(app.staticTexts["2 picked"]); shot("53-picked")
        tap("Combine"); see(card("2 pages")); see(has("Combined into")); shot("54-combined")
        // Still there after the app is closed and opened again.
        usleep(500_000); app.terminate(); start(fresh: false); see(card("2 pages")); card("2 pages").tap(); see(page(2))
    }
    private func expect2() { let all = app.buttons.matching(NSPredicate(format: "label CONTAINS '1 page'")); let x = expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: all); wait(for: [x], timeout: 60) }

    /// Run with the simulator switched to dark (see the workflow): the app is not told, it has to notice.
    func testDarkOnItsSideAndLargeType() {
        start([["wood", "pale"]]); see(card("2 pages"), 60); sleep(4); shot("60-dark-home"); card("2 pages").tap(); see(page(2)); shot("61-dark-scan"); tap("Send or save"); see(b("Send")); shot("62-dark-send"); b("Close").tap()
        gone(b("Send")); page(1).tap(); see(b("Look")); shot("63-dark-page"); XCUIDevice.shared.orientation = .landscapeLeft; sleep(1); shot("64-wide-page"); tap("Look"); see(b("Save ink")); usleep(700_000); shot("65-wide-look"); tap("Leave without changes")
        tap("Back"); see(page(1)); shot("66-wide-scan"); tap("Back"); see(card("2 pages")); shot("67-wide-home")
        XCUIDevice.shared.orientation = .portrait; app.terminate()
        start(fresh: false, ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]); see(card("2 pages")); shot("70-large-home"); card("2 pages").tap(); see(page(1)); shot("71-large-scan"); tap("Send or save"); usleep(700_000); shot("72-large-send"); b("Close").tap()
        gone(b("A4")); page(1).tap(); see(b("Look")); shot("73-large-page"); tap("Look"); see(b("Save ink")); usleep(700_000); shot("74-large-look")
    }
}
