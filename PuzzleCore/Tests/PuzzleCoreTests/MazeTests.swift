import XCTest
@testable import PuzzleCore

final class MazeTests: XCTestCase {
    func testGeneratedMazesArePerfectWithOneRoute() {
        for difficulty in Difficulty.allCases {
            for seed in UInt64(0)...20 {
                let p = PuzzleGenerator.generateUnchecked(kind: .maze, difficulty: difficulty, seed: seed)
                guard let layout = p.layout else {
                    XCTFail("\(difficulty) \(seed) has no layout")
                    continue
                }
                XCTAssertEqual(p.size, Maze.size(for: difficulty))
                XCTAssertTrue(Maze.isWellFormed(n: p.size, layout: layout), "\(difficulty) \(seed)")
                XCTAssertEqual(Maze.countRoutes(n: p.size, layout: layout), 1)
                XCTAssertTrue(PuzzleValidator.validate(p).isValid, "\(difficulty) \(seed)")
                // The entrance and exit are the only givens, and both lie on the path.
                let givens = (0..<p.cellCount).filter { p.givens[$0] != nil }
                XCTAssertEqual(Set(givens), Set(Maze.openings(n: p.size, layout: layout)))
                XCTAssertTrue(givens.allSatisfy { p.solution[$0] == 1 })
            }
        }
    }

    func testValidatorRejectsLoopsAndSealedExits() throws {
        let p = PuzzleGenerator.generate(kind: .maze, difficulty: .easy, seed: 4)
        var layout = try XCTUnwrap(p.layout)
        let n = p.size
        // Knock out one internal wall that is still standing: that makes a loop.
        let cell = try XCTUnwrap((0..<(n * (n - 1))).first { layout[$0] & Maze.south == 0 })
        layout[cell] |= Maze.south
        layout[cell + n] |= Maze.north
        XCTAssertEqual(Maze.countRoutes(n: n, layout: layout), 2)
        let looped = Puzzle(kind: .maze, difficulty: .easy, seed: 4, size: n, givens: p.givens,
                            solution: p.solution, layout: layout)
        XCTAssertFalse(PuzzleValidator.validate(looped).isValid)

        // A one-sided wall is malformed.
        var broken = try XCTUnwrap(p.layout)
        let open = try XCTUnwrap((0..<(n * n)).first { $0 % n < n - 1 && broken[$0] & Maze.east != 0 })
        broken[open + 1] &= ~Maze.west
        XCTAssertFalse(Maze.isWellFormed(n: n, layout: broken))
        XCTAssertEqual(Maze.countRoutes(n: n, layout: broken), 0)
    }

    func testBranchesAreConflictsAndTheRouteSolves() throws {
        let p = PuzzleGenerator.generate(kind: .maze, difficulty: .medium, seed: 9)
        let layout = try XCTUnwrap(p.layout)
        var s = GameSession(puzzle: p)
        let path = MazePath.solution(in: p)
        XCTAssertTrue(s.drawMaze(path))
        XCTAssertTrue(s.completed)
        XCTAssertTrue(s.conflicts.isEmpty)
        XCTAssertTrue(s.completedGroups.isEmpty)

        var t = GameSession(puzzle: p)
        let junction = try XCTUnwrap(path.first { cell in
            Maze.neighbors(cell, n: p.size, layout: layout).contains { p.solution[$0] == 0 }
        })
        let side = try XCTUnwrap(Maze.neighbors(junction, n: p.size, layout: layout).first { p.solution[$0] == 0 })
        XCTAssertTrue(t.drawMaze([junction, side]))
        XCTAssertTrue(t.drawMaze(path))
        XCTAssertTrue(t.conflicts.contains(junction))
        XCTAssertFalse(t.completed)
        let before = t
        let hint = try XCTUnwrap(t.nextHint)
        XCTAssertEqual(hint.step, .mistake)
        XCTAssertEqual(hint.focus, [side])
        XCTAssertEqual(t, before)
        XCTAssertTrue(t.removeMaze(MazeEdge(junction, side)))
        XCTAssertTrue(t.completed)
    }

    func testLiteralEdgesNoOpsAndGroupedUndo() throws {
        // Generated junction fixture (no authored boards): two arms must remain disconnected
        // until the player actually traverses the passage between them.
        let p = PuzzleGenerator.generate(kind: .maze, difficulty: .medium, seed: 9)
        let layout = try XCTUnwrap(p.layout)
        let j = try XCTUnwrap(layout.indices.first { MazePath.neighbors(of: $0, in: p).count >= 3 && !p.givens.indices.filter { p.givens[$0] != nil }.contains($0) })
        let arms = MazePath.neighbors(of: j, in: p)
        let a = arms[0], b = arms[1], c = arms[2]
        let start = GameSession(puzzle: p)
        XCTAssertFalse(ClockStart.isRunning(start))
        XCTAssertThrowsError(try CanonicalBoardAction.paint(cells: [j,a], value: 1).replay(on: start))
        XCTAssertThrowsError(try CanonicalBoardAction.set(cell: j, value: 1).replay(on: start))
        XCTAssertThrowsError(try CanonicalBoardAction.mazeRemove(MazeEdge(j,a)).replay(on: start))
        var s = try CanonicalBoardAction.mazeDraw(cells: [a,j,b]).replay(on: start)
        XCTAssertEqual(s.mazeEdges, [MazeEdge(a,j),MazeEdge(j,b)])
        let before = s
        XCTAssertFalse(s.drawMaze([b,j,a]))
        XCTAssertEqual(s, before)
        XCTAssertFalse(s.removeMaze(MazeEdge(j,c)))
        XCTAssertEqual(s, before)
        XCTAssertTrue(s.drawMaze([a,j,c]))
        XCTAssertEqual(s.mazeEdges.count, 3)
        // Removing the latest actual edge is free; then undoing that removal adds it
        // back at no charge. Undo the one-edge swipe then the two-edge swipe.
        XCTAssertTrue(s.removeMaze(MazeEdge(j,c)))
        XCTAssertEqual(s.undoPenaltySeconds, 0)
        XCTAssertEqual(s.mazeRemovals, 1)
        XCTAssertEqual(s.nextUndoPenaltySeconds, 0)
        XCTAssertNotNil(s.undo())
        XCTAssertEqual(s.mazeRemovals, 1)
        XCTAssertEqual(s.nextUndoPenaltySeconds, 1)
        XCTAssertNotNil(s.undo())
        XCTAssertEqual(s.undoPenaltySeconds, 1)
        XCTAssertEqual(s.nextUndoPenaltySeconds, 5)
        XCTAssertNotNil(s.undo())
        XCTAssertEqual(s.undoPenaltySeconds, 6)
        XCTAssertEqual(s.mazeRemovals, 4)
        XCTAssertEqual(s.mazeEdges, [])
        XCTAssertTrue(s.hasValidMazeState)
        let restored = try JSONDecoder().decode(GameSession.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(restored, s)
        XCTAssertEqual(restored.nextMazeRemovalPenaltySeconds, 4)
    }

    func testRemovalScheduleOncePerGameAndUntimedException() throws {
        let p = PuzzleGenerator.generate(kind: .maze, difficulty: .medium, seed: 9)
        let j = try XCTUnwrap(p.givens.indices.first { MazePath.neighbors(of: $0, in: p).count >= 3 })
        let arms = MazePath.neighbors(of: j, in: p)
        for untimed in [false, true] {
            let ref = untimed ? PackLevelRef(packID: Expedition.packID(for: .maze), index: 0) : nil
            var s = GameSession(puzzle: p, packLevel: ref)
            XCTAssertTrue(s.drawMaze([j,arms[2]]))
            XCTAssertTrue(s.drawMaze([arms[0],j,arms[1]]))
            XCTAssertTrue(s.removeMaze(MazeEdge(j,arms[2])))
            XCTAssertEqual(s.undoPenaltySeconds, 0)
            XCTAssertNotNil(s.undo(), "restoring a removed edge is not another removal")
            XCTAssertEqual(s.nextUndoPenaltySeconds, untimed ? 0 : 3)
            XCTAssertNotNil(s.undo(), "one grouped Undo removes two edges")
            XCTAssertEqual(s.mazeRemovals, 3)
            XCTAssertEqual(s.undoPenaltySeconds, untimed ? 0 : 3)
            XCTAssertEqual(s.mazeEdges, [MazeEdge(j,arms[2])])
        }
    }

    func testCorruptExplicitHistoryNeverPartiallyUndoesOrMutates() throws {
        let p = Maze.generate(difficulty: .medium, seed: 9)
        let path = MazePath.solution(in: p)
        var session = GameSession(puzzle: p)
        XCTAssertTrue(session.drawMaze(Array(path.prefix(3))))
        let encoded = try JSONEncoder().encode(session)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let moves = try XCTUnwrap(raw["history"] as? [[String: Any]])
        XCTAssertEqual(moves.count, 2)
        for variant in 0..<4 {
            var changed = raw
            var history = moves
            switch variant {
            case 0:
                // A legacy record sharing the newest explicit group used to be
                // removed after a valid edge had already been popped.
                history[0].removeValue(forKey: "mazeEdge")
                history[0].removeValue(forKey: "mazeWasDrawn")
            case 1: history[0] = history[1] // duplicate edge in one group
            case 2: history[0]["mazeWasDrawn"] = true // impossible polarity
            default: changed["pendingMazeEdges"] = [moves[0]["mazeEdge"]!, moves[0]["mazeEdge"]!]
            }
            changed["history"] = history
            var corrupt = try JSONDecoder().decode(GameSession.self, from: JSONSerialization.data(withJSONObject: changed))
            let before = corrupt
            XCTAssertFalse(corrupt.hasValidMazeState)
            XCTAssertNil(corrupt.undo())
            XCTAssertFalse(corrupt.drawMaze(Array(path.prefix(4))))
            XCTAssertEqual(corrupt, before)
            XCTAssertThrowsError(try CanonicalBoardAction.undo.replay(on: corrupt))
        }
    }

    func testLargeRemovalAccountingUsesBoundedWideArithmetic() throws {
        let p = Maze.generate(difficulty: .expert, seed: 1)
        let route = MazePath.solution(in: p)
        var session = GameSession(puzzle: p)
        XCTAssertTrue(session.drawMaze(Array(route.prefix(25))))
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
        raw["mazeRemovalCount"] = 999_000
        session = try JSONDecoder().decode(GameSession.self, from: JSONSerialization.data(withJSONObject: raw))
        XCTAssertTrue(session.hasValidMazeState)
        XCTAssertEqual(session.nextUndoPenaltySeconds, 24 * 999_000 + 24 * 23 / 2)
        XCTAssertNotNil(session.undo())
        XCTAssertEqual(session.mazeRemovals, 999_024)
        XCTAssertTrue(session.hasValidMazeState)
    }

    func testFrozenReferenceMatchesPreEdgeCalibration() {
        // Independently calculated from the previous source's SplitMix64 maze generator
        // and its marked-cell Hints/LeagueScoring decision loop. Do not rebaseline
        // historical ranking references when changing input mechanics.
        let fixtures: [(Difficulty, UInt64, Int)] = [
            (.beginner,1,149), (.beginner,9,149), (.beginner,42,148),
            (.easy,1,148), (.easy,9,149), (.easy,42,149),
            (.medium,1,150), (.medium,9,150), (.medium,42,150),
            (.hard,1,150), (.hard,9,150), (.hard,42,150),
            (.expert,1,150), (.expert,9,150), (.expert,42,150)
        ]
        for (difficulty, seed, percent) in fixtures {
            let puzzle = Maze.generate(difficulty: difficulty, seed: seed)
            XCTAssertEqual(MazePath.frozenReferencePercent(in: puzzle), percent, "\(difficulty) seed \(seed)")
            XCTAssertEqual(LeagueScoring.reference(for: puzzle),
                           .init(milliseconds: Int(Achievements.typicalSeconds(for: puzzle)*1000)*percent/100))
        }
    }

    func testCheckRemovesWrongEdgesOnlyWithExactCost() throws {
        let p = PuzzleGenerator.generate(kind: .maze, difficulty: .medium, seed: 9)
        let route = MazePath.solution(in: p)
        let j = try XCTUnwrap(route.first { i in MazePath.neighbors(of: i, in: p).contains { p.solution[$0] == 0 } })
        let side = try XCTUnwrap(MazePath.neighbors(of: j, in: p).first { p.solution[$0] == 0 })
        let second = MazePath.neighbors(of: side, in: p).first { $0 != j }
        var s = GameSession(puzzle: p)
        XCTAssertTrue(s.drawMaze([j, side]))
        XCTAssertTrue(s.removeMaze(MazeEdge(j,side))) // the one free removal
        XCTAssertTrue(s.drawMaze([j,side] + (second.map { [$0] } ?? [])))
        let wrongCount = second == nil ? 1 : 2
        let before = s.mazeEdges
        let check = try XCTUnwrap(s.check())
        XCTAssertEqual(check.count, wrongCount)
        XCTAssertEqual(check.seconds, wrongCount == 1 ? 1 : 3)
        XCTAssertEqual(s.mazeEdges, before)
        XCTAssertEqual(s.takeBackMistakes(), wrongCount)
        XCTAssertEqual(s.mazeEdges, [])
        XCTAssertEqual(s.undoPenaltySeconds, Double(check.seconds))
    }

    func testPhysicalTraceStopsAtWallsAndCorners() throws {
        let p = PuzzleGenerator.generate(kind: .maze, difficulty: .beginner, seed: 42)
        let n = p.size
        func point(_ cell: Int) -> MazePoint { MazePoint(x: Double(cell % n) + 0.5, y: Double(cell / n) + 0.5) }
        let path = MazePath.solution(in: p)
        XCTAssertEqual(MazePath.trace(path.map(point), in: p), path)
        let blocked = try XCTUnwrap((0..<p.cellCount).first { $0 % n < n - 1 && !MazePath.isOpen(MazeEdge($0,$0+1), in: p) })
        XCTAssertEqual(MazePath.trace([point(blocked),point(blocked+1)], in:p), [blocked])
        XCTAssertEqual(MazePath.trace([point(0),point(n+1)], in:p), [0])
        var s = GameSession(puzzle:p)
        XCTAssertFalse(s.drawMaze([blocked,blocked+1]))
        XCTAssertFalse(s.drawMaze([0,n+1]))
        XCTAssertEqual(s, GameSession(puzzle:p))
        // A complete drag from entrance to exit is legal; entrance icon stays given.
        XCTAssertTrue(s.drawMaze(path))
        XCTAssertTrue(s.completed)
    }
}
