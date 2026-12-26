import XCTest
@testable import PuzzleCore

/// Hints point at the easiest next step and name its rule, but never fill a cell or make a move.
final class HintTests: XCTestCase {
    /// A player who only ever fills the cell a hint points at finishes every kind of cell puzzle,
    /// and no hint changes the board.
    func testFollowingHintsFinishesEveryCellPuzzle() throws {
        var puzzles: [Puzzle] = []
        for kind in [PuzzleKind.sudoku, .latinSquare, .futoshiki, .magicSquare, .takuzu, .nonogram, .shapeFit] {
            for difficulty in [Difficulty.easy, .hard] {
                for seed in UInt64(1)...2 {
                    puzzles.append(PuzzleGenerator.generate(kind: kind, difficulty: difficulty, seed: seed))
                }
            }
        }
        puzzles.append(PuzzleGenerator.generate(kind: .magicSquare, difficulty: .hard, seed: 3, size: 5))

        for p in puzzles {
            var s = GameSession(puzzle: p)
            var steps = 0
            while !s.completed {
                let before = s.entries
                let hint = try XCTUnwrap(s.nextHint, "\(p.id) has no hint after \(steps) steps")
                XCTAssertEqual(s.entries, before, "\(p.id): a hint changed the board")
                XCTAssertNotEqual(hint.step, .mistake, "\(p.id)")
                XCTAssertFalse(hint.area.isEmpty, "\(p.id) \(hint.step)")
                XCTAssertFalse(hint.look.isEmpty)
                XCTAssertFalse(hint.rule.isEmpty)
                XCTAssertNotEqual(hint.look, hint.rule)
                let cell = try XCTUnwrap(hint.focus.first { s.entries[$0] == nil && !s.isGiven($0) },
                                         "\(p.id): \(hint.step) points at no open cell")
                XCTAssertTrue(s.set(cell, to: p.solution[cell]))
                steps += 1
                guard steps <= p.cellCount else { return XCTFail("\(p.id) never finished") }
            }
        }
    }

    func testTheEasiestStepComesFirst() throws {
        // A Latin square with one gap left in its first row: that gap is the hint.
        let solution = [1, 2, 3, 2, 3, 1, 3, 1, 2]
        var givens: [Int?] = Array(repeating: nil, count: 9)
        givens[0] = 1
        givens[1] = 2
        let p = Puzzle(kind: .latinSquare, difficulty: .easy, seed: 0, size: 3, givens: givens, solution: solution)
        let hint = try XCTUnwrap(GameSession(puzzle: p).nextHint)
        XCTAssertEqual(hint.step, .lastCell)
        XCTAssertEqual(hint.area, [0, 1, 2])
        XCTAssertEqual(hint.focus, [2])
        XCTAssertEqual(hint.look, "Look at row 1.")
        XCTAssertFalse(hint.rule.contains("3"), "the rule names no value")
        XCTAssertEqual(hint.cells(at: .look), hint.area)
        XCTAssertEqual(hint.cells(at: .rule), hint.focus)
        XCTAssertEqual(hint.text(at: .rule), hint.rule)
    }

    func testABinaryPairDecidesItsNeighbour() throws {
        let p = PuzzleGenerator.generate(kind: .takuzu, difficulty: .easy, seed: 4)
        let n = p.size
        // Keep only two matching neighbours in a row, so the pair is the one thing to go on.
        var found: Int?
        for c in 0..<(n * n) where c % n < n - 1 {
            if p.solution[c] == p.solution[c + 1] {
                found = c
                break
            }
        }
        let pair = try XCTUnwrap(found)
        var givens: [Int?] = Array(repeating: nil, count: n * n)
        givens[pair] = p.solution[pair]
        givens[pair + 1] = p.solution[pair + 1]
        let blank = Puzzle(kind: .takuzu, difficulty: .easy, seed: 0, size: n,
                           givens: givens, solution: p.solution)
        let s = GameSession(puzzle: blank)
        let hint = try XCTUnwrap(s.nextHint)
        XCTAssertEqual(hint.step, .noThreeInARow)
        XCTAssertEqual(hint.focus.count, 1)
        XCTAssertTrue(hint.focus.allSatisfy { s.entries[$0] == nil })
        XCTAssertNotEqual(p.solution[hint.focus[0]], p.solution[pair], "the hinted cell takes the other symbol")
    }

    func testAWrongEntryIsPointedOutNotFixed() throws {
        let p = PuzzleGenerator.generate(kind: .sudoku, difficulty: .easy, seed: 3)
        var s = GameSession(puzzle: p)
        let cell = try XCTUnwrap((0..<81).first { !s.isGiven($0) })
        let wrong = p.solution[cell] % 9 + 1
        s.set(cell, to: wrong)
        let hint = try XCTUnwrap(s.nextHint)
        XCTAssertEqual(hint.step, .mistake)
        XCTAssertEqual(hint.focus, [cell])
        XCTAssertTrue(hint.area.contains(cell))
        XCTAssertEqual(s.entries[cell], wrong, "the hint leaves the fix to the player")
    }

    func testHintsCountStartTheClockAndStopOnceSolved() {
        let p = PuzzleGenerator.generate(kind: .latinSquare, difficulty: .easy, seed: 5)
        var s = GameSession(puzzle: p)
        XCTAssertFalse(ClockStart.isRunning(s))
        s.recordHint()
        s.recordHint()
        XCTAssertEqual(s.hintsUsed, 2)
        XCTAssertTrue(ClockStart.isRunning(s), "opening a hint is a move for the clock")

        for c in 0..<p.cellCount where !s.isGiven(c) { s.set(c, to: p.solution[c]) }
        XCTAssertTrue(s.completed)
        XCTAssertNil(s.nextHint)
        s.recordHint()
        XCTAssertEqual(s.hintsUsed, 2, "a solved board takes no more hints")
    }

    func testCompetitiveRoundsHaveNoHints() {
        XCTAssertTrue(ClockStart.solo.allowsHints)
        XCTAssertFalse(ClockStart.solo.isCompetitive)
        XCTAssertFalse(ClockStart.multiplayer.allowsHints)
        XCTAssertTrue(ClockStart.multiplayer.isCompetitive)
        XCTAssertFalse(ClockStart.countdown(seconds: 3).allowsHints)
    }

    func testMazeHintsPointAtDeadEndsNeverAtThePath() throws {
        for seed in UInt64(1)...3 {
            let p = PuzzleGenerator.generate(kind: .maze, difficulty: .medium, seed: seed)
            let layout = try XCTUnwrap(p.layout)
            let openings = Maze.openings(n: p.size, layout: layout)
            let entrance = try XCTUnwrap(openings.first { $0 % p.size == 0 })
            let exit = try XCTUnwrap(openings.first { $0 != entrance })
            let route = try XCTUnwrap(Maze.route(from: entrance, to: exit, n: p.size, layout: layout))
            var s = GameSession(puzzle: p)
            var sawDeadEnd = false
            while !s.completed {
                let hint = try XCTUnwrap(s.nextHint)
                XCTAssertTrue([Hint.Step.deadEnd, .followPath].contains(hint.step), "\(hint.step)")
                if hint.step == .deadEnd {
                    sawDeadEnd = true
                    XCTAssertTrue(hint.focus.allSatisfy { p.solution[$0] == 0 }, "a dead end is never on the way through")
                }
                let next = try XCTUnwrap(route.indices.dropFirst().first { !s.mazeEdges.contains(MazeEdge(route[$0-1], route[$0])) })
                XCTAssertTrue(s.drawMaze([route[next-1], route[next]]))
            }
            XCTAssertTrue(sawDeadEnd)
        }
    }

    func testMoveHintsPointWithoutMoving() throws {
        let p = PuzzleGenerator.generate(kind: .pegSolitaire, difficulty: .easy, seed: 2)
        var s = GameSession(puzzle: p)
        let hint = try XCTUnwrap(s.nextHint)
        XCTAssertEqual(hint.step, .clearPeg)
        XCTAssertEqual(s.movesMade, 0)
        XCTAssertEqual(s.entries[hint.focus[0]], 1, "the hint points at a peg to take")

        // Make losing jumps until the board can't be finished: the hint says to step back.
        while s.canStillFinish, !s.completed, let move = s.legalMoves.first(where: { m in
            guard let after = MoveRules.result(of: m, in: p, entries: s.entries) else { return false }
            return PegSolitaire.solve(p, entries: after) == nil
        }) {
            s.make(move)
        }
        if !s.canStillFinish {
            let stuck = try XCTUnwrap(s.nextHint)
            XCTAssertEqual(stuck.step, .cannotFinish)
            XCTAssertTrue(stuck.rule.contains("Undo"))
            XCTAssertTrue(stuck.focus.isEmpty)
        }

        let sowing = PuzzleGenerator.generate(kind: .sowing, difficulty: .medium, seed: 3)
        let t = GameSession(puzzle: sowing)
        let sowHint = try XCTUnwrap(t.nextHint)
        let move = try XCTUnwrap(MoveRules.nextMove(in: sowing, entries: t.entries, movesMade: 0))
        XCTAssertEqual(sowHint.step, .sowing)
        XCTAssertTrue(sowHint.focus.contains(move.from))
        XCTAssertTrue(sowHint.area.contains(move.from))
        let legal = Set(t.legalMoves.map(\.from))
        XCTAssertTrue(sowHint.focus.allSatisfy { legal.contains($0) })
        XCTAssertLessThanOrEqual(sowHint.focus.count, 2)
    }
}
