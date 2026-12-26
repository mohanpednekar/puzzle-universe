import Foundation
import Observation
import PuzzleCore
import XCTest
@testable import PuzzleUniverse

/// Dev mode plays on its own save and clock, and never touches the player's progress.
final class DevModeTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "DevModeTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private let realToday = DayKey(year: 2026, month: 12, day: 22)

    @MainActor
    private func makeDev() -> (DevModeController, ProgressStore, Purchases) {
        let store = ProgressStore(defaults: defaults)
        let purchases = Purchases(backend: TestStoreBackend(defaults: defaults))
        let today = realToday
        let dev = DevModeController(defaults: defaults, realNow: { today.date().addingTimeInterval(12 * 3600) },
                                     available: true)
        dev.attach(store: store, purchases: purchases)
        return (dev, store, purchases)
    }

    @MainActor
    func testVerifiedWeeklyFixtureSelectsCrownSkyOnlyInIsolatedSave() throws {
        let week = LeagueWeek(containing: DayKey(year: 2027, month: 2, day: 8))
        let scope = CanonicalScope(cloudUser: "test-cloud", gamePlayer: "test-player", environment: .internalTest)
        let key = try XCTUnwrap(LeagueScoring.playerKey(for: scope.gamePlayer))
        var state = LeagueState()
        state.devUseWeeklyLeagues(today: week.monday, playerKey: key)
        state.devSetLeague(.singularity)
        let friday = week.monday.offset(by: 4)
        let start = CanonicalCalendar.globalLeague.boundary(of: week.monday)
        let end = CanonicalCalendar.globalLeague.boundary(of: week.next.monday)
        let slots = try XCTUnwrap(state.weeklyLedger).announced
        for slot in slots {
            let ledger = try XCTUnwrap(state.weeklyLedger)
            let entry = try XCTUnwrap(state.weeklyEntry)
            let now = start.addingTimeInterval(4 * 86_400 + Double(slot.number * 600))
            let attempt = try XCTUnwrap(ledger.preview(slot, at: now.timeIntervalSince1970, entry: entry))
            let wrapper = LeagueAttempt(scored: .init(weekly: attempt))
            XCTAssertTrue(state.startScoredAttempt(wrapper, today: friday, at: now.timeIntervalSince1970))
            var session = GameSession(puzzle: attempt.puzzle, leagueAttempt: wrapper)
            if attempt.puzzle.kind == .maze { session.drawMaze(MazePath.solution(in: attempt.puzzle)) }
            else { for cell in 0..<attempt.puzzle.cellCount where attempt.puzzle.givens[cell] == nil {
                session.set(cell, to: attempt.puzzle.solution[cell])
            } }
            XCTAssertTrue(session.completed)
            XCTAssertTrue(state.recordScoredSolve(session, today: friday, at: now.addingTimeInterval(120).timeIntervalSince1970))
        }
        let ledger = try XCTUnwrap(state.weeklyLedger)
        let proof = WeeklyLeagueStanding(scope: scope, boardID: "fixture-v4", week: week, league: .singularity,
            start: start, end: end, observedAt: end, population: 1,
            entries: [.init(player: scope.gamePlayer, points: ledger.total,
                context: WeeklyLeagueStanding.context(week: week, league: .singularity), submittedAt: end.addingTimeInterval(-60))])
        let settled = try WeeklyLeagueSettlement.applying(evidence: proof, to: state, wallet: TokenBank(since: end),
                                                          scope: scope, configuredBoardID: "fixture-v4", trustedDate: end)
        var fixture = SaveData()
        fixture.league = settled.state
        fixture.tokens = settled.wallet
        defaults.set(try JSONEncoder().encode(fixture), forKey: ProgressStore.devSaveKey)
        let store = ProgressStore(defaults: defaults)
        store.now = { end }
        let championID = WeeklyLeagueHonors.championSkyID
        let policy = AccessPolicy(entitlements: .none)
        XCTAssertEqual(Sky.shown(championID, milestonesReached: [], policy: policy, journeyHonors: store.journeyHonors), .cosmos)
        store.switchSave(to: ProgressStore.devSaveKey)
        XCTAssertEqual(store.tokensNow.earned, 200)
        XCTAssertEqual(store.journeyHonors.filter { $0.kind == .cosmosTrophy }.count, 1)
        let earned = try XCTUnwrap(store.journeyHonors.first { $0.id == championID })
        XCTAssertEqual(earned.kind, .animatedTheme)
        store.settings.sky = earned.id
        let shown = Sky.shown(store.settings.sky, milestonesReached: [], policy: policy, journeyHonors: store.journeyHonors)
        XCTAssertEqual(shown.id, championID)
        XCTAssertTrue(shown.isAnimatedJourney)
        store.switchSave(to: ProgressStore.playerSaveKey)
        XCTAssertFalse(store.journeyHonors.contains { $0.id == championID })
        XCTAssertEqual(store.tokensNow.earned, 0)
        XCTAssertEqual(Sky.shown(championID, milestonesReached: [], policy: policy, journeyHonors: store.journeyHonors), .cosmos)
    }

    @MainActor
    func testLocalLeaguePracticeRequiresCompletionButGrantsNoCompetitiveBenefit() async throws {
        let store = ProgressStore(defaults: defaults)
        let monday = LeagueRulesVersion.expansionMonday
        store.now = { monday.date().addingTimeInterval(12 * 3600) }
        await store.settleLeague(today: monday)
        XCTAssertFalse(store.league.hasJoined)
        XCTAssertEqual(store.tokensNow.leagueBonus, 0)
        let attempt = try XCTUnwrap(store.nextLeagueAttempt(today: monday))
        XCTAssertTrue(store.startLeagueAttempt(attempt))
        XCTAssertFalse(store.league.hasJoined)
        let puzzle = LeagueRound.puzzle(for: attempt)
        var session = GameSession(puzzle: puzzle, leagueAttempt: attempt)
        XCTAssertFalse(store.recordLeagueSolve(session))
        XCTAssertFalse(store.league.hasJoined)
        if puzzle.kind == .maze { session.drawMaze(MazePath.solution(in: puzzle)) }
        else { for cell in 0..<puzzle.cellCount where puzzle.givens[cell] == nil {
            session.set(cell, to: puzzle.solution[cell])
        } }
        XCTAssertTrue(session.completed)
        XCTAssertTrue(store.recordLeagueSolve(session))
        XCTAssertTrue(store.league.hasJoined)
        XCTAssertEqual(store.tokensNow.leagueBonus, 0)
        let restored = ProgressStore(defaults: defaults)
        restored.now = store.now
        XCTAssertTrue(restored.league.hasJoined)
        XCTAssertEqual(restored.tokensNow.leagueBonus, 0)
        XCTAssertFalse(restored.recordLeagueSolve(session), "the same completion cannot count twice")
        let nextWeek = monday.offset(by: 7)
        restored.now = { nextWeek.date().addingTimeInterval(12 * 3600) }
        let settled = await restored.settleLeague(today: nextWeek)
        XCTAssertTrue(settled)
        XCTAssertEqual(restored.tokensNow.earned, 0)
        XCTAssertEqual(restored.tokensNow.leagueBonus, 0)
        XCTAssertFalse(restored.league.results.isEmpty)
        XCTAssertTrue(restored.league.results.allSatisfy { $0.photonReward == 0 && $0.rankedPopulation == nil })
        XCTAssertFalse(restored.achievements.isEarned(.promoted))
    }

    @MainActor
    func testLocalPracticeRolloverCannotBlockSoloOrAccrueBonus() async throws {
        let store = ProgressStore(defaults: defaults)
        let monday = LeagueRulesVersion.expansionMonday
        var league = LeagueState()
        league.join(today: monday)
        league.devSetLeague(.asteroid)
        store.editSave {
            $0.league = league
            $0.tokens = TokenBank(stored: 10, since: monday.date(), purchased: 50, leagueBonus: 10)
        }
        let later = monday.offset(by: 21)
        store.now = { later.date() }
        XCTAssertTrue(store.walletReady)
        XCTAssertTrue(store.spendTokens(1), "solo spending must not depend on a simulated rank")
        await store.settleLeague(today: later)
        XCTAssertTrue(store.walletReady)
        XCTAssertFalse(store.league.hasJoined)
        XCTAssertEqual(store.tokensNow.leagueBonus, 0)
        XCTAssertEqual(store.tokensNow.stored, 9, "the unverified old capacity cannot accrue extra Photons")
        XCTAssertEqual(store.tokensNow.purchased, 50)
        XCTAssertTrue(store.spendTokens(9))
        XCTAssertTrue(store.refillFromReserve())
        XCTAssertEqual(store.tokensNow.purchased, 40)
        XCTAssertEqual(store.tokensNow.earned, 0)
        let restored = ProgressStore(defaults: defaults)
        restored.now = store.now
        await restored.settleLeague(today: later)
        XCTAssertFalse(restored.league.hasJoined)
        XCTAssertEqual(restored.tokensNow.reserve, 40, "settlement cannot replay rewards")
    }

    @MainActor
    func testProgressResetRetainsCoreAndVaultWithoutPracticeBonus() {
        let store = ProgressStore(defaults: defaults)
        let monday = LeagueRulesVersion.expansionMonday
        var league = LeagueState()
        league.join(today: monday)
        league.devSetLeague(.asteroid)
        store.editSave {
            $0.league = league
            $0.tokens = TokenBank(stored: 10, since: monday.date(), purchased: 50, earned: 8, leagueBonus: 10)
        }
        store.now = { monday.date().addingTimeInterval(12 * 3600) }
        XCTAssertEqual(store.tokensNow.stored, 10)
        store.resetAll()
        XCTAssertEqual(store.tokensNow.stored, 10)
        XCTAssertEqual(store.tokensNow.reserve, 58)
        XCTAssertTrue(store.league.hasJoined)
    }

    @MainActor
    func testExistingExcessAndVaultArePreservedWhenPracticeBonusIsRetired() {
        let store = ProgressStore(defaults: defaults)
        let date = LeagueRulesVersion.expansionMonday.date()
        store.now = { date }
        store.editSave { $0.tokens = TokenBank(stored: 17, since: date, purchased: 50, earned: 8, leagueBonus: 10) }
        let later = date.addingTimeInterval(86_400)
        store.now = { later }
        XCTAssertEqual(store.tokensNow.stored, 17)
        XCTAssertEqual(store.tokensNow.leagueBonus, 0)
        XCTAssertEqual(store.tokensNow.purchased, 50)
        XCTAssertEqual(store.tokensNow.earned, 8)
        XCTAssertTrue(store.spendTokens(7))
        XCTAssertEqual(store.tokensNow.stored, 10)
    }

    @MainActor
    func testPracticeAdmissionIgnoresEntitlementsAndBothPhotonBalances() async throws {
        let monday = LeagueRulesVersion.expansionMonday
        let options: [(Entitlements, TokenPlan)] = [(.none, .standard), (.init(ownsOdyssey: true), .standard), (.init(hasPlus: true), .infinity)]
        var reference: LeagueAttempt?
        for (entitlements, plan) in options {
            let name = "PracticeParity-" + UUID().uuidString
            let isolated = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { isolated.removePersistentDomain(forName: name) }
            let store = ProgressStore(defaults: isolated)
            let date = monday.date().addingTimeInterval(12 * 3600)
            store.now = { date }
            store.setTokenPlan(plan)
            store.editSave { $0.tokens = TokenBank(stored: 0, since: date, plan: plan, purchased: 50, earned: 20) }
            _ = await store.settleLeague(today: monday)
            let attempt = try XCTUnwrap(store.nextLeagueAttempt(today: monday))
            if let reference { XCTAssertEqual(attempt, reference) } else { reference = attempt }
            XCTAssertEqual(GameAdmission.access(.league(attempt), store: store, policy: AccessPolicy(entitlements: entitlements)), .free)
            XCTAssertNil(GameAdmission.attempt(.league(attempt), store: store))
            XCTAssertTrue(store.startLeagueAttempt(attempt))
            let puzzle = LeagueRound.puzzle(for: attempt)
            var session = GameSession(puzzle: puzzle, leagueAttempt: attempt)
            if puzzle.kind == .maze { session.drawMaze(MazePath.solution(in: puzzle)) }
            else { for cell in 0..<puzzle.cellCount where puzzle.givens[cell] == nil { session.set(cell, to: puzzle.solution[cell]) } }
            XCTAssertTrue(session.completed)
            XCTAssertTrue(store.recordLeagueSolve(session))
            XCTAssertEqual(store.tokensNow.stored, 0)
            XCTAssertEqual(store.tokensNow.purchased, 50)
            XCTAssertEqual(store.tokensNow.earned, 20)
            XCTAssertEqual(store.tokensNow.leagueBonus, 0)
        }
    }

    @MainActor
    func testUnverifiedRankCacheDiscardedEvenSignedOut() {
        let prefix = ProgressStore.playerSaveKey
        let keys = [prefix + ".friend-times", prefix + ".friend-pending",
                    prefix + ".sent-streak.test-player", "logiverse.league-players.practice"]
        for key in keys { defaults.set("unverified score", forKey: key) }
        defaults.set("keep", forKey: "unrelated")
        _ = ProgressStore(defaults: defaults)
        for key in keys { XCTAssertNil(defaults.object(forKey: key)) }
        XCTAssertEqual(defaults.string(forKey: "unrelated"), "keep")
    }

    @MainActor
    func testDevSaveLeavesThePlayersProgressAlone() async {
        let (dev, store, _) = makeDev()
        XCTAssertEqual(store.saveKey, ProgressStore.playerSaveKey)
        dev.setActive(true)
        XCTAssertEqual(store.saveKey, ProgressStore.devSaveKey)
        await dev.solveAllDailies()
        XCTAssertFalse(store.dailyCompleted(realToday).isEmpty)
        dev.setActive(false)
        XCTAssertEqual(store.saveKey, ProgressStore.playerSaveKey)
        XCTAssertTrue(store.dailyCompleted(realToday).isEmpty)
    }

    @MainActor
    func testLeavingDevModeMidBatchStopsItBeforeThePlayersSave() async {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        let batch = Task { await dev.solveAllDailies() }
        // Leave as soon as the batch has started its first puzzle.
        await Task.yield()
        dev.setActive(false)
        await batch.value
        XCTAssertEqual(store.saveKey, ProgressStore.playerSaveKey)
        XCTAssertEqual(store.dailySolvedCount(realToday), 0, "nothing reaches the player's save")
    }

    @MainActor
    func testTokenShortcutsSetTheBank() {
        let (dev, store, _) = makeDev()
        dev.setTokens(0)
        XCTAssertEqual(store.tokensNow.stored, 10, "nothing changes without the dev save")
        dev.setActive(true)
        dev.setTokens(0)
        XCTAssertEqual(store.tokensNow.stored, 0)
        dev.setTokens(99)
        XCTAssertEqual(store.tokensNow.stored, 10)
    }

    @MainActor
    func testControlsDoNothingWithoutTheDevSave() async {
        let (dev, store, _) = makeDev()
        await dev.solveAllDailies()
        dev.skip(days: 3)
        XCTAssertTrue(store.dailyCompleted(realToday).isEmpty)
        XCTAssertEqual(dev.dayOffset, 0)
    }

    @MainActor
    func testLeagueControlsMoveTheLadderAndEndTheWeek() async {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        dev.moveLeague(by: 1)
        XCTAssertEqual(store.league.league, .comet)
        dev.setLeagueBest(seconds: 120)
        XCTAssertEqual(store.league.day(realToday).bestSeconds, 120)
        dev.skipToNextLeagueWeek()
        let monday = DayKey(date: store.now())
        XCTAssertEqual(monday.isoWeekday, 1)
        await store.settleLeague(today: monday)
        XCTAssertEqual(store.league.unseenResult?.league, .comet, "the week ended and was settled")
        dev.leaveLeague()
        XCTAssertFalse(store.league.hasJoined)
        dev.setActive(false)
        XCTAssertFalse(store.league.hasJoined, "the player's own save never joined")
    }

    @MainActor
    func testTimeSkipMovesTheGameDateAndBack() {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        let revision = store.clockRevision
        dev.skip(days: 7)
        XCTAssertEqual(DayKey(date: store.now()), realToday.offset(by: 7))
        XCTAssertGreaterThan(store.clockRevision, revision)
        dev.backToRealDate()
        XCTAssertEqual(DayKey(date: store.now()), realToday)
        dev.skip(days: 1)
        dev.setActive(false)
        XCTAssertEqual(DayKey(date: store.now()), realToday, "Leaving dev mode restores the real date")
    }

    @MainActor
    func testStreakOneShortReachesTheMilestoneWithTodaysSolve() async {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        dev.streakOneShort(of: 7)
        XCTAssertEqual(store.streak(today: realToday).current, 6)
        XCTAssertTrue(store.streak(today: realToday).milestonesReached.isEmpty)
        await dev.clearNextLevel()
        let streak = store.streak(today: realToday)
        XCTAssertEqual(streak.current, 7)
        XCTAssertEqual(streak.milestonesReached, [7])
        XCTAssertEqual(streak.keysEarned, 1)
    }

    @MainActor
    func testFillingTheSkyEarnsTheSampleRewards() {
        let (dev, store, _) = makeDev()
        dev.fillSky(days: 31)
        XCTAssertTrue(store.publicSky(today: realToday).stars.isEmpty, "only the dev save can be filled")
        dev.setActive(true)
        dev.fillSky(days: 31)
        XCTAssertEqual(store.publicSky(today: realToday), .sample(days: 31, endingOn: realToday.offset(by: -1)))
        dev.clearStreak()
        XCTAssertTrue(store.publicSky(today: realToday).stars.isEmpty)
    }

    @MainActor
    func testOneMorePerfectDayMakesAGalaxyAndAStarburst() async {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        dev.oneDayShortOfGroups()
        let before = store.publicSky(today: realToday)
        XCTAssertEqual(before.supernovae.count, 6)
        XCTAssertTrue(before.galaxies.isEmpty && before.starbursts.isEmpty)
        await dev.solveAllDailies()
        let after = store.publicSky(today: realToday)
        XCTAssertEqual(after.galaxies.count, 1)
        XCTAssertEqual(after.starbursts.count, 1)
    }

    @MainActor
    func testMissingYesterdaySpendsAFreeze() {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        dev.streakOneShort(of: 9) // 8 days ending yesterday; without yesterday, 7 earn a freeze
        dev.missYesterday()
        let streak = store.streak(today: realToday)
        XCTAssertEqual(streak.frozenDays, [realToday.offset(by: -1)])
    }

    @MainActor
    func testPretendPlusAndPacksEndWithDevMode() {
        let (dev, store, purchases) = makeDev()
        XCTAssertFalse(purchases.hasPlus)
        dev.setActive(true)
        XCTAssertEqual(store.saveKey, ProgressStore.devSaveKey)
        dev.setPlus(true)
        dev.setAllPacks(true)
        dev.setOdyssey(true)
        XCTAssertTrue(purchases.hasPlus)
        XCTAssertTrue(purchases.ownsOdyssey)
        XCTAssertEqual(purchases.ownedPacks.count, PackCatalog.bundled.packs.count)
        dev.setActive(false)
        XCTAssertFalse(purchases.hasPlus)
        XCTAssertFalse(purchases.ownsOdyssey)
        XCTAssertTrue(purchases.ownedPacks.isEmpty)
        XCTAssertEqual(store.saveKey, ProgressStore.playerSaveKey)
    }

    @MainActor
    func testAGameLeftOpenAcrossASaveSwitchNeverWritesToTheOtherSave() async throws {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        let game = GameModel(route: .daily(.sudoku, realToday), store: store)
        await game.load()
        let puzzle = try XCTUnwrap(game.puzzle)
        dev.setActive(false)
        game.stop()
        game.solveForDev()
        XCTAssertNil(store.savedSession(id: puzzle.id), "The dev game must not be saved into the player's save")
        XCTAssertTrue(store.dailyCompleted(realToday).isEmpty)
    }

    @MainActor
    func testEmptyingTheDevSaveDropsTheOpenGame() async throws {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        let game = GameModel(route: .daily(.sudoku, realToday), store: store)
        await game.load()
        let puzzle = try XCTUnwrap(game.puzzle)
        let cell = try XCTUnwrap((0..<puzzle.cellCount).first { puzzle.givens[$0] == nil })
        game.tap(cell)
        game.enter(puzzle.solution[cell])
        dev.resetDevSave()
        game.stop()
        XCTAssertNil(store.savedSession(id: puzzle.id), "An emptied dev save stays empty")
    }

    @MainActor
    func testTurningDevModeOnKeepsThePlayersUnsavedMoves() async throws {
        let (dev, store, _) = makeDev()
        let game = GameModel(route: .daily(.sudoku, realToday), store: store)
        await game.load()
        let puzzle = try XCTUnwrap(game.puzzle)
        let cell = try XCTUnwrap((0..<puzzle.cellCount).first { puzzle.givens[$0] == nil })
        game.tap(cell)
        game.enter(puzzle.solution[cell])
        dev.setActive(true)
        game.stop()
        dev.setActive(false)
        XCTAssertEqual(store.gameToContinue?.entries[cell], puzzle.solution[cell])
    }

    @MainActor
    func testSolveFinishesTheOpenGameThroughTheRealCompletion() async throws {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        let game = GameModel(route: .daily(.sudoku, realToday), store: store)
        await game.load()
        defer { game.stop() }
        dev.activeGame = game
        XCTAssertTrue(dev.canSolveOpenPuzzle)
        dev.solveOpenPuzzle()
        XCTAssertTrue(game.showCompletion)
        XCTAssertFalse(game.isNewBest, "A dev solve never sets a best time")
        XCTAssertEqual(store.dailyCompleted(realToday), [.sudoku])
    }

    @MainActor
    func testOpenGameRegistrationInvalidatesQuickSolve() async throws {
        let (dev, store, _) = makeDev()
        dev.setActive(true)
        let game = GameModel(route: .daily(.sudoku, realToday), store: store)
        await game.load()
        defer { game.stop() }
        XCTAssertNotNil(game.session)
        let registered = expectation(description: "The minimized dock sees a newly registered game")
        withObservationTracking {
            XCTAssertFalse(dev.canSolveOpenPuzzle)
        } onChange: {
            registered.fulfill()
        }
        dev.activeGame = game
        await fulfillment(of: [registered], timeout: 1)
        XCTAssertTrue(dev.gameOnScreen)
        XCTAssertTrue(dev.canSolveOpenPuzzle)

        let removed = expectation(description: "The minimized dock sees the game leave")
        withObservationTracking {
            XCTAssertTrue(dev.canSolveOpenPuzzle)
        } onChange: {
            removed.fulfill()
        }
        dev.activeGame = nil
        await fulfillment(of: [removed], timeout: 1)
        XCTAssertFalse(dev.gameOnScreen)
        XCTAssertFalse(dev.canSolveOpenPuzzle)
        dev.setActive(false)
        dev.activeGame = game
        XCTAssertFalse(dev.canSolveOpenPuzzle, "Normal play never exposes a mutable shortcut")
    }

    // MARK: Contextual panel

    func testEachTabShowsItsOwnControlsAndTheAlwaysOnes() {
        for tab in AppTab.allCases {
            let context = DevScreen.context(tab: tab, game: nil)
            XCTAssertEqual(context, [DevScreen(tab)])
            XCTAssertTrue(DevSection.save.isShown(in: context, showAll: false))
            XCTAssertTrue(DevSection.time.isShown(in: context, showAll: false))
            XCTAssertFalse(DevSection.openPuzzle.isShown(in: context, showAll: false))
            XCTAssertFalse(DevSection.rawSave.isShown(in: context, showAll: false))
        }
        let league = DevScreen.context(tab: .league, game: nil)
        XCTAssertTrue(DevSection.league.isShown(in: league, showAll: false))
        XCTAssertFalse(DevSection.ladder.isShown(in: league, showAll: false))
        XCTAssertFalse(DevSection.expedition.isShown(in: league, showAll: false))
    }

    func testAGameShowsThePuzzleAndWhereItBelongs() {
        let daily = DevScreen.context(tab: .worlds, game: .daily(.sudoku, DayKey(year: 2026, month: 12, day: 23)))
        XCTAssertEqual(daily, [.puzzle, .today])
        XCTAssertTrue(DevSection.openPuzzle.isShown(in: daily, showAll: false))
        XCTAssertTrue(DevSection.ladder.isShown(in: daily, showAll: false))
        XCTAssertFalse(DevSection.collections.isShown(in: daily, showAll: false))
        let pack = DevScreen.context(tab: .today, game: .pack(PackLevelRef(packID: "x", index: 0)))
        XCTAssertEqual(pack, [.puzzle, .worlds])
    }

    func testAResumedGameShowsTheControlsOfWhereItWasStarted() {
        let daily = DevScreen.home(daily: true, league: false, expedition: false)
        XCTAssertEqual(DevScreen.context(tab: .worlds, game: .resume("x"), savedIn: daily), [.puzzle, .today])
        let planet = DevScreen.home(daily: false, league: false, expedition: true)
        XCTAssertEqual(DevScreen.context(tab: .today, game: .resume("x"), savedIn: planet), [.puzzle, .expedition])
        let level = DevScreen.home(daily: false, league: false, expedition: false)
        XCTAssertEqual(DevScreen.context(tab: .today, game: .resume("x"), savedIn: level), [.puzzle, .worlds])
        XCTAssertEqual(DevScreen.home(daily: false, league: true, expedition: false), .league)
    }

    func testShowAllShowsEverySection() {
        let context = DevScreen.context(tab: .profile, game: nil)
        for section in DevSection.allCases {
            XCTAssertTrue(section.isShown(in: context, showAll: true), "\(section)")
        }
        XCTAssertTrue(DevSection.allCases.contains { !$0.isShown(in: context, showAll: false) })
    }
    @MainActor
    func testReadOnlyVisualPreviewsLeaveNormalSaveBytesAndClockUnchanged() throws {
        let (dev, store, purchases) = makeDev()
        XCTAssertFalse(dev.isActive)
        store.flush()
        let saved = try XCTUnwrap(defaults.data(forKey: ProgressStore.playerSaveKey))
        let clock = store.clockRevision
        let generation = store.saveGeneration
        let wallet = store.tokensNow
        let plus = purchases.hasPlus
        let odyssey = purchases.ownsOdyssey
        // These are the actual presentation factories used by the native preview,
        // with inert completion callbacks and no store or network dependency.
        for difficulty in DailyChallenge.tiers {
            let flight = DevPreviewFlight.daily(difficulty, journey: true)
            XCTAssertNil(flight.departure)
            XCTAssertNil(flight.arrival)
            XCTAssertEqual(flight.duration(reduceMotion: true), FlightPath.reducedDuration)
            flight.onHidden()
            flight.onFinish()
        }
        for league in League.allCases where league.up != nil {
            let flight = try XCTUnwrap(DevPreviewFlight.promotion(from: league, journey: false))
            XCTAssertNil(flight.departure)
            XCTAssertNil(flight.arrival)
            XCTAssertEqual(flight.duration(reduceMotion: true), FlightPath.reducedDuration)
            flight.onHidden()
            flight.onFinish()
        }
        XCTAssertEqual(defaults.data(forKey: ProgressStore.playerSaveKey), saved)
        XCTAssertNil(defaults.data(forKey: ProgressStore.devSaveKey))
        XCTAssertEqual(store.clockRevision, clock)
        XCTAssertEqual(store.saveGeneration, generation)
        XCTAssertEqual(store.tokensNow, wallet)
        XCTAssertEqual(purchases.hasPlus, plus)
        XCTAssertEqual(purchases.ownsOdyssey, odyssey)
        XCTAssertEqual(store.saveKey, ProgressStore.playerSaveKey)
        XCTAssertFalse(dev.isActive)
    }

    func testDevCategoriesFollowLiveContextButShowAllExposesEverySection() {
        let league = DevCategory.available(in: [.league], showAll: false)
        XCTAssertTrue(league.contains(.league))
        XCTAssertTrue(league.contains(.save))
        XCTAssertTrue(league.contains(.previews))
        XCTAssertFalse(league.contains(.advanced))
        XCTAssertFalse(league.contains(.daily))
        XCTAssertEqual(DevCategory.preferred(in: [.today, .puzzle]), .puzzle)
        XCTAssertEqual(DevCategory.preferred(in: [.league]), .league)
        let all = DevCategory.available(in: [.league], showAll: true)
        XCTAssertEqual(Set(all.flatMap(\.sections)), Set(DevSection.allCases))
        XCTAssertTrue(all.contains(.advanced))
    }

    @MainActor
    func testJourneyChapterPreviewNeverTouchesPlayerSaveOrVault() {
        let (dev, store, _) = makeDev()
        let original = store.saveSnapshot
        dev.previewJourney(.odyssey)
        XCTAssertEqual(store.journeyChapter, .inception)
        dev.setActive(true)
        let beforeReserve = store.tokensNow.reserve
        for chapter in JourneyChapter.allCases {
            dev.previewJourney(chapter)
            XCTAssertEqual(store.journeyChapter, chapter)
            XCTAssertEqual(store.tokensNow.reserve, beforeReserve)
        }
        XCTAssertTrue(store.journeyHonors.contains { $0.kind == .prestigeHonor })
        dev.setActive(false)
        XCTAssertEqual(store.journeyChapter, .inception)
        XCTAssertEqual(store.saveSnapshot.packsSolved, original.packsSolved)
        XCTAssertEqual(store.saveSnapshot.journeyHonors, original.journeyHonors)
    }

}
