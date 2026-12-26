import XCTest
@testable import PuzzleUniverse

final class LeagueOrbitPresentationTests: XCTestCase {
    @MainActor
    func testOpenRetryTakesVisualPriorityOverPreviousSolveAndFinalDebit() {
        let active = LeagueOrbitSlotAppearance(active: true, solved: true, released: true, exhausted: true)
        XCTAssertTrue(active.isLit)
        XCTAssertFalse(active.isSuccess)
        XCTAssertEqual(active.badgeSymbol, "timer.circle.fill")
        XCTAssertEqual(active.label, "Open attempt, prior solve recorded")

        let finalFirstTry = LeagueOrbitSlotAppearance(active: true, solved: false, released: true, exhausted: true)
        XCTAssertTrue(finalFirstTry.isLit)
        XCTAssertEqual(finalFirstTry.badgeSymbol, "timer.circle.fill")

        let completed = LeagueOrbitSlotAppearance(active: false, solved: true, released: true, exhausted: true)
        XCTAssertTrue(completed.isSuccess)
        XCTAssertEqual(completed.badgeSymbol, "checkmark.circle.fill")
        XCTAssertEqual(completed.label, "Solved, no attempts remaining")

        let exhausted = LeagueOrbitSlotAppearance(active: false, solved: false, released: true, exhausted: true)
        XCTAssertFalse(exhausted.isLit)
        XCTAssertEqual(exhausted.badgeSymbol, "minus.circle.fill")
        let locked = LeagueOrbitSlotAppearance(active: false, solved: false, released: false, exhausted: true)
        XCTAssertFalse(locked.isLit)
        XCTAssertEqual(locked.badgeSymbol, "lock.circle.fill")
    }
}
