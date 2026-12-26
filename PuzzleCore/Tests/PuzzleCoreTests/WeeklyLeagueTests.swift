import XCTest
@testable import PuzzleCore

final class WeeklyLeagueTests: XCTestCase {
    func testReleaseInstantsRemainUTCWhenRenderedInLocalTimeZones() {
        let week = LeagueWeek(containing: DayKey(year: 2027, month: 3, day: 8))
        let slots = WeeklyLeaguePolicy.announced(week: week, league: .asteroid)
        let monday = CanonicalCalendar.globalLeague.boundary(of: week.monday)
        let closes = CanonicalCalendar.globalLeague.boundary(of: week.next.monday)
        XCTAssertEqual(closes.timeIntervalSince(monday), 7 * 86400)
        XCTAssertEqual(slots.map { $0.releaseInstant.timeIntervalSince(monday) }, [0, 86400, 172800, 259200, 345600])
        for (zone, day, hour, minute, closeHour) in [
            ("Etc/UTC", 8, 0, 0, 0), ("Asia/Kolkata", 8, 5, 30, 5),
            ("America/Los_Angeles", 7, 16, 0, 17), ("Europe/Berlin", 8, 1, 0, 1)
        ] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            let opening = calendar.dateComponents([.day, .hour, .minute], from: slots[0].releaseInstant)
            XCTAssertEqual(opening.day, day, zone)
            XCTAssertEqual(opening.hour, hour, zone)
            XCTAssertEqual(opening.minute, minute, zone)
            XCTAssertEqual(calendar.component(.hour, from: closes), closeHour, zone)
            XCTAssertEqual(WeeklyLeaguePolicy.utcDay(at: slots[0].releaseInstant.timeIntervalSince1970), week.monday)
        }
    }

    private let week = LeagueWeek(containing: DayKey(year: 2027, month: 1, day: 4))
    private func timestamp(_ day: Int, _ seconds: Int = 1) -> Double { Double(week.monday.dayNumber * 86_400 + day * 86_400 + seconds) }

    func testExactOwnerTiersAndWeights() {
        let totals = [500,600,750,850,1000,1100,1250,1350,1500,2000]
        for (index, league) in League.allCases.enumerated() {
            XCTAssertEqual(WeeklyLeaguePolicy.benchmark(in: league), totals[index])
            let slots = WeeklyLeaguePolicy.announced(week: week, league: league)
            XCTAssertEqual(slots.count, 5)
            XCTAssertEqual(Set(slots.map(\.family)).count, 5)
            XCTAssertEqual(slots.map(\.releasedOn), (0..<5).map { week.monday.offset(by: $0) })
            XCTAssertEqual(slots, WeeklyLeaguePolicy.announced(week: week, league: league))
            XCTAssertFalse(slots.contains { $0.tier == .singular })
            XCTAssertEqual(WeeklyLeaguePolicy.maxAttempts(in: league, firstEntry: false), [4,4,4,4,3,3,3,2,2,1][index])
        }
        XCTAssertEqual(WeeklyLeaguePolicy.maxAttempts(in: .asteroid, firstEntry: true), 5)
        XCTAssertNil(WeeklyLeagueTier.singular.difficulty)
    }

    func testUTCReleaseRetryAndFirstEntryReceiptAreDurable() throws {
        var entry = WeeklyLeagueEntry(playerKey: 7)
        var ledger = WeeklyLeagueLedger(week: week, league: .asteroid, playerKey: 7, ranked: true)
        let slots = ledger.announced
        XCTAssertEqual(ledger.remaining(for: slots[0], entry: entry), 5)
        XCTAssertNotNil(ledger.reference(for: slots[4], entry: entry), "Monday announces Friday reference")
        XCTAssertNil(ledger.preview(slots[4], at: timestamp(0), entry: entry))
        XCTAssertNil(ledger.preview(slots[1], at: timestamp(1, -1), entry: entry))
        let a = try XCTUnwrap(ledger.preview(slots[0], at: timestamp(0), entry: entry))
        XCTAssertTrue(ledger.start(a, at: timestamp(0), entry: &entry))
        XCTAssertEqual(entry.firstWeek, week)
        XCTAssertEqual(ledger.remaining(for: slots[0], entry: entry), 4)
        XCTAssertNil(ledger.preview(slots[1], at: timestamp(2), entry: entry), "One open attempt across every day")
        XCTAssertEqual(ledger.elapsed(a, at: timestamp(2)), 172_800)
        XCTAssertTrue(ledger.abandon(a, at: timestamp(2)))
        XCTAssertFalse(ledger.start(a, at: timestamp(2), entry: &entry))
        let b = try XCTUnwrap(ledger.preview(slots[0], at: timestamp(2), entry: entry))
        XCTAssertEqual(b.ordinal, 2)
        XCTAssertNotEqual(a.puzzle.id, b.puzzle.id)
        XCTAssertNotEqual(WeeklyLeagueLedger.boardKey(a.puzzle), WeeklyLeagueLedger.boardKey(b.puzzle))
        XCTAssertTrue(ledger.start(b, at: timestamp(2), entry: &entry))
        let saved = try JSONDecoder().decode(WeeklyLeagueLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(saved.openAttempt, b)
        XCTAssertEqual(saved.elapsed(b, at: timestamp(6)), 345_600)
        XCTAssertNil(saved.elapsed(b, at: timestamp(7)), "No carry to following week")
        let next = WeeklyLeagueLedger(week: week.next, league: .asteroid, playerKey: 7, ranked: true)
        XCTAssertEqual(next.remaining(for: next.announced[0], entry: entry), 4, "First ever marker survives rejoin")
    }

    func testScoreFixedPointAndAllSlotsCountNotBestN() throws {
        let regular = LeagueScoring.Reference(milliseconds: 120_000)
        XCTAssertEqual(WeeklyLeaguePolicy.score(reference: regular, elapsedMilliseconds: 120_000, meaningfulMoves: nil, tier: .solar), 15_000)
        XCTAssertEqual(WeeklyLeaguePolicy.score(reference: regular, elapsedMilliseconds: 60_000, meaningfulMoves: nil, tier: .cosmic), 60_000)
        XCTAssertEqual(WeeklyLeaguePolicy.score(reference: regular, elapsedMilliseconds: 1_000, meaningfulMoves: nil, tier: .singular), 6_000_000)
        let move = LeagueScoring.Reference(milliseconds: 120_000, moves: 20)
        XCTAssertEqual(WeeklyLeaguePolicy.score(reference: move, elapsedMilliseconds: 60_000, meaningfulMoves: 40, tier: .stellar), 34_000)
        XCTAssertNil(WeeklyLeaguePolicy.score(reference: move, elapsedMilliseconds: 0, meaningfulMoves: 20, tier: .lunar))
        var ledger = WeeklyLeagueLedger(week: week, league: .asteroid, playerKey: 44, ranked: true)
        var entry = WeeklyLeagueEntry(playerKey: 44)
        for i in 0..<5 {
            let slot = ledger.announced[i]
            let attempt = try XCTUnwrap(ledger.preview(slot, at: timestamp(4, i * 300 + 1), entry: entry))
            XCTAssertTrue(ledger.start(attempt, at: timestamp(4, i * 300 + 1), entry: &entry))
            let solved = solve(attempt)
            XCTAssertTrue(solved.completed)
            XCTAssertNotNil(ledger.finish(attempt, session: solved, at: timestamp(4, i * 300 + 120)))
        }
        XCTAssertEqual(ledger.completedSlots, Set(1...5))
        XCTAssertEqual(ledger.total, ledger.best.values.reduce(0) { $0 + $1.score })
        XCTAssertEqual(ledger.best.count, 5)
        XCTAssertTrue(ledger.isValid)
        let slot = ledger.announced[0]
        let retryTime = timestamp(5, 1)
        let retry = try XCTUnwrap(ledger.preview(slot, at: retryTime, entry: entry))
        XCTAssertTrue(ledger.start(retry, at: retryTime, entry: &entry))
        XCTAssertNil(ledger.finish(retry, session: .finished(retry.puzzle), at: retryTime + 100))
        let previous = ledger.best[slot.number]!.score
        XCTAssertNotNil(ledger.finish(retry, session: solve(retry), at: retryTime + 600))
        XCTAssertGreaterThanOrEqual(ledger.best[slot.number]!.score, previous)
    }

    private func solve(_ attempt: WeeklyLeagueAttempt) -> GameSession {
        let puzzle = attempt.puzzle
        var session = GameSession(puzzle: puzzle, leagueAttempt: .init(scored: .init(weekly: attempt)))
        if puzzle.kind == .maze { session.drawMaze(MazePath.solution(in: puzzle)) }
        else if puzzle.kind.isMoveBased {
            while !session.completed, let move = MoveRules.nextMove(in: puzzle, entries: session.entries, movesMade: session.movesMade) {
                session.make(move)
            }
        } else {
            for cell in 0..<puzzle.cellCount where puzzle.givens[cell] == nil { session.set(cell, to: puzzle.solution[cell]) }
        }
        return session
    }

    func testSingularCalibrationNeverUsesOrdinaryFallback() throws {
        for family in [PuzzleKind.towerOfHanoi, .waterJugs] {
            for seed in Array(1...32) + [219, 510] {
                let generated = try XCTUnwrap(WeeklySingularGenerator.generate(family: family, seed: UInt64(seed)), "No calibrated Singular board: \(family.rawValue), seed \(seed)")
                let comparisonMoves = try XCTUnwrap(generated.cosmicReference.moves)
                let moves = try XCTUnwrap(generated.reference.moves)
                XCTAssertTrue((comparisonMoves * 2...comparisonMoves * 3).contains(moves))
                XCTAssertTrue((generated.cosmicReference.milliseconds * 2...generated.cosmicReference.milliseconds * 3).contains(generated.reference.milliseconds))
                XCTAssertTrue(PuzzleValidator.validate(generated.puzzle).isValid)
                XCTAssertTrue(GameSession.finished(generated.puzzle).completed)
            }
        }
    }

    func testGenuineFiveCosmicSolvesUnlockSixthAndHonorsOnlyFromProof() throws {
        let key = try XCTUnwrap(LeagueScoring.playerKey(for: "player"))
        let scope = CanonicalScope(cloudUser: "private", gamePlayer: "player", environment: .internalTest)
        var state = LeagueState()
        state.devUseWeeklyLeagues(today: week.monday, playerKey: key)
        state.devSetLeague(.singularity)
        let slots = try XCTUnwrap(state.weeklyLedger).announced
        var ledger = try XCTUnwrap(state.weeklyLedger)
        var entry = try XCTUnwrap(state.weeklyEntry)
        for i in 0..<5 {
            let at = timestamp(4, 1+i*1200)
            let attempt = try XCTUnwrap(ledger.preview(slots[i], at: at, entry: entry))
            XCTAssertTrue(state.startScoredAttempt(.init(scored: .init(weekly: attempt)), today: slots[4].releasedOn, at: at))
            XCTAssertTrue(state.recordScoredSolve(solve(attempt), today: slots[4].releasedOn, at: at+600))
            ledger = try XCTUnwrap(state.weeklyLedger); entry = try XCTUnwrap(state.weeklyEntry)
        }
        XCTAssertTrue(ledger.crossedEventHorizon)
        let special = try XCTUnwrap(ledger.announced.last)
        XCTAssertEqual(special.tier, .singular)
        let specialAt = timestamp(5)
        let challenge = try XCTUnwrap(ledger.preview(special, at: specialAt, entry: entry))
        XCTAssertTrue(state.startScoredAttempt(.init(scored: .init(weekly: challenge)), today: week.monday.offset(by: 5), at: specialAt))
        XCTAssertTrue(state.recordScoredSolve(solve(challenge), today: week.monday.offset(by: 5), at: specialAt+1000))
        ledger = try XCTUnwrap(state.weeklyLedger)
        let boundary = CanonicalCalendar.globalLeague.boundary(of: week.next.monday)
        let start = CanonicalCalendar.globalLeague.boundary(of: week.monday)
        let context = WeeklyLeagueStanding.context(week: week, league: .singularity)
        let evidence = WeeklyLeagueStanding(scope: scope, boardID: "test-v4", week: week, league: .singularity,
            start: start, end: boundary, observedAt: boundary, population: 2,
            entries: [.init(player: "player", points: ledger.total, context: context, submittedAt: start.addingTimeInterval(500)),
                      .init(player: "tie", points: ledger.total, context: context, submittedAt: start.addingTimeInterval(501))])
        XCTAssertThrowsError(try state.settleVerifiedWeekly(evidence, scope: scope, configuredBoardID: "wrong", trustedDate: boundary))
        XCTAssertEqual(evidence.rank(for: ledger, scope: scope, boardID: "test-v4", trustedDate: boundary), 1)
        let wallet = TokenBank(since: boundary)
        let settlement = try WeeklyLeagueSettlement.applying(evidence: evidence, to: state, wallet: wallet,
                                                               scope: scope, configuredBoardID: "test-v4", trustedDate: boundary)
        XCTAssertEqual(settlement.results.first?.rank, 1)
        XCTAssertEqual(settlement.results.first?.photonReward, 200)
        XCTAssertEqual(settlement.wallet.earned, wallet.earned + 200)
        XCTAssertEqual(settlement.wallet.leagueBonus, 100)
        state = settlement.state
        XCTAssertEqual(state.weeklyHonors?.crowns, 1)
        XCTAssertEqual(state.weeklyHonors?.halos, 1)
        XCTAssertEqual(state.weeklyHonors?.orbits, 1)
        XCTAssertEqual(state.weeklyHonors?.championThemeUnlocked, true)
        let honors = try XCTUnwrap(state.weeklyHonors)
        XCTAssertEqual(honors.collectibles.filter { $0.kind == .cosmosTrophy }.count, 1)
        XCTAssertEqual(honors.collectibles.filter { $0.kind == .badge }.count, 3)
        XCTAssertEqual(honors.collectibles.filter { $0.id == WeeklyLeagueHonors.championSkyID && $0.kind == .animatedTheme }.count, 1)
        XCTAssertThrowsError(try WeeklyLeagueSettlement.applying(evidence: evidence, to: state, wallet: settlement.wallet,
                                                                  scope: scope, configuredBoardID: "test-v4", trustedDate: boundary))
        XCTAssertEqual(settlement.wallet.earned, 200)
        XCTAssertThrowsError(try state.settleVerifiedWeekly(evidence, scope: scope, configuredBoardID: "test-v4", trustedDate: boundary))
    }

    func testInWeekSolveWithUndoCanExceedWallWeekWithoutDroppingScore() throws {
        // Use an actual admitted board and one missed week worth of wall time.
        let week = LeagueWeek(containing: DayKey(year: 2027, month: 2, day: 8))
        let start = Double(week.monday.dayNumber * 86_400)
        var ledger = WeeklyLeagueLedger(week: week, league: .asteroid, playerKey: 7, ranked: true)
        var entry = WeeklyLeagueEntry(playerKey: 7)
        let attempt = try XCTUnwrap(ledger.preview(ledger.announced[0], at: start, entry: entry))
        XCTAssertTrue(ledger.start(attempt, at: start, entry: &entry))
        let puzzle = attempt.puzzle
        XCTAssertEqual(puzzle.kind, .sudoku) // deterministic Feb 8 first slot
        var session = GameSession(puzzle: puzzle, leagueAttempt: .init(scored: .init(weekly: attempt)))
        let cells = Array(puzzle.givens.indices.filter { puzzle.givens[$0] == nil }.prefix(3))
        XCTAssertEqual(cells.count, 3)
        for cell in cells { XCTAssertTrue(session.set(cell, to: puzzle.solution[cell])) }
        for _ in cells { XCTAssertNotNil(session.undo()) }
        XCTAssertGreaterThan(session.undoPenaltySeconds, 1)
        for cell in puzzle.givens.indices where puzzle.givens[cell] == nil { session.set(cell, to: puzzle.solution[cell]) }
        XCTAssertTrue(session.completed)
        let result = try XCTUnwrap(ledger.finish(attempt, session: session, at: start + 604_799))
        XCTAssertGreaterThan(result.elapsedMilliseconds, 604_800_000)
        XCTAssertNil(ledger.elapsed(attempt, at: start + 604_800))
        XCTAssertNotNil(WeeklyLeaguePolicy.elapsedMilliseconds(604_801))
        XCTAssertNotNil(WeeklyLeaguePolicy.score(reference: .init(milliseconds: 120_000),
            elapsedMilliseconds: 604_801_000, meaningfulMoves: nil, tier: .cosmic))
        XCTAssertNil(WeeklyLeaguePolicy.elapsedMilliseconds(.infinity))
    }

    func testHonorTiersAndCumulativeCounts() {
        var honors = WeeklyLeagueHonors()
        XCTAssertEqual(honors.award(week: week, playerKey: 1, rank: 2), 50)
        XCTAssertEqual(honors.award(week: week.next, playerKey: 1, rank: 4), 20)
        XCTAssertNil(honors.award(week: week.next, playerKey: 1, rank: 1))
        XCTAssertEqual(honors.award(week: week.next.next, playerKey: 1, rank: 1), 100)
        XCTAssertEqual(honors.crowns, 1)
        XCTAssertEqual(honors.halos, 2)
        XCTAssertEqual(honors.orbits, 3)
        XCTAssertEqual(honors.award(week: week.next.next.next, playerKey: 1, rank: 11), 0)
    }

    func testSingularIsUnavailableInPracticeAndConcealedBeforeFive() {
        let practice = WeeklyLeagueLedger(week: week, league: .singularity, playerKey: 4, ranked: false)
        let ranked = WeeklyLeagueLedger(week: week, league: .singularity, playerKey: 4, ranked: true)
        XCTAssertEqual(practice.announced.count, 5)
        XCTAssertEqual(ranked.announced.count, 5)
        XCTAssertFalse(ranked.crossedEventHorizon)
        XCTAssertFalse(practice.crossedEventHorizon)
    }
}
