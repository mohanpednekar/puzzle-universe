import Foundation
import PuzzleCore
import XCTest
@testable import PuzzleUniverse

final class CanonicalSoloReductionTests: XCTestCase {
    let date = DayKey(year: 2027, month: 1, day: 4).date()

    private func snapshot(photons: Int = 10) throws -> Data {
        var save = SaveData()
        save.playerSeed = 42
        save.tokens = TokenBank(stored: photons, since: date)
        return try JSONEncoder().encode(save)
    }

    @MainActor
    func testActualAttemptDebitRestartAndSolveWorkInOneDetachedCandidate() throws {
        let initial = try snapshot()
        let attempt = UUID()
        let start = try ProgressStore.reduceCanonicalSolo(snapshot: initial,
            command: .start(.new(.sudoku, .beginner), seed: 42), operationID: attempt, trustedDate: date)
        let id = start.session.puzzle.id
        XCTAssertEqual(start.photonCost, 1)
        XCTAssertEqual(start.eventIDs, ["attempt:\(attempt.uuidString)", "debit:\(attempt.uuidString)"])
        let before = try JSONDecoder().decode(SaveData.self, from: initial)
        XCTAssertEqual(before.tokens?.stored, 10)
        let admitted = try JSONDecoder().decode(SaveData.self, from: start.snapshot)
        XCTAssertEqual(admitted.tokens?.stored, 9)
        XCTAssertEqual(admitted.canonicalAttemptIDs?[id], attempt)
        XCTAssertEqual(admitted.inProgress[id], start.session)
        XCTAssertEqual(admitted.stats[.sudoku]?.started, 1)

        let retry = UUID()
        let restarted = try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot,
            command: .restart(id: id, expectedAttempt: attempt), operationID: retry, trustedDate: date)
        let paidAgain = try JSONDecoder().decode(SaveData.self, from: restarted.snapshot)
        XCTAssertEqual(paidAgain.tokens?.stored, 8)
        XCTAssertEqual(paidAgain.canonicalAttemptIDs?[id], retry)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: restarted.snapshot,
            command: .restart(id: id, expectedAttempt: attempt), operationID: UUID(), trustedDate: date))

        var state = restarted
        let puzzle = start.session.puzzle
        for cell in puzzle.givens.indices where puzzle.givens[cell] == nil {
            state = try ProgressStore.reduceCanonicalSolo(snapshot: state.snapshot,
                command: .board(id: id, expectedAttempt: retry, action: .set(cell: cell, value: puzzle.solution[cell])),
                operationID: UUID(), trustedDate: date, activeElapsed: 1)
            if state.session.completed { break }
        }
        XCTAssertTrue(state.session.completed)
        XCTAssertTrue(state.eventIDs.contains("solve:\(retry.uuidString)"))
        let solved = try JSONDecoder().decode(SaveData.self, from: state.snapshot)
        XCTAssertEqual(solved.stats[.sudoku]?.solved, 1)
        XCTAssertEqual(solved.tokens?.stored, 8)
        XCTAssertNil(solved.inProgress[id])
        XCTAssertNil(solved.canonicalAttemptIDs?[id])
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: state.snapshot,
            command: .board(id: id, expectedAttempt: retry, action: .undo), operationID: UUID(), trustedDate: date))
    }

    @MainActor
    func testMazeFirstStrokeRequiresBoundedMonotonicEvidenceAndRecordsElapsed() throws {
        let attempt = UUID()
        let start = try ProgressStore.reduceCanonicalSolo(snapshot: snapshot(),
            command: .start(.new(.maze, .beginner), seed: 42), operationID: attempt, trustedDate: date)
        let puzzle = start.session.puzzle
        let command = CanonicalSoloCommand.board(id: puzzle.id, expectedAttempt: attempt,
            action: .mazeDraw(cells: MazePath.solution(in: puzzle)))
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot, command: command,
            operationID: UUID(), trustedDate: date))
        for duration in [0.0, 15.01] {
            XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot, command: command,
                operationID: UUID(), trustedDate: date, activeElapsed: duration, firstMazeStroke: true))
        }
        let solved = try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot, command: command,
            operationID: UUID(), trustedDate: date, activeElapsed: 4.25, firstMazeStroke: true)
        XCTAssertTrue(solved.session.completed)
        XCTAssertEqual(solved.session.elapsed, 4.25)
        XCTAssertTrue(solved.eventIDs.contains("solve:\(attempt.uuidString)"))
        let original = try JSONDecoder().decode(SaveData.self, from: start.snapshot)
        XCTAssertEqual(original.inProgress[puzzle.id]?.elapsed, 0)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: solved.snapshot, command: command,
            operationID: UUID(), trustedDate: date, activeElapsed: 4.25, firstMazeStroke: true))
    }

    @MainActor
    func testMazeFirstHintAndCheckKeepOrdinaryPaidRules() throws {
        let attempt = UUID()
        let start = try ProgressStore.reduceCanonicalSolo(snapshot: snapshot(),
            command: .start(.new(.maze, .beginner), seed: 42), operationID: attempt, trustedDate: date)
        let puzzle = start.session.puzzle
        for action in [CanonicalBoardAction.hint, .check] {
            let result = try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot,
                command: .board(id: puzzle.id, expectedAttempt: attempt, action: action),
                operationID: UUID(), trustedDate: date)
            XCTAssertEqual(result.photonCost, 1)
            XCTAssertEqual(result.session.mazeEdges, [])
            XCTAssertEqual(result.session.elapsed, 0)
            XCTAssertEqual(action == .hint ? result.session.hintsUsed : result.session.checksUsed, 1)
        }
    }

    @MainActor
    func testHintDeepeningRequiresOneAcknowledgedPaidLookAndCannotRepeat() throws {
        let id = UUID()
        let start = try ProgressStore.reduceCanonicalSolo(snapshot: snapshot(photons: 2),
            command: .start(.new(.sudoku, .beginner), seed: 42), operationID: id, trustedDate: date)
        let puzzle = start.session.puzzle
        let deepen = CanonicalSoloCommand.board(id: puzzle.id, expectedAttempt: id, action: .deepenHint)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot,
            command: deepen, operationID: UUID(), trustedDate: date))
        let look = try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot,
            command: .board(id: puzzle.id, expectedAttempt: id, action: .hint), operationID: UUID(), trustedDate: date)
        XCTAssertEqual(look.photonCost, 1)
        let expanded = try ProgressStore.reduceCanonicalSolo(snapshot: look.snapshot,
            command: deepen, operationID: UUID(), trustedDate: date)
        XCTAssertEqual(expanded.photonCost, 0)
        XCTAssertEqual(expanded.session.hintsUsed, 2)
        XCTAssertEqual(expanded.session.hintsOpened, 1)
        let saved = try JSONDecoder().decode(SaveData.self, from: expanded.snapshot)
        XCTAssertEqual(saved.tokens?.stored, 0)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: expanded.snapshot,
            command: deepen, operationID: UUID(), trustedDate: date))
        let cell = try XCTUnwrap(puzzle.givens.firstIndex(where: { $0 == nil }))
        let changed = try ProgressStore.reduceCanonicalSolo(snapshot: look.snapshot,
            command: .board(id: puzzle.id, expectedAttempt: id, action: .set(cell: cell, value: puzzle.solution[cell])),
            operationID: UUID(), trustedDate: date)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: changed.snapshot,
            command: deepen, operationID: UUID(), trustedDate: date))
    }

    @MainActor
    func testEarnedVoucherAndWorldKeyAreConsumedOnlyWithAdmittedAttempt() throws {
        let today = DayKey(year: 2027, month: 1, day: 10)
        let instant = CanonicalCalendar.globalLeague.boundary(of: today)
        var save = SaveData()
        save.playerSeed = 42
        save.canonicalTimeZoneID = "Etc/UTC"
        save.tokens = TokenBank(stored: 0, since: instant)
        for offset in -6...0 {
            let day = today.offset(by: offset)
            save.dailyCompleted[ProgressStore.dailyKey(day, tier: .beginner)] =
                Set(DailyChallenge.kinds(on: day, tier: .beginner, player: 42))
        }
        save.stats[.sudoku] = KindStats(started: 1, solved: 1, byDifficulty: [.medium: DifficultyStats(solved: 1)])
        let world = try XCTUnwrap(PackCatalog.bundled.packs.first?.levels.first)
        if let index = Difficulty.allCases.firstIndex(of: world.difficulty), index > 0 {
            let previous = Difficulty.allCases[index - 1]
            var stats = save.stats[world.kind] ?? KindStats(started: 1, solved: 1)
            stats.byDifficulty = (stats.byDifficulty ?? [:]).merging([previous: DifficultyStats(solved: 1)]) { prior, _ in prior }
            save.stats[world.kind] = stats
        }
        let bytes = try JSONEncoder().encode(save)
        let voucher = try ProgressStore.reduceCanonicalSolo(snapshot: bytes,
            command: .start(.new(.sudoku, .hard), seed: 42, payment: .streakAttempt),
            operationID: UUID(), trustedDate: instant)
        XCTAssertEqual(voucher.photonCost, 0)
        XCTAssertTrue(voucher.eventIDs.contains { $0.hasPrefix("streak-attempt:") })
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: voucher.snapshot,
            command: .start(.new(.sudoku, .hard), seed: 43, payment: .streakAttempt),
            operationID: UUID(), trustedDate: instant))
        let key = try ProgressStore.reduceCanonicalSolo(snapshot: voucher.snapshot,
            command: .start(.pack(world.ref), seed: 42, payment: .streakKey),
            operationID: UUID(), trustedDate: instant)
        XCTAssertEqual(key.photonCost, 0)
        let admitted = try JSONDecoder().decode(SaveData.self, from: key.snapshot)
        XCTAssertEqual(admitted.tokens?.stored, 0)
        XCTAssertTrue(admitted.keyedLevels?.contains(world.ref) == true)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: key.snapshot,
            command: .start(.new(.sudoku, .beginner), seed: 42, payment: .streakKey),
            operationID: UUID(), trustedDate: instant))
    }

    @MainActor
    func testInvalidOrUnaffordableActionNeverDebitsOriginal() throws {
        let empty = try snapshot(photons: 0)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: empty,
            command: .start(.new(.sudoku, .beginner), seed: 42), operationID: UUID(), trustedDate: date))
        let data = try snapshot(photons: 1)
        let attempt = UUID()
        let start = try ProgressStore.reduceCanonicalSolo(snapshot: data,
            command: .start(.new(.sudoku, .beginner), seed: 42), operationID: attempt, trustedDate: date)
        let id = start.session.puzzle.id
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot,
            command: .board(id: id, expectedAttempt: attempt, action: .check), operationID: UUID(), trustedDate: date))
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot,
            command: .board(id: id, expectedAttempt: attempt, action: .set(cell: -1, value: 1)), operationID: UUID(), trustedDate: date))
        let still = try JSONDecoder().decode(SaveData.self, from: start.snapshot)
        XCTAssertEqual(still.tokens?.stored, 0)
        XCTAssertEqual(still.inProgress[id]?.checksUsed, 0)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: start.snapshot,
            command: .restart(id: id, expectedAttempt: attempt), operationID: UUID(), trustedDate: date.addingTimeInterval(-1)))
    }
}
