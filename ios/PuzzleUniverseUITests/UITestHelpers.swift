import XCTest

/// Every puzzle type, in the app's order, by the raw values used in accessibility identifiers.
let allKinds = ["sudoku", "futoshiki", "takuzu", "nonogram", "latinSquare",
                "magicSquare", "maze", "pegSolitaire", "shapeFit", "sowing", "queens", "mapColouring", "knightsTour", "storehouseSowing",
                "towerOfHanoi", "waterJugs", "skyscrapers", "kropki", "jigsawSudoku", "sumCages", "cageMath", "lightUp", "loneNumbers"]

/// The day and player seed UI tests run with (`-today`, `-player-seed`), so the daily ladder is
/// known, and that player's first (Lunar) five puzzle types in the app's order. `DailySetTests`
/// pins the same set in the engine.
let testDay = "2027-01-19"
let testPlayer = "1"
let testDayKinds = ["sudoku", "futoshiki", "knightsTour", "sumCages", "loneNumbers"]

extension XCUIApplication {
    /// The app on `testDay`, so the Today tab's daily ladder is the same on every run.
    @MainActor
    static func onTestDay() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-today", testDay, "-player-seed", testPlayer]
        return app
    }

    /// Stable route identifiers on the native TabContent and wide rail. Older
    /// system versions can expose only the native title, never a hidden control.
    func tabButton(_ name: String) -> XCUIElement {
        let id = "tab-\(name == "Atlas" ? "worlds" : name.lowercased())"
        let identified = buttons[id]
        if identified.exists { return identified }
        let titles = name == "Expedition" ? ["Inception", "Probe", "Expedition", "Traverse", "Voyage", "Odyssey"] : [name]
        let native = tabBars.buttons.matching(NSPredicate(format: "label IN %@", titles)).firstMatch
        return native.exists ? native : identified
    }

    /// Where the tab bar starts, or nil while it's hidden. Today rises above this, so measure a
    /// tab beside it.
    var hasVerticalTabRail: Bool {
        let first = tabButton("Atlas"), last = tabButton("Profile")
        return first.exists && last.exists && abs(first.frame.midX - last.frame.midX) < 8 &&
            abs(first.frame.midY - last.frame.midY) > 40
    }

    private var tabBarTop: CGFloat? {
        let side = tabButton("Atlas")
        // iPad compact windows can place the real native bar at the top.
        return side.exists && !hasVerticalTabRail && side.frame.midY > windows.firstMatch.frame.midY ? side.frame.minY : nil
    }

    /// Where a page's own content must end: at the tab bar, or at Today's Continue bar when that
    /// is on show above it.
    private func contentBottom(for element: XCUIElement) -> CGFloat? {
        let bar = buttons["today-continue"]
        guard bar.exists, bar.isHittable, element.identifier != bar.identifier else { return tabBarTop }
        if hasVerticalTabRail && (element.frame.maxX <= bar.frame.minX || element.frame.minX >= bar.frame.maxX) { return nil }
        return bar.frame.minY
    }

    @MainActor
    func openTab(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = tabButton(name)
        guard tab.waitForExistence(timeout: 10) else {
            XCTFail("tab \(name) not found in \(String(debugDescription.prefix(4000)))", file: file, line: line)
            return
        }
        tab.tap()
    }

    /// Goes back one page with the navigation bar's back button.
    @MainActor
    func goBack(file: StaticString = #filePath, line: UInt = #line) {
        let candidates = [buttons["BackButton"], navigationBars.buttons.element(boundBy: 0), buttons["Back"]]
        guard let back = candidates.first(where: { $0.waitForExistence(timeout: 3) && $0.isHittable }) else {
            XCTFail("no back button in \(String(debugDescription.prefix(4000)))", file: file, line: line)
            return
        }
        back.tap()
    }

    /// Opens a pack's sheet the way a player does: the Worlds tab, scroll down the list to the pack, tap it.
    @MainActor
    func openPack(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        openTab("Atlas", file: file, line: line)
        scrollToTop()
        let pack = buttons["pack-\(id)"]
        assertReachable(pack, "pack \(id)", file: file, line: line)
        pack.tap()
    }

    /// Opens the Archive the way a player does: Profile, then Archive.
    @MainActor
    func openArchive(file: StaticString = #filePath, line: UInt = #line) {
        openTab("Profile", file: file, line: line)
        let archive = buttons["profile-archive"]
        // A tab keeps its place, so Profile may still show a page opened earlier. Pressing the
        // current tab goes back to its first page.
        if !archive.waitForExistence(timeout: 5) { openTab("Profile", file: file, line: line) }
        XCTAssertTrue(archive.waitForExistence(timeout: 5), "Archive on Profile", file: file, line: line)
        archive.tap()
    }

    /// Opens the sky the way a player does: Profile, Day streak, then a reward's tile. Returns
    /// its canvas.
    @MainActor
    @discardableResult
    func openSky(on reward: String = "star", file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        openTab("Profile", file: file, line: line)
        let streak = buttons["profile-streak"]
        XCTAssertTrue(streak.waitForExistence(timeout: 10), "day streak tile", file: file, line: line)
        streak.tap()
        let entry = buttons["streak-\(reward)"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "\(reward) tile", file: file, line: line)
        entry.tap()
        let canvas = descendants(matching: .any)["sky-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "the sky", file: file, line: line)
        return canvas
    }

    /// Closes How to play if it opened by itself, as it does the first time a player meets a
    /// puzzle type. Call it once the board has loaded.
    @MainActor
    func dismissFirstRules(file: StaticString = #filePath, line: UInt = #line) {
        let gotIt = buttons["rules-got-it"]
        guard gotIt.waitForExistence(timeout: 3) else { return }
        // The accessibility element can exist while the sheet is still presenting.
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: gotIt)
        guard XCTWaiter.wait(for: [visible], timeout: 5) == .completed else {
            XCTFail("rules button is not reachable: \(gotIt.debugDescription)", file: file, line: line)
            return
        }
        XCTAssertTrue(gotIt.isHittable, "rules button is visible", file: file, line: line)
        gotIt.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: gotIt)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "rules closed", file: file, line: line)
    }

    /// Makes one move on an open number puzzle, which starts its clock.
    @MainActor
    func enterOneNumber(file: StaticString = #filePath, line: UInt = #line) {
        let cell = descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'number-grid-cell-' AND label CONTAINS ', empty'")).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 30), "an empty cell", file: file, line: line)
        // By its place on the board: an empty Sudoku cell draws nothing, and has reported no frame.
        let cells = descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'number-grid-cell-'"))
        let count = cells.count, size = Int(Double(count).squareRoot().rounded())
        guard size > 1, let index = Int(cell.identifier.dropFirst("number-grid-cell-".count)) else {
            XCTFail("no number board", file: file, line: line)
            return
        }
        let first = cells["number-grid-cell-0"].frame, last = cells["number-grid-cell-\(count - 1)"].frame
        let step = (last.midX - first.midX) / CGFloat(size - 1)
        coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: first.midX + step * CGFloat(index % size),
                                                                    dy: first.midY + step * CGFloat(index / size))).tap()
        buttons["number-pad-1"].tap()
    }

    /// Closes the open sheet with its close button and waits for it to go.
    @MainActor
    func closeSheet(file: StaticString = #filePath, line: UInt = #line) {
        let close = buttons["sheet-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "sheet has a close button", file: file, line: line)
        close.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        // A sheet at a partial height (the difficulty sheet sits at 72%) takes longer to animate away on the
        // iOS 26 simulator of a busy hosted Mac: there it took over 5 seconds, then closed. It must still close.
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 15), .completed, "sheet closed", file: file, line: line)
    }

    /// Asserts an element is fully on screen: visible, and not under the tab bar.
    @MainActor
    /// Scrolls down (never up) until `element` sits fully on screen above the tab bar, then checks it
    /// as `assertOnScreen` does. Lists that grow with the puzzle types scroll; walk them top to bottom.
    func assertReachable(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        // Lazy grids only create a tile once it scrolls near the screen, so scroll before waiting.
        let top = element.exists ? contentBottom(for: element) : tabBarTop
        // Worlds lists every pack, so its last one is twenty-odd slow swipes away.
        for _ in 0..<40 {
            if element.exists && element.isHittable && element.frame.maxY <= (top ?? .infinity) + 1 { break }
            swipeUp(velocity: .slow)
        }
        assertOnScreen(element, what, file: file, line: line)
    }

    /// Back to the top of a scrolled tab.
    func scrollToTop() {
        for _ in 0..<4 { swipeDown(velocity: .fast) }
    }

    func assertOnScreen(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(what) exists", file: file, line: line)
        XCTAssertTrue(element.isHittable, "\(what) is on screen", file: file, line: line)
        if hasVerticalTabRail && !element.identifier.hasPrefix("tab-") {
            let rail = tabButton("Atlas").frame
            let window = windows.firstMatch.frame
            if rail.midX < window.midX {
                XCTAssertGreaterThanOrEqual(element.frame.minX + 1, rail.maxX, "\(what) clears leading rail", file: file, line: line)
            } else {
                XCTAssertLessThanOrEqual(element.frame.maxX, rail.minX + 1, "\(what) clears trailing rail", file: file, line: line)
            }
        }
        let top = contentBottom(for: element)
        if let top {
            XCTAssertLessThanOrEqual(element.frame.maxY, top + 1,
                                     "\(what) ends above the bars at the bottom (\(element.frame) vs \(top))", file: file, line: line)
        }
    }
}

extension XCTestCase {
    @MainActor
    func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

extension XCUIElement {
    /// Flips a Settings toggle. On iOS 26 a tap at the middle of a Form toggle's row lands on its label
    /// and leaves the switch as it was, so press the switch itself when the row exposes it.
    func flip() {
        let knob = switches.firstMatch
        (knob.exists ? knob : self).tap()
    }
}
