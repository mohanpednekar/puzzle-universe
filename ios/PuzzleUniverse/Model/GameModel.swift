import Foundation
import Observation
import PuzzleCore

enum GameRoute: Hashable {
    /// The nonce makes every "new puzzle" route distinct, so "Next puzzle" always pushes a fresh game.
    case new(PuzzleKind, Difficulty, nonce: UUID = UUID())
    /// One puzzle of a day's daily ladder, in the tier it belongs to.
    case daily(PuzzleKind, DayKey, tier: Difficulty = DailyChallenge.tiers[0])
    case resume(String)
    case pack(PackLevelRef)
    /// A try at a day's league puzzle: no hints, no Check, the time is the score.
    case league(LeagueAttempt)
    /// A landing site on an Expedition planet (see `Expedition` in PuzzleCore).
    case expedition(PackLevelRef)

    var kind: PuzzleKind? {
        switch self {
        case .new(let k, _, _), .daily(let k, _, _): k
        case .pack(let ref): PackCatalog.bundled.level(ref)?.kind
        case .league(let attempt): LeagueRound.kind(for: attempt)
        case .expedition(let ref): Expedition.level(ref)?.kind
        case .resume: nil
        }
    }

    /// The same palette applies on entry and throughout the puzzle, including an old save.
    @MainActor
    func soundTheme(in store: ProgressStore, session current: GameSession? = nil) -> SoundTheme {
        let saved: GameSession?
        if let current { saved = current }
        else if case .resume(let id) = self { saved = store.savedSession(id: id) }
        else { saved = nil }
        if saved?.leagueAttempt != nil { return .cosmic }
        if case .league = self { return .cosmic }
        let ref: PackLevelRef?
        if let packed = saved?.packLevel { ref = packed }
        else if case .pack(let packed) = self { ref = packed }
        else if case .expedition(let packed) = self { ref = packed }
        else { ref = nil }
        if let ref {
            if Expedition.isExpedition(ref.packID) { return .cosmic }
            if let region = PackCatalog.bundled.pack(id: ref.packID)?.regionID {
                return .region(region, fallback: saved?.puzzle.kind ?? kind)
            }
        }
        return .puzzle(saved?.puzzle.kind ?? kind)
    }
}


@MainActor
@Observable
final class GameModel: SaveWriter {
    let route: GameRoute
    private let store: ProgressStore
    @ObservationIgnored private let authority: CanonicalSoloAuthority?
    @ObservationIgnored private let canonicalPayment: AttemptPayment
    private(set) var onlinePending = false {
        didSet { if onlinePending && mazeGestureID != nil { invalidateMazeGesture() } }
    }
    private(set) var onlineFailure = false {
        didSet { if onlineFailure { invalidateMazeGesture() } }
    }
    private(set) var onlineActionRejected = false
    private(set) var mazeStrokeTimedOut = false
    var isCanonical: Bool { authority != nil }
    var onlineLocked: Bool { authority.map { !$0.mayMutate } ?? false }
    @ObservationIgnored private var canonicalPaintCells: [Int] = []
    @ObservationIgnored private var canonicalPaintValue: Int?
    @ObservationIgnored private var mazeGestureID: UUID?
    @ObservationIgnored private var queuedMazeToken: UUID?
    private(set) var mazeGestureVersion = UUID()

    private(set) var session: GameSession?
    private(set) var conflicts: Set<Int> = []
    var selected: Int?
    var noteMode = false
    var paintMode: PaintMode = .fill
    /// Shape fit: the piece the player is placing (pieces are numbered from 1). Map colouring:
    /// the colour the player is painting with.
    private(set) var brush = 1
    /// The board is hidden and no time counts until the player taps Resume. Nothing unpauses by
    /// itself (CLAUDE.md, "Clocks never start by themselves"): a reopened game, and a game coming
    /// back from the background, an ad or How to play, stay paused until Resume.
    var isPaused = false {
        didSet {
            if isPaused {
                invalidateMazeGesture()
                settlingConflict?.cancel()
                stepping = nil
            }
        }
    }
    /// A league try whose board waits behind Start: no clock, no try spent, board hidden.
    private(set) var leagueAwaitingStart = false
    /// Set when Start found the try was no longer today's next one (midnight passed meanwhile).
    private(set) var leagueStartFailed = false
    /// When the clock starts: solo games wait for the first move, multiplayer counts down.
    let clockStart: ClockStart
    /// Whether the clock is counting. Solo games start it with their first move.
    private(set) var clockRunning = false
    /// Seconds left in the pre-round countdown, while it runs. The board is locked meanwhile.
    private(set) var countdown: Int?
    private(set) var isNewBest = false
    private(set) var showCompletion = false
    /// Set when a game opens on a puzzle type the player has never met, so the screen shows its
    /// rules once. The screen clears it when it does.
    var rulesDue = false
    /// True when this solve finished the last unsolved level of a pack (or every site of an
    /// Expedition planet).
    private(set) var finishedPack = false
    private(set) var earnedVoyage = false
    private(set) var newJourneyHonors: [JourneyHonor] = []
    private(set) var completionGrandeur = FlightGrandeur.quiet
    /// The daily tier this solve opened, by finishing every puzzle of the tier before it.
    private(set) var openedTier: Difficulty?
    /// Whether this solve earned the day's streak star (the first whole tier cleared that day).
    private(set) var earnedStar = false
    /// Whether this solve earned the day's tier reward (its third tier cleared, 15 puzzles).
    private(set) var earnedTierReward = false
    /// Whether this solve cleared the day's last tier: all 25 puzzles.
    private(set) var earnedFullClear = false
    /// Whether this solve made the week's tier rewards into a Galaxy, or its full clears into a Superbubble.
    private(set) var earnedGalaxy = false
    private(set) var earnedStarburst = false
    /// Whether this solve joined a week of streak stars into a constellation: a meteor shower.
    private(set) var earnedMeteorShower = false
    /// Where the player's sky goes when it gains something (on this device only, for now).
    @ObservationIgnored var skyPublisher: SkyPublishing = LocalOnlySkyPublisher()
    /// Achievements this solve earned, shown on the completion screen.
    private(set) var newAchievements: [AchievementID] = []
    /// For a league try: whether its solve counted toward the week (it must finish on its day).
    private(set) var leagueSolveCounted = false
    /// For a league try: the real time since Start, which keeps running while paused.
    private(set) var leagueWallSeconds: TimeInterval = 0
    private(set) var weeklyAttemptClosed = false
    /// Presentation only. Acknowledged session.elapsed remains the only
    /// gameplay value; a pending write never persists this countdown preview.
    private(set) var canonicalClockPreview: TimeInterval = 0
    @ObservationIgnored private let canonicalPresentationClock = ContinuousClock()
    @ObservationIgnored private var canonicalClockOrigin: ContinuousClock.Instant?
    @ObservationIgnored private var canonicalLastPulseSecond: Int?


    /// The time the clock shows. A league try shows the longer of the real time since its Start
    /// and the time played, the same time that will count.
    var shownElapsed: TimeInterval {
        let played = session?.elapsed ?? 0
        return (league != nil ? max(played, leagueWallSeconds) : played) + (session?.undoPenaltySeconds ?? 0)
            + (isCanonical ? canonicalClockPreview : 0)
    }

    /// Expedition: the star system this solve charted the jump to, if it opened one.
    private(set) var chartedSystem: Expedition.StarSystem?
    /// Whether the player may enter a star system: the first is free, the rest need Odyssey or
    /// Infinity. The view sets it from the purchases.
    @ObservationIgnored var canEnterSystem: @MainActor (Expedition.StarSystem) -> Bool = { _ in true }

    /// A hint on show: what it points at, how far it's been opened, and the board it was for.
    struct ShownHint: Equatable {
        let hint: Hint
        var depth: HintDepth
        let entries: [Int?]
    }

    /// The hint on show. It goes away as soon as the board changes.
    private(set) var shownHint: ShownHint?
    /// Cells the hint on show points at.
    var hintCells: Set<Int> { shownHint.map { Set($0.hint.cells(at: $0.depth)) } ?? [] }
    /// What the hint on show says.
    var hintText: String? { shownHint.map { $0.hint.text(at: $0.depth) } }
    /// Whether tapping Hint again would open the hint further (from where to look to the rule).
    var hintCanOpenFurther: Bool { shownHint?.depth == .look }
    /// Whether the hint already names the rule, so another tap would add nothing.
    var hintFullyOpen: Bool { shownHint?.depth == .rule }
    /// A previously acknowledged first-stage hint can be shown again or expanded
    /// without another Photon, including after a lost response or reconnect.
    var canonicalHintAlreadyPaid: Bool {
        isCanonical && session.map { store.canonicalHintMayDeepen(id: $0.puzzle.id) } == true
    }
    /// Competitive rounds and league games have no hints.
    var hintsAllowed: Bool { clockStart.allowsHints && league == nil }
    /// League games have no Check: the time is the score, and nobody gets help the others don't.
    var checkAllowed: Bool { league == nil }
    /// Whether a hint can be shown right now (so a free player never sits through an ad for nothing).
    var hintAvailable: Bool {
        guard hintsAllowed, !hintFullyOpen, let s = session, !s.completed, !isLocked else { return false }
        return s.nextHint != nil
    }

    @ObservationIgnored private let haptics: Haptics
    /// The save this game belongs to. If dev mode switches or replaces the save while the game
    /// is still alive, it saves first and then stops writing, so dev progress never lands in the
    /// player's save (or the reverse) and an emptied save stays empty.
    @ObservationIgnored private let saveGeneration: Int
    @ObservationIgnored private let authorizeNewAttempt: ((GameSession) -> Bool)?
    private(set) var attemptRejected = false
    private var ownsSave: Bool { store.saveGeneration == saveGeneration }
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var secondsSinceSave = 0
    /// The running countdown, if any (tests await it).
    @ObservationIgnored private(set) var countdownTask: Task<Void, Never>?
    @ObservationIgnored private let sleep: @MainActor (Duration) async -> Void
    @ObservationIgnored private var paintValue: Int??
    /// Whether this drag stroke already warned about a broken rule: once a stroke is enough.
    @ObservationIgnored private var strokeWarned = false
    /// A broken rule waiting to be felt (see `apply`). Tests await it.
    @ObservationIgnored private(set) var settlingConflict: Task<Void, Never>?
    /// How long a cell must be left alone before its broken rule is felt.
    private static let settleTime = Duration.milliseconds(350)
    /// The cell last stepped through its values, and the lines that were complete before the first
    /// step: stepping on (a queen into a cross) gives those lines back, which completes nothing.
    @ObservationIgnored private var stepping: (cell: Int, groups: Set<Int>)?
    /// What the completion screen on show felt like, so closing it can end it.
    @ObservationIgnored private var celebration: HapticEvent?

    init(route: GameRoute, store: ProgressStore, haptics: Haptics? = nil, clockStart: ClockStart = .solo,
         authorizeNewAttempt: ((GameSession) -> Bool)? = nil, authority: CanonicalSoloAuthority? = nil, canonicalPayment: AttemptPayment = .tokens,
         sleep: @escaping @MainActor (Duration) async -> Void = { duration in _ = try? await Task.sleep(for: duration) }) {
        self.route = route
        self.store = store
        self.authority = authority
        self.canonicalPayment = canonicalPayment
        self.haptics = haptics ?? .shared
        saveGeneration = store.saveGeneration
        self.clockStart = clockStart
        self.authorizeNewAttempt = authorizeNewAttempt
        self.sleep = sleep
        if authority == nil { store.register(self) }
    }

    /// Input is ignored while paused or while the countdown runs.
    var weeklyAttemptExpired: Bool {
        guard let attempt = league?.scored?.weekly, session?.completed != true else { return false }
        if weeklyAttemptClosed || !attempt.week.contains(store.currentLeagueDay) { return true }
        // Canonical projection is pinned to the last server observation. Use
        // elapsed monotonic presentation time to lock input conservatively
        // between checkpoints, never to authorize an attempt or settlement.
        if isCanonical, let origin = canonicalClockOrigin {
            let parts = origin.duration(to: canonicalPresentationClock.now).components
            let elapsed = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
            return store.now().addingTimeInterval(max(0, elapsed)) >= CanonicalCalendar.globalLeague.boundary(of: attempt.week.next.monday)
        }
        return false
    }

    /// A completed prior occurrence never accepts another board action, even
    /// if the game remained open without another foreground event.
    private func closeWeeklyAttempt() {
        invalidateMazeGesture()
        weeklyAttemptClosed = true
        clockRunning = false
        timerTask?.cancel()
        settlingConflict?.cancel()
        if !isCanonical, ownsSave, let s = session { store.clearSession(id: s.puzzle.id) }
    }

    var isLocked: Bool { weeklyAttemptExpired || isPaused || countdown != nil || leagueAwaitingStart || onlinePending || onlineLocked || onlineFailure }

    var daily: DayKey? {
        if let day = session?.dailyDay { return day }
        if case .daily(_, let day, _) = route { return day }
        return nil
    }

    var packLevel: PackLevelRef? {
        if let level = session?.packLevel { return level }
        if case .pack(let ref) = route { return ref }
        if case .expedition(let ref) = route { return ref }
        return nil
    }

    /// The league try this game is, if any.
    var league: LeagueAttempt? {
        if let attempt = session?.leagueAttempt { return attempt }
        if case .league(let attempt) = route { return attempt }
        return nil
    }

    /// The pack (or Expedition planet) this level belongs to.
    var pack: PuzzlePack? {
        packLevel.flatMap { PackCatalog.bundled.pack(id: $0.packID) ?? Expedition.pack(id: $0.packID) }
    }

    var isExpedition: Bool { packLevel.map { Expedition.isExpedition($0.packID) } ?? false }
    /// Expeditions have no clock: nothing counts, shows or pauses.
    var isTimed: Bool { !isExpedition }

    /// Holds the clock until Resume. Without a clock there is nothing to hold.
    func pause() { if isTimed { isPaused = true } }

    var puzzle: Puzzle? { session?.puzzle }

    private var soundTheme: SoundTheme { route.soundTheme(in: store, session: session) }

    private func feedback(_ event: HapticEvent) { haptics.play(event, soundTheme: soundTheme) }
    private func feedback(strongestOf events: [HapticEvent]) { haptics.play(strongestOf: events, soundTheme: soundTheme) }


    /// Where "Next" goes from the completion screen: the next level of a pack, another
    /// puzzle of the same kind, or nowhere for a daily (there is only one per day).
    var nextRoute: GameRoute? {
        guard let s = session, daily == nil, league == nil else { return nil }
        if let level = packLevel {
            if let next = pack?.level(level.index + 1) {
                return isExpedition ? .expedition(next.ref) : .pack(next.ref)
            }
            guard !isExpedition, finishedPack, let pack,
                  let next = store.nextLevel(in: store.activeWorldCollection(pack)) else { return nil }
            return .pack(next.ref)
        }
        return .new(s.puzzle.kind, s.puzzle.difficulty)
    }

    // MARK: Lifecycle

    func load() async {
        guard session == nil else { return }
        if let authority {
            onlinePending = true
            defer { onlinePending = false }
            do {
                var leagueRoute = false
                switch route {
                case .league: leagueRoute = true
                case .resume(let id):
                    leagueRoute = store.savedSession(id: id)?.leagueAttempt != nil
                default: break
                }
                if leagueRoute {
                    // Refresh the trusted global day before revealing a saved League board
                    // or previewing a new try; a cached date cannot reopen yesterday.
                    try await authority.refreshCalendar()
                    guard let read = authority.confirmed else { throw CanonicalSyncError.missingState }
                    try store.showCanonical(read)
                }
                let resumed = try authority.resume(route: route)
                if case .league(let attempt) = route, !resumed {
                    // The canonical route gate verified this is the actual next try.
                    // The private preview spends nothing until the explicit Start.
                    session = GameSession(puzzle: LeagueRound.puzzle(for: attempt), leagueAttempt: attempt)
                    leagueAwaitingStart = true
                    clockRunning = false
                    return
                }
                let firstMeeting = !resumed && (route.kind.map { store.isFirstMeeting($0) } ?? false)
                if !resumed { try await authority.start(route, payment: canonicalPayment) }
                try publishCanonical()
                if firstMeeting { rulesDue = true }
                if resumed, let session {
                    isPaused = isTimed && session.leagueAttempt == nil && ClockStart.isRunning(session)
                }
                else { feedback(.confirm) }
            } catch { onlineFailure = true }
            return
        }
        switch route {
        case .resume(let id):
            if let saved = store.savedSession(id: id) { begin(saved, isNew: false) }
        case .new(let kind, let difficulty, _):
            let puzzle = await Task.detached(priority: .userInitiated) {
                PuzzleGenerator.random(kind: kind, difficulty: difficulty)
            }.value
            begin(GameSession(puzzle: puzzle), isNew: true)
        case .daily(let kind, let day, let tier):
            let puzzle = await Task.detached(priority: .userInitiated) {
                DailyChallenge.puzzle(for: kind, day: day, tier: tier)
            }.value
            if var saved = store.savedSession(id: puzzle.id) {
                saved.identifyDaily(day)
                begin(saved, isNew: false)
            } else {
                begin(GameSession(puzzle: puzzle, dailyDay: day), isNew: true)
            }
        case .league(let attempt):
            let puzzle = await Task.detached(priority: .userInitiated) {
                LeagueRound.puzzle(for: attempt)
            }.value
            if let saved = store.savedSession(id: puzzle.id), saved.leagueAttempt == attempt {
                begin(saved, isNew: false)
            } else {
                begin(GameSession(puzzle: puzzle, leagueAttempt: attempt), isNew: true)
            }
        case .pack(let ref), .expedition(let ref):
            guard let level = PackCatalog.bundled.level(ref) ?? Expedition.level(ref) else { return }
            let puzzle = await Task.detached(priority: .userInitiated) { level.puzzle() }.value
            if let saved = store.savedSession(id: puzzle.id), saved.packLevel == ref {
                begin(saved, isNew: false)
            } else {
                begin(GameSession(puzzle: puzzle, packLevel: ref), isNew: true)
            }
        }
    }

    private func begin(_ original: GameSession, isNew: Bool) {
        mazeStrokeTimedOut = false
        invalidateMazeGesture()
        var s = original
        s.identifyLegacyUndoLeague(store.league.league)
        // Asked before a friend's hint is counted, which alone never starts a clock.
        let wasRunning = ClockStart.isRunning(s)
        if s.hintsUsed == 0, store.isFriendHinted(s.puzzle.id) { s.recordHint() }
        if isNew, s.leagueAttempt == nil, let authorizeNewAttempt {
            guard ownsSave, !Task.isCancelled else { return }
            guard authorizeNewAttempt(s) else { attemptRejected = true; return }
        }
        haptics.prepare()
        settlingConflict?.cancel()
        stepping = nil
        session = s
        conflicts = s.conflicts
        shownHint = nil
        if isNew, ownsSave, store.isFirstMeeting(s.puzzle.kind) {
            store.markRulesSeen(s.puzzle.kind)
            rulesDue = true
        }
        // A league board counts as started only once the player taps Start (`startLeagueTry`).
        if isNew, ownsSave, s.leagueAttempt == nil, s.dailyDay.map({ !store.dailyCompleted($0, tier: s.puzzle.difficulty).contains(s.puzzle.kind) }) ?? true {
            store.recordStart(s.puzzle.kind)
        }
        timerTask?.cancel()
        countdownTask?.cancel()
        countdown = nil
        clockRunning = false
        leagueAwaitingStart = false
        leagueStartFailed = false
        // No clock starts by itself, except a live multiplayer round's countdown.
        if let attempt = s.leagueAttempt {
            if store.leagueTryStarted(attempt) {
                // A try already under way: its real-time clock has run since Start.
                leagueWallSeconds = store.leagueElapsed(attempt) ?? 0
                startClock()
            } else {
                // The board stays hidden until Start, which spends the try and starts its clock.
                leagueAwaitingStart = true
            }
        } else if clockStart.countdownSeconds > 0 {
            if wasRunning { startClock() } else { startCountdown(clockStart.countdownSeconds) }
        } else {
            // A reopened game opens paused, its board hidden, and its clock carries on only when
            // the player taps Resume. A new one waits for the first move (see `commit`).
            isPaused = isTimed && wasRunning
            if isPaused { startClock() }
        }
    }

    private func startClock() {
        guard isTimed else { return }
        clockRunning = true
        startTimer()
    }

    /// Multiplayer: a gentle tick each second, then a "go" and the clock runs. Pausing holds
    /// the count where it is.
    private func startCountdown(_ seconds: Int) {
        countdown = seconds
        countdownTask = Task { [weak self] in
            var left = seconds
            while left > 0 {
                guard let self, !Task.isCancelled else { return }
                let sleep = self.sleep
                if self.isPaused {
                    await sleep(.seconds(1))
                    continue
                }
                self.countdown = left
                self.feedback(.countdownTick)
                await sleep(.seconds(1))
                // A pause during the second holds the count: that second runs again on resume.
                guard !Task.isCancelled, !self.isPaused else { continue }
                left -= 1
            }
            guard let self, !Task.isCancelled else { return }
            self.countdown = nil
            self.feedback(.countdownGo)
            self.startClock()
        }
    }

    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                // A cancelled timer (restart, stop) must not tick into the next game.
                guard !Task.isCancelled, let self, let s = self.session, !s.completed else { return }
                self.secondPassed()
            }
        }
    }

    /// One second of play: adds it to the clock and plays the faint clock tick, unless paused.
    /// Solo play only feels the tick; a multiplayer round also hears it.
    func secondPassed() {
        guard !isCanonical else { return }
        if weeklyAttemptExpired { closeWeeklyAttempt(); return }
        // A league try's real-time clock keeps running while paused.
        if let attempt = league, clockRunning { leagueWallSeconds = store.leagueElapsed(attempt) ?? leagueWallSeconds }
        guard clockRunning, !isPaused, var s = session, !s.completed else { return }
        s.elapsed += 1
        session = s
        secondsSinceSave += 1
        if secondsSinceSave >= 5 {
            secondsSinceSave = 0
            if ownsSave { store.save(s) }
        }
        haptics.play(.clockTick, soundTheme: soundTheme, playsSound: clockStart.isCompetitive)
    }

    func suspend() {
        invalidateMazeGesture()
        if isCanonical {
            // CanonicalOnlineHost owns scene handoff/release. Stop visible input/timer
            // immediately without racing its checkpoint transaction.
            isPaused = isTimed
            timerTask?.cancel()
            timerTask = nil
            canonicalClockPreview = 0
            canonicalClockOrigin = nil
            endCelebration()
            return
        }
        endCelebration()
        settlingConflict?.cancel()
        stepping = nil
        guard ownsSave else { return }
        if weeklyAttemptExpired { closeWeeklyAttempt(); return }
        // A league board behind Start hasn't been played: nothing to keep.
        if !leagueAwaitingStart, let s = session, !s.completed { store.save(s) }
        store.flush()
    }

    func stop() {
        invalidateMazeGesture()
        timerTask?.cancel()
        timerTask = nil
        if let authority {
            // Already-confirmed progress remains canonical. No local flush on leaving.
            authority.invalidate(clearAccount: false)
            endCelebration()
            return
        }
        countdownTask?.cancel()
        endCelebration()
        suspend()
    }

    func saveBeforeSaveChange() { stop() }

    // MARK: Canonical UI bridge (no legacy authoritative mutation)
    private func publishCanonical() throws {
        guard let authority, let acknowledged = authority.confirmed,
              let confirmedSession = authority.admittedSession else { throw CanonicalSyncError.missingState }
        invalidateMazeGesture()
        let previous = session
        let previousAchievements = store.achievements
        let pendingJourneyCompletion = confirmedSession.completed && previous?.completed != true && confirmedSession.packLevel.map { Expedition.isExpedition($0.packID) } == true
        let previousHonors = pendingJourneyCompletion ? Set(store.journeyHonors.map(\.id)) : []
        let completedCosmos = confirmedSession.packLevel.flatMap { ExpeditionCosmos.ID.parse(packID: $0.packID)?.id }.map { ExpeditionCosmos(id: $0) }
        let voyageBefore = completedCosmos.map { store.hasVoyageReward($0.id) } ?? false
        let systemsBefore = completedCosmos.map { store.expeditionOpenSystems(in: $0) } ?? 0
        let beforePackComplete = pack.map { store.isComplete($0) } ?? false
        let beforeDailyCleared = confirmedSession.dailyDay.map { store.dailyProgressionCleared($0, tier: confirmedSession.puzzle.difficulty) } ?? false
        let beforeStar = confirmedSession.dailyDay.map { store.hasDailyStar($0) } ?? false
        let beforeBest = store.stats(for: confirmedSession.puzzle.kind).bestTimes[confirmedSession.puzzle.difficulty]
        try store.showCanonical(acknowledged)
        session = confirmedSession
        canonicalClockPreview = 0
        canonicalClockOrigin = canonicalPresentationClock.now
        if previous == nil || previous?.puzzle.id != confirmedSession.puzzle.id ||
            (previous?.elapsed ?? 0) > confirmedSession.elapsed {
            canonicalLastPulseSecond = Int(confirmedSession.elapsed)
        }
        conflicts = confirmedSession.conflicts
        clockRunning = confirmedSession.leagueAttempt != nil || (confirmedSession.isTimed && ClockStart.isRunning(confirmedSession))
        if let attempt = confirmedSession.leagueAttempt {
            leagueAwaitingStart = false
            leagueWallSeconds = confirmedSession.elapsed
            if confirmedSession.completed { leagueSolveCounted = true }
        }
        if previous?.entries != confirmedSession.entries || previous?.mazeEdges != confirmedSession.mazeEdges { shownHint = nil }
        onlineFailure = false
        if confirmedSession.completed, previous?.completed != true {
            isNewBest = confirmedSession.isTimed && confirmedSession.hintsUsed == 0 &&
                (beforeBest.map { confirmedSession.effectiveElapsed < $0 } ?? true)
            newAchievements = AchievementID.allCases.filter { !previousAchievements.isEarned($0) && store.achievements.isEarned($0) }
            finishedPack = !beforePackComplete && (pack.map { store.isComplete($0) } ?? false)
            earnedVoyage = !voyageBefore && (completedCosmos.map { store.hasVoyageReward($0.id) } ?? false)
            if pendingJourneyCompletion { newJourneyHonors = store.journeyHonors.filter { !previousHonors.contains($0.id) } }
            if let cosmos = completedCosmos, store.expeditionOpenSystems(in: cosmos) > systemsBefore,
               cosmos.systems.indices.contains(systemsBefore) { chartedSystem = cosmos.systems[systemsBefore] }
            if let day = confirmedSession.dailyDay {
                earnedStar = !beforeStar && store.hasDailyStar(day)
                if !beforeDailyCleared, store.dailyProgressionCleared(day, tier: confirmedSession.puzzle.difficulty) {
                    openedTier = DailyChallenge.next(after: confirmedSession.puzzle.difficulty,
                        open: store.openDailyTiers(day), cleared: { store.dailyProgressionCleared(day, tier: $0) })
                }
            }
            completionGrandeur = earnedVoyage ? .voyageComplete : .difficulty(confirmedSession.puzzle.difficulty)
            celebration = earnedVoyage ? .fullClearGroup : .solved
            if let honorEvent = journeyCelebration() {
                celebration = HapticEvent.strongest([celebration, honorEvent].compactMap { $0 })
            }
            if let celebration { haptics.play(celebration, soundTheme: soundTheme, grandeur: completionGrandeur) }
            showCompletion = true
            timerTask?.cancel()
            timerTask = nil
        } else if !confirmedSession.completed { scheduleCanonicalCheckpoint() }
    }

    /// The synchronous flag is set before creating the task: a second tap in the same frame
    /// cannot queue a duplicate paid action behind the first one.
    private func submitCanonical(_ action: CanonicalBoardAction, feedback event: HapticEvent? = nil, mazeToken: UUID? = nil) {
        guard let authority, !onlinePending, !onlineFailure, authority.mayMutate else {
            if let mazeToken { self.authority?.cancelMazeGesture(mazeToken) }
            return
        }
        queuedMazeToken = mazeToken
        onlinePending = true
        onlineActionRejected = false
        Task { [weak self] in
            guard let self else { return }
            defer { self.onlinePending = false; self.queuedMazeToken = nil }
            guard mazeToken == nil || self.queuedMazeToken == mazeToken else { return }
            do {
                try await authority.play(action, mazeToken: mazeToken)
                self.queuedMazeToken = nil
                try self.publishCanonical()
                if self.session?.completed == false, let event { self.feedback(event) }
                switch action {
                case .mazeDraw, .mazeRemove: self.shownHint = nil
                default: break
                }
                if action == .check {
                    self.checkOffer = self.session?.checkFinding
                    self.feedback(self.checkOffer == nil ? .checkClean : .conflict)
                }
                if let session = self.session, let hint = session.nextHint {
                    switch action {
                    case .hint: self.shownHint = ShownHint(hint: hint, depth: .look, entries: session.entries)
                    case .deepenHint: self.shownHint = ShownHint(hint: hint, depth: .rule, entries: session.entries)
                    default: break
                    }
                }
            } catch {
                if !authority.mayMutate { self.onlineFailure = true }
                else { self.onlineActionRejected = true }
            }
        }
    }

    private func scheduleCanonicalCheckpoint() {
        guard isCanonical, timerTask == nil, clockRunning, !isPaused || league != nil else { return }
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, let authority = self.authority else { return }
                if self.weeklyAttemptExpired { self.closeWeeklyAttempt(); return }
                guard !self.onlinePending, !self.onlineFailure, authority.mayMutate,
                      self.clockRunning, let origin = self.canonicalClockOrigin else { continue }
                // A paused solo board doesn't accrue. A League countdown is a
                // real elapsed clock even during pause, but this readout is
                // never sent in a mutation or used to award a score.
                if self.isPaused && self.league == nil { continue }
                let parts = origin.duration(to: self.canonicalPresentationClock.now).components
                let preview = max(0, Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
                self.canonicalClockPreview = self.league != nil ? preview : min(preview, 15)
                if self.isPaused { continue }
                let second = Int(self.shownElapsed)
                if second > (self.canonicalLastPulseSecond ?? second - 1) {
                    self.canonicalLastPulseSecond = second
                    self.haptics.play(.clockTick, soundTheme: self.soundTheme, playsSound: self.clockStart.isCompetitive)
                }
                // Keep the five-second authority checkpoint, not a cloud
                // write per visual tick. No missed haptics are replayed.
                guard preview >= 5 else { continue }
                // Do not destroy a valid grouped stroke merely because it crosses
                // a normal five-second checkpoint. Only the authority can decide
                // whether this exact gesture still fits its strict time budget.
                if let token = self.mazeGestureID {
                    if authority.mazeCheckpointDisposition(token) == .deferWhileDrawing { continue }
                    self.invalidateMazeGesture()
                    self.mazeStrokeTimedOut = true
                }
                self.onlinePending = true
                do {
                    try await authority.checkpoint(pausing: false)
                    try self.publishCanonical()
                } catch { self.onlineFailure = true }
                self.onlinePending = false
            }
        }
    }

    func retryCanonical() {
        guard let authority, !onlinePending else { return }
        onlinePending = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.onlinePending = false }
            await authority.connect()
            do {
                // A successful fresh time observation closes an expired competitive day
                // before any old board can become visible again.
                if self.league != nil { try await authority.refreshCalendar() }
                if authority.admittedSession == nil || authority.admittedSession?.completed == false,
                   let id = self.session?.puzzle.id { authority.resume(id: id) }
                try self.publishCanonical()
                self.isPaused = self.isTimed && (self.session.map(ClockStart.isRunning) ?? false)
            } catch { self.onlineFailure = true } // Never recreate lost attempt on retry.
        }
    }

    func restartCanonical() {
        mazeStrokeTimedOut = false
        invalidateMazeGesture()
        guard let authority, !onlinePending, !onlineFailure, authority.mayMutate else { return }
        onlinePending = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.onlinePending = false }
            do {
                try await authority.restart()
                try self.publishCanonical()
                self.selected = nil
                self.isPaused = false
                self.timerTask?.cancel()
                self.timerTask = nil
                self.feedback(.destructive)
            } catch { if !authority.mayMutate { self.onlineFailure = true } }
        }
    }

    // MARK: Input

    func tap(_ cell: Int) {
        guard var s = session, !s.completed, !isLocked else { return }
        switch s.puzzle.kind {
        case .sudoku, .futoshiki, .latinSquare, .magicSquare, .knightsTour, .skyscrapers, .kropki, .jigsawSudoku, .sumCages, .cageMath:
            // Tapping the cell already in focus moves nothing, so it plays nothing.
            if selected != cell { feedback(.select) }
            selected = cell
        case .takuzu:
            selected = cell
            // Empty → sun → moon → empty.
            apply(&s, cell: cell) { $0.cycle(cell, order: [nil, 1, 0]) }
        case .nonogram:
            selected = cell
            let target = paintMode == .fill ? 1 : 0
            let value: Int? = s.entries[cell] == target ? nil : target
            apply(&s, cell: cell) { $0.set(cell, to: value) }
        case .maze:
            return // MazeBoard identifies the actual edge; a cell tap is not an edit.
        case .shapeFit:
            selected = cell
            let value: Int? = s.entries[cell] == brush ? nil : brush
            apply(&s, cell: cell) { $0.set(cell, to: value) }
        case .mapColouring:
            selected = cell
            let value: Int? = s.entries[cell] == brush ? nil : brush
            apply(&s, cell: cell) { $0.setRegion(of: cell, to: value) }
        case .queens, .lightUp, .loneNumbers:
            selected = cell
            // Empty → queen, bulb or shade → cross or circle → empty.
            apply(&s, cell: cell) { $0.cycle(cell, order: [nil, 1, 0]) }
        case .pegSolitaire:
            tapPeg(cell, in: &s)
        case .sowing, .storehouseSowing:
            selected = nil
            makeMove(&s, PuzzleMove(from: cell, to: cell))
        case .slidingTiles:
            if let move = s.legalMoves.first(where: { $0.from == cell }) { selected = nil; makeMove(&s, move) }
        case .towerOfHanoi, .waterJugs:
            tapPair(cell, in: &s)
        }
    }

    /// Peg solitaire: tapping a peg picks it up; tapping an empty hole jumps the chosen peg
    /// there, or the only peg that can reach it.
    private func tapPeg(_ cell: Int, in s: inout GameSession) {
        if s.entries[cell] == 1 {
            if selected != cell { feedback(.select) }
            selected = cell
            return
        }
        guard !s.isGiven(cell) else { return }
        let into = s.legalMoves.filter { $0.to == cell }
        guard let move = into.first(where: { $0.from == selected }) ?? (into.count == 1 ? into[0] : nil) else { return }
        makeMove(&s, move)
    }

    /// Tower of Hanoi and water jugs (`spot` is a peg or a jug): the first tap picks where from,
    /// the second where to. Tapping the picked one again puts it back.
    private func tapPair(_ spot: Int, in s: inout GameSession) {
        let legal = s.legalMoves
        if let from = selected, from != spot, legal.contains(PuzzleMove(from: from, to: spot)) {
            makeMove(&s, PuzzleMove(from: from, to: spot))
            return
        }
        if selected == spot || !legal.contains(where: { $0.from == spot }) {
            selected = nil
            return
        }
        selected = spot
        feedback(.select)
    }

    /// Makes a jump or a sowing, then plays one haptic: the move itself, or a warning when it
    /// leaves no move to make.
    private func makeMove(_ s: inout GameSession, _ move: PuzzleMove) {
        if isCanonical {
            submitCanonical(.move(move), feedback: .move)
            return
        }
        guard s.make(move) else { return }
        selected = s.puzzle.kind == .pegSolitaire ? move.to : nil
        commit(s)
        if s.completed { return } // The celebration already played.
        feedback(strongestOf: s.isStuck ? [.move, .stuck] : [.move])
    }

    /// Shape fit: choose the piece to place.
    func choosePiece(_ piece: Int) {
        guard piece != brush else { return }
        brush = piece
        feedback(.toggle)
    }

    /// A model-owned one-shot gesture token fences same-seed restarts, the route,
    /// save, current board and (online) the authority's acknowledged attempt.
    func beginMazeGesture() -> UUID? {
        guard ownsSave, !isLocked, let session, session.puzzle.kind == .maze, !session.completed else { return nil }
        if let previous = mazeGestureID { cancelMazeGesture(previous) }
        let token = UUID()
        guard !isCanonical || authority?.beginMazeGesture(token) == true else { return nil }
        mazeStrokeTimedOut = false
        mazeGestureID = token
        return token
    }

    func cancelMazeGesture(_ token: UUID) {
        guard mazeGestureID == token else { return }
        mazeGestureID = nil
        authority?.cancelMazeGesture(token)
    }

    private func invalidateMazeGesture() {
        if let token = mazeGestureID { authority?.cancelMazeGesture(token) }
        if let token = queuedMazeToken { authority?.cancelMazeGesture(token) }
        mazeGestureID = nil; queuedMazeToken = nil
        if session?.puzzle.kind == .maze { mazeGestureVersion = UUID() }
    }

    /// The literal Maze command is shared by touch, accessibility and canonical authority.
    func mazeAction(_ action: CanonicalBoardAction, gestureElapsed: TimeInterval = 0, gesture: UUID? = nil) {
        // Every actual view input carries the token captured at gesture begin.
        // A direct model action (keyboard test/one edge) begins and ends synchronously.
        guard !isCanonical || gesture != nil else { return }
        guard let token = gesture ?? beginMazeGesture(), mazeGestureID == token else { return }
        mazeGestureID = nil
        guard ownsSave, let before = session, before.puzzle.kind == .maze, !isLocked else {
            authority?.cancelMazeGesture(token); return
        }
        switch action {
        case .mazeDraw, .mazeRemove: break
        default: authority?.cancelMazeGesture(token); return
        }
        guard var next = try? action.replay(on: before, admittedLeague: before.leagueAttempt != nil) else {
            authority?.cancelMazeGesture(token); return
        }
        if isCanonical { submitCanonical(action, feedback: action.haptic, mazeToken: token); return }
        // A first committed stroke counts its actual local monotonic duration,
        // rather than allowing a whole route to be drafted outside the timer.
        // An unchanged or cancelled stroke never reaches this point. League uses
        // its own admitted wall clock; Expedition has no timer at all.
        if next.isTimed, next.leagueAttempt == nil, !ClockStart.isRunning(before), gestureElapsed.isFinite {
            next.elapsed = max(0, gestureElapsed)
        }
        shownHint = nil
        commit(next)
        guard session?.mazeEdges == next.mazeEdges else { return } // Expired or replaced while committing.
        if ownsSave && !next.completed { store.save(next); store.flush() }
        if !next.completed {
            let conflict = store.settings.highlightConflicts && !next.conflicts.subtracting(before.conflicts).isEmpty
            feedback(strongestOf: [action.haptic] + (conflict ? [.conflict] : []))
        }
    }

    /// The value a drag stroke paints: nonograms follow the paint mode.
    private var strokeTarget: Int {
        switch session?.puzzle.kind {
        case .shapeFit: return brush
        default: return paintMode == .fill ? 1 : 0
        }
    }

    /// Nonogram and shape-fit drag-painting: the first cell decides whether the stroke paints or erases.
    func paint(_ cell: Int, isFirst: Bool) {
        guard var s = session, !s.completed, !isLocked, [.nonogram, .shapeFit].contains(s.puzzle.kind) else { return }
        let target = strokeTarget
        if isCanonical {
            if isFirst { canonicalPaintCells = []; canonicalPaintValue = s.entries[cell] == target ? nil : target }
            if !canonicalPaintCells.contains(cell), !s.isGiven(cell) { canonicalPaintCells.append(cell) }
            selected = cell
            return
        }
        if isFirst {
            strokeWarned = false
            s.beginBatch()
            paintValue = s.entries[cell] == target ? .some(nil) : .some(target)
        }
        guard let value = paintValue else { return }
        selected = cell
        if s.entries[cell] != value {
            // A tap is a stroke of one cell, so the first cell feels like what it did (a fill, a
            // cross, an erase) and only the ones dragged over tick.
            apply(&s, cell: cell, as: isFirst ? nil : .paint) { $0.set(cell, to: value) }
        } else {
            session = s
        }
    }

    func endPaint() {
        if isCanonical {
            let cells = canonicalPaintCells
            canonicalPaintCells = []
            if !cells.isEmpty { submitCanonical(.paint(cells: cells, value: canonicalPaintValue), feedback: .paint) }
            return
        }
        guard var s = session else { return }
        s.endBatch()
        session = s
        paintValue = nil
    }

    func enter(_ value: Int) {
        guard var s = session, let cell = selected, !s.completed, !isLocked, !s.isGiven(cell) else { return }
        if noteMode {
            if isCanonical { submitCanonical(.note(cell: cell, value: value), feedback: .mark); return }
            if s.toggleNote(value, at: cell) { session = s; startClockOnFirstMove(s); feedback(.mark) }
            return
        }
        let newValue: Int? = s.entries[cell] == value ? nil : value
        apply(&s, cell: cell) { $0.set(cell, to: newValue) }
    }

    func erase() {
        guard var s = session, let cell = selected, !isLocked else { return }
        apply(&s, cell: cell) { $0.set(cell, to: nil) }
    }

    /// The seconds Erase would add on the selected cell.
    var erasePenaltySeconds: Int { selected.flatMap { session?.editPenaltySeconds($0, to: nil) } ?? 0 }

    func undo() {
        invalidateMazeGesture()
        if isCanonical { submitCanonical(.undo, feedback: .undo); return }
        guard var s = session, !isLocked else { return }
        if let cell = s.undo() {
            stepping = nil
            // Hanoi and jug taps select a peg or jug, but undo returns the disc or amount it
            // restored, so there the selection is cleared rather than pointed at the wrong spot.
            selected = [.towerOfHanoi, .waterJugs].contains(s.puzzle.kind) ? nil : cell
            commit(s)
            // Persist the consumed allowance with the restored board before another action or exit.
            if ownsSave { store.save(s); store.flush() }
            feedback(.undo)
        }
    }

    /// Hints point the way without solving: the first tap shows where to look, the second names
    /// the rule that applies there. Neither fills a cell or makes a move. Each tap counts as a hint.
    func hint() {
        invalidateMazeGesture()
        if isCanonical {
            guard hintsAllowed, !isLocked, let session, !session.completed, !hintFullyOpen else { return }
            if canonicalHintAlreadyPaid {
                if hintCanOpenFurther { submitCanonical(.deepenHint, feedback: .hint) }
                else if let hint = session.nextHint {
                    // Re-show the already-paid view without a new mutation.
                    shownHint = ShownHint(hint: hint, depth: .look, entries: session.entries)
                }
            } else { submitCanonical(.hint, feedback: .hint) }
            return
        }
        guard hintsAllowed, var s = session, !s.completed, !isLocked else { return }
        let next: ShownHint
        let deepening: Bool
        if var shown = shownHint, shown.entries == s.entries {
            guard shown.depth == .look else { return } // Already fully open.
            shown.depth = .rule
            next = shown
            deepening = true
        } else {
            guard let found = s.nextHint else { return }
            next = ShownHint(hint: found, depth: .look, entries: s.entries)
            deepening = false
        }
        s.recordHint(deepening: deepening)
        commit(s)
        shownHint = next
        feedback(.hint)
    }

    func dismissHint() {
        shownHint = nil
    }

    /// What Check found, while the player decides whether to take it out.
    private(set) var checkOffer: CheckFinding?

    /// Says whether anything is wrong and what putting it right would add. Changes nothing
    /// on the board.
    @discardableResult
    func check() -> CheckFinding? {
        invalidateMazeGesture()
        if isCanonical { submitCanonical(.check); return nil }
        guard checkAllowed, var s = session, !s.completed, countdown == nil else { return nil }
        let found = s.check()
        commit(s)
        if ownsSave { store.save(s); store.flush() } // The paid Check is kept.
        checkOffer = found
        feedback(found == nil ? .checkClean : .conflict)
        return found
    }

    /// Shows a paid Check's result again while the board is unchanged, at no cost.
    /// Returns false when there is none, so a new Check has to be paid for.
    func reshowCheck() -> Bool {
        guard !isCanonical, checkAllowed, let s = session, s.checkIsOpen, countdown == nil else { return false }
        checkOffer = s.checkFinding
        feedback(checkOffer == nil ? .checkClean : .conflict)
        return true
    }

    func takeBackMistakes() {
        checkOffer = nil
        if isCanonical { submitCanonical(.takeBackMistakes, feedback: .mistakesRemoved); return }
        guard var s = session, !s.completed, countdown == nil, s.takeBackMistakes() > 0 else { return }
        commit(s)
        if ownsSave { store.save(s); store.flush() }
        feedback(.mistakesRemoved)
    }

    func keepMistakes() { checkOffer = nil }

    /// A friend's hint counts on the open game as the Hint button does, without a Photon.
    func noteFriendHint(puzzleID: String) {
        guard !isCanonical, var s = session, s.puzzle.id == puzzleID, !s.completed else { return }
        s.recordHint()
        session = s
        if ownsSave, !leagueAwaitingStart { store.save(s) }
    }

    /// Pauses a running clock or countdown, as opening a panel over the game does. It plays no
    /// haptic, and only Resume starts it again.
    func holdClock() {
        if isCanonical {
            // The new shoulder clock, Rules and Photon sheet all use the
            // same acknowledged pause. A direct local flag would leave the
            // canonical solo clock running behind the panel.
            if clockRunning && !isPaused { togglePause() }
            return
        }
        if (clockRunning || countdown != nil), !isPaused { isPaused = true }
    }

    func togglePause() {
        guard isTimed else { return }
        if let authority {
            guard !onlinePending, !onlineFailure, authority.mayMutate else { return }
            if isPaused {
                authority.resumeClock()
                if league == nil {
                    canonicalClockPreview = 0
                    canonicalClockOrigin = canonicalPresentationClock.now
                }
                isPaused = false
                scheduleCanonicalCheckpoint()
            } else {
                isPaused = true
                onlinePending = true
                Task { [weak self] in
                    guard let self else { return }
                    defer { self.onlinePending = false }
                    do { try await authority.checkpoint(pausing: true); try self.publishCanonical() }
                    catch { self.onlineFailure = true }
                }
            }
            return
        }
        settlingConflict?.cancel()
        isPaused.toggle()
        feedback(.toggle)
    }

    func toggleNoteMode() {
        noteMode.toggle()
        feedback(.toggle)
    }

    func setPaintMode(_ mode: PaintMode) {
        guard mode != paintMode else { return }
        paintMode = mode
        feedback(.toggle)
    }

    /// League tries can't restart: a fresh clock on a board already seen would be a free retry.
    var canRestart: Bool { league == nil && !clockStart.isCompetitive }

    func restart(preservePaid: Bool = false) {
        invalidateMazeGesture()
        if isCanonical { restartCanonical(); return }
        guard canRestart, let p = session?.puzzle else { return }
        feedback(.destructive)
        if ownsSave { store.clearSession(id: p.id) }
        selected = nil
        begin(GameSession(puzzle: p, dailyDay: daily, packLevel: packLevel), isNew: false)
        if preservePaid, ownsSave, let session { store.preservePaidAttempt(session) }
    }

    /// Applies a change to one cell, then plays the single haptic that best describes it.
    /// `touch` overrides the plain input event (a drag stroke paints rather than places).
    ///
    /// On boards where a tap cycles a cell, a value is often only on the way to the next (a queen
    /// before a cross, a sun before a moon, a moon before an empty cell), so a rule it breaks is
    /// felt only once the player leaves it there. The board shows it at once either way.
    private func apply(_ s: inout GameSession, cell: Int, as touch: HapticEvent? = nil,
                       _ change: (inout GameSession) -> Bool) {
        let before = s
        guard change(&s) else { return }
        if isCanonical {
            submitCanonical(.set(cell: cell, value: s.entries[cell]), feedback: touch ?? .place)
            return
        }
        commit(s)
        if s.completed { return } // The celebration already played.
        // Keep added time with the board it was added for.
        if s.undoPenaltySeconds != before.undoPenaltySeconds && ownsSave {
            var kept = s
            kept.endBatch() // A save mid-stroke mustn't reopen inside the stroke.
            store.save(kept)
            store.flush()
        }
        if stepping?.cell != cell || s.entries[cell] == 1 { stepping = (cell, before.completedGroups) }
        var events = moveHaptics(from: before, to: s, cell: cell, touch: touch)
        if events.contains(.conflict) {
            if touch == .paint, strokeWarned {
                events.removeAll { $0 == .conflict }
            } else if Self.cycles(s.puzzle.kind) {
                events.removeAll { $0 == .conflict }
                feelConflictOnceSettled()
            }
            strokeWarned = true
        }
        feedback(strongestOf: events)
    }

    private func groupsBefore(_ before: GameSession, cell: Int) -> Set<Int> {
        guard Self.cycles(before.puzzle.kind), let stepping, stepping.cell == cell else { return before.completedGroups }
        return stepping.groups
    }

    /// Boards where a tap steps a cell through its values, the first of them 1.
    private static func cycles(_ kind: PuzzleKind) -> Bool {
        [.takuzu, .queens, .lightUp, .loneNumbers].contains(kind)
    }

    /// Any change to the board before then cancels it (see `commit`), and so does pausing or
    /// leaving the game.
    private func feelConflictOnceSettled() {
        settlingConflict = Task { [weak self] in
            guard let sleep = self?.sleep else { return }
            await sleep(Self.settleTime)
            // The app can also pause the game, or the player turn conflicts off, meanwhile.
            guard !Task.isCancelled, let self, self.ownsSave, !self.isLocked,
                  self.store.settings.highlightConflicts else { return }
            self.feedback(.conflict)
        }
    }

    /// The haptic candidates for one move: what the finger did, plus what it meant for the rules.
    private func moveHaptics(from before: GameSession, to after: GameSession, cell: Int,
                             touch: HapticEvent?) -> [HapticEvent] {
        let value = after.entries[cell]
        var events: [HapticEvent]
        if let touch {
            events = [touch]
        } else if value == nil {
            events = [.clear]
        } else if [.nonogram, .queens, .lightUp, .loneNumbers].contains(after.puzzle.kind) && value == 0 {
            events = [.mark] // A cross or a circle is an annotation, not a fill.
        } else {
            events = [.place]
        }
        // Rule feedback follows the player's choice to see conflicts at all.
        guard store.settings.highlightConflicts else { return events }
        if value != nil, conflicts.contains(cell) {
            events.append(.conflict)
        } else if !after.completedGroups.subtracting(groupsBefore(before, cell: cell)).isEmpty {
            events.append(.lineComplete)
        }
        return events
    }

    /// Solo games start the clock with the first move, whatever kind of move it is.
    private func startClockOnFirstMove(_ s: GameSession) {
        if !clockRunning, countdown == nil, ClockStart.isRunning(s) { startClock() }
    }

    private func commit(_ s: GameSession) {
        guard !isCanonical else { return }
        if weeklyAttemptExpired { closeWeeklyAttempt(); return }
        settlingConflict?.cancel()
        var s = s
        if s.completed, let attempt = s.leagueAttempt {
            // Compute the admitted wall time before settlement closes the attempt.
            s.elapsed = max(s.elapsed, (store.leagueElapsed(attempt) ?? 0).rounded(.down))
        }
        let weeklySolve = s.completed && s.leagueAttempt?.scored?.weekly != nil
        // Admission and score must succeed before the ordinary stats/reward path.
        if weeklySolve {
            guard ownsSave, store.recordLeagueSolve(s) else { closeWeeklyAttempt(); return }
            leagueSolveCounted = true
        }
        if session?.mazeEdges != s.mazeEdges { shownHint = nil }
        session = s
        conflicts = s.conflicts
        if let shown = shownHint, shown.entries != s.entries { shownHint = nil }
        startClockOnFirstMove(s)
        if s.completed && !showCompletion && ownsSave {
            timerTask?.cancel()
            // Archive dailies can extend today's streak too (a repair), so measure it as of today.
            let today = DayKey(date: store.now())
            let before = s.dailyDay != nil ? store.streak(today: today) : StreakSummary()
            let packWasComplete = pack.map { store.isComplete($0) } ?? true
            let solvedCosmos = s.packLevel.flatMap { ExpeditionCosmos.ID.parse(packID: $0.packID)?.id }
                .map { ExpeditionCosmos(id: $0) }
            let systemsBefore = solvedCosmos.map { store.expeditionOpenSystems(in: $0) } ?? 0
            let tiersBefore = s.dailyDay.map { store.openDailyTiers($0) } ?? []
            let clearedBefore = s.dailyDay.map { store.dailyTiersCleared($0) } ?? 0
            let voyageRewardBefore = solvedCosmos.map { store.hasVoyageReward($0.id) } ?? false
            let previousHonors = solvedCosmos == nil ? Set<String>() : Set(store.journeyHonors.map(\.id))
            isNewBest = store.recordSolve(s)
            if solvedCosmos != nil { newJourneyHonors = store.journeyHonors.filter { !previousHonors.contains($0.id) } }
            earnedVoyage = !voyageRewardBefore && (solvedCosmos.map { store.hasVoyageReward($0.id) } ?? false)
            if s.leagueAttempt != nil && !weeklySolve { leagueSolveCounted = store.recordLeagueSolve(s) }
            // Landing on enough sites in a system charts the jump to the next one.
            let systemsAfter = solvedCosmos.map { store.expeditionOpenSystems(in: $0) } ?? 0
            chartedSystem = systemsAfter > systemsBefore ? solvedCosmos?.systems[systemsAfter - 1] : nil
            let tiersAfter = s.dailyDay.map { store.openDailyTiers($0) } ?? []
            openedTier = tiersAfter.count > tiersBefore.count ? tiersAfter.last : nil
            let clearedAfter = s.dailyDay.map { store.dailyTiersCleared($0) } ?? 0
            earnedTierReward = clearedBefore < ProgressStore.tierRewardTiers
                && clearedAfter >= ProgressStore.tierRewardTiers
            earnedFullClear = clearedBefore < DailyChallenge.tiers.count && clearedAfter == DailyChallenge.tiers.count
            // Both are false away from the dailies, where neither reward can be earned.
            earnedGalaxy = earnedTierReward && (s.dailyDay.map { DailyRewards.completesGroup($0, among: store.tierRewardDays) } ?? false)
            earnedStarburst = earnedFullClear && (s.dailyDay.map { DailyRewards.completesGroup($0, among: store.fullClearDays) } ?? false)
            let after = s.dailyDay != nil ? store.streak(today: today) : StreakSummary()
            // Only a star the streak accepts counts: a tier cleared after the repair window earns none.
            earnedStar = s.dailyDay.map { !before.stars.contains($0) && after.stars.contains($0) } ?? false
            earnedMeteorShower = DailyRewards.constellations(stars: after.stars) > DailyRewards.constellations(stars: before.stars)
            // A streak milestone earns a badge, a freeze slot and a sky.
            let reachedMilestone = after.milestonesReached.count > before.milestonesReached.count
            finishedPack = !packWasComplete && pack.map { store.isComplete($0) } == true
            // A route to a system the player can't enter yet is worth a line, but opens nothing.
            let openedSystem = chartedSystem.map { canEnterSystem($0) } ?? false
            newAchievements = store.takeUnannouncedAchievements()
            store.flush()
            // Everything this solve earned; the rarest is the one that's felt
            // (`HapticEvent.celebrationOrder`). The day's star comes with the next level opening,
            // so there the star speaks for both.
            let opened = openedSystem || !newAchievements.isEmpty || (openedTier != nil && !earnedStar)
            let earned: [HapticEvent?] = [
                .solved,
                isNewBest ? .personalBest : nil,
                earnedStar ? .streakExtended : nil,
                opened ? .unlock : nil,
                earnedTierReward ? .tierReward : nil,
                finishedPack ? .packFinished : nil,
                (reachedMilestone || earnedVoyage) ? .milestone : nil,
                earnedMeteorShower ? .meteorShower : nil,
                earnedFullClear ? .fullClear : nil,
                earnedGalaxy ? .tierRewardGroup : nil,
                earnedStarburst ? .fullClearGroup : nil,
            ]
            // Difficulty, actual league rank and rare route milestones share one bounded intensity.
            // The highest earned marker wins; a high paid entitlement alone never grants intensity.
            completionGrandeur = .difficulty(s.puzzle.difficulty)
            if let league = s.leagueAttempt?.league {
                completionGrandeur = completionGrandeur.stronger(than: .league(league))
            }
            if let cosmos = solvedCosmos {
                if finishedPack { completionGrandeur = completionGrandeur.stronger(than: FlightGrandeur(0.45)) }
                if openedSystem {
                    completionGrandeur = completionGrandeur.stronger(than: .traverse(system: systemsAfter - 1, of: cosmos.systems.count))
                }
                if earnedVoyage { completionGrandeur = .voyageComplete }
            }
            if earnedFullClear || earnedStarburst { completionGrandeur = .voyageComplete }
            let journeyEvent = journeyCelebration()
            celebration = HapticEvent.strongest((earned + [journeyEvent]).compactMap { $0 })
            if let celebration { haptics.play(celebration, soundTheme: soundTheme, grandeur: completionGrandeur) }
            if earnedStar || earnedTierReward || earnedFullClear || earnedMeteorShower {
                let sky = store.publicSky(today: today)
                let publisher = skyPublisher
                Task { await publisher.publish(sky) }
            }
            showCompletion = true
        }
    }

    /// The rarest genuinely earned collectible drives existing, bounded visual/haptic
    /// and soundtrack intensity; no new audio is required and settings still apply.
    private func journeyCelebration() -> HapticEvent? {
        guard let rarity = newJourneyHonors.map({ $0.kind.rarity }).max(), rarity >= 1 else { return nil }
        if rarity >= 5 {
            completionGrandeur = .voyageComplete
            return .fullClearGroup
        }
        completionGrandeur = completionGrandeur.stronger(than: FlightGrandeur(min(0.9, 0.36 + Double(rarity) * 0.12)))
        return rarity >= 3 ? .milestone : .packFinished
    }

    func dismissCompletion() {
        showCompletion = false
        endCelebration()
    }

    /// A long celebration ends with the screen it belongs to.
    private func endCelebration() {
        if let celebration { haptics.stop(celebration) }
        celebration = nil
    }

    /// The player tapped Start on a league try: it spends the try, shows the board and starts
    /// the clock, which then runs until the solve, even when paused or left.
    func startLeagueTry() {
        if let authority {
            guard leagueAwaitingStart, !onlinePending, authority.mayMutate,
                  let attempt = session?.leagueAttempt else { return }
            onlinePending = true
            Task { [weak self] in
                guard let self else { return }
                defer { self.onlinePending = false }
                do {
                    try await authority.start(.league(attempt))
                    try self.publishCanonical()
                    self.isPaused = false
                    self.feedback(.countdownGo)
                } catch {
                    if authority.mayMutate { self.leagueStartFailed = true }
                    else { self.onlineFailure = true }
                }
            }
            return
        }
        if weeklyAttemptExpired { closeWeeklyAttempt(); return }
        guard leagueAwaitingStart, ownsSave, let attempt = session?.leagueAttempt else { return }
        guard store.startLeagueAttempt(attempt) else {
            leagueStartFailed = true
            return
        }
        leagueAwaitingStart = false
        leagueWallSeconds = 0
        isPaused = false
        if let kind = session?.puzzle.kind { store.recordStart(kind) }
        // The starting gun: the try is spent and its clock runs.
        feedback(.countdownGo)
        startClock()
    }

    /// Dev mode only: finishes the puzzle as if the player had, so completion, streaks, rewards
    /// and their haptics all run for real. It counts as hinted, so it never sets a best time,
    /// except in a league try, which has no hints to mark: there a dev solve counts as a real
    /// time on the dev save.
    /// Returns false when the puzzle couldn't be finished.
    @discardableResult
    func solveForDev() -> Bool {
        guard !isCanonical, var s = session, !s.completed, countdown == nil, !weeklyAttemptExpired else { return false }
        isPaused = false
        if leagueAwaitingStart { startLeagueTry() }
        guard !leagueAwaitingStart, s.solveForDev() else { return false }
        commit(s)
        return true
    }
}
