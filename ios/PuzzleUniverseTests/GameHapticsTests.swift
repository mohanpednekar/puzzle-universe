import Foundation
import PuzzleCore
import XCTest
@testable import PuzzleUniverse

/// Records the events the game asks for instead of vibrating.
@MainActor
final class RecordingHapticPlayer: HapticPlaying {
    private(set) var events: [HapticEvent] = []
    /// How many patterns were cut short.
    private(set) var stops = 0
    private var now: TimeInterval = 0

    /// Clock ticks, counted apart: the real one-second timer can fire during a slow test.
    private(set) var ticks = 0

    func prepare() {}
    func play(_ event: HapticEvent, pattern: HapticPattern) {
        if event == .clockTick { ticks += 1 } else { events.append(event) }
    }
    func stop() { stops += 1 }

    /// A clock that moves a full second per action, so repeat limits never hide an event.
    func tick() -> TimeInterval {
        now += 1
        return now
    }

    func clear() {
        events.removeAll()
        ticks = 0
    }
}

final class GameHapticsTests: XCTestCase {
    @MainActor
    /// Achievements start earned, so each test measures its own moment; pass
    /// `achievementsEarned: false` to see the first solve earn one.
    private func makeGame(_ route: GameRoute, suite: String, achievementsEarned: Bool = true,
                          prepare: (ProgressStore) -> Void = { _ in }) async throws -> (GameModel, ProgressStore, RecordingHapticPlayer) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = ProgressStore(defaults: defaults)
        if achievementsEarned { store.earnAllAchievements() }
        prepare(store)
        let recorder = RecordingHapticPlayer()
        let haptics = Haptics(player: recorder, isEnabled: { store.settings.haptics },
                              reduceMotion: { false }, clock: { recorder.tick() })
        let model = GameModel(route: route, store: store, haptics: haptics)
        await model.load()
        return (model, store, recorder)
    }

    @MainActor
    func testUndoPersistsAllowanceImmediately() async throws {
        let suite = "GameHaptics-undo-persistence"
        let (model, _, _) = try await makeGame(.daily(.sudoku, DayKey(year: 2026, month: 3, day: 4)), suite: suite)
        defer { model.stop() }
        let p = try XCTUnwrap(model.puzzle)
        let cell = try XCTUnwrap(p.givens.firstIndex(where: { $0 == nil }))
        let other = try XCTUnwrap(p.givens.lastIndex(where: { $0 == nil }))
        model.tap(cell)
        model.enter(p.solution[cell])
        model.tap(other)
        model.enter(p.solution[other])
        model.undo() // The latest: free.
        model.undo() // An earlier one adds a second.
        let restored = ProgressStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let saved = try XCTUnwrap(restored.savedSession(id: p.id))
        XCTAssertEqual(saved.undoCount, 2)
        XCTAssertEqual(saved.undoPenaltySeconds, 1)
        XCTAssertEqual(saved.nextUndoPenaltySeconds, 0)
        XCTAssertNil(saved.entries[cell])
    }

    @MainActor
    func testSudokuInteractionsEachHaveTheirOwnFeel() async throws {
        let day = DayKey(year: 2026, month: 3, day: 4)
        let (model, _, haptics) = try await makeGame(.daily(.sudoku, day), suite: "GameHaptics-sudoku")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        let n = puzzle.size

        // A cell whose row holds a given, so we can break the rule on purpose.
        let cell = try XCTUnwrap((0..<puzzle.cellCount).first { c in
            puzzle.givens[c] == nil && (0..<n).contains { puzzle.givens[(c / n) * n + $0] != nil }
        })
        let clash = try XCTUnwrap((0..<n).lazy.compactMap { puzzle.givens[(cell / n) * n + $0] }.first)

        model.tap(cell)
        model.tap(cell) // Already in focus: nothing moves, nothing plays.
        model.toggleNoteMode()
        model.enter(puzzle.solution[cell])
        model.toggleNoteMode()
        model.enter(clash)
        model.erase()
        model.undo()
        model.erase()
        model.check()
        XCTAssertEqual(haptics.events, [.select, .toggle, .mark, .toggle, .conflict, .clear, .undo, .clear, .checkClean])

        haptics.clear()
        model.hint()
        XCTAssertEqual(haptics.events, [.hint])

        // Finish the puzzle: the last move celebrates once and nothing else follows it.
        for c in 0..<puzzle.cellCount where model.session?.entries[c] == nil {
            model.tap(c)
            model.enter(puzzle.solution[c])
        }
        XCTAssertEqual(model.session?.completed, true)
        XCTAssertEqual(haptics.events.last, .solved, "a hinted solve sets no record")
        XCTAssertEqual(haptics.events.filter { $0.spec.tier == .celebration }.count, 1)
    }

    @MainActor
    func testFillingALineFeelsDifferentFromAPlainPlacement() async throws {
        let (model, _, haptics) = try await makeGame(.daily(.sudoku, DayKey(year: 2026, month: 3, day: 5)),
                                                     suite: "GameHaptics-line")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        let row = (0..<puzzle.size).filter { puzzle.givens[$0] == nil }
        XCTAssertGreaterThan(row.count, 1)
        for c in row {
            model.tap(c)
            model.enter(puzzle.solution[c])
        }
        XCTAssertEqual(Array(haptics.events.suffix(2)), [.select, .lineComplete])
    }

    @MainActor
    func testFirstCleanSolveIsAPersonalBest() async throws {
        let (model, _, haptics) = try await makeGame(.new(.futoshiki, .easy), suite: "GameHaptics-best")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        for c in 0..<puzzle.cellCount where puzzle.givens[c] == nil {
            model.tap(c)
            model.enter(puzzle.solution[c])
        }
        XCTAssertEqual(haptics.events.last, .personalBest)
    }

    @MainActor
    func testFirstSolveEarnsAnAchievementAndUnlocksOnce() async throws {
        let (model, store, haptics) = try await makeGame(.new(.futoshiki, .easy), suite: "GameHaptics-achievement",
                                                         achievementsEarned: false)
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        for c in 0..<puzzle.cellCount where puzzle.givens[c] == nil {
            model.tap(c)
            model.enter(puzzle.solution[c])
        }
        XCTAssertEqual(haptics.events.last, .unlock)
        XCTAssertEqual(haptics.events.filter { $0.spec.tier == .celebration }.count, 1)
        XCTAssertTrue(model.newAchievements.contains(.firstLight))
        XCTAssertTrue(store.achievements.isEarned(.firstLight))
        // Announced once, on the completion screen.
        XCTAssertEqual(store.takeUnannouncedAchievements(), [])
    }

    @MainActor
    func testNonogramDragPaintsAndCrossesAreMarks() async throws {
        let (model, _, haptics) = try await makeGame(.new(.nonogram, .easy), suite: "GameHaptics-nonogram")
        defer { model.stop() }
        model.paint(0, isFirst: true)
        model.paint(1, isFirst: false)
        model.endPaint()
        // The first cell lands like a tap on it; the ones dragged over tick.
        XCTAssertEqual(haptics.events.count, 2)
        XCTAssertTrue([HapticEvent.place, .lineComplete, .conflict].contains(haptics.events[0]), "\(haptics.events)")
        XCTAssertTrue([HapticEvent.paint, .lineComplete, .conflict].contains(haptics.events[1]), "\(haptics.events)")

        haptics.clear()
        model.setPaintMode(.cross)
        model.paint(2, isFirst: true)
        model.endPaint()
        XCTAssertEqual(haptics.events.first, .toggle)
        XCTAssertTrue([HapticEvent.mark, .lineComplete, .conflict].contains(haptics.events.last), "\(haptics.events)")
    }

    @MainActor
    private func solve(_ model: GameModel) throws {
        let puzzle = try XCTUnwrap(model.puzzle)
        for c in 0..<puzzle.cellCount where puzzle.givens[c] == nil {
            model.tap(c)
            model.enter(puzzle.solution[c])
        }
        XCTAssertEqual(model.session?.completed, true)
    }

    @MainActor
    func testFinishingAPackIsAFanfareAndOtherLevelsAreSolves() async throws {
        let pack = try XCTUnwrap(PackCatalog.bundled.pack(id: "lo-shu"))
        let last = try XCTUnwrap(pack.levels.last)

        // An ordinary pack level plays the usual celebration and opens the next level.
        let (first, firstStore, firstHaptics) = try await makeGame(.pack(pack.levels[0].ref), suite: "GameHaptics-pack-first")
        defer { first.stop() }
        try solve(first)
        XCTAssertTrue([HapticEvent.solved, .personalBest].contains(firstHaptics.events.last), "\(firstHaptics.events)")
        XCTAssertFalse(first.finishedPack)
        XCTAssertTrue(firstStore.isUnlocked(pack.levels[1].ref))
        XCTAssertFalse(firstStore.isUnlocked(pack.levels[2].ref))
        XCTAssertEqual(first.nextRoute, .pack(pack.levels[1].ref))

        // The last unsolved level completes the pack: that moment plays the pack fanfare, once (HAPTICS.md).
        let (model, store, haptics) = try await makeGame(.pack(last.ref), suite: "GameHaptics-pack-last") { store in
            for level in pack.levels.dropLast() { store.markPackLevelSolved(level.ref) }
        }
        defer { model.stop() }
        XCTAssertEqual(model.puzzle?.kind, .magicSquare)
        XCTAssertEqual(model.session?.packLevel, last.ref)
        try solve(model)
        XCTAssertEqual(haptics.events.last, .packFinished)
        XCTAssertEqual(haptics.events.filter { $0.spec.tier == .celebration }.count, 1)
        XCTAssertTrue(model.finishedPack)
        XCTAssertTrue(store.isComplete(pack))
        XCTAssertNil(store.nextLevel(in: pack))
        XCTAssertEqual(model.nextRoute, .pack(PackLevelRef(packID: "world-v1/lo-shu/1", index: 0)), "the next collection opens on completion")
    }

    @MainActor
    func testChartingAnExpeditionSystemIsAnUnlockOnce() async throws {
        let sudoku = Expedition.packID(for: .sudoku), latin = Expedition.packID(for: .latinSquare)
        let third = PackLevelRef(packID: latin, index: 0)

        // Two sites landed on in Lumen; the third charts the route to Vesper and unlocks.
        let (model, store, haptics) = try await makeGame(.expedition(third), suite: "GameHaptics-expedition") { store in
            store.markPackLevelSolved(PackLevelRef(packID: sudoku, index: 0))
            store.markPackLevelSolved(PackLevelRef(packID: sudoku, index: 1))
        }
        defer { model.stop() }
        XCTAssertEqual(model.puzzle?.kind, .latinSquare)
        XCTAssertEqual(model.session?.packLevel, third)
        XCTAssertEqual(store.expeditionOpenSystems, 1)
        XCTAssertFalse(store.isExpeditionOpen(.takuzu))
        try solve(model)
        XCTAssertEqual(store.expeditionOpenSystems, 2)
        XCTAssertTrue(store.isExpeditionOpen(.takuzu))
        XCTAssertEqual(model.chartedSystem?.id, "vesper")
        XCTAssertEqual(haptics.events.last, .unlock)
        XCTAssertEqual(haptics.events.filter { $0.spec.tier == .celebration }.count, 1, "\(haptics.events)")
        XCTAssertEqual(model.nextRoute, .expedition(PackLevelRef(packID: latin, index: 1)))
        XCTAssertNil(PackCatalog.bundled.pack(id: latin), "an expedition planet is not a pack")

        // Without Odyssey the route is still charted, but nothing opens, so it's an ordinary solve.
        let (locked, lockedStore, lockedHaptics) = try await makeGame(.expedition(third),
                                                                      suite: "GameHaptics-expedition-locked") { store in
            store.markPackLevelSolved(PackLevelRef(packID: sudoku, index: 0))
            store.markPackLevelSolved(PackLevelRef(packID: sudoku, index: 1))
        }
        defer { locked.stop() }
        locked.canEnterSystem = { $0.id == "lumen" }
        try solve(locked)
        XCTAssertEqual(lockedStore.expeditionOpenSystems, 2)
        XCTAssertEqual(locked.chartedSystem?.id, "vesper")
        XCTAssertFalse(lockedHaptics.events.contains(.unlock), "\(lockedHaptics.events)")

        // The next site is an ordinary solve: no new system, no unlock.
        let (next, _, nextHaptics) = try await makeGame(.expedition(PackLevelRef(packID: latin, index: 1)),
                                                        suite: "GameHaptics-expedition-next") { store in
            store.markPackLevelSolved(PackLevelRef(packID: sudoku, index: 0))
            store.markPackLevelSolved(PackLevelRef(packID: sudoku, index: 1))
            store.markPackLevelSolved(third)
        }
        defer { next.stop() }
        try solve(next)
        XCTAssertNil(next.chartedSystem)
        XCTAssertTrue([HapticEvent.solved, .personalBest].contains(nextHaptics.events.last), "\(nextHaptics.events)")
    }

    /// Clears the first tier of each day, on that day, so the streak counts them.
    @MainActor
    private func solveDailies(_ store: ProgressStore, from start: DayKey, count: Int) {
        for offset in 0..<count {
            let day = start.offset(by: offset)
            store.now = { day.date() }
            store.clearDailySet(day)
        }
    }

    /// The tests' player, whose first-tier sets on the days below end in a number grid, so the
    /// last puzzle solves by filling in the answer.
    private static let player: UInt64 = 1

    /// Clears all but the last of the first tier on `day` and returns that last type.
    @MainActor
    private func clearAllButLast(_ store: ProgressStore, on day: DayKey) -> PuzzleKind {
        let kinds = DailyChallenge.kinds(on: day, player: Self.player)
        for kind in kinds.dropLast() {
            store.recordSolve(.finished(DailyChallenge.puzzle(for: kind, day: day), dailyDay: day))
        }
        return kinds.last!
    }

    @MainActor
    func testAWeekOfStarsCelebratesOnce() async throws {
        let start = DayKey(year: 2027, month: 1, day: 1)
        let seventh = start.offset(by: 6)
        // Six days in a row, then the seventh reaches the 7-day milestone and completes a
        // constellation: one celebration leads any badge, personal best or star.
        let seventhLast = try XCTUnwrap(DailyChallenge.kinds(on: seventh, player: Self.player).last)
        let (model, store, haptics) = try await makeGame(.daily(seventhLast, seventh), suite: "GameHaptics-milestone") { store in
            store.playerSeed = Self.player
            self.solveDailies(store, from: start, count: 6)
            store.now = { seventh.date() }
            _ = self.clearAllButLast(store, on: seventh)
        }
        defer { model.stop() }
        XCTAssertEqual(store.streak(today: seventh).milestonesReached, [])
        try solve(model)
        XCTAssertEqual(store.streak(today: seventh).milestonesReached, [7])
        XCTAssertTrue(model.earnedMeteorShower)
        XCTAssertEqual(haptics.events.last, .meteorShower, "the shower on screen leads the badge")
        XCTAssertEqual(haptics.events.filter { $0.spec.tier == .celebration }.count, 1, "\(haptics.events)")

        // The next day extends the streak but earns no second badge. Lunar was mastered
        // after three consecutive clears, so Solar is already open on day eight.
        let eighth = start.offset(by: 7)
        store.now = { eighth.date() }
        let eighthLast = try XCTUnwrap(DailyChallenge.kinds(on: eighth, player: Self.player).last)
        let (next, nextStore, nextHaptics) = try await makeGame(.daily(eighthLast, eighth), suite: "GameHaptics-milestone-next") { fresh in
            fresh.playerSeed = Self.player
            self.solveDailies(fresh, from: start, count: 7)
            fresh.now = { eighth.date() }
            _ = self.clearAllButLast(fresh, on: eighth)
        }
        defer { next.stop() }
        XCTAssertEqual(nextStore.openDailyTiers(eighth), [.beginner, .easy])
        XCTAssertEqual(nextStore.streak(today: eighth).milestonesReached, [7])
        try solve(next)
        XCTAssertNil(next.openedTier)
        XCTAssertEqual(nextStore.openDailyTiers(eighth), [.beginner, .easy])
        XCTAssertEqual(nextStore.streak(today: eighth).current, 8)
        XCTAssertEqual(nextStore.streak(today: eighth).milestonesReached, [7])
        XCTAssertEqual(nextHaptics.events.last, .streakExtended)
        XCTAssertEqual(nextHaptics.events.filter { $0.spec.tier == .celebration }.count, 1, "\(nextHaptics.events)")
    }

    /// Solving the last Lunar daily of a day earns the day's star and opens its Solar tier: felt
    /// once, as the star.
    @MainActor
    func testFinishingADailyTierUnlocksTheNext() async throws {
        // The tests' player's last Lunar type that day is a number grid.
        let day = DayKey(year: 2027, month: 3, day: 18)
        let kinds = DailyChallenge.kinds(on: day, player: Self.player)
        let last = try XCTUnwrap(kinds.last)
        let (model, store, haptics) = try await makeGame(.daily(last, day), suite: "GameHaptics-tier") { store in
            store.playerSeed = Self.player
            store.now = { day.date() }
            _ = self.clearAllButLast(store, on: day)
        }
        defer { model.stop() }
        XCTAssertEqual(store.openDailyTiers(day), [.beginner])
        try solve(model)
        XCTAssertEqual(store.openDailyTiers(day), [.beginner, .easy])
        XCTAssertEqual(model.openedTier, .easy)
        XCTAssertTrue(model.earnedStar, "clearing the first five is the day's streak star")
        XCTAssertFalse(model.earnedTierReward)
        XCTAssertEqual(haptics.events.last, .streakExtended)
        XCTAssertEqual(haptics.events.filter { $0.spec.tier == .celebration }.count, 1, "\(haptics.events)")
        XCTAssertEqual(store.dailySolvedCount(day), kinds.count)
    }

    /// Clearing Solar opens Stellar with no star to its name; clearing Stellar earns the Nebula.
    @MainActor
    func testLaterTiersUnlockAndTheThirdEarnsItsReward() async throws {
        let day = DayKey(year: 2027, month: 3, day: 18)
        let tiers = DailyChallenge.tiers
        for (index, expected) in [(1, HapticEvent.unlock), (2, .tierReward)] {
            let kinds = DailyChallenge.kinds(on: day, tier: tiers[index], player: Self.player)
            let last = try XCTUnwrap(kinds.last)
            let (model, _, haptics) = try await makeGame(.daily(last, day, tier: tiers[index]), suite: "GameHaptics-tier-\(index)") { store in
                store.playerSeed = Self.player
                store.now = { day.date() }
                for tier in tiers.prefix(index) { store.clearDailySet(day, tier: tier) }
                for kind in kinds.dropLast() {
                    store.recordSolve(.finished(DailyChallenge.puzzle(for: kind, day: day, tier: tiers[index]), dailyDay: day))
                }
            }
            defer { model.stop() }
            XCTAssertTrue(model.solveForDev())
            XCTAssertEqual(model.earnedTierReward, index == 2)
            XCTAssertEqual(haptics.events.last, expected, "\(haptics.events)")
            XCTAssertEqual(haptics.events.filter { $0.spec.tier == .celebration }.count, 1, "\(haptics.events)")
        }
    }

    // MARK: The service

    @MainActor
    func testLeavingACelebrationEndsItAndFreesTheNextHaptic() {
        let recorder = RecordingHapticPlayer()
        var now: TimeInterval = 0
        let haptics = Haptics(player: recorder, isEnabled: { true }, reduceMotion: { false }, clock: { now })
        haptics.play(.fullClearGroup)
        now = 0.5
        haptics.play(.confirm)
        XCTAssertEqual(recorder.events, [.fullClearGroup], "nothing smaller plays over it")
        haptics.stop(.solved)
        XCTAssertEqual(recorder.stops, 0, "only the event that is playing can be ended")
        haptics.stop(.fullClearGroup)
        haptics.play(.confirm)
        XCTAssertEqual(recorder.stops, 1)
        XCTAssertEqual(recorder.events, [.fullClearGroup, .confirm])
        haptics.stop(.fullClearGroup)
        XCTAssertEqual(recorder.stops, 1)
    }

    @MainActor
    func testALandingReplacesWhatIsLeftOfItsFlight() {
        let recorder = RecordingHapticPlayer()
        var now: TimeInterval = 0
        let haptics = Haptics(player: recorder, isEnabled: { true }, reduceMotion: { false }, clock: { now })
        haptics.play(.launch)
        now = 1
        haptics.play(.arrive)
        XCTAssertEqual(recorder.stops, 1, "skipped mid-flight: the rumble gives way")
        now = 10
        haptics.play(.launch)
        now = 10 + FlightPath.duration
        haptics.play(.arrive)
        XCTAssertEqual(recorder.stops, 1, "flown to the end: the rumble was already over")
        XCTAssertEqual(recorder.events, [.launch, .arrive, .launch, .arrive])
    }

    /// Clearing an old day's first tier after its repair window opens the next tier but adds no
    /// star to the streak, so the completion screen doesn't announce one.
    @MainActor
    func testALateTierClearEarnsNoStar() async throws {
        let day = DayKey(year: 2027, month: 3, day: 18)
        let later = day.offset(by: 8)
        let last = try XCTUnwrap(DailyChallenge.kinds(on: day, player: Self.player).last)
        let (model, store, _) = try await makeGame(.daily(last, day), suite: "GameHaptics-late") { store in
            store.playerSeed = Self.player
            store.now = { later.date() }
            _ = self.clearAllButLast(store, on: day)
        }
        defer { model.stop() }
        try solve(model)
        XCTAssertEqual(model.openedTier, .easy)
        XCTAssertFalse(model.earnedStar)
        XCTAssertTrue(store.publicSky(today: later).stars.isEmpty)
    }

    @MainActor
    func testMagicSquareLinesIncludeDiagonals() async throws {
        let (model, _, haptics) = try await makeGame(.new(.magicSquare, .hard), suite: "GameHaptics-magic")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        let n = puzzle.size
        let diagonal = (0..<n).map { $0 * n + $0 }
        let open = diagonal.filter { puzzle.givens[$0] == nil }
        // Fill the diagonal; if that also completes a row or column the event is the same.
        for c in open {
            model.tap(c)
            model.enter(puzzle.solution[c])
        }
        if !open.isEmpty, model.session?.completed == false {
            XCTAssertEqual(haptics.events.last, .lineComplete, "\(haptics.events)")
        }
    }

    @MainActor
    func testMazeGestureCannotCrossPauseSameSeedRestartOrSaveReplacement() async throws {
        let (model, store, haptics) = try await makeGame(.new(.maze, .beginner), suite: "Maze-gesture-fence")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        let route = MazePath.solution(in: puzzle)
        let action = CanonicalBoardAction.mazeDraw(cells: Array(route.prefix(2)))
        let paused = try XCTUnwrap(model.beginMazeGesture())
        model.pause()
        model.isPaused = false
        model.mazeAction(action, gestureElapsed: 1, gesture: paused)
        XCTAssertTrue(model.session?.mazeEdges.isEmpty == true)
        XCTAssertFalse(model.clockRunning)
        let restarted = try XCTUnwrap(model.beginMazeGesture())
        model.restart()
        XCTAssertEqual(model.puzzle?.id, puzzle.id)
        model.mazeAction(action, gestureElapsed: 1, gesture: restarted)
        XCTAssertTrue(model.session?.mazeEdges.isEmpty == true)
        let cancelled = try XCTUnwrap(model.beginMazeGesture())
        model.cancelMazeGesture(cancelled)
        model.mazeAction(action, gestureElapsed: 1, gesture: cancelled)
        XCTAssertTrue(model.session?.mazeEdges.isEmpty == true)
        haptics.clear()
        let accepted = try XCTUnwrap(model.beginMazeGesture())
        model.mazeAction(action, gestureElapsed: 1, gesture: accepted)
        XCTAssertEqual(model.session?.mazeEdges.count, 1)
        XCTAssertEqual(model.session?.elapsed, 1)
        let before = model.session
        model.mazeAction(.mazeDraw(cells: Array(route.prefix(3))), gestureElapsed: 1, gesture: accepted)
        XCTAssertEqual(model.session, before, "a consumed gesture cannot be replayed")
        let replaced = try XCTUnwrap(model.beginMazeGesture())
        store.replaceSave(with: SaveData())
        model.mazeAction(.mazeDraw(cells: Array(route.prefix(3))), gesture: replaced)
        XCTAssertEqual(model.session, before)
    }

    @MainActor
    func testMazePathIsPlacedClearedAndPainted() async throws {
        let (model, _, haptics) = try await makeGame(.new(.maze, .easy), suite: "GameHaptics-maze")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        // Discover a genuine generated route from its visible open-side masks.
        let start = try XCTUnwrap(puzzle.givens.indices.first { puzzle.givens[$0] != nil && $0 % puzzle.size == 0 })
        let end = try XCTUnwrap(puzzle.givens.indices.first { puzzle.givens[$0] != nil && $0 != start })
        var queue = [[start]], seen: Set<Int> = [start], path: [Int] = []
        while !queue.isEmpty {
            let route = queue.removeFirst(), cell = route.last!
            if cell == end { path = route; break }
            for next in MazePath.neighbors(of: cell, in: puzzle) where seen.insert(next).inserted { queue.append(route + [next]) }
        }
        XCTAssertGreaterThan(path.count, 3)
        let edge = MazeEdge(path[0], path[1])
        model.mazeAction(.mazeRemove(edge))
        XCTAssertTrue(haptics.events.isEmpty)
        model.mazeAction(.mazeDraw(cells: Array(path.prefix(2))))
        model.mazeAction(.mazeDraw(cells: Array(path.prefix(2))))
        model.mazeAction(.mazeRemove(edge))
        XCTAssertEqual(haptics.events, [.paint, .clear])
        haptics.clear()
        model.mazeAction(.mazeDraw(cells: path))
        XCTAssertEqual(model.session?.completed, true)
        XCTAssertEqual(haptics.events.filter { $0.spec.tier == .celebration }.count, 1)
        XCTAssertEqual(haptics.events.last?.spec.tier, .celebration)
    }

    @MainActor
    func testPegJumpsFeelLikeMovesAndPickingUpIsASelect() async throws {
        let (model, _, haptics) = try await makeGame(.new(.pegSolitaire, .medium), suite: "GameHaptics-peg")
        defer { model.stop() }
        let session = try XCTUnwrap(model.session)
        // The first jump of a winning line, so Check afterwards finds nothing to undo.
        let move = try XCTUnwrap(MoveRules.nextMove(in: session.puzzle, entries: session.entries, movesMade: 0))
        model.tap(move.from)
        XCTAssertEqual(model.selected, move.from)
        model.tap(move.to)
        XCTAssertEqual(model.session?.movesMade, 1)
        XCTAssertEqual(model.selected, move.to, "the jumping peg stays picked up")
        XCTAssertEqual(haptics.events.first, .select)
        XCTAssertTrue([HapticEvent.move, .stuck].contains(haptics.events.last), "\(haptics.events)")

        haptics.clear()
        model.check()
        model.hint()
        XCTAssertEqual(haptics.events.first, .checkClean)
        XCTAssertTrue([HapticEvent.hint, .solved, .personalBest].contains(haptics.events.last), "\(haptics.events)")
    }

    @MainActor
    func testSowingAPitIsAMove() async throws {
        let (model, _, haptics) = try await makeGame(.new(.sowing, .easy), suite: "GameHaptics-sowing")
        defer { model.stop() }
        let move = try XCTUnwrap(model.session?.legalMoves.first)
        model.tap(move.from)
        XCTAssertEqual(model.session?.movesMade, 1)
        XCTAssertEqual(haptics.events.count, 1)
        XCTAssertTrue([HapticEvent.move, .stuck].contains(haptics.events.last), "\(haptics.events)")

        // The store and empty pits do nothing.
        haptics.clear()
        model.tap(0)
        XCTAssertEqual(model.session?.movesMade, 1)
        XCTAssertEqual(haptics.events, [])
    }

    @MainActor
    func testChoosingAndPlacingShapePieces() async throws {
        let (model, _, haptics) = try await makeGame(.new(.shapeFit, .easy), suite: "GameHaptics-shapes")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        model.choosePiece(2)
        XCTAssertEqual(model.brush, 2)
        XCTAssertEqual(haptics.events, [.toggle])

        // Place piece 2 where it belongs: the last square completes the piece.
        haptics.clear()
        let cells = (0..<puzzle.cellCount).filter { puzzle.solution[$0] == 2 }
        for cell in cells { model.tap(cell) }
        XCTAssertEqual(haptics.events.last, .lineComplete, "\(haptics.events)")
        XCTAssertEqual(model.session?.completedGroups, [1])
        model.tap(cells[0])
        XCTAssertEqual(haptics.events.last, .clear)
    }

    @MainActor
    func testQueensArePlacedCrossedAndCleared() async throws {
        let (model, _, haptics) = try await makeGame(.new(.queens, .medium), suite: "GameHaptics-queens")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        let n = puzzle.size

        // A queen on its own square completes its row and column.
        let right = try XCTUnwrap((0..<puzzle.cellCount).first { puzzle.solution[$0] == 1 && puzzle.givens[$0] == nil })
        model.tap(right)
        XCTAssertEqual(model.session?.entries[right], 1)
        XCTAssertEqual(haptics.events.last, .lineComplete, "\(haptics.events)")
        model.tap(right)
        XCTAssertEqual(model.session?.entries[right], 0)
        XCTAssertEqual(haptics.events.last, .mark)
        model.tap(right)
        XCTAssertNil(model.session?.entries[right])
        XCTAssertEqual(haptics.events.last, .clear)

        // A queen beside a given queen is attacked: felt once the player leaves it there.
        let given = try XCTUnwrap((0..<puzzle.cellCount).first { puzzle.givens[$0] == 1 })
        let attacked = given % n == 0 ? given + 1 : given - 1
        haptics.clear()
        model.tap(attacked)
        XCTAssertFalse(haptics.events.contains(.conflict), "\(haptics.events)")
        await model.settlingConflict?.value
        XCTAssertEqual(haptics.events.last, .conflict)

        // Passing through on the way to a cross never warns.
        model.tap(attacked)
        model.tap(attacked)
        haptics.clear()
        model.tap(attacked)
        model.tap(attacked)
        await model.settlingConflict?.value
        XCTAssertEqual(model.session?.entries[attacked], 0)
        XCTAssertEqual(haptics.events.last, .mark)
        XCTAssertFalse(haptics.events.contains(.conflict), "\(haptics.events)")

        // Pausing before it is felt drops it; resuming doesn't bring it back.
        model.tap(attacked)
        haptics.clear()
        model.tap(attacked)
        let pending = try XCTUnwrap(model.settlingConflict)
        model.togglePause()
        await pending.value
        model.togglePause()
        XCTAssertFalse(haptics.events.contains(.conflict), "\(haptics.events)")

        // Rules, ads and background use the direct pause property, not togglePause.
        model.tap(attacked)
        model.tap(attacked)
        haptics.clear()
        model.tap(attacked)
        let directPause = try XCTUnwrap(model.settlingConflict)
        model.isPaused = true
        model.isPaused = false
        await directPause.value
        XCTAssertFalse(haptics.events.contains(.conflict), "\(haptics.events)")
    }

    /// Binary Puzzle steps sun, moon, empty: a moon that breaks a rule is on the way to an empty
    /// cell as often as not, so it waits like a sun does.
    @MainActor
    func testAMoonWarnsOnlyWhenLeftThere() async throws {
        // This fixed seed has no immediately conflicting moon beside its givens. Build
        // our own conflict via three consecutive editable cells instead of assuming one.
        let puzzle = PuzzleGenerator.generate(kind: .takuzu, difficulty: .medium, seed: 108)
        let (model, _, haptics) = try await makeGame(.resume(puzzle.id), suite: "GameHaptics-moon") {
            $0.save(GameSession(puzzle: puzzle))
        }
        defer { model.stop() }
        if model.isPaused { model.togglePause() }
        let n = puzzle.size
        let start = try XCTUnwrap((0..<n).flatMap { r in
            (0..<(n - 2)).map { r * n + $0 }
        }.first { i in (i...i + 2).allSatisfy { puzzle.givens[$0] == nil } })
        for other in start...start + 1 {
            model.tap(other)
            model.tap(other)
        }
        let cell = start + 2
        model.tap(cell) // sun
        haptics.clear()
        model.tap(cell) // moon
        XCTAssertEqual(model.session?.entries[cell], 0)
        XCTAssertTrue(model.conflicts.contains(cell))
        XCTAssertFalse(haptics.events.contains(.conflict), "\(haptics.events)")
        let pending = try XCTUnwrap(model.settlingConflict)
        model.tap(cell) // empty, before it was felt
        await pending.value
        await model.settlingConflict?.value
        XCTAssertFalse(haptics.events.contains(.conflict), "\(haptics.events)")

        model.tap(cell)
        model.tap(cell)
        await model.settlingConflict?.value
        XCTAssertEqual(haptics.events.last, .conflict, "left on the moon")
    }

    @MainActor
    func testPaintingAMapRegionIsOnePlacement() async throws {
        let (model, _, haptics) = try await makeGame(.new(.mapColouring, .easy), suite: "GameHaptics-map")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        let cell = try XCTUnwrap((0..<puzzle.cellCount).first { puzzle.givens[$0] == nil })
        let region = (0..<puzzle.cellCount).filter { puzzle.regions[$0] == puzzle.regions[cell] }

        model.choosePiece(puzzle.solution[cell] == 2 ? 3 : 2)
        model.choosePiece(puzzle.solution[cell])
        XCTAssertEqual(haptics.events, [.toggle, .toggle])
        haptics.clear()
        model.tap(cell)
        XCTAssertTrue(region.allSatisfy { model.session?.entries[$0] == puzzle.solution[cell] })
        // A map with one open region is solved by that tap.
        if model.session?.completed == true { return }
        XCTAssertEqual(haptics.events, [.place])
        model.tap(cell)
        XCTAssertTrue(region.allSatisfy { model.session?.entries[$0] == nil })
        XCTAssertEqual(haptics.events.last, .clear)
        // A colour that matches a given neighbour breaks the rule.
        let n = puzzle.size
        if let pair = (0..<puzzle.cellCount).lazy.compactMap({ i -> (Int, Int)? in
            guard puzzle.givens[i] == nil else { return nil }
            let next = [i - n, i + n, i % n > 0 ? i - 1 : -1, i % n < n - 1 ? i + 1 : -1]
                .first { (0..<puzzle.cellCount).contains($0) && puzzle.givens[$0] != nil }
            return next.map { (i, $0) }
        }).first, let colour = puzzle.givens[pair.1] {
            model.choosePiece(colour)
            model.tap(pair.0)
            XCTAssertEqual(haptics.events.last, .conflict)
        }
    }

    @MainActor
    func testKnightsTourNumbersArePlacedAndOutOfReachIsAConflict() async throws {
        let (model, _, haptics) = try await makeGame(.new(.knightsTour, .medium), suite: "GameHaptics-knight")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        // An open square whose number follows a given one: the right number is a plain place.
        let cell = try XCTUnwrap((0..<puzzle.cellCount).first { c in
            puzzle.givens[c] == nil && puzzle.givens.contains(puzzle.solution[c] - 1)
        })
        model.tap(cell)
        model.enter(puzzle.solution[cell])
        XCTAssertEqual(haptics.events.last, .place)
        // Writing the given number's own value again repeats it: a conflict.
        model.erase()
        let given = try XCTUnwrap(puzzle.givens.compactMap { $0 }.first)
        model.enter(given)
        XCTAssertEqual(haptics.events.last, .conflict)
    }

    @MainActor
    func testStorehouseSowingIsAMoveFromYourRowOnly() async throws {
        let (model, _, haptics) = try await makeGame(.new(.storehouseSowing, .easy), suite: "GameHaptics-storehouse")
        defer { model.stop() }
        let puzzle = try XCTUnwrap(model.puzzle)
        // The top row can't be sown.
        let n = puzzle.size
        if let top = (0..<(n - 1)).first(where: { (model.session?.entries[$0] ?? 0) > 0 }) {
            model.tap(top)
            XCTAssertEqual(model.session?.movesMade, 0)
            XCTAssertEqual(haptics.events, [])
        }
        let move = try XCTUnwrap(model.session?.legalMoves.first)
        model.tap(move.from)
        XCTAssertEqual(model.session?.movesMade, 1)
        XCTAssertEqual(haptics.events.count, 1)
        XCTAssertTrue([HapticEvent.move, .stuck].contains(haptics.events.last), "\(haptics.events)")
    }

    @MainActor
    func testPickingAPegThenMovingADisc() async throws {
        let (model, _, haptics) = try await makeGame(.new(.towerOfHanoi, .easy), suite: "GameHaptics-hanoi")
        defer { model.stop() }
        let move = try XCTUnwrap(model.session?.legalMoves.first)
        model.tap(move.from)
        XCTAssertEqual(model.selected, move.from)
        XCTAssertEqual(haptics.events, [.select])
        model.tap(move.to)
        XCTAssertEqual(model.session?.movesMade, 1)
        XCTAssertNil(model.selected)
        XCTAssertTrue([HapticEvent.move, .stuck, .solved, .personalBest].contains(haptics.events.last), "\(haptics.events)")
        // Undo restores the disc but selects no peg, so the next tap starts a fresh pick.
        model.undo()
        XCTAssertEqual(model.session?.movesMade, 0)
        XCTAssertNil(model.selected)
        XCTAssertEqual(haptics.events.last, .undo)
    }

    @MainActor
    func testPouringBetweenJugsIsAMove() async throws {
        let (model, _, haptics) = try await makeGame(.new(.waterJugs, .easy), suite: "GameHaptics-jugs")
        defer { model.stop() }
        let move = try XCTUnwrap(model.session?.legalMoves.first)
        model.tap(move.from)
        model.tap(move.to)
        XCTAssertEqual(model.session?.movesMade, 1)
        XCTAssertEqual(haptics.events.first, .select)
        XCTAssertTrue([HapticEvent.move, .stuck, .solved, .personalBest].contains(haptics.events.last), "\(haptics.events)")
    }

    @MainActor
    func testLatinVariantsPlaceNumbersLikeALatinSquare() async throws {
        for kind in [PuzzleKind.skyscrapers, .kropki, .jigsawSudoku, .sumCages, .cageMath] {
            let (model, _, haptics) = try await makeGame(.new(kind, .easy), suite: "GameHaptics-\(kind)")
            defer { model.stop() }
            let puzzle = try XCTUnwrap(model.puzzle)
            let cell = try XCTUnwrap((0..<puzzle.cellCount).first { puzzle.givens[$0] == nil })
            model.tap(cell)
            XCTAssertEqual(haptics.events.last, .select)
            model.enter(puzzle.solution[cell])
            if model.session?.completed == false {
                XCTAssertTrue([HapticEvent.place, .lineComplete].contains(haptics.events.last), "\(kind): \(haptics.events)")
            }
            model.erase()
            XCTAssertTrue([HapticEvent.clear, .solved, .personalBest].contains(haptics.events.last), "\(kind): \(haptics.events)")
        }
    }

    @MainActor
    func testBulbsAndShadesPlaceAndCrossesMark() async throws {
        for kind in [PuzzleKind.lightUp, .loneNumbers] {
            let (model, _, haptics) = try await makeGame(.new(kind, .easy), suite: "GameHaptics-\(kind)")
            defer { model.stop() }
            let puzzle = try XCTUnwrap(model.puzzle)
            let cell = try XCTUnwrap((0..<puzzle.cellCount).first { puzzle.givens[$0] == nil })
            model.tap(cell)
            XCTAssertTrue([HapticEvent.place, .conflict].contains(haptics.events.last), "\(kind): \(haptics.events)")
            model.tap(cell)
            XCTAssertTrue([HapticEvent.mark, .conflict].contains(haptics.events.last), "\(kind): \(haptics.events)")
            model.tap(cell)
            XCTAssertEqual(haptics.events.last, .clear, "\(kind): \(haptics.events)")
        }
    }

    @MainActor
    func testTurningHapticsOffSilencesEverything() async throws {
        let (model, store, haptics) = try await makeGame(.new(.takuzu, .easy), suite: "GameHaptics-off")
        defer { model.stop() }
        store.settings.haptics = false
        let puzzle = try XCTUnwrap(model.puzzle)
        for c in 0..<puzzle.cellCount where puzzle.givens[c] == nil { model.tap(c) }
        model.undo()
        model.togglePause()
        XCTAssertEqual(haptics.events, [])
    }

    // MARK: Leagues

    /// A day soon whose league puzzle uses the number pad, so the test can solve it by tapping.
    private func numberPadLeagueDay() throws -> DayKey {
        let start = DayKey(year: 2027, month: 1, day: 4)
        return try XCTUnwrap((0..<60).lazy.map { start.offset(by: $0) }.first { LeagueRound.kind(on: $0).usesNumberPad })
    }

    @MainActor
    func testLeagueGamesHaveNoHintCheckOrRestartAndTheirTimeCounts() async throws {
        let day = try numberPadLeagueDay()
        let suite = "GameHaptics-league"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = ProgressStore(defaults: defaults)
        let clock = TestClock(day.date().addingTimeInterval(3600 * 12))
        store.now = { clock.now }
        await store.settleLeague(today: day)
        let attempt = try XCTUnwrap(store.nextLeagueAttempt(today: day))
        let recorder = RecordingHapticPlayer()
        let haptics = Haptics(player: recorder, isEnabled: { true }, reduceMotion: { false }, clock: { recorder.tick() })
        let model = GameModel(route: .league(attempt), store: store, haptics: haptics)
        await model.load()
        defer { model.stop() }

        XCTAssertEqual(model.league, attempt)
        // The board waits behind Start: no clock, no try spent, however long the player looks
        // (How to play opens by itself here, the first meeting with this puzzle type).
        XCTAssertTrue(model.rulesDue)
        XCTAssertTrue(model.leagueAwaitingStart)
        XCTAssertTrue(model.isLocked)
        XCTAssertFalse(model.clockRunning)
        clock.now += 60
        XCTAssertNil(store.leagueElapsed(attempt), "opening the board starts no clock")
        XCTAssertEqual(store.league.triesLeft(today: day), League.asteroid.triesPerDay, "opening the board spends no try")
        model.suspend()
        XCTAssertNil(store.savedSession(id: LeagueRound.puzzleID(for: attempt)), "an unstarted board isn't saved")

        model.startLeagueTry()
        XCTAssertFalse(model.leagueAwaitingStart)
        XCTAssertEqual(store.leagueElapsed(attempt), 0)
        XCTAssertTrue(model.clockRunning, "Start starts the clock")
        XCTAssertEqual(store.league.triesLeft(today: day), League.asteroid.triesPerDay - 1)
        XCTAssertEqual(recorder.events, [.countdownGo], "Start is the starting gun")
        XCTAssertFalse(model.hintsAllowed)
        XCTAssertFalse(model.checkAllowed)
        XCTAssertFalse(model.canRestart)
        XCTAssertFalse(model.hintAvailable)
        XCTAssertNil(model.nextRoute)
        model.hint()
        XCTAssertNil(model.check())
        model.restart()
        XCTAssertEqual(recorder.events, [.countdownGo], "Hint, Check and Restart do nothing in a league game")

        let puzzle = try XCTUnwrap(model.puzzle)
        let open = (0..<puzzle.cellCount).filter { puzzle.givens[$0] == nil }
        for (i, c) in open.enumerated() {
            model.tap(c)
            model.enter(puzzle.solution[c])
            if i == 0 {
                // Pausing doesn't stop a league clock: the real time since Start counts.
                model.togglePause()
                clock.now += 300
                model.secondPassed()
                XCTAssertEqual(model.shownElapsed, 300)
                model.togglePause()
            }
        }
        XCTAssertEqual(model.session?.completed, true)
        XCTAssertTrue(model.leagueSolveCounted)
        XCTAssertTrue(model.newAchievements.contains(.firstLight), "a first league solve earns the first-solve achievement")
        XCTAssertEqual(recorder.events.last, .unlock)
        XCTAssertEqual(recorder.events.filter { $0.spec.tier == .celebration }.count, 1)
        XCTAssertEqual(model.session?.elapsed, 300)
        XCTAssertEqual(store.league.day(day).bestSeconds, 300)
        XCTAssertNil(store.league.openAttempt(today: day))
        XCTAssertEqual(store.league.triesLeft(today: day), League.asteroid.triesPerDay - 1)
        XCTAssertNil(store.gameToContinue, "league tries never appear under Continue")
    }

    @MainActor
    func testANewLeagueTryGivesUpTheOneUnderWay() async throws {
        let day = try numberPadLeagueDay()
        let suite = "GameHaptics-league-new-try"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = ProgressStore(defaults: defaults)
        store.now = { day.date().addingTimeInterval(3600 * 12) }
        await store.settleLeague(today: day)
        let quiet = { Haptics(player: RecordingHapticPlayer(), isEnabled: { false }, reduceMotion: { false }, clock: { 0 }) }
        let first = try XCTUnwrap(store.nextLeagueAttempt(today: day))
        let model = GameModel(route: .league(first), store: store, haptics: quiet())
        await model.load()
        model.startLeagueTry()
        let puzzle = try XCTUnwrap(model.puzzle)
        let cell = try XCTUnwrap((0..<puzzle.cellCount).first { puzzle.givens[$0] == nil })
        model.tap(cell)
        model.enter(puzzle.solution[cell])
        model.stop()
        XCTAssertNotNil(store.savedSession(id: puzzle.id))
        XCTAssertEqual(store.league.openAttempt(today: day), first)

        let second = try XCTUnwrap(store.nextLeagueAttempt(today: day))
        XCTAssertEqual(second.number, 2)
        let next = GameModel(route: .league(second), store: store, haptics: quiet())
        await next.load()
        defer { next.stop() }
        XCTAssertEqual(store.league.openAttempt(today: day), first, "opening the next board gives up nothing")
        XCTAssertNotNil(store.savedSession(id: puzzle.id))
        next.startLeagueTry()
        XCTAssertEqual(store.league.openAttempt(today: day), second)
        XCTAssertNil(store.savedSession(id: puzzle.id), "the abandoned board is dropped")
        XCTAssertNotEqual(LeagueRound.puzzle(for: second).id, puzzle.id, "each try is a new board")
    }

    @MainActor
    func testAnOlderTryWithNoClockStartsWithoutSpendingAnother() async throws {
        let day = try numberPadLeagueDay()
        let suite = "GameHaptics-league-older-try"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = ProgressStore(defaults: defaults)
        store.now = { day.date().addingTimeInterval(3600 * 12) }
        await store.settleLeague(today: day)
        // An older version spent the try before its board showed, and never started its clock.
        var state = store.league
        let open = try XCTUnwrap(state.startAttempt(today: day))
        store.editSave { $0.league = state }
        XCTAssertFalse(store.leagueTryStarted(open))

        let model = GameModel(route: .league(open), store: store, haptics: Haptics(player: RecordingHapticPlayer(),
                              isEnabled: { false }, reduceMotion: { false }, clock: { 0 }))
        await model.load()
        defer { model.stop() }
        XCTAssertTrue(model.leagueAwaitingStart)
        model.startLeagueTry()
        XCTAssertFalse(model.leagueStartFailed)
        XCTAssertTrue(model.clockRunning)
        XCTAssertEqual(store.leagueElapsed(open), 0)
        XCTAssertEqual(store.league.triesLeft(today: day), League.asteroid.triesPerDay - 1, "no second try spent")
    }

    @MainActor
    func testStartAfterMidnightSpendsNothing() async throws {
        let day = try numberPadLeagueDay()
        let suite = "GameHaptics-league-midnight"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = ProgressStore(defaults: defaults)
        let clock = TestClock(day.date().addingTimeInterval(3600 * 23.9))
        store.now = { clock.now }
        await store.settleLeague(today: day)
        let attempt = try XCTUnwrap(store.nextLeagueAttempt(today: day))
        let model = GameModel(route: .league(attempt), store: store, haptics: Haptics(player: RecordingHapticPlayer(),
                              isEnabled: { false }, reduceMotion: { false }, clock: { 0 }))
        await model.load()
        defer { model.stop() }
        clock.now = day.offset(by: 1).date().addingTimeInterval(60)
        model.startLeagueTry()
        XCTAssertTrue(model.leagueStartFailed)
        XCTAssertTrue(model.leagueAwaitingStart, "the board stays hidden")
        XCTAssertFalse(model.clockRunning)
        XCTAssertNil(store.league.openAttempt(today: day))
    }

    @MainActor
    func testOnwardFeelsTheWeeksOutcome() {
        XCTAssertNil(LeagueView.haptic(for: .up), "a climb is felt when its flight lands, not again on Onward")
        XCTAssertEqual(LeagueView.haptic(for: .down), .relegated)
        XCTAssertNil(LeagueView.haptic(for: .stay), "staying is navigation")
    }

    /// The first flight to a level or league is a journey, kept in the save; later ones are
    /// ordinary. Dev mode's replays go by its toggle and mark nothing.
    @MainActor
    func testEachPlaceGetsItsJourneyOnce() throws {
        let suite = "GameHaptics-journeys"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = ProgressStore(defaults: defaults)
        let planet = ProgressStore.journeyKey(league: .planet), solar = ProgressStore.journeyKey(daily: .easy)
        XCTAssertNotEqual(planet, solar)
        XCTAssertNotEqual(ProgressStore.journeyKey(daily: nil), solar)
        XCTAssertTrue(store.isFirstJourney(to: planet))
        store.markJourneyFlown(planet)
        XCTAssertFalse(store.isFirstJourney(to: planet), "the second promotion to Planet is ordinary")
        XCTAssertTrue(store.isFirstJourney(to: solar), "Solar is still to come")
        XCTAssertTrue(ProgressStore(defaults: defaults).isFirstJourney(to: solar))
        store.replaysAsJourney = false
        XCTAssertFalse(store.isFirstJourney(to: solar, replay: true))
        store.replaysAsJourney = true
        XCTAssertTrue(store.isFirstJourney(to: planet, replay: true), "a replay can show the journey again")
        store.forgetJourneys()
        XCTAssertTrue(store.isFirstJourney(to: planet))
        XCTAssertEqual(LeagueView.grandeur(to: .comet), .quiet)
        XCTAssertEqual(LeagueView.grandeur(to: .singularity).level, 1)
        XCTAssertEqual(LeagueView.arrival(to: .comet), .promoted)
        XCTAssertEqual(LeagueView.arrival(to: .singularity), .promotedGrand)
    }

    @MainActor
    func testDevModeReplaysAPromotionFlightOnce() throws {
        let suite = "GameHaptics-league-replay"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = ProgressStore(defaults: defaults)
        store.replayLeaguePromotion(from: .singularity)
        XCTAssertNil(store.takeLeagueFlightReplay(), "nothing is above Singularity")
        let cue = store.leagueFlightCue
        store.replayLeaguePromotion(from: .quasar)
        store.cueLeagueFlight()
        XCTAssertEqual(store.leagueFlightCue, cue + 1)
        XCTAssertEqual(store.takeLeagueFlightReplay(), .quasar)
        XCTAssertNil(store.takeLeagueFlightReplay(), "a replay plays once")
    }
}

/// A clock tests can move forward.
private final class TestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}
