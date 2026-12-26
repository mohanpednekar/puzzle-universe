import XCTest
@testable import PuzzleCore

/// Most tests open every board at the same instant and finish `seconds` later.
private let opened = 1_000_000.0

private extension LeagueState {
    /// Starts a try and shows its board at `opened`.
    mutating func open(today: DayKey) -> LeagueAttempt? {
        guard let attempt = startAttempt(today: today) else { return nil }
        markOpened(attempt, at: opened)
        return attempt
    }

    @discardableResult
    mutating func recordSolve(_ attempt: LeagueAttempt, seconds: Double, aided: Bool, today: DayKey) -> Bool {
        recordSolve(attempt, at: opened + seconds, played: 0, aided: aided, today: today)
    }
}

final class LeagueTests: XCTestCase {
    private func day(_ y: Int, _ m: Int, _ d: Int) -> DayKey { DayKey(year: y, month: m, day: d) }

    // MARK: Ladder

    private func bands(_ league: League) -> [Int] {
        let b = LeagueRules.bands(in: league, version: .classic)
        return [b.up, b.stay, b.down]
    }

    func testBandsMoveEighthsOfTheGroup() {
        XCTAssertEqual(bands(.asteroid), [87, 13, 0])
        XCTAssertEqual(bands(.planet), [50, 13, 37])
        XCTAssertEqual(bands(.quasar), [12, 13, 75])
        XCTAssertEqual(bands(.singularity), [0, 13, 87])
        for league in LeagueRulesVersion.classic.order {
            let b = LeagueRules.bands(in: league, version: .classic)
            XCTAssertEqual(b.up + b.stay + b.down, LeagueRules.groupSize, "\(league)")
            XCTAssertGreaterThanOrEqual(b.stay, LeagueRules.groupSize / 8, "\(league)")
        }
    }

    func testRankDecidesTheNextLeague() {
        XCTAssertEqual(LeagueRules.league(after: 1, in: .asteroid, version: .classic), .comet)
        XCTAssertEqual(LeagueRules.league(after: 87, in: .asteroid, version: .classic), .comet)
        XCTAssertEqual(LeagueRules.league(after: 100, in: .asteroid, version: .classic), .asteroid)
        XCTAssertEqual(LeagueRules.league(after: 50, in: .planet, version: .classic), .magnetar)
        XCTAssertEqual(LeagueRules.league(after: 63, in: .planet, version: .classic), .planet)
        XCTAssertEqual(LeagueRules.league(after: 64, in: .planet, version: .classic), .moon)
        XCTAssertEqual(LeagueRules.league(after: 1, in: .singularity, version: .classic), .singularity)
        XCTAssertEqual(LeagueRules.league(after: 14, in: .singularity, version: .classic), .quasar)
    }

    func testTriesShrinkAsYouClimb() {
        XCTAssertEqual(LeagueRulesVersion.classic.order.map { LeagueRulesVersion.classic.tries(in: $0) }, [8, 7, 6, 5, 4, 3, 2, 1])
        XCTAssertEqual(LeagueRulesVersion.classic.order.map(\.displayName),
                       ["Asteroid", "Comet", "Moon", "Planet", "Pulsar", "Supernova", "Quasar", "Singularity"])
    }

    func testExpandedDisplayNamesPreserveStableLeagueIdentities() {
        XCTAssertEqual(League.allCases.map(\.displayName),
                       ["Asteroid", "Comet", "Moon", "Planet", "Protostar", "Hypergiant",
                        "Supernova", "Pulsar", "Quasar", "Singularity"])
        XCTAssertEqual(League.allCases.map(\.rawValue), [1, 2, 3, 4, 9, 10, 6, 5, 7, 8])
        XCTAssertEqual(League(rawValue: 6)?.displayName, "Supernova")
        XCTAssertEqual(League(rawValue: 5)?.displayName, "Pulsar")
    }

    func testSingularityIsTheTopOneIn128() {
        let total = LeagueRulesVersion.classic.order.reduce(0) { $0 + LeagueRules.stationaryShare($1, version: .classic) }
        XCTAssertEqual(total, 1, accuracy: 1e-12)
        XCTAssertEqual(LeagueRules.stationaryShare(.singularity, version: .classic), 1.0 / 128, accuracy: 1e-12)
        XCTAssertEqual(LeagueRules.skillBand(.singularity, version: .classic).upperBound, 1, accuracy: 1e-12)
        XCTAssertEqual(LeagueRules.skillBand(.asteroid, version: .classic).lowerBound, 0)
    }

    func testTimeIsCappedPerDay() {
        XCTAssertEqual(LeagueRules.countedSeconds(nil), LeagueRules.dayCapSeconds)
        XCTAssertEqual(LeagueRules.countedSeconds(95), 95)
        XCTAssertEqual(LeagueRules.countedSeconds(99_999), LeagueRules.dayCapSeconds)
    }

    func testCanonicalRolloverNeverInventsRankOrPromotionForPlayedWeek() throws {
        let today = day(2027, 1, 4)
        var state = LeagueState()
        state.join(today: today)
        let attempt = try XCTUnwrap(state.startAttempt(today: today))
        state.markOpened(attempt, at: 100)
        XCTAssertTrue(state.recordSolve(attempt, at: 1100, played: 0, aided: false, today: today))
        let before = state
        let next = today.offset(by: 7)
        XCTAssertTrue(state.needsVerifiedRank(today: next))
        XCTAssertTrue(state.settleWithoutSyntheticRanking(today: next).isEmpty)
        XCTAssertEqual(state, before)
        XCTAssertNil(state.nextAttempt(today: next))
        var trial = LeagueState()
        trial.join(today: today)
        XCTAssertFalse(trial.needsVerifiedRank(today: next))
        XCTAssertTrue(trial.settleWithoutSyntheticRanking(today: next).isEmpty)
        XCTAssertEqual(trial.week, LeagueWeek(containing: next))
        XCTAssertFalse(trial.hasJoined)
    }

    func testLadderReachedStatusDoesNotEnrollOrAllowOtherLeagues() throws {
        let monday = day(2027, 1, 4)
        var state = LeagueState()
        state.join(today: monday)
        XCTAssertFalse(state.hasReached(.asteroid))
        XCTAssertFalse(state.hasReached(.singularity))
        let attempt = try XCTUnwrap(state.open(today: monday))
        XCTAssertTrue(state.recordSolve(attempt, seconds: 1, aided: false, today: monday))
        XCTAssertTrue(state.hasReached(.asteroid))
        XCTAssertFalse(state.hasReached(.comet))
        // Play every remaining day: the player is faster than the deterministic rivals.
        for index in 1..<7 {
            let day = monday.offset(by: index)
            let tryNow = try XCTUnwrap(state.open(today: day))
            XCTAssertTrue(state.recordSolve(tryNow, seconds: 1, aided: false, today: day))
        }
        state.settle(today: monday.offset(by: 7), rivals: rivals(at: 300))
        XCTAssertEqual(state.league, .comet)
        XCTAssertTrue(state.hasReached(.comet))
        XCTAssertFalse(state.hasReached(.moon))
        state.settle(today: monday.offset(by: 14), rivals: rivals(at: 300))
        XCTAssertEqual(state.league, .asteroid)
        XCTAssertTrue(state.hasReached(.comet), "A demotion doesn't erase previously reached status")
        XCTAssertEqual(state.nextAttempt(today: monday.offset(by: 14))?.league, .asteroid)
    }

    // MARK: Weeks and puzzles

    func testWeeksRunMondayToSundayWithIsoIds() {
        let week = LeagueWeek(containing: day(2026, 12, 22)) // a Tuesday
        XCTAssertEqual(week.monday, day(2026, 12, 21))
        XCTAssertEqual(week.sunday, day(2026, 12, 27))
        XCTAssertEqual(week.description, "2026-W52")
        XCTAssertEqual(LeagueWeek(containing: day(2026, 12, 27)), week)
        XCTAssertEqual(LeagueWeek(containing: day(2027, 1, 1)).description, "2026-W53")
        XCTAssertEqual(LeagueWeek(containing: day(2027, 1, 4)).description, "2027-W01")
        XCTAssertEqual(week.next.monday, day(2026, 12, 28))
    }

    func testEachTryIsANewBoardOfTheDaysKind() {
        let today = day(2026, 12, 22)
        let kind = LeagueRound.kind(on: today)
        XCTAssertTrue(LeagueRound.pool.contains(kind))
        let first = LeagueRound.puzzle(for: LeagueAttempt(day: today, number: 1))
        let second = LeagueRound.puzzle(for: LeagueAttempt(day: today, number: 2))
        XCTAssertEqual(first.kind, kind)
        XCTAssertEqual(second.kind, kind)
        XCTAssertEqual(first.difficulty, .medium)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first, LeagueRound.puzzle(for: LeagueAttempt(day: today, number: 1)))
        // League boards never collide with the day's daily of the same kind.
        XCTAssertNotEqual(first.id, DailyChallenge.puzzle(for: kind, day: today).id)
        XCTAssertGreaterThan(LeagueRound.referenceSeconds(for: first), 0)
    }

    func testExpandedLadderAndDifficulty() {
        let order: [League] = [.asteroid, .comet, .moon, .planet, .protostar, .hypergiant, .pulsar, .magnetar, .quasar, .singularity]
        let expected: [Difficulty] = [.beginner, .beginner, .easy, .easy, .medium, .medium, .hard, .hard, .expert, .expert]
        XCTAssertEqual(League.allCases, order)
        XCTAssertEqual(order.sorted(), order)
        XCTAssertEqual(order.map(\.rawValue), [1, 2, 3, 4, 9, 10, 6, 5, 7, 8])
        XCTAssertEqual(order.map(\.triesPerDay), Array((1...10).reversed()))
        XCTAssertEqual(order.map { LeagueRulesVersion.expanded.difficulty(in: $0) }, expected)
        for (index, league) in order.enumerated() {
            let b = LeagueRules.bands(in: league)
            XCTAssertEqual([b.up, b.stay, b.down], [90 - 10 * index, 10, 10 * index])
            XCTAssertEqual(league.up, index == 9 ? nil : order[index + 1])
            XCTAssertEqual(league.down, index == 0 ? nil : order[index - 1])
            XCTAssertEqual(LeagueRules.league(after: 1, in: league), league.up ?? league)
            XCTAssertEqual(LeagueRules.league(after: 100, in: league), league.down ?? league)
        }
        XCTAssertEqual(LeagueRules.stationaryShare(.singularity), 1.0 / 512, accuracy: 1e-12)
        XCTAssertEqual(order.reduce(0) { $0 + LeagueRules.stationaryShare($1) }, 1, accuracy: 1e-12)
    }

    func testExpandedLeagueActuallyExhaustsItsOwnAttempts() {
        let today = LeagueRulesVersion.expansionMonday
        for league in League.allCases {
            var state = LeagueState()
            state.join(today: today)
            state.devSetLeague(league)
            for number in 1...league.triesPerDay {
                XCTAssertEqual(state.nextAttempt(today: today)?.number, number)
                XCTAssertEqual(state.startAttempt(today: today)?.league, league)
            }
            XCTAssertEqual(state.triesLeft(today: today), 0)
            XCTAssertNil(state.nextAttempt(today: today))
            XCTAssertNil(state.startAttempt(today: today))
        }
    }

    func testRetrogradeRegainsSameIdentityNotJustAdjacentRank() {
        let firstWeek = LeagueWeek(containing: LeagueRulesVersion.expansionMonday.offset(by: -7))
        let dropped = LeagueResult(week: firstWeek, league: .magnetar, rank: 100, seconds: 1000,
                                   next: .planet, rulesVersion: .classic)
        let promoted = LeagueResult(week: firstWeek.next, league: .planet, rank: 1, seconds: 100,
                                    next: .protostar, rulesVersion: .expanded)
        XCTAssertEqual(dropped.outcome, .down)
        XCTAssertEqual(promoted.outcome, .up)
        XCTAssertFalse(promoted.regainsLeague(after: dropped))
        let droppedAgain = LeagueResult(week: firstWeek.next.next, league: .protostar,
            rank: 100, seconds: 1000, next: .planet, rulesVersion: .expanded)
        let regained = LeagueResult(week: firstWeek.next.next.next, league: .planet,
            rank: 1, seconds: 100, next: .protostar, rulesVersion: .expanded)
        XCTAssertTrue(regained.regainsLeague(after: droppedAgain))
    }

    func testClassicSeedAndStoredAttemptStayUnchanged() throws {
        let today = day(2026, 12, 27)
        let old = LeagueAttempt(day: today, number: 3)
        let data = try JSONEncoder().encode(old)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["league"], "old attempt needs no new field")
        let decoded = try JSONDecoder().decode(LeagueAttempt.self, from: data)
        XCTAssertEqual(decoded, old)
        let kind = LeagueRound.kind(on: today)
        let legacySeed = Seeds.combine(0x4C45_4147_5545, Seeds.code(for: kind), UInt64(bitPattern: Int64(today.dayNumber)), 3)
        XCTAssertEqual(LeagueRound.seed(for: decoded), legacySeed)
        XCTAssertEqual(legacySeed, 12_854_240_287_962_228_937)
        XCTAssertEqual(kind, .takuzu)
        XCTAssertEqual(LeagueRound.puzzle(for: decoded), PuzzleGenerator.generate(kind: kind, difficulty: .medium,
            seed: legacySeed, version: DailyChallenge.generatorVersion(on: today)))
        XCTAssertEqual(LeagueRound.puzzleID(for: decoded), LeagueRound.puzzle(for: decoded).id)
    }

    func testExpandedBoardsAndRivalReferencesUseLeagueDifficulty() throws {
        let today = LeagueRulesVersion.expansionMonday
        XCTAssertEqual(LeagueRound.seed(for: LeagueAttempt(day: today, number: 1, league: .asteroid)), 8_282_497_809_105_490_837)
        XCTAssertEqual(LeagueRound.seed(for: LeagueAttempt(day: today, number: 1, league: .singularity)), 872_425_052_867_314_954)
        var seeds = Set<UInt64>()
        for league in League.allCases {
            let attempt = LeagueAttempt(day: today, number: 1, league: league)
            let retry = LeagueAttempt(day: today, number: 2, league: league)
            let puzzle = LeagueRound.puzzle(for: attempt)
            XCTAssertEqual(puzzle.difficulty, LeagueRulesVersion.expanded.difficulty(in: league))
            XCTAssertTrue(PuzzleValidator.validate(puzzle).isValid, "\(league)")
            XCTAssertEqual(puzzle, LeagueRound.puzzle(for: attempt))
            XCTAssertEqual(puzzle.id, LeagueRound.puzzleID(for: attempt))
            XCTAssertNotEqual(puzzle.id, LeagueRound.puzzleID(for: retry))
            XCTAssertTrue(seeds.insert(LeagueRound.seed(for: attempt)).inserted)
            XCTAssertEqual(LeagueRound.referenceSeconds(on: today, league: league, version: .expanded),
                           LeagueRound.referenceSeconds(for: puzzle))
            XCTAssertEqual(try JSONDecoder().decode(LeagueAttempt.self, from: JSONEncoder().encode(attempt)), attempt)
        }
        // The same day and difficulty has the same cohort regardless of the viewer.
        let week = LeagueWeek(containing: today)
        let refs = week.days.map { LeagueRound.referenceSeconds(on: $0, league: .singularity, version: .expanded) }
        let field = LeagueField.rivals(week: week, league: .singularity, version: .expanded)
        XCTAssertEqual(field, LeagueField.rivals(week: week, league: .singularity, version: .expanded, references: refs))
        XCTAssertTrue(field.flatMap(\.days).allSatisfy { $0 > 0 && $0 <= LeagueRules.dayCapSeconds })
    }

    func testEachLeaguePuzzleKindValidAcrossAllFiveTiers() throws {
        let start = LeagueRulesVersion.expansionMonday
        var daysByKind: [PuzzleKind: DayKey] = [:]
        for offset in 0..<120 {
            let day = start.offset(by: offset)
            let kind = LeagueRound.kind(on: day)
            if daysByKind[kind] == nil { daysByKind[kind] = day }
        }
        for kind in LeagueRound.pool {
            let today = try XCTUnwrap(daysByKind[kind], "\(kind)")
            for league in [League.asteroid, .moon, .protostar, .pulsar, .singularity] {
                let attempt = LeagueAttempt(day: today, number: 1, league: league)
                let puzzle = LeagueRound.puzzle(for: attempt)
                XCTAssertEqual(puzzle.kind, kind)
                XCTAssertEqual(puzzle.difficulty, attempt.difficulty)
                XCTAssertTrue(PuzzleValidator.validate(puzzle).isValid, "\(league)/\(kind)")
                XCTAssertGreaterThan(LeagueRound.referenceSeconds(for: puzzle), 0)
                XCTAssertEqual(LeagueRound.puzzleID(for: attempt), puzzle.id)
            }
        }
    }

    func testOldWeekRulesStayFrozenUntilNextMonday() throws {
        // Simulate an old build's save already playing AFTER the v2 cutover.
        let today = LeagueRulesVersion.expansionMonday
        var original = LeagueState()
        original.join(today: today.offset(by: -7))
        original.devSetLeague(.magnetar)
        let oldData = try JSONEncoder().encode(original)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: oldData) as? [String: Any])
        old.removeValue(forKey: "rulesVersion")
        old["week"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(LeagueWeek(containing: today)))
        old["joinedDay"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(today))
        var state = try JSONDecoder().decode(LeagueState.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(state.rulesVersion, .classic)
        XCTAssertEqual(state.league, .magnetar)
        XCTAssertEqual(state.triesPerDay, 4)
        for offset in 0..<7 {
            let date = today.offset(by: offset)
            let attempt = try XCTUnwrap(state.open(today: date))
            XCTAssertNil(attempt.league)
            XCTAssertEqual(attempt.difficulty, .medium)
            XCTAssertTrue(state.recordSolve(attempt, seconds: 100, aided: false, today: date))
        }
        let result = try XCTUnwrap(state.settle(today: today.offset(by: 7), rivals: rivals(at: 300)).first)
        XCTAssertEqual(result.league, .magnetar)
        XCTAssertEqual(result.next, .pulsar)
        XCTAssertEqual(result.outcome, .up)
        XCTAssertEqual(result.version, .classic)
        XCTAssertEqual(state.rulesVersion, .expanded)
        XCTAssertEqual(state.league, .pulsar)
        XCTAssertEqual(state.difficulty, .hard)
        XCTAssertEqual(state.triesPerDay, 4)
        let newDay = today.offset(by: 7)
        let opened = try XCTUnwrap(state.open(today: newDay))
        XCTAssertEqual(opened.league, .pulsar)
        XCTAssertFalse(state.recordSolve(LeagueAttempt(day: newDay, number: opened.number, league: .magnetar),
                                         seconds: 100, aided: false, today: newDay))
        XCTAssertTrue(state.recordSolve(opened, seconds: 100, aided: false, today: newDay))
        XCTAssertEqual(try JSONDecoder().decode(LeagueState.self, from: JSONEncoder().encode(state)), state)
    }

    func testTheWeekCoversSeveralKinds() {
        let kinds = Set((0..<28).map { LeagueRound.kind(on: day(2027, 1, 4).offset(by: $0)) })
        XCTAssertGreaterThanOrEqual(kinds.count, 5)
    }

    // MARK: Rivals

    private let flat = Array(repeating: 300.0, count: 7)

    func testRivalsAreSeededAndFasterHigherUp() {
        let week = LeagueWeek(containing: day(2026, 12, 22))
        let low = LeagueField.rivals(week: week, league: .asteroid, references: flat)
        XCTAssertEqual(low.count, LeagueRules.groupSize - 1)
        XCTAssertEqual(low, LeagueField.rivals(week: week, league: .asteroid, references: flat))
        XCTAssertNotEqual(low, LeagueField.rivals(week: week.next, league: .asteroid, references: flat))
        let high = LeagueField.rivals(week: week, league: .singularity, references: flat)
        func median(_ field: [LeagueRival]) -> Double { field.map { $0.seconds(throughDay: 7) }.sorted()[49] }
        XCTAssertLessThan(median(high), median(low))
        for rival in low + high {
            XCTAssertEqual(rival.days.count, 7)
            XCTAssertTrue(rival.days.allSatisfy { $0 > 0 && $0 <= LeagueRules.dayCapSeconds })
        }
    }

    func testThePlayerWinsTies() {
        XCTAssertEqual(LeagueField.rank(seconds: 100, among: [90, 100, 110]), 2)
        XCTAssertEqual(LeagueField.rank(seconds: 50, among: [90, 100]), 1)
    }

    // MARK: State

    func testTheNextTryIsShownBeforeItIsSpent() {
        let today = day(2026, 12, 22)
        var state = LeagueState()
        XCTAssertNil(state.nextAttempt(today: today), "must join first")
        state.join(today: today)
        XCTAssertEqual(state.nextAttempt(today: today), LeagueAttempt(day: today, number: 1))
        XCTAssertEqual(state.triesLeft(today: today), 8, "looking spends nothing")
        let first = state.startAttempt(today: today)
        XCTAssertEqual(first, LeagueAttempt(day: today, number: 1), "Start spends the try that was shown")
        XCTAssertEqual(state.nextAttempt(today: today)?.number, 2)
        for _ in 0..<7 { _ = state.startAttempt(today: today) }
        XCTAssertNil(state.nextAttempt(today: today), "none left")
    }

    func testTriesAreSpentAndOnlyTheOpenTryScores() {
        let today = day(2026, 12, 22)
        var state = LeagueState()
        XCTAssertNil(state.startAttempt(today: today), "must join first")
        state.join(today: today)
        XCTAssertEqual(state.triesLeft(today: today), 8)
        let first = try! XCTUnwrap(state.open(today: today))
        XCTAssertEqual(first.number, 1)
        XCTAssertEqual(state.openAttempt(today: today), first)
        XCTAssertFalse(state.recordSolve(first, seconds: 200, aided: true, today: today), "aided solves never count")
        XCTAssertFalse(state.recordSolve(first, seconds: 200, aided: false, today: today.offset(by: 1)), "only on its day")
        XCTAssertTrue(state.recordSolve(first, seconds: 200, aided: false, today: today))
        XCTAssertNil(state.openAttempt(today: today))
        XCTAssertFalse(state.recordSolve(first, seconds: 100, aided: false, today: today), "a try scores once")

        let second = try! XCTUnwrap(state.open(today: today))
        let third = try! XCTUnwrap(state.open(today: today)) // abandons the second
        XCTAssertFalse(state.recordSolve(second, seconds: 90, aided: false, today: today))
        XCTAssertTrue(state.recordSolve(third, seconds: 250, aided: false, today: today))
        XCTAssertEqual(state.day(today).bestSeconds, 200, "a slower try keeps the best")
        XCTAssertEqual(state.triesLeft(today: today), 5)
        for _ in 0..<5 { XCTAssertNotNil(state.open(today: today)) }
        XCTAssertNil(state.open(today: today))
    }

    func testStandingsCountTodayOnlyOnceItsDone() {
        let tuesday = day(2026, 12, 22)
        var state = LeagueState()
        state.join(today: tuesday.offset(by: -1))
        XCTAssertEqual(state.countedDays(today: tuesday), 1)
        let attempt = try! XCTUnwrap(state.open(today: tuesday))
        state.recordSolve(attempt, seconds: 120, aided: false, today: tuesday)
        XCTAssertEqual(state.countedDays(today: tuesday), 2)
        let week = LeagueWeek(containing: tuesday)
        XCTAssertEqual(state.firstDay(of: week), 1, "first completed round enrolls on Tuesday")
        XCTAssertEqual(state.weekSeconds(week, from: state.firstDay(of: week), throughDay: 2), 120)
    }

    func testJoiningMidweekCountsOnlyFromTheJoinDay() {
        let thursday = day(2026, 12, 24)
        var state = LeagueState()
        state.join(today: thursday)
        let week = LeagueWeek(containing: thursday)
        XCTAssertEqual(state.firstDay(of: week), 3)
        XCTAssertEqual(state.firstDay(of: week.next), 0)
        let attempt = try! XCTUnwrap(state.open(today: thursday))
        state.recordSolve(attempt, seconds: 100, aided: false, today: thursday)
        XCTAssertEqual(state.weekSeconds(week, from: 3, throughDay: 4), 100)
        // Rivals are compared over the same days, Thursday to Sunday: a fast Thursday and three
        // missed days (5500 s) lose to rivals who play those four at 1000 s each (4000 s). Over
        // their whole week (7000 s) the player would have come first.
        let results = state.settle(today: thursday.offset(by: 4), rivals: rivals(at: 1000))
        XCTAssertEqual(results.first?.seconds, 100 + 3 * LeagueRules.dayCapSeconds)
        XCTAssertEqual(results.first?.rank, LeagueRules.groupSize)
        let rival = LeagueRival(name: "Test", days: [1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(rival.seconds(from: 3, throughDay: 7), 22)
        XCTAssertEqual(rival.seconds(throughDay: 2), 3)
    }

    private func rivals(at seconds: Double) -> (LeagueWeek, League) -> [LeagueRival] {
        { _, _ in Array(repeating: LeagueRival(name: "Test", days: Array(repeating: seconds, count: 7)), count: 99) }
    }

    func testRealPlayersTakePlacesAndRivalsOnlyFillTheRest() {
        let rivals = self.rivals(at: 300)(LeagueWeek(containing: day(2026, 12, 21)), .asteroid)
        XCTAssertEqual(LeagueField.group(players: [], rivals: rivals), rivals)
        let real = [LeagueRival(name: "Real", days: Array(repeating: 10, count: 7))]
        let group = LeagueField.group(players: real, rivals: rivals)
        XCTAssertEqual(group.count, LeagueRules.groupSize - 1)
        XCTAssertEqual(group.first?.name, "Real")
        let many = Array(repeating: real[0], count: 200)
        XCTAssertEqual(LeagueField.group(players: many, rivals: rivals), Array(many.prefix(99)))
    }

    func testARealPlayersBoardScoreBecomesTheirDays() throws {
        let cap = LeagueRules.dayCapSeconds
        let midweek = try XCTUnwrap(LeagueRival(player: "A", weekSeconds: 200 + 5 * cap, playedThrough: 2))
        XCTAssertEqual(midweek.seconds(throughDay: 2), 200, accuracy: 0.001)
        XCTAssertEqual(midweek.seconds(throughDay: 7), 200 + 5 * cap, accuracy: 0.001)
        XCTAssertNil(LeagueRival(player: "B", weekSeconds: 0, playedThrough: 1))
        XCTAssertNil(LeagueRival(player: "C", weekSeconds: 8 * cap, playedThrough: 7))
        XCTAssertNil(LeagueRival(player: "D", weekSeconds: 100, playedThrough: 1))
    }

    func testRealPlayersCountWhenTheWeekSettles() throws {
        let monday = day(2026, 12, 21)
        var state = LeagueState()
        state.join(today: monday)
        for offset in 0..<7 {
            let date = monday.offset(by: offset)
            let attempt = try XCTUnwrap(state.open(today: date))
            XCTAssertTrue(state.recordSolve(attempt, seconds: 100, aided: false, today: date))
        }
        XCTAssertEqual(state.playedThrough(LeagueWeek(containing: monday)), 7)
        let faster = LeagueRival(name: "Real", days: Array(repeating: 1, count: 7))
        let result = try XCTUnwrap(state.settle(today: monday.offset(by: 7), rivals: rivals(at: 300),
                                                players: { _, _ in [faster] }).first)
        XCTAssertEqual(result.rank, 2)
    }

    func testAFastWeekClimbsAndAMissedOneDrops() {
        let monday = day(2026, 12, 21)
        var state = LeagueState()
        state.join(today: monday)
        for offset in 0..<7 {
            let today = monday.offset(by: offset)
            let attempt = try! XCTUnwrap(state.open(today: today))
            state.recordSolve(attempt, seconds: 100, aided: false, today: today)
        }
        let results = state.settle(today: monday.offset(by: 7), rivals: rivals(at: 300))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].rank, 1)
        XCTAssertEqual(results[0].seconds, 700)
        XCTAssertEqual(results[0].outcome, .up)
        XCTAssertEqual(state.league, .comet)
        XCTAssertEqual(state.unseenResult, results[0])
        XCTAssertEqual(state.promotionToFly, results[0], "a promotion flies the player up")
        state.markPromotionFlown(results[0])
        XCTAssertNil(state.promotionToFly, "the flight plays once")
        XCTAssertEqual(state.unseenResult, results[0], "the result itself still shows")
        let saved = try! JSONDecoder().decode(LeagueState.self, from: JSONEncoder().encode(state))
        XCTAssertNil(saved.promotionToFly, "flown stays flown across launches")
        state.markResultSeen()
        XCTAssertNil(state.unseenResult)

        // Nothing played the next week: last place, so down a league.
        let empty = state.settle(today: monday.offset(by: 14), rivals: rivals(at: 300))
        XCTAssertEqual(empty.map(\.rank), [LeagueRules.groupSize])
        XCTAssertEqual(state.league, .asteroid)
        XCTAssertEqual(state.unseenResult?.outcome, .down)
        XCTAssertNil(state.promotionToFly, "a drop has no flight")
    }

    func testStaleFlightCannotConsumeNextPromotion() {
        let monday = day(2026, 12, 21)
        var state = LeagueState()
        state.join(today: monday)
        var results: [LeagueResult] = []
        for week in 0..<2 {
            for offset in 0..<7 {
                let today = monday.offset(by: week * 7 + offset)
                let attempt = try! XCTUnwrap(state.open(today: today))
                state.recordSolve(attempt, seconds: 100, aided: false, today: today)
            }
            results += state.settle(today: monday.offset(by: (week + 1) * 7), rivals: rivals(at: 300))
        }
        XCTAssertEqual(results.count, 2)
        let first = results[0], second = results[1]
        XCTAssertEqual(state.promotionToFly, second)
        state.markPromotionFlown(first)
        XCTAssertEqual(state.promotionToFly, second)
        state.markPromotionFlown(second)
        XCTAssertNil(state.promotionToFly)
        XCTAssertEqual(state.unseenResult, second)
        state.markPromotionFlown(first)
        XCTAssertNil(state.promotionToFly)
    }

    func testDevModeCanPlayTenLeaguesBeforeTheCutover() {
        let monday = day(2026, 12, 21)
        var state = LeagueState()
        state.join(today: monday)
        XCTAssertEqual(state.rulesVersion, .classic, "a week before the cutover starts on eight leagues")
        state.devSetBest(100, on: monday)
        let open = try! XCTUnwrap(state.open(today: monday))
        XCTAssertEqual(state.openAttempt(today: monday), open)
        state.devUseTenLeagues()
        XCTAssertNil(state.openAttempt(today: monday), "a try opened on the old rules is given up")
        XCTAssertEqual(state.day(monday).triesUsed, 1, "and stays spent")
        state.devUseTenLeagues()
        XCTAssertEqual(state.rulesVersion, .expanded)
        XCTAssertEqual(state.rulesVersion.order.count, 10)
        XCTAssertEqual(state.day(monday).bestSeconds, 100, "the week's times stay")
        XCTAssertEqual(state.league, .asteroid)
        XCTAssertTrue(state.settle(today: monday.offset(by: 2), rivals: rivals(at: 300)).isEmpty)
        XCTAssertEqual(state.rulesVersion, .expanded, "the rest of the week keeps it")
    }

    func testALongAbsenceEndsInAsteroidQuickly() {
        let monday = day(2026, 12, 21)
        var state = LeagueState()
        state.join(today: monday)
        // Climb to Moon with two fast weeks.
        for week in 0..<2 {
            for offset in 0..<7 {
                let today = monday.offset(by: week * 7 + offset)
                if offset == 0 { state.settle(today: today, rivals: rivals(at: 300)) }
                let attempt = try! XCTUnwrap(state.open(today: today))
                state.recordSolve(attempt, seconds: 100, aided: false, today: today)
            }
        }
        state.settle(today: monday.offset(by: 14), rivals: rivals(at: 300))
        XCTAssertEqual(state.league, .moon)
        let later = monday.offset(by: 14 + 7 * 52)
        let results = state.settle(today: later, rivals: rivals(at: 300))
        XCTAssertEqual(state.league, .asteroid)
        XCTAssertEqual(results.count, 3)
        XCTAssertFalse(state.hasJoined)
        XCTAssertEqual(results.last?.leftLeague, true)
        XCTAssertEqual(state.triesLeft(today: later), 10)
        XCTAssertLessThanOrEqual(state.results.count, LeagueRules.resultHistory)
    }

    func testOnlyACompletedLeagueTryEnrollsAndMissedAsteroidWeekDropsOut() throws {
        let monday = LeagueRulesVersion.expansionMonday
        var state = LeagueState()
        state.join(today: monday)
        XCTAssertFalse(state.hasJoined)
        let abandoned = try XCTUnwrap(state.open(today: monday))
        XCTAssertFalse(state.hasJoined)
        let nextDay = monday.offset(by: 1)
        state.settle(today: nextDay)
        XCTAssertFalse(state.recordSolve(abandoned, seconds: 50, aided: false, today: nextDay))
        let attempted = try XCTUnwrap(state.open(today: nextDay))
        XCTAssertFalse(state.recordSolve(attempted, seconds: 40, aided: true, today: nextDay))
        XCTAssertFalse(state.hasJoined)
        XCTAssertTrue(state.recordSolve(attempted, seconds: 120, aided: false, today: nextDay))
        XCTAssertTrue(state.hasJoined)
        XCTAssertEqual(state.firstDay(of: LeagueWeek(containing: monday)), 1)
        state.settle(today: monday.offset(by: 7), rivals: rivals(at: 1))
        XCTAssertTrue(state.hasJoined, "actual participation keeps Asteroid membership")
        _ = state.open(today: monday.offset(by: 7))
        let dropped = state.settle(today: monday.offset(by: 14), rivals: rivals(at: 1))
        XCTAssertEqual(dropped.last?.leftLeague, true)
        XCTAssertFalse(state.hasJoined)
        let later = monday.offset(by: 35)
        XCTAssertTrue(state.settle(today: later).isEmpty, "nonmembers do not acquire missed results")
        XCTAssertFalse(state.hasJoined)
        state = try JSONDecoder().decode(LeagueState.self, from: JSONEncoder().encode(state))
        let rejoin = try XCTUnwrap(state.open(today: later))
        XCTAssertFalse(state.hasJoined)
        XCTAssertTrue(state.recordSolve(rejoin, seconds: 100, aided: false, today: later))
        XCTAssertTrue(state.hasJoined)
        XCTAssertEqual(state.league, .asteroid)
    }

    func testLocalPracticeSettlementDoesNotGrantSimulatedRewardsByDefault() throws {
        let monday = LeagueRulesVersion.expansionMonday
        var state = LeagueState()
        state.join(today: monday)
        for offset in 0..<7 {
            let today = monday.offset(by: offset)
            let attempt = try XCTUnwrap(state.open(today: today))
            XCTAssertTrue(state.recordSolve(attempt, seconds: 1, aided: false, today: today))
        }
        let result = try XCTUnwrap(state.settle(today: monday.offset(by: 7), rivals: rivals(at: 300)).first)
        XCTAssertEqual(result.next, .comet, "The local practice journey remains playable")
        XCTAssertEqual(result.photonReward, 0)
        XCTAssertNil(result.rankedPopulation)
        XCTAssertTrue(state.settle(today: monday.offset(by: 7)).isEmpty, "No duplicate practice settlement")
    }

    func testWeeklyRewardUsesDestinationAndDoublesOnlyFirstPromotion() throws {
        let monday = LeagueRulesVersion.expansionMonday
        var state = LeagueState()
        state.join(today: monday)
        XCTAssertEqual(state.leagueBonus, 0)
        for i in 0..<7 {
            let today = monday.offset(by: i)
            let attempt = try XCTUnwrap(state.open(today: today))
            XCTAssertTrue(state.recordSolve(attempt, seconds: 1, aided: false, today: today))
        }
        XCTAssertEqual(state.leagueBonus, 10)
        let first = try XCTUnwrap(state.settle(today: monday.offset(by: 7), rivals: rivals(at: 300), allowSimulatedRewards: true).first)
        XCTAssertEqual(first.next, .comet)
        XCTAssertEqual(first.photonReward, 40)
        XCTAssertEqual(state.leagueBonus, 20)
        // Missed week -> relegation, no participation payout.
        let missed = try XCTUnwrap(state.settle(today: monday.offset(by: 14), rivals: rivals(at: 300), allowSimulatedRewards: true).first)
        XCTAssertEqual(missed.next, .asteroid)
        XCTAssertEqual(missed.photonReward, 0)
        state = try JSONDecoder().decode(LeagueState.self, from: JSONEncoder().encode(state))
        for i in 14..<21 {
            let today = monday.offset(by: i)
            let attempt = try XCTUnwrap(state.open(today: today))
            XCTAssertTrue(state.recordSolve(attempt, seconds: 1, aided: false, today: today))
        }
        let repeated = try XCTUnwrap(state.settle(today: monday.offset(by: 21), rivals: rivals(at: 300), allowSimulatedRewards: true).first)
        XCTAssertEqual(repeated.next, .comet)
        XCTAssertEqual(repeated.photonReward, 20, "first-ever promotion reward cannot repeat")
        XCTAssertTrue(state.settle(today: monday.offset(by: 21), rivals: rivals(at: 300), allowSimulatedRewards: true).isEmpty)
    }

    func testLegacyReachedLeagueDoesNotReceiveFirstPromotionTwice() throws {
        let monday = LeagueRulesVersion.expansionMonday
        var legacy = LeagueState()
        legacy.join(today: monday)
        legacy.devSetLeague(.comet)
        legacy.settle(today: monday.offset(by: 7), rivals: rivals(at: 300), allowSimulatedRewards: true)
        // Historical Comet -> Asteroid result proves the player already reached Comet.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
        object.removeValue(forKey: "promotionRewards")
        var state = try JSONDecoder().decode(LeagueState.self, from: JSONSerialization.data(withJSONObject: object))
        for i in 7..<14 {
            let today = monday.offset(by: i)
            let attempt = try XCTUnwrap(state.open(today: today))
            XCTAssertTrue(state.recordSolve(attempt, seconds: 1, aided: false, today: today))
        }
        let result = try XCTUnwrap(state.settle(today: monday.offset(by: 14), rivals: rivals(at: 300), allowSimulatedRewards: true).first)
        XCTAssertEqual(result.next, .comet)
        XCTAssertEqual(result.photonReward, 20)
    }

    func testInsertedLeagueFirstPromotionStillDoublesForLegacyVeteran() throws {
        let monday = LeagueRulesVersion.expansionMonday
        var state = LeagueState()
        state.join(today: monday)
        state.devSetLeague(.magnetar) // a legacy rank carried across the ten-league cutover
        state.settle(today: monday.offset(by: 21), rivals: rivals(at: 300), allowSimulatedRewards: true)
        XCTAssertEqual(state.league, .protostar)
        for i in 21..<28 {
            let today = monday.offset(by: i)
            let attempt = try XCTUnwrap(state.open(today: today))
            XCTAssertTrue(state.recordSolve(attempt, seconds: 1, aided: false, today: today))
        }
        let result = try XCTUnwrap(state.settle(today: monday.offset(by: 28), rivals: rivals(at: 300), allowSimulatedRewards: true).first)
        XCTAssertEqual(result.next, .hypergiant)
        XCTAssertEqual(result.photonReward, 120, "classic rank is not proof of a previous promotion to Hypergiant")
    }

    func testAClockSetBackNeverReopensAWeek() {
        let monday = day(2026, 12, 21)
        var state = LeagueState()
        state.join(today: monday.offset(by: 7))
        XCTAssertTrue(state.settle(today: monday, rivals: rivals(at: 300)).isEmpty)
        XCTAssertEqual(state.triesLeft(today: monday), 0)
        XCTAssertNil(state.open(today: monday))
    }

    func testStateSurvivesASaveRoundTrip() throws {
        let today = day(2026, 12, 22)
        var state = LeagueState()
        state.join(today: today)
        let attempt = try XCTUnwrap(state.open(today: today))
        state.recordSolve(attempt, seconds: 321, aided: false, today: today)
        let decoded = try JSONDecoder().decode(LeagueState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
    }

    func testATryRunsOnTheRealClock() {
        let today = day(2026, 12, 22)
        var state = LeagueState()
        state.join(today: today)
        let attempt = state.startAttempt(today: today)!
        XCTAssertNil(state.elapsed(attempt, at: 5_000), "the clock waits for the board")
        state.markOpened(attempt, at: 5_000)
        state.markOpened(attempt, at: 5_050) // reopening never restarts it
        XCTAssertEqual(state.elapsed(attempt, at: 5_090.7), 90)
        // However long the player paused or left the game, the time since the board opened counts.
        XCTAssertTrue(state.recordSolve(attempt, at: 5_600, played: 420, aided: false, today: today))
        XCTAssertEqual(state.day(today).bestSeconds, 600)
        XCTAssertNil(state.day(today).openedAt)
        XCTAssertNil(state.elapsed(attempt, at: 6_000), "a solved try has no clock")
    }

    func testSettingTheClockBackNeverShortensATry() {
        let today = day(2026, 12, 22)
        var state = LeagueState()
        state.join(today: today)
        let first = state.open(today: today)!
        // The clock went back an hour mid-try: the game's own count of play still holds.
        XCTAssertTrue(state.recordSolve(first, at: opened + 100, played: 700, aided: false, today: today))
        XCTAssertEqual(state.day(today).bestSeconds, 700)
        // Set back to before the board even showed: the solve doesn't count at all.
        let second = state.open(today: today)!
        XCTAssertFalse(state.recordSolve(second, at: opened - 3_600, played: 5, aided: false, today: today))
        XCTAssertEqual(state.day(today).bestSeconds, 700)
    }

    func testSettingTheDateBackNeverReopensAMissedDay() {
        let monday = day(2026, 12, 21)
        var state = LeagueState()
        state.join(today: monday.offset(by: 2))
        XCTAssertEqual(state.triesLeft(today: monday), 0)
        XCTAssertNil(state.open(today: monday))
        XCTAssertEqual(state.triesLeft(today: monday.offset(by: 2)), 8)
        state.settle(today: monday.offset(by: 3), rivals: rivals(at: 300))
        XCTAssertEqual(state.triesLeft(today: monday.offset(by: 2)), 0, "a later day was seen")
    }

    func testThePuzzleIdNeedsNoBoard() {
        let attempt = LeagueAttempt(day: day(2026, 12, 23), number: 3)
        XCTAssertEqual(LeagueRound.puzzleID(for: attempt), LeagueRound.puzzle(for: attempt).id)
    }

    func testSavesWithMissingFieldsStillLoad() throws {
        let state = try JSONDecoder().decode(LeagueState.self, from: Data("{}".utf8))
        XCTAssertEqual(state, LeagueState())
        let record = try JSONDecoder().decode(LeagueDay.self, from: Data(#"{"triesUsed":2,"later":true}"#.utf8))
        XCTAssertEqual(record.triesUsed, 2)
        XCTAssertNil(record.openedAt)
    }

    // MARK: Games

    func testLeagueGamesHaveNoHintsAndNoCheck() {
        let attempt = LeagueAttempt(day: day(2026, 12, 22), number: 1)
        var session = GameSession(puzzle: LeagueRound.puzzle(for: attempt), leagueAttempt: attempt)
        XCTAssertNil(session.nextHint)
        session.recordHint()
        XCTAssertEqual(session.hintsUsed, 0)
        let open = (0..<session.puzzle.cellCount).first { !session.isGiven($0) }!
        let wrong = session.puzzle.kind == .nonogram ? (session.puzzle.solution[open] == 1 ? 0 : 1)
            : (session.puzzle.solution[open] == 1 ? 2 : 1)
        session.set(open, to: wrong)
        XCTAssertEqual(session.clearMistakes(), 0)
        XCTAssertEqual(session.entries[open], wrong, "Check never runs in a league game")

        // An ordinary game keeps its hints.
        var plain = GameSession(puzzle: session.puzzle)
        plain.recordHint()
        XCTAssertEqual(plain.hintsUsed, 1)
    }
}
