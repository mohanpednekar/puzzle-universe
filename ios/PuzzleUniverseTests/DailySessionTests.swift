import Foundation
import PuzzleCore
import XCTest
@testable import PuzzleUniverse

final class DailySessionTests: XCTestCase {
    @MainActor
    func testPaidDailyHeadStartRequiresQualifyingSolveAndNeverFabricatesTime() throws {
        let suite = "DailyHeadStart-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let day = DayKey(year: 2027, month: 1, day: 4)
        let store = ProgressStore(defaults: defaults)
        store.now = { day.date() }
        let free = AccessPolicy(entitlements: .none)
        let eternity = AccessPolicy(entitlements: .init(ownsOdyssey: true))
        let infinity = AccessPolicy(entitlements: .init(hasPlus: true))
        store.applyDailyHeadStart(free, on: day)
        XCTAssertEqual(store.currentDailyTier(day), .beginner)
        store.applyDailyHeadStart(eternity, on: day)
        XCTAssertEqual(store.currentDailyTier(day), .easy)
        XCTAssertEqual(store.dailyPreclearedTiers(day), [.beginner])
        XCTAssertTrue(store.dailyProgressionCleared(day, tier: .beginner))
        XCTAssertFalse(store.dailyCleared(day, tier: .beginner))
        XCTAssertEqual(store.dailySolvedCount(day), 0)
        XCTAssertEqual(store.dailyStardustCount(day), 0)
        XCTAssertFalse(store.hasDailyStar(day))
        XCTAssertEqual(store.stats(for: .sudoku).bestTimes, [:])
        store.applyDailyHeadStart(infinity, on: day)
        XCTAssertEqual(store.currentDailyTier(day), .medium)
        XCTAssertEqual(store.dailyPreclearedTiers(day), [.beginner, .easy])
        XCTAssertEqual(store.openDailyTiers(day), [.beginner, .easy, .medium])
        // A skipped puzzle remains genuinely playable and records its first actual solve.
        let gridKinds: Set<PuzzleKind> = [.sudoku, .latinSquare, .takuzu, .futoshiki, .skyscrapers,
                                         .jigsawSudoku, .sumCages, .cageMath, .kropki]
        for seed in UInt64(0)..<500 {
            store.playerSeed = seed
            let lunar = Set(store.dailyKinds(day, tier: .beginner))
            if lunar.contains(.sudoku) && !lunar.intersection(gridKinds).subtracting([.sudoku]).isEmpty &&
                store.dailyKinds(day, tier: .medium).contains(.sudoku) { break }
        }
        XCTAssertTrue(store.dailyKinds(day, tier: .beginner).contains(.sudoku))
        XCTAssertTrue(store.dailyKinds(day, tier: .medium).contains(.sudoku))
        let extra = try XCTUnwrap(store.dailyExtras(day, tier: .easy).first { gridKinds.contains($0) })
        let extraBoard = DailyChallenge.puzzle(for: extra, day: day, tier: .easy)
        var extraSolve = GameSession(puzzle: extraBoard, dailyDay: day)
        if extraBoard.kind == .maze { extraSolve.drawMaze(MazePath.solution(in: extraBoard)) }
        else { for cell in 0..<extraBoard.cellCount where extraBoard.givens[cell] == nil {
            extraSolve.set(cell, to: extraBoard.solution[cell])
        } }
        extraSolve.elapsed = 15
        XCTAssertTrue(extraSolve.completed)
        XCTAssertTrue(store.recordSolve(extraSolve))
        XCTAssertEqual(store.dailyStardustCount(day), 0, "extras cannot qualify a paid head start")
        XCTAssertFalse(store.hasDailyStar(day))
        let puzzle = DailyChallenge.puzzle(for: .sudoku, day: day, tier: .beginner)
        var session = GameSession(puzzle: puzzle, dailyDay: day)
        for cell in 0..<puzzle.cellCount where puzzle.givens[cell] == nil {
            session.set(cell, to: puzzle.solution[cell])
        }
        session.elapsed = 23
        XCTAssertTrue(store.recordSolve(session))
        XCTAssertEqual(store.dailySolvedCount(day), 1)
        XCTAssertEqual(store.dailyStardustCount(day), 5, "the Lunar solve qualifies Lunar but not Solar")
        XCTAssertTrue(store.dailyPreclearEarned(day, tier: .beginner))
        XCTAssertFalse(store.dailyPreclearEarned(day, tier: .easy))
        XCTAssertTrue(store.hasDailyStar(day))
        XCTAssertEqual(store.dailyTiersCleared(day), 1)
        XCTAssertEqual(store.stats(for: .sudoku).bestTimes[.beginner], 23)
        XCTAssertFalse(store.recordSolve(session), "replay cannot double count actual solves")
        XCTAssertEqual(store.dailyStardustCount(day), 5)
        let secondKind = try XCTUnwrap(store.dailyKinds(day, tier: .beginner).first { $0 != .sudoku && gridKinds.contains($0) })
        let secondBoard = DailyChallenge.puzzle(for: secondKind, day: day, tier: .beginner)
        var second = GameSession(puzzle: secondBoard, dailyDay: day)
        for cell in 0..<secondBoard.cellCount where secondBoard.givens[cell] == nil {
            second.set(cell, to: secondBoard.solution[cell])
        }
        second.elapsed = 31
        XCTAssertTrue(store.recordSolve(second))
        XCTAssertEqual(store.stats(for: secondKind).bestTimes[.beginner], 31)
        XCTAssertEqual(store.dailyStardustCount(day), 5, "another real record cannot duplicate qualified Stardust")
        let stellar = DailyChallenge.puzzle(for: .sudoku, day: day, tier: .medium)
        var higher = GameSession(puzzle: stellar, dailyDay: day)
        for cell in 0..<stellar.cellCount where stellar.givens[cell] == nil {
            higher.set(cell, to: stellar.solution[cell])
        }
        higher.elapsed = 30
        XCTAssertTrue(store.recordSolve(higher))
        XCTAssertEqual(store.dailySolvedCount(day), 3)
        XCTAssertEqual(store.dailyStardustCount(day), 11, "Stellar activates both skipped tiers and adds one")
        XCTAssertEqual(store.dailyTiersCleared(day), 2)
        XCTAssertTrue(store.tierRewardDays.isEmpty)
        XCTAssertEqual(store.stats(for: .sudoku).bestTimes[.medium], 30)
        store.applyDailyHeadStart(free, on: day)
        XCTAssertEqual(store.dailyPreclearedTiers(day), [.beginner, .easy], "earned head start persists")
        store.flush()
        let restored = ProgressStore(defaults: defaults)
        restored.now = { day.date() }
        XCTAssertEqual(restored.currentDailyTier(day), .medium)
        XCTAssertEqual(restored.dailySolvedCount(day), 3)
        XCTAssertEqual(restored.dailyStardustCount(day), 11)
        XCTAssertTrue(restored.hasDailyStar(day))
        restored.applyDailyHeadStart(infinity, on: day.offset(by: -1))
        XCTAssertTrue(restored.dailyPreclearedTiers(day.offset(by: -1)).isEmpty, "no retroactive archive skips")
        restored.now = { day.offset(by: -1).date() }
        restored.applyDailyHeadStart(infinity, on: day.offset(by: -1))
        XCTAssertTrue(restored.dailyPreclearedTiers(day.offset(by: -1)).isEmpty, "clock rollback cannot grant an earlier head start")
        restored.now = { day.offset(by: 1).date() }
        restored.applyDailyHeadStart(free, on: day.offset(by: 1))
        XCTAssertEqual(restored.currentDailyTier(day.offset(by: 1)), .beginner, "no future skips after expiry")
    }

    @MainActor
    func testArchiveCalendarShowsOnlyCountedStars() {
        let first = DayKey(year: 2027, month: 1, day: 4)
        let missed = first.offset(by: 7)
        let today = missed.offset(by: 7)
        var solves = Dictionary(uniqueKeysWithValues: (0..<7).map {
            let day = first.offset(by: $0)
            return (day, day)
        })
        // Clear the missed day's tier too late to earn a streak star.
        solves[missed] = today
        let streak = Streak.summary(solves: solves, today: today)
        XCTAssertTrue(streak.frozenDays.contains(missed))
        XCTAssertFalse(streak.stars.contains(missed))
        var status = ArchiveDayStatus()
        status.applyRewards(day: missed, clearedTiers: 1, streak: streak)
        XCTAssertNil(status.reward)
        XCTAssertTrue(status.frozen, "a late clear must not hide the freeze")
        status.applyRewards(day: first, clearedTiers: 1, streak: streak)
        XCTAssertEqual(status.reward, .star)
        status.applyRewards(day: missed, clearedTiers: 3, streak: streak)
        XCTAssertEqual(status.reward, .nebula, "larger rewards can still be earned late")
        status.applyRewards(day: missed, clearedTiers: 5, streak: streak)
        XCTAssertEqual(status.reward, .supernova)
    }

    @MainActor
    func testContinueRetainsDailyIdentityAfterAppReloadAndRestart() async throws {
        let suite = "DailySessionTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // A day under the ladder rules, where one puzzle isn't a streak day.
        let day = DayKey(year: 2027, month: 1, day: 4)
        let firstStore = ProgressStore(defaults: defaults)
        let first = GameModel(route: .daily(.sudoku, day), store: firstStore)
        await first.load()
        let original = try XCTUnwrap(first.session)
        first.enterOneRightNumber()
        first.stop()

        let secondStore = ProgressStore(defaults: defaults)
        secondStore.now = { day.date() }
        let saved = try XCTUnwrap(secondStore.gameToContinue)
        let continued = GameModel(route: .resume(saved.puzzle.id), store: secondStore)
        await continued.load()
        defer { continued.stop() }
        continued.togglePause()
        XCTAssertEqual(continued.daily, day)
        XCTAssertEqual(continued.session?.puzzle.id, original.puzzle.id)
        continued.restart()
        XCTAssertEqual(continued.session?.dailyDay, day)
        let puzzle = try XCTUnwrap(continued.puzzle)
        for i in 0..<puzzle.cellCount where puzzle.givens[i] == nil {
            continued.tap(i)
            continued.enter(puzzle.solution[i])
        }
        XCTAssertEqual(secondStore.dailyCompleted(day), [.sudoku])
        XCTAssertEqual(secondStore.stats(for: .sudoku).solved, 1)
        // One puzzle isn't the day's star: clearing a whole set of five is.
        XCTAssertEqual(secondStore.dailyStreak(today: day), 0)
        secondStore.clearDailySet(day)
        XCTAssertEqual(secondStore.dailyStreak(today: day), 1)
    }

    /// Continue is for a game whose clock has started: a puzzle that was only opened never shows,
    /// and doesn't push out an earlier one that was played.
    @MainActor
    func testContinueWaitsForTheClockToStart() async throws {
        let (store, _, clean) = try freshStore("continue-started")
        defer { clean() }
        let day = DayKey(year: 2027, month: 1, day: 4)
        let sudoku = try await play(.daily(.sudoku, day), store, moves: false)
        XCTAssertNil(store.gameToContinue, "only opened")
        XCTAssertNotNil(store.savedSession(id: sudoku), "still kept")
        XCTAssertTrue(store.unfinishedGames(of: .sudoku).isEmpty)
        try await play(.daily(.sudoku, day), store, moves: true)
        XCTAssertEqual(store.gameToContinue?.puzzle.id, sudoku)
        try await play(.daily(.futoshiki, day), store, moves: false)
        XCTAssertEqual(store.gameToContinue?.puzzle.id, sudoku, "the played game stays on offer")
    }

    /// Waving Continue away keeps the game as it was, lasts across a restart of the app and a look
    /// at the puzzle, and ends once the player plays it again. Another game shows as usual.
    @MainActor
    func testHidingContinueKeepsTheGame() async throws {
        let (store, reopen, clean) = try freshStore("continue-hidden")
        defer { clean() }
        let day = DayKey(year: 2027, month: 1, day: 4)
        let sudoku = try await play(.daily(.sudoku, day), store, moves: true)
        let before = try XCTUnwrap(store.savedSession(id: sudoku))
        store.hideFromContinue(id: sudoku)
        XCTAssertNil(store.gameToContinue)
        XCTAssertEqual(store.savedSession(id: sudoku), before, "board, notes and time are untouched")
        store.flush()

        let later = reopen()
        XCTAssertNil(later.gameToContinue, "still hidden after a restart")
        XCTAssertEqual(later.savedSession(id: sudoku), before)
        XCTAssertEqual(later.unfinishedGames(of: .sudoku).map(\.puzzle.id), [sudoku], "its planet still offers it")

        // From its own place it opens paused, as it was left. Looking at it isn't playing it.
        let again = GameModel(route: .daily(.sudoku, day), store: later)
        await again.load()
        XCTAssertTrue(again.isPaused)
        XCTAssertEqual(again.session?.entries, before.entries)
        again.stop()
        XCTAssertNil(later.gameToContinue)

        let futoshiki = try await play(.daily(.futoshiki, day), later, moves: true)
        XCTAssertEqual(later.gameToContinue?.puzzle.id, futoshiki, "another game shows")
        later.clearSession(id: futoshiki)
        XCTAssertNil(later.gameToContinue, "and the hidden one stays hidden")

        let resumed = GameModel(route: .daily(.sudoku, day), store: later)
        await resumed.load()
        resumed.togglePause()
        resumed.secondPassed()
        resumed.stop()
        XCTAssertEqual(later.gameToContinue?.puzzle.id, sudoku, "played again, so it's back")
    }

    /// Looking at an older game, hidden or not, leaves the one played last on offer.
    @MainActor
    func testLookingAtAnOlderGameKeepsTheLatestOne() async throws {
        let (store, _, clean) = try freshStore("continue-looking")
        defer { clean() }
        let day = DayKey(year: 2027, month: 1, day: 4)
        let older = try await play(.daily(.sudoku, day), store, moves: true)
        let latest = try await play(.daily(.futoshiki, day), store, moves: true)
        for hidden in [false, true] {
            if hidden { store.hideFromContinue(id: older) }
            try await play(.daily(.sudoku, day), store, moves: false)
            XCTAssertEqual(store.gameToContinue?.puzzle.id, latest, "hidden: \(hidden)")
        }
    }

    /// Free play makes a new puzzle every time, so an unfinished one is only found by its planet.
    @MainActor
    func testAHiddenFreePlayGameIsFoundByItsPlanet() async throws {
        let (store, _, clean) = try freshStore("continue-free-play")
        defer { clean() }
        let game = try await play(.new(.latinSquare, .beginner), store, moves: true)
        store.hideFromContinue(id: game)
        XCTAssertNil(store.gameToContinue)
        let found = try XCTUnwrap(store.unfinishedGames(of: .latinSquare).first)
        XCTAssertEqual(found.puzzle.id, game)
        let resumed = GameModel(route: .resume(game), store: store)
        await resumed.load()
        XCTAssertEqual(resumed.session?.entries, found.entries)
        resumed.stop()
    }

    /// Looking through many puzzles never pushes out a game that was played.
    @MainActor
    func testOpeningManyPuzzlesKeepsThePlayedOne() async throws {
        let (store, _, clean) = try freshStore("continue-many")
        defer { clean() }
        let day = DayKey(year: 2027, month: 1, day: 4)
        let played = try await play(.daily(.sudoku, day), store, moves: true)
        store.hideFromContinue(id: played)
        for back in 1...14 {
            store.save(GameSession(puzzle: DailyChallenge.puzzle(for: .maze, day: day.offset(by: -back), tier: .beginner)))
        }
        XCTAssertEqual(store.unfinishedGames(of: .sudoku).map(\.puzzle.id), [played])
    }

    /// A store with an empty save, a way to load that save again, and one to delete it.
    @MainActor
    private func freshStore(_ name: String) throws -> (store: ProgressStore, reopen: @MainActor () -> ProgressStore, clean: () -> Void) {
        let suite = "DailySessionTests-\(name)-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (ProgressStore(defaults: defaults), { ProgressStore(defaults: defaults) },
                { defaults.removePersistentDomain(forName: suite) })
    }

    /// Opens a game, makes one move or none, and leaves. Returns the puzzle's id.
    @MainActor
    @discardableResult
    private func play(_ route: GameRoute, _ store: ProgressStore, moves: Bool) async throws -> String {
        let model = GameModel(route: route, store: store)
        await model.load()
        if moves { model.enterOneRightNumber() }
        model.stop()
        return try XCTUnwrap(model.puzzle).id
    }

    /// Days before the ladder keep the old rule, so a streak earned then isn't taken back.
    @MainActor
    func testDaysBeforeTheLadderKeepTheOneDailyRule() throws {
        let suite = "DailySessionTests-legacy-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ProgressStore(defaults: defaults)
        let day = DailyChallenge.ladderStart.offset(by: -1)
        store.now = { day.date() }
        store.recordSolve(.finished(DailyChallenge.puzzle(for: .sudoku, day: day, tier: .easy), dailyDay: day))
        XCTAssertEqual(store.dailyStreak(today: day), 1)
    }

    /// The Today tab opens on the lowest open level still to clear.
    @MainActor
    func testTodayOpensOnTheLevelStillToClear() throws {
        let suite = "DailySessionTests-current-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ProgressStore(defaults: defaults)
        let day = DayKey(year: 2027, month: 1, day: 4)
        store.now = { day.date() }
        for tier in DailyChallenge.tiers {
            XCTAssertEqual(store.currentDailyTier(day), tier)
            store.clearDailySet(day, tier: tier)
        }
        XCTAssertEqual(store.currentDailyTier(day), .expert, "everything cleared stays on the last level")
        // Mastering Lunar opens Solar early, but the day still starts on Lunar.
        store.clearDailySet(day.offset(by: 1))
        store.clearDailySet(day.offset(by: 2))
        XCTAssertTrue(store.openDailyTiers(day.offset(by: 3)).contains(.easy))
        XCTAssertEqual(store.currentDailyTier(day.offset(by: 3)), .beginner)
    }

    /// Clearing a level leaves one clear to fly on from; the ladder that shows it takes it.
    @MainActor
    func testClearingALevelIsHandedOverOnce() throws {
        let suite = "DailySessionTests-clear-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ProgressStore(defaults: defaults)
        let day = DayKey(year: 2027, month: 1, day: 4)
        store.now = { day.date() }
        for kind in store.dailyKinds(day, tier: .beginner) {
            XCTAssertNil(store.levelClear, "not before the fifth")
            store.recordSolve(.finished(DailyChallenge.puzzle(for: kind, day: day, tier: .beginner), dailyDay: day))
        }
        let clear = try XCTUnwrap(store.levelClear)
        XCTAssertEqual(clear, ProgressStore.LevelClear(day: day, level: .beginner, next: .easy))
        XCTAssertTrue(store.takeLevelClear(clear))
        XCTAssertFalse(store.takeLevelClear(clear), "only once")
        XCTAssertNil(store.levelClear)
        // An extra or a replay of a cleared level is no new clear.
        store.clearDailySet(day)
        XCTAssertNil(store.levelClear)
        for tier in DailyChallenge.tiers.dropFirst() { store.clearDailySet(day, tier: tier) }
        XCTAssertEqual(store.levelClear, ProgressStore.LevelClear(day: day, level: .expert, next: nil), "the ladder ends at Cosmic")
    }

    @MainActor
    func testAStartedDailyIsFoundForResuming() throws {
        let suite = "DailySessionTests-saved-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ProgressStore(defaults: defaults)
        let day = DayKey(year: 2027, month: 1, day: 4)
        XCTAssertFalse(store.hasSavedDaily(.sudoku, day: day, tier: .hard))
        store.save(GameSession(puzzle: DailyChallenge.puzzle(for: .sudoku, day: day, tier: .hard), dailyDay: day))
        XCTAssertTrue(store.hasSavedDaily(.sudoku, day: day, tier: .hard))
        XCTAssertFalse(store.hasSavedDaily(.sudoku, day: day, tier: .expert))
        XCTAssertFalse(store.hasSavedDaily(.sudoku, day: day.offset(by: 1), tier: .hard))
    }

    @MainActor
    func testClearingDailyLevelsEarnsLiftoffAndOnlyAnUnaidedSolarEarnsUnaided() throws {
        let suite = "DailySessionTests-levels-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ProgressStore(defaults: defaults)
        store.playerSeed = 1
        let day = DayKey(year: 2027, month: 1, day: 4)
        store.now = { day.date() }
        store.clearDailySet(day)
        XCTAssertTrue(store.achievements.isEarned(.liftoff))

        // Solar with a check on one puzzle: cleared, but not unaided.
        let solar = store.dailyKinds(day, tier: .easy)
        for (i, kind) in solar.enumerated() {
            let puzzle = DailyChallenge.puzzle(for: kind, day: day, tier: .easy)
            var session = GameSession(puzzle: puzzle, dailyDay: day)
            if i == 0 {
                _ = session.clearMistakes()
                XCTAssertEqual(session.checksUsed, 1, "The actual unfinished board received Check")
            }
            if puzzle.kind == .maze { session.drawMaze(MazePath.solution(in: puzzle)) }
            else if puzzle.kind.isMoveBased {
                while !session.completed, let move = MoveRules.nextMove(in: puzzle, entries: session.entries, movesMade: session.movesMade) {
                    session.make(move)
                }
            } else {
                for cell in puzzle.givens.indices where puzzle.givens[cell] == nil {
                    session.set(cell, to: puzzle.solution[cell])
                }
            }
            XCTAssertTrue(session.completed)
            store.recordSolve(session)
        }
        XCTAssertTrue(store.dailyCleared(day, tier: .easy))
        XCTAssertFalse(store.achievements.isEarned(.unaided))

        // The next day's Solar, clean: unaided.
        let next = day.offset(by: 1)
        store.now = { next.date() }
        store.clearDailySet(next)
        store.clearDailySet(next, tier: .easy)
        XCTAssertTrue(store.achievements.isEarned(.unaided))
    }

    @MainActor
    func testTokensPayForAttemptsAndHintsAndAWeekOfStarsGivesAFreeAttempt() throws {
        let suite = "DailySessionTests-tokens-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ProgressStore(defaults: defaults)
        let first = DayKey(year: 2027, month: 1, day: 4)
        for offset in 0..<7 {
            let day = first.offset(by: offset)
            store.now = { day.date() }
            store.clearDailySet(day)
        }
        let today = first.offset(by: 6)
        XCTAssertEqual(store.freeAttemptsLeft(today: today), 1)
        XCTAssertEqual(store.tokensNow.stored, 10)
        XCTAssertTrue(store.spendTokens(try XCTUnwrap(TokenBank.cost(for: .expert))))
        XCTAssertTrue(store.spendTokens(try XCTUnwrap(TokenBank.cost(for: .hard))))
        XCTAssertTrue(store.spendTokens(TokenBank.perHint))
        XCTAssertEqual(store.tokensNow.stored, 4)
        XCTAssertFalse(store.spendTokens(5), "too few spends none")
        XCTAssertEqual(store.tokensNow.stored, 4)
        store.earnAdTokens()
        XCTAssertEqual(store.tokensNow.stored, 9, "an ad gives five")
        store.earnAdTokens()
        XCTAssertEqual(store.tokensNow.stored, 10, "never past ten")
    }

    @MainActor
    func testClearingAPreLadderTierLaterKeepsTheOriginalStar() throws {
        let suite = "DailySessionTests-legacy-late-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ProgressStore(defaults: defaults)
        let day = DailyChallenge.ladderStart.offset(by: -1)
        store.now = { day.date() }
        store.recordSolve(.finished(DailyChallenge.puzzle(for: .sudoku, day: day, tier: .easy), dailyDay: day))
        let later = day.offset(by: 8)
        store.now = { later.date() }
        store.clearDailySet(day)
        XCTAssertEqual(store.streak(today: later).best, 1)
    }

    @MainActor
    func testDailyReplayDoesNotInflateStatsOrBestTime() throws {
        let suite = "DailyReplayTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let day = DayKey(year: 2026, month: 12, day: 21)
        let puzzle = DailyChallenge.puzzle(for: .sudoku, day: day)
        var session = GameSession(puzzle: puzzle, dailyDay: day)
        for i in 0..<puzzle.cellCount where puzzle.givens[i] == nil {
            session.set(i, to: puzzle.solution[i])
        }
        session.elapsed = 60
        let store = ProgressStore(defaults: defaults)
        XCTAssertTrue(store.recordSolve(session))
        store.flush()
        let restored = ProgressStore(defaults: defaults)
        session.elapsed = 1
        XCTAssertFalse(restored.recordSolve(session))
        let stats = restored.stats(for: .sudoku)
        XCTAssertEqual(stats.solved, 1)
        XCTAssertEqual(stats.totalTime, 60)
        XCTAssertEqual(stats.bestTimes[puzzle.difficulty], 60)
    }

    @MainActor
    func testLegacyDailySaveOpenedFromDailyCardGetsIdentity() async throws {
        let suite = "DailyLegacyTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let day = DayKey(year: 2026, month: 12, day: 21)
        let store = ProgressStore(defaults: defaults)
        let puzzle = DailyChallenge.puzzle(for: .sudoku, day: day)
        var legacy = GameSession(puzzle: puzzle)
        let cell = try XCTUnwrap((0..<puzzle.cellCount).first { puzzle.givens[$0] == nil })
        legacy.toggleNote(1, at: cell)
        store.save(legacy)
        let model = GameModel(route: .daily(.sudoku, day), store: store)
        await model.load()
        defer { model.stop() }
        XCTAssertEqual(model.session?.dailyDay, day)
        XCTAssertEqual(model.session?.notes[cell], [1])
    }
}

final class FlightDeckTests: XCTestCase {
    @MainActor
    func testCancellingFlightStopsDepartureWithoutArrival() {
        let recorder = RecordingHapticPlayer()
        let haptics = Haptics(player: recorder, reduceMotion: { false }, clock: { 0 })
        let deck = FlightDeck(haptics: haptics)
        let body = FlightBody { LevelBody(level: .beginner, size: $0) }
        var log: [String] = []
        deck.fly(SpaceFlight(route: .travel(from: body, to: body), title: "Cancel",
                             departure: .launch, arrival: .arrive,
                             onHidden: { log.append("hidden") }, onFinish: { log.append("finished") }))
        deck.cancel()
        deck.cancel()
        XCTAssertEqual(recorder.events, [.launch])
        XCTAssertEqual(recorder.stops, 1)
        XCTAssertEqual(log, ["finished"])
        XCTAssertNil(deck.flight)
    }

    /// A flight that waits for a tap is felt arriving once, waits, and lands only when tapped.
    @MainActor
    func testAFlightThatWaitsArrivesOnceThenLandsOnATap() throws {
        let recorder = RecordingHapticPlayer()
        let haptics = Haptics(player: recorder, reduceMotion: { false }, clock: { 0 })
        let deck = FlightDeck(haptics: haptics)
        let body = FlightBody { LevelBody(level: .beginner, size: $0) }
        var log: [String] = []
        deck.fly(SpaceFlight(route: .travel(from: body, to: body), title: "Wait", grandeur: FlightGrandeur(1),
                             journey: true, waitsForTap: true, departure: .voyage, arrival: .promotedGrand,
                             onHidden: { log.append("hidden") }, onFinish: { log.append("finished") }))
        let id = try XCTUnwrap(deck.flight?.id)
        XCTAssertTrue(deck.carriesScreen(reduceMotion: false), "a journey carries the screen")
        XCTAssertFalse(deck.carriesScreen(reduceMotion: true), "except with Reduce Motion")
        deck.advance(id)
        XCTAssertEqual(log, ["hidden"], "a tap mid-flight skips to the arrival, which waits")
        XCTAssertEqual(recorder.events, [.voyage, .promotedGrand])
        XCTAssertEqual(deck.moment(at: .distantFuture, reduceMotion: false).p, FlightPath.held, "and stays there")
        deck.arrive(id)
        XCTAssertEqual(recorder.events, [.voyage, .promotedGrand], "felt once")
        deck.advance(id)
        XCTAssertNotNil(deck.flight, "the tap on the arrival starts the landing")
        XCTAssertEqual(deck.moment(at: .distantFuture, reduceMotion: false).p, 1)
        deck.finish(id)
        XCTAssertEqual(log, ["hidden", "finished"])
        XCTAssertEqual(recorder.events, [.voyage, .promotedGrand], "landing plays nothing more")
        XCTAssertNil(deck.flight)
    }


    @MainActor
    func testBackgroundStopsHeldArrivalAndRejectsStaleCallbacks() throws {
        let recorder = RecordingHapticPlayer()
        let haptics = Haptics(player: recorder, reduceMotion: { false }, clock: { 0 })
        let deck = FlightDeck(haptics: haptics)
        let body = FlightBody { LevelBody(level: .expert, size: $0) }
        let flight = SpaceFlight(route: .travel(from: body, to: body), title: "Journey",
                                 grandeur: .voyageComplete, journey: true, waitsForTap: true,
                                 departure: .voyage, arrival: .arriveGrand)
        deck.fly(flight)
        deck.arrive(flight.id)
        XCTAssertEqual(recorder.events, [.voyage, .arriveGrand])
        let stops = recorder.stops
        deck.setActive(false)
        XCTAssertEqual(recorder.stops, stops + 1)
        XCTAssertNil(deck.flight)
        deck.arrive(flight.id)
        deck.finish(flight.id)
        deck.fly(flight)
        XCTAssertEqual(recorder.events, [.voyage, .arriveGrand])
        XCTAssertNil(deck.flight)
        deck.setActive(true)
        XCTAssertNil(deck.flight)
    }

    /// Landing, skipping or being overtaken all change the hidden screen once, then finish once.
    @MainActor
    func testAFlightAlwaysHidesThenFinishesOnce() {
        let deck = FlightDeck()
        var log: [String] = []
        func flight(_ name: String) -> SpaceFlight {
            let body = FlightBody { LevelBody(level: .beginner, size: $0) }
            return SpaceFlight(route: .travel(from: body, to: body), title: name,
                               onHidden: { log.append("\(name) hidden") }, onFinish: { log.append("\(name) finished") })
        }
        deck.finish()
        XCTAssertTrue(log.isEmpty, "nothing in the air")
        deck.fly(flight("one"))
        XCTAssertNotNil(deck.flight)
        deck.fly(flight("two"))
        XCTAssertEqual(log, ["one hidden", "one finished"])
        deck.finish()
        deck.finish()
        XCTAssertEqual(log, ["one hidden", "one finished", "two hidden", "two finished"])
        XCTAssertNil(deck.flight)
        log.removeAll()
        deck.fly(flight("cancelled"))
        deck.cancel()
        deck.cancel()
        XCTAssertEqual(log, ["cancelled finished"], "an obsolete flight must not switch the screen")
        XCTAssertNil(deck.flight)
        deck.fly(flight("new"))
        deck.finish()
        XCTAssertEqual(log, ["cancelled finished", "new hidden", "new finished"])
    }
}


final class ShoulderLayoutTests: XCTestCase {
    func testOnlySupportedPortraitSafeAreasUseShoulders() throws {
        // Each shoulder ends at the cutout, so its centre stays clear of the screen's edge.
        let island = try XCTUnwrap(ShoulderLayout(width: 393, height: 759, top: 59, leading: 0, trailing: 0))
        XCTAssertEqual(island.width, 133.5)
        XCTAssertEqual(island.centerY, 29)
        let air = try XCTUnwrap(ShoulderLayout(width: 420, height: 810, top: 68, leading: 0, trailing: 0))
        XCTAssertEqual(air.width, 147)
        XCTAssertEqual(air.centerY, 38)
        XCTAssertEqual(air.targetHeight, 60)
        XCTAssertGreaterThanOrEqual(island.targetHeight, 44)
        let shallow = try XCTUnwrap(ShoulderLayout(width: 350, height: 700, top: 51, leading: 0, trailing: 0))
        XCTAssertGreaterThanOrEqual(shallow.targetHeight, 44)
        XCTAssertGreaterThanOrEqual(shallow.itemWidth, 44)
        XCTAssertGreaterThanOrEqual(shallow.centerY - shallow.targetHeight / 2, 0)
        XCTAssertLessThanOrEqual(shallow.centerY + shallow.targetHeight / 2, 51)
        let notch = try XCTUnwrap(ShoulderLayout(width: 390, height: 763, top: 47, leading: 0, trailing: 0))
        XCTAssertEqual(notch.width, 110)
        XCTAssertEqual(notch.centerY, 23.5)
        let mini = try XCTUnwrap(ShoulderLayout(width: 375, height: 728, top: 50, leading: 0, trailing: 0))
        XCTAssertEqual(mini.width, 82.5)
        XCTAssertNil(ShoulderLayout(width: 375, height: 650, top: 20, leading: 0, trailing: 0))
        XCTAssertNil(ShoulderLayout(width: 780, height: 360, top: 50, leading: 44, trailing: 44))
        XCTAssertNil(ShoulderLayout(width: 768, height: 1024, top: 50, leading: 0, trailing: 0))
        XCTAssertNil(ShoulderLayout(width: 466, height: 678, top: 59, leading: 0, trailing: 0))
        XCTAssertNil(ShoulderLayout(width: 450, height: 630, top: 59, leading: 0, trailing: 0), "Short cover has asymmetric camera")
        XCTAssertNil(ShoulderLayout(width: 320, height: 600, top: 50, leading: 0, trailing: 0))
        XCTAssertNil(ShoulderLayout(width: 390, height: 780, top: 59, leading: 20, trailing: 0))
    }
}


final class NativeNavigationTests: XCTestCase {
    func testNativeTabOrderKeepsRouteIDsAndTrailingLeague() {
        XCTAssertEqual(AppTab.nativeOrder.map(\.rawValue), ["worlds", "expedition", "today", "profile", "league"])
        XCTAssertEqual(Set(AppTab.nativeOrder), Set(AppTab.allCases))
        XCTAssertFalse(NativeResumeAccessory.supported(navigation: .leading, typeSize: .large))
        XCTAssertFalse(NativeResumeAccessory.supported(navigation: .trailing, typeSize: .large))
        XCTAssertFalse(NativeResumeAccessory.supported(navigation: .bottom, typeSize: .accessibility3))
        if #available(iOS 26.1, *) {
            XCTAssertTrue(NativeResumeAccessory.supported(navigation: .bottom, typeSize: .large))
        } else {
            XCTAssertFalse(NativeResumeAccessory.supported(navigation: .bottom, typeSize: .large))
        }
    }
}

final class PhotonReadoutTests: XCTestCase {
    func testPhotonReadoutUsesGameClockAndPreservesOverCapacity() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let bank = TokenBank(stored: 5, since: now.addingTimeInterval(-61))
        XCTAssertEqual(PhotonRefillReadout(bank: bank, now: now)?.minutes, 59)
        XCTAssertEqual(PhotonRefillReadout(bank: bank, now: now)?.compact, "+1 in 59m")
        XCTAssertEqual(PhotonRefillReadout(bank: bank, now: now)?.spoken, "Next Photon in 59 minutes")
        XCTAssertNil(PhotonRefillReadout(bank: TokenBank(stored: 10, since: now), now: now))
        XCTAssertNil(PhotonRefillReadout(bank: TokenBank(stored: 12, since: now), now: now))
    }

    func testPhotonRefillRingTracksExactIntervalNotCapacityOrRoundedMinutes() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let half = TokenBank(stored: 5, since: now.addingTimeInterval(-1800))
        XCTAssertEqual(try XCTUnwrap(PhotonRefillReadout(bank: half, now: now)).fraction, 0.5, accuracy: 0.000001)
        let sameBalance = TokenBank(stored: 5, since: now.addingTimeInterval(-901))
        XCTAssertEqual(try XCTUnwrap(PhotonRefillReadout(bank: sameBalance, now: now)).fraction, 901.0 / 3600, accuracy: 0.000001)
        let infinity = TokenBank(stored: 5, since: now.addingTimeInterval(-600), plan: .infinity)
        XCTAssertEqual(try XCTUnwrap(PhotonRefillReadout(bank: infinity, now: now)).fraction, 0.5, accuracy: 0.000001)
        let next = now.addingTimeInterval(1800)
        XCTAssertEqual(try XCTUnwrap(PhotonRefillReadout(bank: half, now: next)).fraction, 0, accuracy: 0.000001)
        let last = TokenBank(stored: 9, since: now.addingTimeInterval(-1800))
        XCTAssertNil(PhotonRefillReadout(bank: last, now: next), "Final refill leaves no next interval")
        let future = TokenBank(stored: 5, since: now.addingTimeInterval(90))
        XCTAssertEqual(try XCTUnwrap(PhotonRefillReadout(bank: future, now: now)).fraction, 0, "Clock rollback cannot show invented progress")
    }
}
