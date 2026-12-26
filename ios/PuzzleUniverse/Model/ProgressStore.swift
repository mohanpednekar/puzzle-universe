import Foundation
import Observation
import PuzzleCore

struct KindStats: Codable, Hashable {
    var started = 0
    var solved = 0
    var bestTimes: [Difficulty: TimeInterval] = [:]
    var totalTime: TimeInterval = 0
    /// Solves by difficulty, for the deeper stats in Plus. Optional so older saves still
    /// decode; it counts from the first solve after it was added.
    var byDifficulty: [Difficulty: DifficultyStats]?
    /// Solves with no clock (Expeditions), left out of the average time.
    var untimedSolved: Int?

    var averageTime: TimeInterval? {
        let timed = solved - (untimedSolved ?? 0)
        return timed > 0 ? totalTime / Double(timed) : nil
    }
}

struct DifficultyStats: Codable, Hashable {
    var solved = 0
    var totalTime: TimeInterval = 0
    /// Solves without a hint.
    var unaided = 0
    var untimedSolved: Int?

    var averageTime: TimeInterval? {
        let timed = solved - (untimedSolved ?? 0)
        return timed > 0 ? totalTime / Double(timed) : nil
    }
    var unaidedShare: Double? { solved > 0 ? Double(unaided) / Double(solved) : nil }
}

struct Settings: Codable, Hashable {
    var haptics = true
    /// Optional for legacy saves; effects are independently adjustable.
    var soundEffects: Bool?
    var sounds: Bool { get { soundEffects ?? true } set { soundEffects = newValue } }
    /// Music remains optional and independent of sound effects and haptics.
    var musicEnabled: Bool?
    var musicVolume: Double?
    var music: Bool { get { musicEnabled ?? false } set { musicEnabled = newValue } }
    var ambientVolume: Double {
        get {
            let value = musicVolume ?? 0.25
            return value.isFinite ? min(1, max(0, value)) : 0.25
        }
        set { musicVolume = newValue.isFinite ? min(1, max(0, newValue)) : 0.25 }
    }
    var highlightConflicts = true
    var highlightPeers = true
    /// The chosen sky's id (see `Sky`). Optional so older saves still decode.
    var sky: String?
    var journeyBoardSkin: String?
    var journeyTitle: String?
}

/// Everything the player has done, persisted as one small JSON blob.
struct SaveData: Codable {
    var stats: [PuzzleKind: KindStats] = [:]
    var dailyCompleted: [String: Set<PuzzleKind>] = [:]
    /// Entitlement head starts, separate from actual solves and statistics.
    var dailyPrecleared: [String: Set<Difficulty>]?
    var dailyHeadStartLatestDay: DayKey?
    var inProgress: [String: GameSession] = [:]
    /// The ids in `inProgress`, the latest game last.
    var recentIDs: [String] = []
    /// Games the player waved away from Continue, until they play them again. The games themselves
    /// stay in `inProgress`. Optional so older saves still decode.
    var hiddenFromContinue: Set<String>?
    var settings = Settings()
    /// Solved level indices per pack id. Optional so saves from before packs still decode.
    var packsSolved: [String: Set<Int>]?
    /// The day each daily day was first solved on, so late solves can repair a streak only
    /// inside the repair window. Optional so older saves still decode (they count as on time).
    var dailySolvedOn: [String: DayKey]?
    /// Pack levels opened with streak keys.
    var keyedLevels: Set<PackLevelRef>?
    /// The day each daily day first had a whole tier cleared (its streak star), by day.
    /// Optional so older saves still decode.
    var dailyStarOn: [String: DayKey]?
    /// Tokens for Galactic and Cosmic attempts and hints. Optional: nil means a full bank.
    var tokens: TokenBank?
    /// Places already reached by a journey, the grand first flight (`ProgressStore.journeyKey`).
    /// Later flights there are the ordinary kind. Optional so older saves still decode.
    var journeysFlown: Set<String>?
    /// Device-local mock consumable receipts, credited exactly once per save.
    var creditedPhotonReceipts: Set<UUID>?
    var attemptedFixedPuzzles: Set<String>?
    var paidSessionIDs: Set<String>?
    /// Canonical attempts have unique IDs even for a retry of the same fixed puzzle.
    /// Legacy saves never get IDs by guesswork; migration must establish provenance.
    var canonicalAttemptIDs: [String: UUID]?
    /// Paid first-stage hint, tied to the unchanged acknowledged attempt board.
    var canonicalHintOpenAttempts: Set<UUID>?
    /// Last admitted time observation, never an arbitrary device-wall-clock update.
    var canonicalConfirmedAt: Date?
    /// Pin the first approved calendar to prevent device-zone changes reopening a day.
    var canonicalTimeZoneID: String?
    /// UTC is the only shared competitive League calendar.
    var canonicalLeagueCalendarVersion: Int?
    /// Absolute weekly totals awaiting a correctly scoped Game Center leaderboard mirror.
    /// No local score submission is permitted before acknowledgement.
    var canonicalLeagueScores: [String: CanonicalLeagueScore]?
    var canonicalWeeklyLeagueScores: [String: WeeklyLeagueScoreStatement]?
    var canonicalWeeklyLeagueSettlements: [String: WeeklyLeagueSettlementReceipt]?
    var canonicalWeeklyLeagueExpired: [String: WeeklyLeagueExpiredStanding]?
    /// Immutable private audit evidence for settled real occurrences (no rival identities).
    var canonicalLeagueSettlementProofs: [String: CanonicalLeagueClosedEvidence]?
    /// Explicit unranked closed records, never substitute for an actual placing.
    var canonicalLeagueExpiredProofs: [String: CanonicalLeagueExpiredEvidence]?
    /// Canonical Watch-only practice, never mirrored to ordinary progression/economy.
    var canonicalTinyPractice: CanonicalTinyPractice?
    /// Internal test simulation only, never legacy or production payment evidence.
    var canonicalMockCommerce: CanonicalMockCommerce?
    /// Streak-perk attempts used, by day (only today's matters).
    var freeAttemptsUsed: [String: Int]?
    /// Daily levels (by `dailyKey`) where a solve used a hint or a check, for achievements that
    /// ask for a level cleared unaided. Optional so older saves still decode.
    var dailyAssisted: Set<String>?
    /// This player's own seed for picking their daily sets (see `DailyChallenge.kinds`).
    /// Optional so older saves still decode; one is made on first launch.
    var playerSeed: UInt64?
    /// Achievements earned and what their rules remember. Optional so older saves still decode.
    var achievements: AchievementProgress?
    /// The weekly league. Optional so older saves still decode; nil until the player joins.
    var league: LeagueState?
    /// The Expedition planet the ship is at. Optional so older saves still decode.
    var expeditionLocation: PuzzleKind?
    /// Weekly identities and ship locations are separate from the original Expedition.
    var expeditionCosmosHistory: ExpeditionCosmosHistory?
    var rewardedVoyages: Set<ExpeditionCosmos.ID>?
    var latestVoyageStart: Date?
    var expeditionCosmosLocations: [String: PuzzleKind]?
    /// Permanent collectibles; deterministic grant IDs survive progress reset and replay.
    var journeyHonors: [String: JourneyHonor]?
    /// Puzzle types whose rules opened by themselves the first time the player met them.
    /// Optional so older saves still decode.
    var rulesSeen: Set<PuzzleKind>?
}

/// Something that writes to the save on its own, such as an open game. Before dev mode switches
/// or replaces the save, each one gets a last chance to write to the save it belongs to.
@MainActor
protocol SaveWriter: AnyObject {
    func saveBeforeSaveChange()
}

@MainActor
@Observable
final class ProgressStore {
    private var data: SaveData {
        didSet {
            // A view's legacy helper must never mutate the acknowledged projection.
            // Only showCanonical/clearCanonicalProjection may replace its data.
            if isCanonicalProjection && !acceptingProjection {
                // Observation may route this assignment through its generated setter.
                // Explicitly fence re-entry while restoring the confirmed value.
                acceptingProjection = true
                data = oldValue
                acceptingProjection = false
                return
            }
            scheduleSave()
        }
    }

    private let defaults: UserDefaults
    /// The latest puzzle a friend hinted on, for a game that is open.
    private(set) var friendHintedPuzzle: String?
    /// A scratch reducer never writes defaults, announces externally or runs a debounced save.
    private let isCanonicalCandidate: Bool
    private let isCanonicalProjection: Bool
    @ObservationIgnored private var acceptingProjection = false
    private var localPresentationSettings: Settings?
    private static let localPresentationSettingsKey = "logiverse.canonical.presentation-settings"
    /// The player's own save.
    static let playerSaveKey = "puzzle-universe.save.v1"
    /// Dev mode's save (internal TestFlight builds only), kept apart so testing never touches
    /// the player's progress.
    static let devSaveKey = "puzzle-universe.save.dev"
    /// The save in use: the player's, or dev mode's.
    private(set) var saveKey: String
    var allowsInternalPuzzlePreview: Bool {
        DevMode.isAvailable && saveKey == Self.devSaveKey && !isCanonicalCandidate
    }
    var allowsCanonicalWeeklyPreview: Bool {
        isCanonicalProjection && league.rulesVersion == .weeklyScored
    }
    /// The clock, replaceable in tests. Set it with `setClock` where the screens should follow.
    @ObservationIgnored var now: () -> Date = ProgressStore.launchClock()
    /// Changes whenever `setClock` moves the clock, so screens can refresh their idea of today.
    private(set) var clockRevision = 0
    /// Changes whenever the save is switched or replaced wholesale (dev mode). Open games from
    /// an earlier generation stop writing, and the tabs start afresh.
    private(set) var saveGeneration = 0
    @ObservationIgnored private var writers: [WeakWriter] = []
    private struct WeakWriter { weak var writer: (any SaveWriter)? }
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, key: String = ProgressStore.playerSaveKey) {
        self.defaults = defaults
        // Fail closed if a future build accidentally toggles the dormant flag before
        // canonical Root wiring is complete. The old player save is never loaded or written.
        isCanonicalCandidate = CanonicalCloudRollout.isEnabled
        isCanonicalProjection = CanonicalCloudRollout.isEnabled
        saveKey = key
        if key == Self.playerSaveKey {
            FriendScoreReporter.discardUnverifiedScores(defaults: defaults, saveKey: key)
            LeagueGameCenter.discardLegacyCache(defaults: defaults)
        }
        if CanonicalCloudRollout.isEnabled {
            data = SaveData()
            localPresentationSettings = defaults.data(forKey: Self.localPresentationSettingsKey)
                .flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
            return
        }
        data = Self.load(key, from: defaults)
        #if DEBUG
        if let solved = Self.launchSampleDailies() {
            startSampleDailies(solved)
            if ProcessInfo.processInfo.arguments.contains("-sample-promotion") { startSamplePromotion() }
            if let sample = Self.launchSampleLeague() { startSampleLeague(sample) }
        }
        if ProcessInfo.processInfo.arguments.contains("-sample-expedition-complete") ||
            ProcessInfo.processInfo.arguments.contains("-sample-expedition-mastery") ||
            ProcessInfo.processInfo.arguments.contains("-sample-expedition-fresh") {
            startSampleExpedition(completed: ProcessInfo.processInfo.arguments.contains("-sample-expedition-complete"),
                                  mastered: ProcessInfo.processInfo.arguments.contains("-sample-expedition-mastery"))
        }
        if ProcessInfo.processInfo.arguments.contains("-sample-world-mastery") ||
            ProcessInfo.processInfo.arguments.contains("-sample-world-complete") {
            startSampleWorld(completed: ProcessInfo.processInfo.arguments.contains("-sample-world-complete"))
        }
        if ProcessInfo.processInfo.arguments.contains("-sample-photon-reserve") {
            data.tokens = TokenBank(stored: 0, since: now(), purchased: 5)
        } else if ProcessInfo.processInfo.arguments.contains("-sample-photon-empty") {
            data.tokens = TokenBank(stored: 0, since: now())
        } else if ProcessInfo.processInfo.arguments.contains("-sample-photon-one") {
            data.tokens = TokenBank(stored: 1, since: now())
        } else if ProcessInfo.processInfo.arguments.contains("-sample-photon-half-refill") {
            data.tokens = TokenBank(stored: 5, since: now().addingTimeInterval(-TokenPlan.standard.refill / 2))
        }
        if ProcessInfo.processInfo.arguments.contains("-repeat-flights") { replaysAsJourney = false }
        if let level = Self.launchReplayedClear() { replayLevelClear(level, day: currentGameDay) }
        if let league = Self.launchReplayedPromotion() { replayLeaguePromotion(from: league) }
        #endif
        catchUpAchievements()
    }

    private init(canonicalCandidate: SaveData, trustedDate: Date, projection: Bool = false) {
        defaults = .standard
        isCanonicalCandidate = true
        isCanonicalProjection = projection
        saveKey = Self.playerSaveKey
        data = canonicalCandidate
        now = { trustedDate }
        tokenPlan = canonicalCandidate.tokens?.plan ?? .standard
    }

    /// Display projection only: this instance is never persisted to the legacy save. Only
    /// an acknowledged CanonicalRead may supply the snapshot, not a GameModel's board.
    func showCanonical(_ acknowledged: CanonicalRead) throws {
        guard isCanonicalProjection else { throw CanonicalSyncError.invalidIntent }
        acceptingProjection = true
        defer { acceptingProjection = false }
        data = try JSONDecoder().decode(SaveData.self, from: acknowledged.state.snapshot)
        let admittedDate = data.canonicalConfirmedAt ?? Date.distantPast
        now = { admittedDate }
        tokenPlan = data.tokens?.plan ?? .standard
        clockRevision += 1
    }

    static func canonicalProjection() -> ProgressStore {
        ProgressStore(canonicalCandidate: SaveData(), trustedDate: .distantPast, projection: true)
    }

    func clearCanonicalProjection() {
        guard isCanonicalProjection else { return }
        acceptingProjection = true
        defer { acceptingProjection = false }
        data = SaveData()
        now = { Date.distantPast }
        clockRevision += 1
    }

    var canonicalMockEntitlements: Entitlements {
        Entitlements(hasPlus: data.canonicalMockCommerce?.hasInfinity(at: now()) ?? false,
                     ownsOdyssey: data.canonicalMockCommerce?.hasEternity ?? false, ownedPacks: [], keyedLevels: keyedLevels)
    }

    var canonicalMockHasAnnual: Bool { data.canonicalMockCommerce?.annualEternity == true }

    var currentGameDay: DayKey { gameDay(at: now()) }
    var currentLeagueDay: DayKey {
        isCanonicalCandidate || league.rulesVersion.isScoreBased ? CanonicalCalendar.globalLeague.day(at: now()) : currentGameDay
    }

    private func gameDay(at date: Date) -> DayKey {
        if isCanonicalCandidate, let zone = data.canonicalTimeZoneID,
           let calendar = CanonicalCalendar(timeZoneID: zone) { return calendar.day(at: date) }
        return DayKey(date: date)
    }

    private func leagueBoundary(_ day: DayKey) -> Date {
        if isCanonicalCandidate || league.rulesVersion.isScoreBased { return CanonicalCalendar.globalLeague.boundary(of: day) }
        return day.date()
    }

    /// A standalone authoritative refresh establishes a confirmed date and settles the
    /// existing league weeks before browsing today's ladder, even with no puzzle open.
    static func reduceCanonicalRefresh(snapshot: Data, trustedDate: Date) throws -> (snapshot: Data, events: Set<String>) {
        try reduceCanonicalProgress(snapshot: snapshot, command: .refresh, operationID: UUID(), trustedDate: trustedDate)
    }

    static func reduceCanonicalProgress(snapshot: Data, command: CanonicalProgressCommand,
                                        operationID: UUID, trustedDate: Date, mockScope: CanonicalScope? = nil,
                                        authorityScope: CanonicalScope? = nil, confirmedEvents: Set<String> = [],
                                        leagueBoards: CanonicalLeagueBoardMap? = nil,
                                        weeklyBoards: WeeklyLeagueBoardMap? = nil) throws -> (snapshot: Data, events: Set<String>) {
        let prior = try JSONDecoder().decode(SaveData.self, from: snapshot)
        let scratch = try canonicalScratch(prior, trustedDate: trustedDate, mockScope: mockScope)
        var events = scratch.canonicalSettleLeague()
        let policy = AccessPolicy(entitlements: scratch.canonicalMockEntitlements)
        switch command {
        case .refresh: break
        case .prepareWeeklyLeague:
            guard let scope = authorityScope, scope.isValid, scope.environment == .internalTest,
                  let weeklyBoards, weeklyBoards.ids.isDisjoint(with: leagueBoards?.ids ?? []),
                  let key = LeagueScoring.playerKey(for: scope.gamePlayer) else { throw CanonicalSyncError.invalidIntent }
            var state = scratch.league
            guard state.prepareCanonicalWeekly(today: scratch.currentLeagueDay, playerKey: key) else { throw CanonicalSyncError.invalidIntent }
            let event = "weekly-league-ready:\(key)"
            if !confirmedEvents.contains(event) { events.insert(event) }
            scratch.data.league = state
        case let .abandonWeeklyLeague(attempt):
            guard let scope = authorityScope, scope.environment == .internalTest,
                  weeklyBoards?.board(for: attempt.league) != nil,
                  LeagueScoring.playerKey(for: scope.gamePlayer) == attempt.playerKey,
                  scratch.league.weeklyLedger?.openAttempt == attempt else { throw CanonicalSyncError.invalidIntent }
            var state = scratch.league
            guard state.abandonScoredAttempt(.init(scored: .init(weekly: attempt)), at: trustedDate.timeIntervalSince1970)
                  else { throw CanonicalSyncError.invalidIntent }
            let event = "weekly-league-abandon:\(attempt.identity)"
            guard !confirmedEvents.contains(event) else { throw CanonicalSyncError.duplicateEvent }
            scratch.data.league = state
            scratch.clearSession(id: attempt.puzzle.id)
            scratch.data.canonicalAttemptIDs?.removeValue(forKey: attempt.puzzle.id)
            events.insert(event)
        case let .settleVerifiedWeeklyLeague(proof):
            let key = proof.week.monday.description
            let event = "weekly-league-settlement:\(key)"
            guard let scope = authorityScope, scope.environment == .internalTest,
                  let weeklyBoards, weeklyBoards.ids.isDisjoint(with: leagueBoards?.ids ?? []),
                  let boardID = weeklyBoards.board(for: proof.league),
                  let ledger = scratch.league.weeklyLedger, let score = WeeklyLeagueScoreStatement(ledger),
                  let statement = prior.canonicalWeeklyLeagueScores?[key], score == statement,
                  confirmedEvents.contains("weekly-league-score:\(score.identity)"),
                  !confirmedEvents.contains(event), prior.canonicalWeeklyLeagueSettlements?[key] == nil, prior.canonicalWeeklyLeagueExpired?[key] == nil,
                  scratch.league.needsVerifiedRank(today: scratch.currentLeagueDay)
                  else { throw CanonicalSyncError.invalidIntent }
            let settled = try WeeklyLeagueSettlement.applying(evidence: proof, to: scratch.league,
                wallet: scratch.bank(at: trustedDate), scope: scope, configuredBoardID: boardID, trustedDate: trustedDate)
            guard let first = settled.results.first, first.week == proof.week else { throw CanonicalSyncError.invalidIntent }
            let ids = Set(settled.results.map { "weekly-league-settlement:\($0.week.monday.description)" })
            guard ids.isDisjoint(with: confirmedEvents) else { throw CanonicalSyncError.duplicateEvent }
            scratch.data.league = settled.state
            scratch.data.tokens = settled.wallet
            scratch.reportLeagueResults(settled.results)
            scratch.data.canonicalWeeklyLeagueSettlements = scratch.data.canonicalWeeklyLeagueSettlements ?? [:]
            scratch.data.canonicalWeeklyLeagueSettlements?[key] = .init(score: score, boardID: boardID, rank: first.rank,
                population: proof.population, observedAt: proof.observedAt)
            events.formUnion(ids)
        case let .settleExpiredWeeklyLeague(proof):
            let key = proof.score.week.monday.description
            let event = "weekly-league-settlement:\(key)"
            let noContest = "weekly-league-no-contest:\(key)"
            guard let scope = authorityScope, let weeklyBoards,
                  weeklyBoards.ids.isDisjoint(with: leagueBoards?.ids ?? []),
                  let board = weeklyBoards.board(for: proof.score.league),
                  let ledger = scratch.league.weeklyLedger, let score = WeeklyLeagueScoreStatement(ledger),
                  prior.canonicalWeeklyLeagueScores?[key] == score,
                  confirmedEvents.contains("weekly-league-score:\(score.identity)"),
                  !confirmedEvents.contains(event), !confirmedEvents.contains(noContest),
                  prior.canonicalWeeklyLeagueSettlements?[key] == nil, prior.canonicalWeeklyLeagueExpired?[key] == nil,
                  proof.validates(scope: scope, score: score, boardID: board, trustedDate: trustedDate)
                  else { throw CanonicalSyncError.invalidIntent }
            var state = scratch.league
            let inactive = try state.settleExpiredWeeklyNoContest(score: score, today: scratch.currentLeagueDay)
            guard inactive.allSatisfy({ $0.week > score.week && $0.rank == 0 && $0.photonReward == 0 && $0.rankedPopulation == nil })
                  else { throw CanonicalSyncError.invalidIntent }
            let ids = Set(inactive.map { "weekly-league-settlement:\($0.week.monday.description)" }).union([event, noContest])
            guard ids.isDisjoint(with: confirmedEvents) else { throw CanonicalSyncError.duplicateEvent }
            scratch.data.tokens = scratch.bank(at: trustedDate).changingLeagueBonus(to: state.leagueBonus, at: trustedDate)
            scratch.data.league = state
            scratch.data.canonicalWeeklyLeagueExpired = scratch.data.canonicalWeeklyLeagueExpired ?? [:]
            scratch.data.canonicalWeeklyLeagueExpired?[key] = proof
            events.formUnion(ids)
        case .visit:
            scratch.recordAchievement(.opened(day: scratch.currentGameDay))
        case let .hideContinue(id):
            guard scratch.savedSession(id: id) != nil else { throw CanonicalSyncError.invalidIntent }
            scratch.hideFromContinue(id: id)
        case let .travel(kind, cosmosID):
            let cosmos = ExpeditionCosmos(id: cosmosID)
            guard scratch.expeditionCosmosIDs.contains(cosmosID),
                  scratch.isExpeditionOpen(kind, in: cosmos),
                  let system = cosmos.system(of: kind), policy.access(to: system).isPlayable else {
                throw CanonicalSyncError.invalidIntent
            }
            let origin = scratch.expeditionLocation(policy: policy, in: cosmos)
            scratch.travel(to: kind, in: cosmos)
            if cosmos.isVoyage, cosmosID == scratch.expeditionCosmos.id,
               let index = cosmos.systemIndex(of: kind), index > 0,
               index != cosmos.systemIndex(of: origin) {
                let key = "voyage.\(cosmos.packID(for: .sudoku)).\(system.id)"
                if scratch.isFirstJourney(to: key) {
                    scratch.markJourneyFlown(key)
                    events.insert("journey:\(key)")
                }
            }
        case let .beginVoyage(expected):
            // The actual engine enforces all sites complete AND cooldown; never accept a
            // fabricated seed or skip a prior cosmos. Existing completed maps are retained.
            guard scratch.expeditionCosmos.id == expected, scratch.advanceExpedition() else {
                throw CanonicalSyncError.invalidIntent
            }
            events.insert("voyage-start:\(scratch.expeditionCosmos.id.packID(for: .sudoku))")
        case let .settleVerifiedLeague(proof):
            let week = proof.score.week
            let key = week.monday.description
            let event = "league-settlement:\(key)"
            guard let authorityScope, let confirmedScore = prior.canonicalLeagueScores?[key],
                  confirmedEvents.contains("league-score:\(confirmedScore.identity)"),
                  !confirmedEvents.contains(event), (prior.canonicalLeagueSettlementProofs ?? [:])[key] == nil,
                  (prior.canonicalLeagueExpiredProofs ?? [:])[key] == nil,
                  scratch.league.needsVerifiedRank(today: scratch.currentLeagueDay) else {
                throw CanonicalSyncError.invalidIntent
            }
            try proof.validate(scope: authorityScope, score: confirmedScore,
                               map: leagueBoards, trustedDate: trustedDate)
            var next = scratch.league
            let results = try next.settleVerified(score: confirmedScore, rank: proof.entry.rank,
                population: proof.entry.participants, today: scratch.currentLeagueDay)
            guard results.first?.week == week else { throw CanonicalSyncError.invalidIntent }
            let settlementEvents = Set(results.map { "league-settlement:\($0.week.monday.description)" })
            guard settlementEvents.isDisjoint(with: confirmedEvents) else { throw CanonicalSyncError.duplicateEvent }
            scratch.applyLeagueSettlement(next, results: results)
            scratch.data.canonicalLeagueSettlementProofs = scratch.data.canonicalLeagueSettlementProofs ?? [:]
            scratch.data.canonicalLeagueSettlementProofs?[key] = proof
            events.formUnion(settlementEvents)
        case let .settleExpiredLeague(proof):
            let key = proof.score.week.monday.description
            let settlement = "league-settlement:\(key)"
            let noContest = "league-no-contest:\(key)"
            guard let authorityScope, let confirmedScore = prior.canonicalLeagueScores?[key],
                  confirmedEvents.contains("league-score:\(confirmedScore.identity)"),
                  !confirmedEvents.contains(settlement), !confirmedEvents.contains(noContest),
                  (prior.canonicalLeagueSettlementProofs ?? [:])[key] == nil,
                  (prior.canonicalLeagueExpiredProofs ?? [:])[key] == nil,
                  scratch.league.needsVerifiedRank(today: scratch.currentLeagueDay) else {
                throw CanonicalSyncError.invalidIntent
            }
            try proof.validate(scope: authorityScope, score: confirmedScore,
                               map: leagueBoards, trustedDate: trustedDate)
            var next = scratch.league
            let inactive = try next.settleExpiredNoContest(score: confirmedScore, today: scratch.currentLeagueDay)
            // Only subsequent genuinely empty weeks may have a deterministic
            // inactivity result; the held played week has no rank or reward.
            guard inactive.allSatisfy({ $0.week > confirmedScore.week && $0.photonReward == 0 && $0.rankedPopulation == nil }) else {
                throw CanonicalSyncError.invalidIntent
            }
            let settlementEvents = Set(inactive.map { "league-settlement:\($0.week.monday.description)" }).union([settlement, noContest])
            guard settlementEvents.isDisjoint(with: confirmedEvents) else { throw CanonicalSyncError.duplicateEvent }
            scratch.applyLeagueSettlement(next, results: inactive)
            scratch.data.canonicalLeagueExpiredProofs = scratch.data.canonicalLeagueExpiredProofs ?? [:]
            scratch.data.canonicalLeagueExpiredProofs?[key] = proof
            events.formUnion(settlementEvents)
        case let .acknowledgeLeague(expected):
            guard let result = scratch.league.unseenResult, result.week == expected else {
                throw CanonicalSyncError.invalidIntent
            }
            scratch.markLeaguePromotionFlown(result, generation: scratch.saveGeneration)
            scratch.acknowledgeLeagueResult()
            events.insert("league-result-seen:\(expected.monday.description)")
        case .refillVault:
            guard scratch.refillFromReserve() else { throw CanonicalSyncError.invalidIntent }
            events.insert("vault-refill:\(operationID.uuidString)")
        case let .mockPurchase(product, receipt):
            guard scratch.walletReady else { throw CanonicalSyncError.invalidIntent }
            guard let mockScope else { throw CanonicalSyncError.wrongAccount }
            var commerce = try scratch.data.canonicalMockCommerce ?? CanonicalMockCommerce(scope: mockScope)
            try commerce.validate(scope: mockScope)
            try commerce.purchase(product, receipt: receipt, at: trustedDate)
            if product.photons > 0 {
                guard let credited = scratch.tokensNow.addingPurchased(product.photons, at: trustedDate) else {
                    throw CanonicalSyncError.invalidIntent
                }
                scratch.data.tokens = credited
            }
            scratch.data.canonicalMockCommerce = commerce
            events.insert("mock-purchase:\(receipt.uuidString)")
        case .mockRefundAnnual:
            guard let mockScope, var commerce = scratch.data.canonicalMockCommerce else { throw CanonicalSyncError.wrongAccount }
            try commerce.validate(scope: mockScope)
            try commerce.refundAnnual(at: trustedDate)
            scratch.data.canonicalMockCommerce = commerce
            events.insert("mock-refund:\(operationID.uuidString)")
        case let .mockAdStart(id, cost):
            guard scratch.walletReady else { throw CanonicalSyncError.invalidIntent }
            guard let mockScope else { throw CanonicalSyncError.wrongAccount }
            var commerce = try scratch.data.canonicalMockCommerce ?? CanonicalMockCommerce(scope: mockScope)
            try commerce.validate(scope: mockScope)
            try commerce.startAd(id: id, cost: cost, bank: scratch.tokensNow, at: trustedDate)
            scratch.data.canonicalMockCommerce = commerce
            events.insert("mock-ad-start:\(id.uuidString)")
        case let .mockAdFinish(id):
            guard scratch.walletReady else { throw CanonicalSyncError.invalidIntent }
            guard let mockScope, var commerce = scratch.data.canonicalMockCommerce else { throw CanonicalSyncError.wrongAccount }
            try commerce.validate(scope: mockScope)
            scratch.data.tokens = try commerce.finishAd(id: id, bank: scratch.tokensNow, at: trustedDate)
            scratch.data.canonicalMockCommerce = commerce
            events.insert("mock-ad-credit:\(id.uuidString)")
        }
        scratch.refreshCanonicalMockBenefits()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try encoder.encode(scratch.data), events.union(scratch.newCanonicalAchievements(since: prior)))
    }

    private static func canonicalScratch(_ prior: SaveData, trustedDate: Date, mockScope: CanonicalScope?) throws -> ProgressStore {
        guard (prior.creditedPhotonReceipts ?? []).isEmpty,
              prior.playerSeed != nil,
              prior.canonicalMockCommerce != nil || ((prior.tokens?.purchased ?? 0) == 0 &&
                  prior.tokens?.plan != .infinity && (prior.dailyPrecleared ?? [:]).values.allSatisfy({ $0.isEmpty })),
              prior.canonicalConfirmedAt.map({ trustedDate >= $0 }) ?? true,
              trustedDate.timeIntervalSinceReferenceDate.isFinite else {
            throw CanonicalSyncError.invalidIntent
        }
        if let commerce = prior.canonicalMockCommerce {
            guard let mockScope else { throw CanonicalSyncError.wrongAccount }
            try commerce.validate(scope: mockScope)
        }
        let scratch = ProgressStore(canonicalCandidate: prior, trustedDate: trustedDate)
        if let commerce = prior.canonicalMockCommerce, scratch.walletReady, scratch.tokenPlan == .infinity,
           !commerce.hasInfinity(at: trustedDate), let end = commerce.lastInfinityEnd, prior.tokens != nil {
            // If a prior rank is held, end the old verified bonus at its
            // boundary before continuing with the already-earned balance.
            let expiry = min(end, trustedDate)
            scratch.data.tokens = scratch.bank(at: expiry).changingPlan(to: .standard, at: expiry)
            scratch.tokenPlan = .standard
        }
        let zone = prior.canonicalTimeZoneID ?? TimeZone.current.identifier
        guard CanonicalCalendar(timeZoneID: zone) != nil,
              prior.canonicalLeagueCalendarVersion == nil || prior.canonicalLeagueCalendarVersion == CanonicalCalendar.leagueCalendarVersion
              else { throw CanonicalSyncError.invalidIntent }
        if prior.canonicalLeagueCalendarVersion == nil, let week = prior.league?.week {
            // Dormant pre-UTC drafts cannot reinterpret a retained attempt or
            // result whose local midnight differs. Preserve it and recover
            // explicitly; never reopen days or manufacture a score.
            guard let previousZone = prior.canonicalTimeZoneID,
                  let previousCalendar = CanonicalCalendar(timeZoneID: previousZone),
                  (week.days + [week.next.monday]).allSatisfy({
                      previousCalendar.boundary(of: $0) == CanonicalCalendar.globalLeague.boundary(of: $0)
                  }) else { throw CanonicalSyncError.invalidIntent }
        }
        scratch.data.canonicalTimeZoneID = zone
        scratch.data.canonicalLeagueCalendarVersion = CanonicalCalendar.leagueCalendarVersion
        scratch.data.canonicalConfirmedAt = trustedDate
        return scratch
    }

    private func refreshCanonicalMockBenefits() {
        guard data.canonicalMockCommerce != nil else { return }
        setTokenPlan(canonicalMockEntitlements.hasPlus ? .infinity : .standard)
        applyDailyHeadStart(AccessPolicy(entitlements: canonicalMockEntitlements), on: currentGameDay)
    }

    private func newCanonicalAchievements(since prior: SaveData) -> Set<String> {
        let before = prior.achievements ?? AchievementProgress()
        return Set(AchievementID.allCases.filter { !before.isEarned($0) && achievements.isEarned($0) }
            .map { "achievement:\($0.rawValue)" })
    }

    /// Canonical rollover never generates rival scores. Unplayed/trial weeks
    /// may expire normally; a played week awaits actual ranking evidence.
    /// Until verified ranks are integrated, its wallet/rewards remain fenced.
    private func canonicalSettleLeague() -> Set<String> {
        var next = league
        next.join(today: currentLeagueDay)
        let results = next.settleWithoutSyntheticRanking(today: currentLeagueDay)
        if !next.needsVerifiedRank(today: currentLeagueDay) { applyLeagueSettlement(next, results: results) }
        else {
            // Keep the exact competition state/score, but independently settle
            // the wallet with no unverified league capacity or reward.
            data.tokens = bank(at: now())
        }
        // Reconstruct only an actual held/current played week. Never convert old
        // partial-join statements without the original day records.
        var events = Set(results.map { $0.version == .weeklyScored ? "weekly-league-settlement:\($0.week.monday.description)" : "league-settlement:\($0.week.monday.description)" })
        if let ledger = next.weeklyLedger, next.rulesVersion == .weeklyScored {
            events.formUnion(recordCanonicalWeeklyScore(ledger))
        } else if let week = next.week, week.days.contains(where: { next.day($0).bestSeconds != nil }) {
            events.formUnion(recordCanonicalLeagueScore(for: next, week: week))
        }
        // Retire expired/abandoned boards on day/week rollover. Old paid solo saves remain.
        let expired = data.inProgress.values.filter { session in
            guard let attempt = session.leagueAttempt else { return false }
            return !attempt.belongs(to: currentLeagueDay) || next.openAttempt(today: currentLeagueDay) != attempt
        }.map { $0.puzzle.id }
        for id in expired {
            clearSession(id: id)
            data.canonicalAttemptIDs?.removeValue(forKey: id)
        }
        return events
    }

    /// Full Monday-through-Sunday absolute score, including caps for every missed
    /// day. A late join must not gain a smaller weekly total against real players.
    private func recordCanonicalLeagueScore(for league: LeagueState, week: LeagueWeek) -> Set<String> {
        guard !league.rulesVersion.isScoreBased else { return [] }
        let statement = CanonicalLeagueScore(week: week, league: league.league, version: league.rulesVersion,
                                             seconds: Int(league.weekSeconds(week, from: 0).rounded()))
        let key = week.monday.description
        let previous = data.canonicalLeagueScores?[key]
        guard previous?.basis != CanonicalLeagueScore.fullWeekBasis || previous.map({ statement.seconds < $0.seconds }) == true else { return [] }
        if let previous, previous.basis == CanonicalLeagueScore.fullWeekBasis,
           previous.week != statement.week || previous.league != statement.league || previous.version != statement.version { return [] }
        data.canonicalLeagueScores = (data.canonicalLeagueScores ?? [:])
        data.canonicalLeagueScores?[key] = statement
        return ["league-score:\(statement.identity)"]
    }

    private func recordCanonicalWeeklyScore(_ ledger: WeeklyLeagueLedger) -> Set<String> {
        guard let score = WeeklyLeagueScoreStatement(ledger) else { return [] }
        let key = score.week.monday.description
        if let prior = data.canonicalWeeklyLeagueScores?[key] {
            guard prior.week == score.week, prior.league == score.league,
                  prior.playerKey == score.playerKey, prior.version == score.version,
                  score.points > prior.points else { return [] }
        }
        data.canonicalWeeklyLeagueScores = data.canonicalWeeklyLeagueScores ?? [:]
        data.canonicalWeeklyLeagueScores?[key] = score
        return ["weekly-league-score:\(score.identity)"]
    }

    /// Every mutation of the detached scratch candidate is synchronous and private. No
    /// irreversible view or external Game Center event can observe it before cloud acknowledgement.
    static func reduceCanonicalSolo(snapshot: Data, command: CanonicalSoloCommand,
                                    operationID: UUID, trustedDate: Date, activeElapsed: TimeInterval = 0, firstMazeStroke: Bool = false, mockScope: CanonicalScope? = nil,
                                    authorityScope: CanonicalScope? = nil, confirmedEvents: Set<String> = [],
                                    weeklyBoards: WeeklyLeagueBoardMap? = nil) throws -> CanonicalSoloReduction {
        let prior = try JSONDecoder().decode(SaveData.self, from: snapshot)
        guard activeElapsed.isFinite, activeElapsed >= 0, activeElapsed <= 15 else {
            throw CanonicalSyncError.invalidIntent
        }
        if firstMazeStroke {
            guard case .board(_, _, .mazeDraw(cells: _)) = command, activeElapsed > 0 else { throw CanonicalSyncError.invalidIntent }
        }
        let scratch = try canonicalScratch(prior, trustedDate: trustedDate, mockScope: mockScope)
        let policy = AccessPolicy(entitlements: scratch.canonicalMockEntitlements)
        var events = scratch.canonicalSettleLeague()
        scratch.refreshCanonicalMockBenefits()
        guard scratch.walletReady else { throw CanonicalSyncError.invalidIntent }
        func acceptsWeekly(_ attempt: LeagueAttempt) -> Bool {
            guard let weekly = attempt.scored?.weekly else { return attempt.scored == nil }
            guard let scope = authorityScope, scope.isValid, scope.environment == .internalTest,
                  weeklyBoards?.board(for: weekly.league) != nil,
                  LeagueScoring.playerKey(for: scope.gamePlayer) == weekly.playerKey,
                  scratch.league.weeklyLedger?.playerKey == weekly.playerKey,
                  scratch.league.weeklyEntry?.playerKey == weekly.playerKey,
                  confirmedEvents.contains("weekly-league-ready:\(weekly.playerKey)") else { return false }
            return true
        }
        var result: GameSession
        var cost = 0
        switch command {
        case let .start(route, seed, payment):
            if case .league(let attempt) = route {
                guard acceptsWeekly(attempt), case .tokens = payment, attempt.belongs(to: scratch.currentLeagueDay)
                      else { throw CanonicalSyncError.invalidIntent }
                if let weekly = attempt.scored?.weekly {
                    guard let ledger = scratch.league.weeklyLedger, let entry = scratch.league.weeklyEntry,
                          ledger.preview(weekly.slot, at: trustedDate.timeIntervalSince1970, entry: entry) == weekly else {
                        throw CanonicalSyncError.invalidIntent
                    }
                    let first = "weekly-league-first-entry:\(weekly.playerKey)"
                    if entry.firstWeek == nil {
                        guard !confirmedEvents.contains(first) else { throw CanonicalSyncError.duplicateEvent }
                        events.insert(first)
                    } else {
                        guard confirmedEvents.contains(first) else { throw CanonicalSyncError.invalidIntent }
                    }
                } else {
                    guard scratch.league.nextAttempt(today: scratch.currentLeagueDay) == attempt else {
                        throw CanonicalSyncError.invalidIntent
                    }
                }
                let abandoned = scratch.league.openAttempt(today: scratch.currentLeagueDay).map { LeagueRound.puzzleID(for: $0) }
                guard scratch.startLeagueAttempt(attempt) else { throw CanonicalSyncError.invalidIntent }
                if let abandoned { scratch.data.canonicalAttemptIDs?.removeValue(forKey: abandoned) }
                result = GameSession(puzzle: LeagueRound.puzzle(for: attempt), leagueAttempt: attempt)
                scratch.recordStart(result.puzzle.kind)
                scratch.markRulesSeen(result.puzzle.kind)
                scratch.data.canonicalAttemptIDs = (scratch.data.canonicalAttemptIDs ?? [:])
                scratch.data.canonicalAttemptIDs?[result.puzzle.id] = operationID
                scratch.preservePaidAttempt(result)
                events.insert("league-try:\(attempt.canonicalIdentity)")
                break
            }
            // Only GameStack's real route gates; a resume never charges nor creates an attempt.
            guard GameAdmission.access(route, store: scratch, policy: policy).isPlayable,
                  let entry = GameAdmission.attempt(route, store: scratch) else {
                throw CanonicalSyncError.invalidIntent
            }
            switch route {
            case let .new(kind, difficulty, _):
                result = GameSession(puzzle: PuzzleGenerator.generate(kind: kind, difficulty: difficulty, seed: seed))
            case let .daily(kind, day, tier):
                result = GameSession(puzzle: DailyChallenge.puzzle(for: kind, day: day, tier: tier), dailyDay: day)
            case let .pack(ref), let .expedition(ref):
                guard let level = PackCatalog.bundled.level(ref) ?? Expedition.level(ref) else {
                    throw CanonicalSyncError.invalidIntent
                }
                result = GameSession(puzzle: level.puzzle(), packLevel: ref)
            case .resume, .league:
                throw CanonicalSyncError.invalidIntent
            }
            guard scratch.savedSession(id: result.puzzle.id) == nil else { throw CanonicalSyncError.invalidIntent }
            let tokenCost = policy.attemptCost(entry.difficulty, retry: entry.retry)
            switch payment {
            case .tokens:
                cost = tokenCost
                guard scratch.spendTokens(cost) else { throw CanonicalSyncError.invalidIntent }
            case .streakAttempt:
                guard entry.difficulty == .hard || entry.difficulty == .expert,
                      scratch.spendFreeAttempt(today: scratch.currentGameDay) else { throw CanonicalSyncError.invalidIntent }
                events.insert("streak-attempt:\(operationID.uuidString)")
            case .streakKey:
                guard case .pack(let ref) = route, tokenCost > 0,
                      scratch.useKey(on: ref, today: scratch.currentGameDay) else { throw CanonicalSyncError.invalidIntent }
                events.insert("streak-key:\(ref.packID):\(ref.index)")
            }
            scratch.recordAttempt(entry.key)
            scratch.markRulesSeen(result.puzzle.kind)
            if result.dailyDay.map({ !scratch.dailyCompleted($0, tier: result.puzzle.difficulty).contains(result.puzzle.kind) }) ?? true {
                scratch.recordStart(result.puzzle.kind)
            }
            scratch.data.canonicalAttemptIDs = (scratch.data.canonicalAttemptIDs ?? [:])
            scratch.data.canonicalAttemptIDs?[result.puzzle.id] = operationID
            scratch.preservePaidAttempt(result)
            events.insert("attempt:\(operationID.uuidString)")
        case let .restart(id, expectedAttempt):
            guard let existing = scratch.savedSession(id: id), !existing.completed, existing.leagueAttempt == nil,
                  scratch.data.canonicalAttemptIDs?[id] == expectedAttempt else {
                throw CanonicalSyncError.invalidIntent
            }
            cost = policy.attemptCost(existing.puzzle.difficulty, retry: true)
            guard scratch.spendTokens(cost) else { throw CanonicalSyncError.invalidIntent }
            result = GameSession(puzzle: existing.puzzle, dailyDay: existing.dailyDay, packLevel: existing.packLevel)
            scratch.data.canonicalHintOpenAttempts?.remove(expectedAttempt)
            scratch.clearSession(id: id)
            scratch.data.canonicalAttemptIDs?[id] = operationID
            scratch.preservePaidAttempt(result)
            events.insert("attempt:\(operationID.uuidString)")
        case let .board(id, expectedAttempt, action):
            guard let existing = scratch.savedSession(id: id),
                  scratch.data.canonicalAttemptIDs?[id] == expectedAttempt else {
                throw CanonicalSyncError.invalidIntent
            }
            if case .deepenHint = action {
                guard scratch.data.canonicalHintOpenAttempts?.contains(expectedAttempt) == true else {
                    throw CanonicalSyncError.invalidIntent
                }
            }
            if let attempt = existing.leagueAttempt {
                guard acceptsWeekly(attempt), attempt.belongs(to: scratch.currentLeagueDay),
                      scratch.league.openAttempt(today: scratch.currentLeagueDay) == attempt,
                      let wall = scratch.leagueElapsed(attempt), action.photonCost == 0 else {
                    throw CanonicalSyncError.invalidIntent
                }
                result = try action.replay(on: existing, admittedLeague: true)
                result.elapsed = max(existing.elapsed, wall)
            } else {
                result = try action.replay(on: existing)
            }
            // Only the coordinator may supply an admitted monotonic active duration; a
            // disconnected/paused session never accrues it. The first action starts the clock.
            let needsFirstMazeClock = existing.puzzle.kind == .maze && existing.leagueAttempt == nil &&
                existing.isTimed && !ClockStart.isRunning(existing) && {
                    if case .mazeDraw = action { return true }
                    return false
                }()
            guard needsFirstMazeClock == firstMazeStroke else { throw CanonicalSyncError.invalidIntent }
            if existing.leagueAttempt == nil && existing.isTimed && (ClockStart.isRunning(existing) || firstMazeStroke) {
                result.elapsed += activeElapsed
            }
            guard result.elapsed.isFinite, result.elapsed >= 0 else { throw CanonicalSyncError.invalidIntent }
            cost = action.photonCost
            guard scratch.spendTokens(cost) else { throw CanonicalSyncError.invalidIntent }
            switch action {
            case .hint:
                scratch.data.canonicalHintOpenAttempts = (scratch.data.canonicalHintOpenAttempts ?? []).union([expectedAttempt])
            case .deepenHint:
                scratch.data.canonicalHintOpenAttempts?.remove(expectedAttempt)
            default:
                if result.entries != existing.entries || result.mazeEdges != existing.mazeEdges { scratch.data.canonicalHintOpenAttempts?.remove(expectedAttempt) }
            }
            if result.completed {
                scratch.data.canonicalHintOpenAttempts?.remove(expectedAttempt)
                // A genuine solved position enters the real progression machinery once.
                // The logical attempt identity (not just puzzle ID) deduplicates replays.
                events.insert("solve:\(expectedAttempt.uuidString)")
                if let day = result.dailyDay,
                   !scratch.dailyCompleted(day, tier: result.puzzle.difficulty).contains(result.puzzle.kind) {
                    events.insert("daily:\(day.description):\(result.puzzle.difficulty.rawValue):\(result.puzzle.kind.rawValue)")
                }
                if let level = result.packLevel, !scratch.solvedLevels(in: level.packID).contains(level.index) {
                    events.insert("site:\(level.packID):\(level.index)")
                }
                _ = scratch.recordSolve(result)
                if let attempt = result.leagueAttempt {
                    guard scratch.recordLeagueSolve(result), let week = scratch.league.week else {
                        throw CanonicalSyncError.invalidIntent
                    }
                    events.insert("league-solve:\(attempt.canonicalIdentity)")
                    if let ledger = scratch.league.weeklyLedger, attempt.scored?.weekly != nil {
                        events.formUnion(scratch.recordCanonicalWeeklyScore(ledger))
                    } else {
                        events.formUnion(scratch.recordCanonicalLeagueScore(for: scratch.league, week: week))
                    }
                }
                scratch.data.canonicalAttemptIDs?.removeValue(forKey: id)
            } else { scratch.save(result) }
        case let .checkpoint(id, expectedAttempt):
            guard let existing = scratch.savedSession(id: id),
                  scratch.data.canonicalAttemptIDs?[id] == expectedAttempt else {
                throw CanonicalSyncError.invalidIntent
            }
            result = existing
            if let attempt = existing.leagueAttempt {
                guard acceptsWeekly(attempt), attempt.belongs(to: scratch.currentLeagueDay),
                      let wall = scratch.leagueElapsed(attempt) else { throw CanonicalSyncError.invalidIntent }
                result.elapsed = max(result.elapsed, wall)
            } else {
                guard ClockStart.isRunning(existing), activeElapsed > 0 else { throw CanonicalSyncError.invalidIntent }
                result.elapsed += activeElapsed
            }
            scratch.save(result)
        }
        if cost > 0 { events.insert("debit:\(operationID.uuidString)") }
        // The actual ProgressStore reward path modifies the bank and records the voyage ID.
        for earned in (scratch.data.rewardedVoyages ?? []).subtracting(prior.rewardedVoyages ?? []) {
            events.insert("voyage:\(earned.packID(for: .sudoku))")
        }
        for id in Set((scratch.data.journeyHonors ?? [:]).keys).subtracting((prior.journeyHonors ?? [:]).keys) {
            events.insert(id)
        }
        events.formUnion(scratch.newCanonicalAchievements(since: prior))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return CanonicalSoloReduction(snapshot: try encoder.encode(scratch.data),
            session: result, eventIDs: events, photonCost: cost)
    }

    #if DEBUG
    /// A fresh save with the first `solved` of today's ladder done, for UI tests launched with
    /// `-sample-dailies N`. It has its own key, so it never touches the save other tests use.
    private func startSampleDailies(_ solved: Int) {
        saveKey = "puzzle-universe.save.sample"
        var save = SaveData()
        save.playerSeed = data.playerSeed
        data = save
        let day = currentGameDay
        let ladder = DailyChallenge.tiers.flatMap { tier in dailyKinds(day, tier: tier).map { (tier, $0) } }
        for (tier, kind) in ladder.prefix(solved) {
            data.dailyCompleted[Self.dailyKey(day, tier: tier), default: []].insert(kind)
        }
        data.dailySolvedOn = solved > 0 ? [day.description: day] : [:]
        data.dailyStarOn = hasDailyStar(day) ? [day.description: day] : [:]
    }

    /// A league of a chosen rank in the isolated UI-test save, for visible paid-gate checks.
    private static func launchSampleLeague(arguments: [String] = ProcessInfo.processInfo.arguments) -> League? {
        guard let i = arguments.firstIndex(of: "-sample-league"), i + 1 < arguments.count else { return nil }
        return League.allCases.first { $0.displayName.lowercased() == arguments[i + 1].lowercased() }
    }

    private func startSampleLeague(_ league: League) {
        var state = LeagueState()
        state.join(today: currentGameDay)
        state.devSetLeague(league)
        // `-sample-league-played`: today already has a best time, so the week's table shows.
        if ProcessInfo.processInfo.arguments.contains("-sample-league-played") {
            state.devSetBest(9 * 60, on: currentGameDay)
        }
        data.league = state
    }

    /// Isolated expedition histories for real navigation tests, including a genuine prior solve.
    private func startSampleExpedition(completed: Bool, mastered: Bool) {
        saveKey = "puzzle-universe.save.sample-expedition"
        var save = SaveData()
        save.playerSeed = data.playerSeed
        if completed {
            save.packsSolved = Dictionary(uniqueKeysWithValues: Expedition.kinds.map {
                (Expedition.packID(for: $0), Set(Expedition.siteDifficulties.indices))
            })
        }
        if mastered {
            save.stats[.sudoku] = KindStats(started: 1, solved: 1, byDifficulty: [.beginner: DifficultyStats(solved: 1)])
        }
        data = save
    }

    /// An isolated history of introductory mastery, plus optionally one completed collection.
    private func startSampleWorld(completed: Bool) {
        saveKey = "puzzle-universe.save.sample-world"
        var save = SaveData()
        save.playerSeed = data.playerSeed
        for kind in [PuzzleKind.magicSquare, .latinSquare, .sudoku] {
            save.stats[kind] = KindStats(started: 2, solved: 2, byDifficulty: [.beginner: DifficultyStats(solved: 1), .easy: DifficultyStats(solved: 1)])
        }
        if completed, let pack = PackCatalog.bundled.pack(id: "lo-shu") {
            save.packsSolved = [pack.id: Set(pack.levels.map(\.ref.index))]
        }
        data = save
    }

    /// A real pending promotion in the isolated UI-test save.
    private func startSamplePromotion() {
        let day = currentGameDay
        let previousMonday = LeagueWeek(containing: day).monday.offset(by: -7)
        var state = LeagueState()
        state.join(today: previousMonday)
        for offset in 0..<7 { state.devSetBest(100, on: previousMonday.offset(by: offset)) }
        state.settle(today: day, rivals: { _, _ in
            Array(repeating: LeagueRival(name: "Sample", days: Array(repeating: 300, count: 7)), count: 99)
        })
        data.league = state
    }

    /// Launched with `-replay-promotion <league>` (its name, like `moon`): the promotion flight
    /// from that league plays when League opens.
    private static func launchReplayedPromotion(arguments: [String] = ProcessInfo.processInfo.arguments) -> League? {
        guard let i = arguments.firstIndex(of: "-replay-promotion"), i + 1 < arguments.count else { return nil }
        return League.allCases.first { $0.displayName.lowercased() == arguments[i + 1].lowercased() }
    }

    /// Launched with `-replay-clear <level>`: the flight from that level plays at once.
    private static func launchReplayedClear(arguments: [String] = ProcessInfo.processInfo.arguments) -> Difficulty? {
        guard let i = arguments.firstIndex(of: "-replay-clear"), i + 1 < arguments.count else { return nil }
        return Difficulty(rawValue: arguments[i + 1])
    }

    private static func launchSampleDailies(arguments: [String] = ProcessInfo.processInfo.arguments) -> Int? {
        guard let i = arguments.firstIndex(of: "-sample-dailies"), i + 1 < arguments.count else { return nil }
        return Int(arguments[i + 1])
    }
    #endif

    /// Every save gets a player seed for its daily picks (see `DailyChallenge.kinds`), made on
    /// first load and kept from then on.
    private static func load(_ key: String, from defaults: UserDefaults) -> SaveData {
        var save = SaveData()
        if let blob = defaults.data(forKey: key), let decoded = try? JSONDecoder().decode(SaveData.self, from: blob) {
            save = decoded
        }
        // Legacy higher-difficulty boards may have been paid for before the ledger existed.
        // Protect them once on migration; the old save held at most twelve boards.
        if save.paidSessionIDs == nil {
            save.paidSessionIDs = Set(save.inProgress.values.filter {
                $0.leagueAttempt == nil && ($0.puzzle.difficulty == .hard || $0.puzzle.difficulty == .expert)
            }.map { $0.puzzle.id })
        }
        save.playerSeed = launchPlayerSeed() ?? save.playerSeed ?? UInt64.random(in: 1...UInt64.max)
        return save
    }

    /// Lets `writer` save its work before the save is switched or replaced.
    func register(_ writer: any SaveWriter) {
        writers.removeAll { $0.writer == nil }
        writers.append(WeakWriter(writer: writer))
    }

    /// Everything open writes to the save it belongs to, one last time.
    private func willChangeSave() {
        for box in writers { box.writer?.saveBeforeSaveChange() }
        writers.removeAll()
        flush()
        saveTask?.cancel()
    }

    /// Saves the current save, then carries on with the one under `key`.
    func switchSave(to key: String) {
        guard key != saveKey else { return }
        willChangeSave()
        saveKey = key
        data = Self.load(key, from: defaults)
        saveChanged()
        saveGeneration += 1
    }

    /// Replaces the current save with a copy of the one under `key` (dev mode: start from the
    /// player's progress).
    func copySave(from key: String) {
        guard key != saveKey else { return }
        willChangeSave()
        let reserve = data.tokens?.purchased ?? 0
        let earned = data.tokens?.earned ?? 0
        let receipts = data.creditedPhotonReceipts
        let voyageRewards = data.rewardedVoyages
        let honors = Dictionary(uniqueKeysWithValues: journeyHonors.map { ($0.id, $0) })
        let voyageStart = latestVoyageStart
        data = Self.load(key, from: defaults)
        let bank = data.tokens ?? TokenBank(since: now(), plan: tokenPlan)
        data.tokens = TokenBank(stored: bank.stored, since: bank.since, plan: bank.plan, purchased: reserve, earned: earned, leagueBonus: permitsLeagueBenefits ? league.leagueBonus : 0)
        data.creditedPhotonReceipts = receipts
        data.rewardedVoyages = voyageRewards
        data.journeyHonors = honors
        data.latestVoyageStart = [voyageStart, latestVoyageStart].compactMap { $0 }.max()
        saveChanged()
        saveGeneration += 1
    }

    /// Replaces the current save wholesale (dev mode), keeping the settings.
    func replaceSave(with save: SaveData) {
        willChangeSave()
        let settings = data.settings
        let seed = data.playerSeed
        let reserve = data.tokens?.purchased ?? 0
        let earned = data.tokens?.earned ?? 0
        let receipts = data.creditedPhotonReceipts
        let voyageRewards = data.rewardedVoyages
        let honors = Dictionary(uniqueKeysWithValues: journeyHonors.map { ($0.id, $0) })
        let voyageStart = latestVoyageStart
        data = save
        data.settings = settings
        data.playerSeed = save.playerSeed ?? seed
        let bank = data.tokens ?? TokenBank(since: now(), plan: tokenPlan)
        data.tokens = TokenBank(stored: bank.stored, since: bank.since, plan: bank.plan, purchased: reserve, earned: earned, leagueBonus: permitsLeagueBenefits ? league.leagueBonus : 0)
        data.creditedPhotonReceipts = receipts
        data.rewardedVoyages = voyageRewards
        data.journeyHonors = honors
        data.latestVoyageStart = [voyageStart, latestVoyageStart].compactMap { $0 }.max()
        saveChanged()
        saveGeneration += 1
    }

    /// A new save brings its own achievements: nothing from the old one is announced.
    private func saveChanged() {
        unannouncedAchievements = []
        levelClear = nil
        leagueFlightReplay = nil
        catchUpAchievements()
    }

    /// Moves the clock (dev mode's time skips) and tells the screens.
    func setClock(_ clock: @escaping () -> Date) {
        now = clock
        clockRevision += 1
    }

    /// The save as it stands, for dev mode and tests.
    var saveSnapshot: SaveData { data }

    /// Edits the save directly. Only dev mode and tests do this: players change their progress
    /// by playing.
    func editSave(_ edit: (inout SaveData) -> Void) {
        edit(&data)
    }

    /// The real clock, except in debug builds launched with `-today YYYY-MM-DD` (UI tests),
    /// which stay on noon of that day so its daily set is known.
    nonisolated static func launchClock(arguments: [String] = ProcessInfo.processInfo.arguments) -> () -> Date {
        #if DEBUG
        if let i = arguments.firstIndex(of: "-today"), i + 1 < arguments.count {
            let parts = arguments[i + 1].split(separator: "-").compactMap { Int($0) }
            if parts.count == 3 {
                let day = DayKey(year: parts[0], month: parts[1], day: parts[2])
                let noon = day.date().addingTimeInterval(12 * 3600)
                return { noon }
            }
        }
        #endif
        return Date.init
    }

    /// A fixed player seed in debug builds launched with `-player-seed N` (UI tests), so the
    /// daily sets are known.
    nonisolated static func launchPlayerSeed(arguments: [String] = ProcessInfo.processInfo.arguments) -> UInt64? {
        #if DEBUG
        if let i = arguments.firstIndex(of: "-player-seed"), i + 1 < arguments.count { return UInt64(arguments[i + 1]) }
        #endif
        return nil
    }

    /// A made-up sky of N days in debug builds launched with `-sample-sky N` (UI tests).
    nonisolated static func launchSampleSky(arguments: [String] = ProcessInfo.processInfo.arguments) -> Int? {
        #if DEBUG
        if let i = arguments.firstIndex(of: "-sample-sky"), i + 1 < arguments.count { return Int(arguments[i + 1]) }
        #endif
        return nil
    }

    // MARK: Settings

    var settings: Settings {
        get { isCanonicalProjection ? (localPresentationSettings ?? data.settings) : data.settings }
        set {
            if isCanonicalProjection {
                // Device-local audio/presentation only; no progress or entitlement mutation.
                localPresentationSettings = newValue
                if CanonicalCloudRollout.isEnabled, let bytes = try? JSONEncoder().encode(newValue) {
                    defaults.set(bytes, forKey: Self.localPresentationSettingsKey)
                }
            } else { data.settings = newValue }
        }
    }

    /// Mastery is per kind. Prior solves (including best times from legacy saves) count.
    func prerequisite(for kind: PuzzleKind, difficulty: Difficulty) -> Difficulty? {
        guard let index = Difficulty.allCases.firstIndex(of: difficulty), index > 0 else { return nil }
        let prior = Difficulty.allCases[index - 1]
        let stats = stats(for: kind)
        let levels = stats.byDifficulty ?? [:]
        if (levels[prior]?.solved ?? 0) > 0 || stats.bestTimes[prior] != nil ||
            (levels[difficulty]?.solved ?? 0) > 0 || stats.bestTimes[difficulty] != nil { return nil }
        return prior
    }

    func hasSavedPack(_ ref: PackLevelRef) -> Bool { data.inProgress.values.contains { $0.packLevel == ref } }
    func hasAttempted(_ key: String) -> Bool { data.attemptedFixedPuzzles?.contains(key) == true }
    func recordAttempt(_ key: String?) {
        if let key { data.attemptedFixedPuzzles = (data.attemptedFixedPuzzles ?? []).union([key]) }
    }

    // MARK: Stats

    func stats(for kind: PuzzleKind) -> KindStats { data.stats[kind] ?? KindStats() }

    var totalSolved: Int { data.stats.values.reduce(0) { $0 + $1.solved } }

    /// The player's first meeting with a puzzle type: never started one, and its rules never shown.
    /// Types started before this was added count as met, so nobody sees rules they already know.
    func isFirstMeeting(_ kind: PuzzleKind) -> Bool {
        data.rulesSeen?.contains(kind) != true && stats(for: kind).started == 0
    }

    func markRulesSeen(_ kind: PuzzleKind) {
        guard data.rulesSeen?.contains(kind) != true else { return }
        data.rulesSeen = (data.rulesSeen ?? []).union([kind])
    }

    func recordStart(_ kind: PuzzleKind) {
        data.stats[kind, default: KindStats()].started += 1
    }

    /// Records a win. Returns true if it set a new best time.
    @discardableResult
    func recordSolve(_ session: GameSession) -> Bool {
        let kind = session.puzzle.kind
        guard session.completed else { return false }
        if let weekly = session.leagueAttempt?.scored?.weekly, !weekly.week.contains(currentLeagueDay) { return false }
        let daily = session.dailyDay
        // A daily replay is allowed for practice, but it cannot inflate the stats or
        // best time, even if the app was relaunched or the date has rolled over.
        if let daily, dailyCompleted(daily, tier: session.puzzle.difficulty).contains(kind) {
            clearSession(id: session.puzzle.id)
            return false
        }
        var s = data.stats[kind] ?? KindStats()
        let timed = session.isTimed
        s.solved += 1
        if timed { s.totalTime += session.effectiveElapsed } else { s.untimedSolved = (s.untimedSolved ?? 0) + 1 }
        var byDifficulty = s.byDifficulty ?? [:]
        var level = byDifficulty[session.puzzle.difficulty] ?? DifficultyStats()
        level.solved += 1
        if timed { level.totalTime += session.effectiveElapsed } else { level.untimedSolved = (level.untimedSolved ?? 0) + 1 }
        if session.hintsUsed == 0 { level.unaided += 1 }
        byDifficulty[session.puzzle.difficulty] = level
        s.byDifficulty = byDifficulty
        var isBest = false
        // Hinted solves still count, but don't set records.
        if timed, session.hintsUsed == 0, s.bestTimes[session.puzzle.difficulty].map({ session.effectiveElapsed < $0 }) ?? true {
            s.bestTimes[session.puzzle.difficulty] = session.effectiveElapsed
            isBest = true
        }
        data.stats[kind] = s
        var clearedLevel: (index: Int, assisted: Bool)?
        if let daily {
            let tier = session.puzzle.difficulty
            let levelKey = Self.dailyKey(daily, tier: tier)
            let wasCleared = dailyCleared(daily, tier: tier)
            let wasProgressionCleared = dailyProgressionCleared(daily, tier: tier)
            if session.hintsUsed > 0 || session.checksUsed > 0 {
                data.dailyAssisted = (data.dailyAssisted ?? []).union([levelKey])
            }
            data.dailyCompleted[levelKey, default: []].insert(kind)
            if !wasCleared, dailyCleared(daily, tier: tier), let index = DailyChallenge.tiers.firstIndex(of: tier) {
                clearedLevel = (index, data.dailyAssisted?.contains(levelKey) ?? false)
                if !wasProgressionCleared {
                    levelClear = LevelClear(day: daily, level: tier, next: DailyChallenge.next(
                        after: tier, open: openDailyTiers(daily), cleared: { dailyProgressionCleared(daily, tier: $0) }))
                }
            }
            // Clearing a whole tier earns the day's streak star, dated by when it happened.
            if hasDailyStar(daily), data.dailyStarOn?[daily.description] == nil {
                var starOn = data.dailyStarOn ?? [:]
                starOn[daily.description] = currentGameDay
                data.dailyStarOn = starOn
            }
            if data.dailySolvedOn?[daily.description] == nil {
                var solvedOn = data.dailySolvedOn ?? [:]
                solvedOn[daily.description] = currentGameDay
                data.dailySolvedOn = solvedOn
            }
        }
        if let level = session.packLevel {
            let firstSolve = !solvedLevels(in: level.packID).contains(level.index)
            markPackLevelSolved(level)
            if firstSolve {
                awardVoyageIfComplete(level)
                if ExpeditionCosmos.ID.parse(packID: level.packID) != nil { reconcileJourneyHonors() }
            }
        }
        clearSession(id: session.puzzle.id)
        let solvedAt = now()
        recordAchievement(.solved(AchievementSolve(session: session, at: solvedAt)))
        if let clearedLevel {
            recordAchievement(.dailyLevelCleared(level: clearedLevel.index, assisted: clearedLevel.assisted))
        }
        if daily != nil {
            recordAchievement(.streak(streak(today: gameDay(at: solvedAt))))
        }
        if let level = session.packLevel, ExpeditionCosmos.ID.parse(packID: level.packID)?.id == .curated {
            recordExpeditionLanding(kind, on: gameDay(at: solvedAt))
        }
        // Solo daily progress may update a player's opt-in Sky, not a shared ranked board.
        if let daily, reportsToFriends, daily == gameDay(at: solvedAt) { shareSky() }
        return isBest
    }

    /// A solved Expedition site is a landing on its planet and one more site explored.
    private func recordExpeditionLanding(_ kind: PuzzleKind, on day: DayKey) {
        guard let system = Expedition.system(of: kind) else { return }
        recordAchievement(.expeditionLanding(systemID: system.id, planet: kind.rawValue,
                                             planetsInSystem: Set(system.kinds.map(\.rawValue)), day: day))
        recordAchievement(.expeditionSitesExplored(count: Expedition.freeLevelSitesSolved(solved: expeditionSolved)))
    }

    // MARK: Packs

    func solvedLevels(in packID: String) -> Set<Int> { data.packsSolved?[packID] ?? [] }

    func markPackLevelSolved(_ level: PackLevelRef) {
        var all = data.packsSolved ?? [:]
        all[level.packID, default: []].insert(level.index)
        data.packsSolved = all
    }

    /// Levels open in order: the first, every solved one, and the one after each solved one.
    func isUnlocked(_ level: PackLevelRef) -> Bool {
        let solved = solvedLevels(in: level.packID)
        return level.index == 0 || solved.contains(level.index) || solved.contains(level.index - 1)
    }

    func isComplete(_ pack: PuzzlePack) -> Bool {
        solvedLevels(in: pack.id).isSuperset(of: pack.levels.map(\.ref.index))
    }

    /// The first unsolved level, or nil once the pack is complete.
    func nextLevel(in pack: PuzzlePack) -> PackLevel? {
        let solved = solvedLevels(in: pack.id)
        return pack.levels.first { !solved.contains($0.ref.index) }
    }

    /// The current collection is the earliest incomplete one; previous ones remain playable.
    func activeWorldCollection(_ base: PuzzlePack, catalog: PackCatalog = .bundled) -> PuzzlePack {
        catalog.activeCollection(baseID: WorldCollectionID.parse(base.id)?.baseID ?? base.id,
                                 solved: { self.solvedLevels(in: $0) }) ?? base
    }

    func isWorldLevelOpen(_ ref: PackLevelRef) -> Bool {
        let catalog = PackCatalog.bundled
        guard let pack = catalog.pack(id: ref.packID), pack.level(ref.index) != nil else { return false }
        let baseID = WorldCollectionID.parse(pack.id)?.baseID ?? pack.id
        guard let active = catalog.activeCollection(baseID: baseID, solved: { self.solvedLevels(in: $0) }) else { return false }
        let cycle = WorldCollectionID.parse(pack.id)?.cycle ?? 0
        let activeCycle = WorldCollectionID.parse(active.id)?.cycle ?? 0
        return cycle <= activeCycle && isUnlocked(ref)
    }

    func hasStartedWorldLevel(_ ref: PackLevelRef) -> Bool {
        solvedLevels(in: ref.packID).contains(ref.index) || hasSavedPack(ref)
    }

    // MARK: Expedition

    /// Expedition sites are stored with pack levels, under their planet's pack id.
    private var expeditionSolved: (String) -> Set<Int> {
        let all = data.packsSolved ?? [:]
        return { all[$0] ?? [] }
    }

    var expeditionHistory: ExpeditionCosmosHistory { data.expeditionCosmosHistory ?? .init() }
    var journeyChapter: JourneyChapter { expeditionHistory.chapter(solved: expeditionSolved) }

    /// Old saves earn the honors their genuine recorded landing sites already establish.
    /// The derived union is pure until a real migration or solve is committed.
    var journeyHonors: [JourneyHonor] {
        var byID = data.journeyHonors ?? Dictionary(uniqueKeysWithValues:
            JourneyHonors.earned(history: expeditionHistory, solved: expeditionSolved).map { ($0.id, $0) })
        // Competitive cosmetics can only be projected from confirmed V4
        // settlement receipts, never from a copied journey collection.
        byID = byID.filter { !$0.key.hasPrefix("honor.v1.league.") }
        for honor in league.weeklyHonors?.collectibles ?? [] { byID[honor.id] = honor }
        return byID.values.sorted { $0.id < $1.id }
    }

    private func reconcileJourneyHonors() {
        var byID = data.journeyHonors ?? [:]
        for honor in JourneyHonors.earned(history: expeditionHistory, solved: expeditionSolved) {
            byID[honor.id] = honor
        }
        data.journeyHonors = byID
    }
    var expeditionCosmos: ExpeditionCosmos { .init(id: expeditionHistory.current) }
    var expeditionCosmosIDs: [ExpeditionCosmos.ID] { [.curated] + expeditionHistory.activated }

    private var latestVoyageStart: Date? {
        [data.latestVoyageStart, expeditionHistory.current.startedAt].compactMap { $0 }.max()
    }

    func expeditionCanAdvance(now: Date) -> Bool {
        guard expeditionNextVoyageAt.map({ now >= $0 }) ?? true else { return false }
        var history = expeditionHistory
        return history.advanceJourneyIfEligible(now: now, solved: expeditionSolved) != nil
    }

    var expeditionNextVoyageAt: Date? {
        if case .journeyV3(let started, let galaxy) = expeditionHistory.current,
           (0..<6).contains(galaxy), JourneyTopology(started: started).mapID(galaxy + 1) != nil {
            return nil // the next galaxy belongs to the same Cosmos
        }
        return [expeditionHistory.nextJourneyAt, latestVoyageStart?.addingTimeInterval(ExpeditionCosmos.cooldown)].compactMap { $0 }.max()
    }

    /// Only actual solves of the active generated Voyage qualify; its earned Vault
    /// credit and completion ledger share the same save as the last solved landing.
    func hasVoyageReward(_ id: ExpeditionCosmos.ID) -> Bool {
        (data.rewardedVoyages ?? []).contains(id)
    }

    private func awardVoyageIfComplete(_ level: PackLevelRef) {
        guard let parsed = ExpeditionCosmos.ID.parse(packID: level.packID),
              parsed.id == expeditionHistory.current, parsed.id.startedAt != nil,
              Expedition.level(level) != nil,
              expeditionCosmos.isComplete(solved: expeditionSolved),
              !(data.rewardedVoyages ?? []).contains(parsed.id) else { return }
        // Old voyage receipts and existing Vault balances remain valid, but V3
        // exploration earns collectibles (not a fresh 50 Photons per galaxy).
        if case .journeyV3 = parsed.id { return }
        let currentBank = tokensNow
        // Preserve the old week's Core clock while league settlement is pending.
        data.tokens = TokenBank(stored: currentBank.stored, since: currentBank.since,
            plan: currentBank.plan, purchased: currentBank.purchased,
            earned: currentBank.earned + min(ExpeditionCosmos.completionReward, Int.max - currentBank.reserve),
            leagueBonus: currentBank.leagueBonus)
        data.rewardedVoyages = (data.rewardedVoyages ?? []).union([parsed.id])
    }

    /// Advance is deliberate and atomic: older maps and sessions remain playable.
    @discardableResult
    func advanceExpedition() -> Bool {
        let date = now()
        guard expeditionNextVoyageAt.map({ date >= $0 }) ?? true else { return false }
        var history = expeditionHistory
        guard let next = history.advanceJourneyIfEligible(now: date, solved: expeditionSolved) else { return false }
        reconcileJourneyHonors()
        data.expeditionCosmosHistory = history
        data.latestVoyageStart = next.startedAt
        flush()
        return true
    }

    var expeditionOpenSystems: Int { expeditionOpenSystems(in: expeditionCosmos) }
    var expeditionSitesSolved: Int { expeditionSitesSolved(in: expeditionCosmos) }

    func expeditionOpenSystems(in cosmos: ExpeditionCosmos) -> Int {
        cosmos.openSystems(solved: expeditionSolved)
    }

    func expeditionSitesSolved(in cosmos: ExpeditionCosmos) -> Int {
        cosmos.sitesSolved(solved: expeditionSolved)
    }

    func isExpeditionOpen(_ kind: PuzzleKind, in cosmos: ExpeditionCosmos? = nil) -> Bool {
        (cosmos ?? expeditionCosmos).isOpen(kind, solved: expeditionSolved)
    }

    func isExpeditionSiteOpen(_ ref: PackLevelRef) -> Bool {
        if let id = JourneyAnomaly.mapID(of: ref.packID) {
            return expeditionCosmosIDs.contains(id) && Expedition.isOpen(ref, solved: expeditionSolved)
        }
        guard let parsed = ExpeditionCosmos.ID.parse(packID: ref.packID),
              expeditionCosmosIDs.contains(parsed.id) else { return false }
        return ExpeditionCosmos(id: parsed.id).isOpen(ref, solved: expeditionSolved)
    }

    /// Whether the player has explored this site or has a game under way on it.
    func hasStartedExpeditionSite(_ ref: PackLevelRef) -> Bool {
        solvedLevels(in: ref.packID).contains(ref.index) || data.inProgress.values.contains { $0.packLevel == ref }
    }

    /// The last reachable planet in this map, independently of the current Cosmos.
    func expeditionLocation(policy: AccessPolicy, in selected: ExpeditionCosmos? = nil) -> PuzzleKind {
        let cosmos = selected ?? expeditionCosmos
        let canEnter: (Expedition.StarSystem) -> Bool = { policy.access(to: $0).isPlayable }
        let stored = cosmos.id == .curated ? data.expeditionLocation
            : data.expeditionCosmosLocations?[cosmos.packID(for: .sudoku)]
        if let kind = stored, isExpeditionOpen(kind, in: cosmos),
           cosmos.system(of: kind).map(canEnter) == true { return kind }
        return cosmos.suggestedPlanet(solved: expeditionSolved, canEnter: canEnter)
    }

    func travel(to kind: PuzzleKind, in selected: ExpeditionCosmos? = nil) {
        let cosmos = selected ?? expeditionCosmos
        guard expeditionCosmosIDs.contains(cosmos.id), isExpeditionOpen(kind, in: cosmos) else { return }
        if cosmos.id == .curated {
            guard data.expeditionLocation != kind else { return }
            data.expeditionLocation = kind
        } else {
            let key = cosmos.packID(for: .sudoku)
            var locations = data.expeditionCosmosLocations ?? [:]
            guard locations[key] != kind else { return }
            locations[key] = kind
            data.expeditionCosmosLocations = locations
        }
    }

    // MARK: Daily

    /// Saved under the day for Solar (`easy`, the level of every daily before the ladder) and
    /// under the day and tier for the rest, such as "2026-12-23 medium".
    static func dailyKey(_ day: DayKey, tier: Difficulty) -> String {
        tier == .easy ? day.description : "\(day) \(tier.rawValue)"
    }

    /// The types solved in one tier of a day's ladder.
    func dailyCompleted(_ day: DayKey, tier: Difficulty = DailyChallenge.tiers[0]) -> Set<PuzzleKind> {
        data.dailyCompleted[Self.dailyKey(day, tier: tier)] ?? []
    }

    /// An entitlement can pre-clear only the current day, never the archive retroactively.
    /// Once granted, today's progression is not removed if an entitlement later expires.
    func applyDailyHeadStart(_ policy: AccessPolicy, on day: DayKey) {
        guard day == currentGameDay, day >= DailyChallenge.ladderStart,
              data.dailyHeadStartLatestDay.map({ day >= $0 }) ?? true else { return }
        let hadStar = hasDailyStar(day)
        let old = dailyPreclearedTiers(day)
        let updated = old.union(policy.dailyPreclearedTiers)
        guard updated != old || data.dailyHeadStartLatestDay != day else { return }
        data.dailyHeadStartLatestDay = day
        if updated != old {
            var days = data.dailyPrecleared ?? [:]
            days[day.description] = updated
            data.dailyPrecleared = days
        }
        if !hadStar && hasDailyStar(day) {
            var starOn = data.dailyStarOn ?? [:]
            starOn[day.description] = day
            data.dailyStarOn = starOn
            recordAchievement(.streak(streak(today: day)))
        }
        flush()
    }

    func dailyPreclearedTiers(_ day: DayKey) -> Set<Difficulty> { data.dailyPrecleared?[day.description] ?? [] }

    /// Progression can use a paid head start; timed solve records never do.
    func dailyProgressionCleared(_ day: DayKey, tier: Difficulty) -> Bool {
        dailyPreclearedTiers(day).contains(tier) || dailyCleared(day, tier: tier)
    }

    /// A pre-cleared tier earns its five Stardust only once a genuine primary Daily
    /// puzzle at this difficulty or higher is solved on the same daily challenge.
    func dailyPreclearEarned(_ day: DayKey, tier: Difficulty) -> Bool {
        guard dailyPreclearedTiers(day).contains(tier) else { return false }
        return DailyChallenge.tiers.contains { level in
            level >= tier && !dailyCompleted(day, tier: level).intersection(dailyKinds(day, tier: level)).isEmpty
        }
    }

    func dailyRewardCleared(_ day: DayKey, tier: Difficulty) -> Bool {
        dailyCleared(day, tier: tier) || dailyPreclearEarned(day, tier: tier)
    }

    /// Distinct completed primary Daily puzzles, including qualified head starts.
    /// Replaying a pre-cleared puzzle records a time, never a second Stardust.
    func dailyStardustCount(_ day: DayKey, tiers: [Difficulty] = DailyChallenge.tiers) -> Int {
        tiers.reduce(0) { total, tier in
            let kinds = dailyKinds(day, tier: tier)
            return total + (dailyPreclearEarned(day, tier: tier) ? kinds.count : dailyCompleted(day, tier: tier).intersection(kinds).count)
        }
    }

    private(set) var tokenPlan: TokenPlan = .standard

    /// A local practice season never blocks solo spending. Canonical solo wallets may
    /// continue while a closed rank is unavailable, but only at the verified base plan.
    var walletReady: Bool {
        if isCanonicalCandidate || !permitsLeagueBenefits { return true }
        guard league.hasJoined, let week = league.week else { return true }
        return week >= LeagueWeek(containing: currentLeagueDay)
    }

    var leagueRankPending: Bool {
        isCanonicalCandidate && league.needsVerifiedRank(today: currentLeagueDay)
    }

    var latestLeagueNoContest: LeagueWeek? {
        let legacy = data.canonicalLeagueExpiredProofs?.values.map(\.score.week).max()
        let weekly = data.canonicalWeeklyLeagueExpired?.values.map(\.score.week).max()
        return [legacy, weekly].compactMap { $0 }.max()
    }

    private func bank(at date: Date) -> TokenBank {
        let raw = data.tokens ?? TokenBank(since: date, plan: tokenPlan)
        // Keep existing balance and Vault, but never accrue a synthetic capacity bonus.
        if !permitsLeagueBenefits {
            return raw.changingLeagueBonus(to: 0, at: raw.since).changingPlan(to: tokenPlan, at: date)
        }
        if leagueRankPending, let week = league.week {
            let boundary = leagueBoundary(week.next.monday)
            if date >= boundary {
                // Accrue the old verified capacity to the closing boundary only.
                // Changing the bonus preserves existing excess and Vault funds.
                let base = raw.leagueBonus == 0 ? raw : raw.changingLeagueBonus(to: 0, at: boundary)
                return base.changingPlan(to: tokenPlan, at: date)
            }
        }
        return raw.changingLeagueBonus(to: league.leagueBonus, at: date).changingPlan(to: tokenPlan, at: date)
    }

    func setTokenPlan(_ plan: TokenPlan) {
        tokenPlan = plan
        guard walletReady else { return } // settle prior weeks under the recorded plan first
        let refreshed = bank(at: now())
        if data.tokens != refreshed { data.tokens = refreshed }
    }

    /// Do not advance an old week's Core cap while rollover is in flight.
    var tokensNow: TokenBank {
        guard !walletReady, let week = league.week else { return bank(at: now()) }
        let boundary = leagueBoundary(week.next.monday)
        return (data.tokens ?? TokenBank(since: boundary, plan: tokenPlan)).settled(at: boundary)
    }

    func earnAdTokens() {
        guard tokenPlan == .standard, walletReady else { return }
        let date = now()
        data.tokens = bank(at: date).addingAdTokens(at: date)
    }

    /// If an ad finishes during a week transition, settle the wallet before crediting
    /// and performing the requested action. An old save can never credit the new save.
    func creditCompletedAd(generation: Int) async -> Bool {
        guard generation == saveGeneration, tokenPlan == .standard else { return false }
        if !walletReady { guard await settleLeague(today: currentLeagueDay) else { return false } }
        guard generation == saveGeneration, walletReady, tokenPlan == .standard else { return false }
        earnAdTokens()
        flush()
        return true
    }

    @discardableResult
    func spendTokens(_ count: Int) -> Bool {
        if count == 0 { return true }
        guard walletReady else { return false }
        let date = now()
        guard let after = bank(at: date).spending(count, at: date) else { return false }
        data.tokens = after
        return true
    }

    /// A purchase credits reserve, never the active counter. Persist its receipt with the balance.
    func creditMockPhotons(_ receipt: MockPhotonReceipt) -> Bool {
        guard !isCanonicalCandidate else { return false }
        guard receipt.saveKey == saveKey, walletReady else { return false }
        if hasCreditedMockPhoton(receipt.id) { return true }
        let date = now()
        guard let credited = bank(at: date).addingPurchased(receipt.pack.amount, at: date) else { return false }
        var updated = data
        updated.tokens = credited
        updated.creditedPhotonReceipts = (updated.creditedPhotonReceipts ?? []).union([receipt.id])
        guard let blob = try? JSONEncoder().encode(updated) else { return false }
        defaults.set(blob, forKey: saveKey)
        data = updated
        return true
    }

    func hasCreditedMockPhoton(_ id: UUID) -> Bool { data.creditedPhotonReceipts?.contains(id) == true }

    @discardableResult
    func refillFromReserve() -> Bool {
        guard walletReady else { return false }
        let date = now()
        guard let refilled = bank(at: date).refillingFromReserve(at: date) else { return false }
        data.tokens = refilled
        flush()
        return true
    }

    /// Explicit mock reset clears purchased reserve only, not rewards or refill eligibility.
    func resetMockPhotonReserve() {
        let current = tokensNow
        data.tokens = TokenBank(stored: current.stored, since: current.since, plan: current.plan,
                               earned: current.earned, leagueBonus: current.leagueBonus)
        flush()
    }

    /// Days in a row, through today or yesterday, that earned a Nebula.
    func nebulaStreak(today: DayKey) -> Int {
        DailyRewards.currentRun(of: Set(dailyDays.filter { dailyTiersCleared($0) >= Self.tierRewardTiers }), through: today)
    }

    /// Ad-free Galactic or Cosmic attempts left today from the streak perk. They're lost if the
    /// streak breaks, since the grant follows the streak as it stands.
    func freeAttemptsLeft(today: DayKey) -> Int {
        let perk = DailyRewards.freeAttempts(starStreak: streak(today: today).current, nebulaStreak: nebulaStreak(today: today))
        return max(0, perk - (data.freeAttemptsUsed?[today.description] ?? 0))
    }

    /// Uses one of today's streak-perk attempts. Returns false if none is left.
    @discardableResult
    func spendFreeAttempt(today: DayKey) -> Bool {
        guard freeAttemptsLeft(today: today) > 0 else { return false }
        // Only today's count matters, so older days are dropped.
        data.freeAttemptsUsed = [today.description: (data.freeAttemptsUsed?[today.description] ?? 0) + 1]
        return true
    }

    /// This player's seed for their daily picks. Settable for tests.
    var playerSeed: UInt64 {
        get { data.playerSeed ?? 0 }
        set { data.playerSeed = newValue }
    }

    /// The player's own five types in a tier of a day's ladder.
    func dailyKinds(_ day: DayKey, tier: Difficulty) -> [PuzzleKind] {
        DailyChallenge.kinds(on: day, tier: tier, player: playerSeed)
    }

    /// The rest of a tier's types: extras for Plus once the tier is cleared, with no reward.
    func dailyExtras(_ day: DayKey, tier: Difficulty) -> [PuzzleKind] {
        DailyChallenge.extras(on: day, tier: tier, player: playerSeed)
    }

    /// Whether the player solved all of their five in a tier that day.
    func dailyCleared(_ day: DayKey, tier: Difficulty) -> Bool {
        Set(dailyKinds(day, tier: tier)).isSubset(of: dailyCompleted(day, tier: tier))
    }

    /// Levels the player has cleared on `DailyChallenge.masteryRun` days in a row, so they may
    /// start the ladder one level higher.
    var masteredDailyTiers: Set<Difficulty> {
        var cleared: [Difficulty: Set<DayKey>] = [:]
        for (key, kinds) in data.dailyCompleted where !kinds.isEmpty {
            let parts = key.split(separator: " ")
            guard let day = DayKey(String(parts[0])) else { continue }
            let tier = parts.count > 1 ? Difficulty(rawValue: String(parts[1])) : .easy
            if let tier, dailyCleared(day, tier: tier) { cleared[tier, default: []].insert(day) }
        }
        return DailyChallenge.masteredTiers { cleared[$0] ?? [] }
    }

    /// The day's tiers the player can play: the first, then each one after a tier cleared that
    /// day or mastered.
    func openDailyTiers(_ day: DayKey) -> [Difficulty] {
        DailyChallenge.openTiers(mastered: masteredDailyTiers) { dailyProgressionCleared(day, tier: $0) }
    }

    /// A daily level the player has just cleared, until a ladder on screen shows the way on from
    /// it. It isn't saved: after a restart the ladder simply opens on the next level.
    private(set) var levelClear: LevelClear?
    /// Changes when a ladder already on screen should look at `levelClear` (dev mode closing).
    private(set) var levelClearCue = 0

    struct LevelClear: Equatable {
        let day: DayKey
        let level: Difficulty
        /// Where the ladder goes next, or nil at its end.
        let next: Difficulty?
        /// Dev mode showing it again: it flies as `replaysAsJourney` says and marks nothing.
        var isReplay = false
    }

    /// Hands a level clear to the one ladder that shows it. False if it's gone already.
    func takeLevelClear(_ clear: LevelClear) -> Bool {
        guard levelClear == clear else { return false }
        levelClear = nil
        return true
    }

    /// Dev mode: shows a level's clear again, as if it had just happened.
    func replayLevelClear(_ level: Difficulty, day: DayKey) {
        levelClear = LevelClear(day: day, level: level, next: DailyChallenge.tiers.first { $0 > level }, isReplay: true)
    }

    func cueLevelClear() { levelClearCue += 1 }

    /// The level the Today tab opens on: the lowest open one still to clear, or the highest open
    /// one once they are all cleared.
    func currentDailyTier(_ day: DayKey) -> Difficulty {
        let open = openDailyTiers(day)
        return open.first { !dailyProgressionCleared(day, tier: $0) } ?? open.last ?? DailyChallenge.tiers[0]
    }

    /// The player's own daily puzzles solved so far, across the given tiers (all by default).
    /// Extras don't count.
    func dailySolvedCount(_ day: DayKey, tiers: [Difficulty] = DailyChallenge.tiers) -> Int {
        tiers.reduce(0) { total, tier in
            total + dailyCompleted(day, tier: tier).intersection(dailyKinds(day, tier: tier)).count
        }
    }

    /// Days with any daily solved. Keys are the day, or the day and a tier ("2026-12-23 medium").
    private var dailyDays: Set<DayKey> {
        Set(data.dailyCompleted.compactMap { entry -> DayKey? in
            entry.value.isEmpty ? nil : DayKey(String(entry.key.prefix { $0 != " " }))
        })
    }

    /// Whether a day has its streak star: a whole tier of the player's own set cleared. Days
    /// before the ladder (`DailyChallenge.ladderStart`) keep the old rule: any daily solved.
    func hasDailyStar(_ day: DayKey) -> Bool {
        if day < DailyChallenge.ladderStart { return dailyDays.contains(day) }
        return DailyChallenge.tiers.contains { dailyRewardCleared(day, tier: $0) }
    }

    /// How many tiers the player cleared on a day.
    func dailyTiersCleared(_ day: DayKey) -> Int {
        DailyChallenge.tiers.filter { dailyRewardCleared(day, tier: $0) }.count
    }

    /// Clearing this many tiers in a day (15 puzzles) earns the day's `DailyRewards.tierReward`.
    static let tierRewardTiers = 3

    /// Days the player cleared `tierRewardTiers` tiers: one tier reward each.
    var tierRewardDays: Set<DayKey> {
        dailyDays.filter { dailyTiersCleared($0) >= Self.tierRewardTiers }
    }

    var tierRewards: Int { tierRewardDays.count }

    /// Days the player cleared every tier (all 25 puzzles).
    var fullClearDays: Set<DayKey> {
        dailyDays.filter { dailyTiersCleared($0) == DailyChallenge.tiers.count }
    }

    /// The player's sky: every streak star, Nebula and Supernova they have earned.
    func publicSky(today: DayKey) -> PublicSky {
        if let days = Self.launchSampleSky() { return .sample(days: days, endingOn: today) }
        return PublicSky(stars: streak(today: today).stars,
                         nebulae: tierRewardDays.sorted(),
                         supernovae: fullClearDays.sorted())
    }

    /// Constellations: every `DailyRewards.starsPerConstellation` streak stars in a row join
    /// into one.
    func constellations(today: DayKey) -> Int {
        DailyRewards.constellations(stars: streak(today: today).stars)
    }

    /// The streak as of `today`. A day counts once the player clears a whole tier of their
    /// daily set (usually the first five, Lunar): that earns the day's star. Clears inside the
    /// repair window count late, and earned freezes cover missed days (see `Streak`).
    func streak(today: DayKey) -> StreakSummary {
        var solves: [DayKey: DayKey] = [:]
        for day in dailyDays where hasDailyStar(day) {
            let key = day.description
            // Before the ladder the first daily solved earned the star, so a tier cleared later
            // (after the repair window) must not move that day's earning date.
            solves[day] = day < DailyChallenge.ladderStart
                ? data.dailySolvedOn?[key] ?? day
                : data.dailyStarOn?[key] ?? data.dailySolvedOn?[key] ?? day
        }
        let rules = StoreRulesSource.current()
        return Streak.summary(solves: solves, today: today, rules: rules.streak, earliest: rules.launchDay)
    }

    func dailyStreak(today: DayKey) -> Int { streak(today: today).current }

    // MARK: Streak keys

    var keyedLevels: Set<PackLevelRef> { data.keyedLevels ?? [] }

    /// Keys earned by streaks and not yet used. Each opens one pack level for good.
    func keysAvailable(today: DayKey) -> Int {
        max(0, streak(today: today).keysEarned - keyedLevels.count)
    }

    /// Opens a level with a key. Returns false when no key is left.
    @discardableResult
    func useKey(on level: PackLevelRef, today: DayKey) -> Bool {
        guard keysAvailable(today: today) > 0, !keyedLevels.contains(level) else { return false }
        var levels = keyedLevels
        levels.insert(level)
        data.keyedLevels = levels
        return true
    }

    // MARK: Achievements

    var achievements: AchievementProgress { data.achievements ?? AchievementProgress() }

    /// Achievements earned since the game or screen that shows them last took them.
    private(set) var unannouncedAchievements: [AchievementID] = []

    /// The one seam every mode reports through: solves (from `recordSolve`), daily levels,
    /// Expedition, leagues and app opens. Returns what the event just earned.
    ///
    /// Expedition landings and explored sites are reported from `recordSolve`, settled league
    /// weeks from `settleLeague`.
    ///
    /// Daily levels report `.dailyLevelCleared(level:assisted:)` from `recordSolve` when a whole
    /// level is first cleared (0 = Lunar), with `assisted` true if any of its puzzles used a hint
    /// or a check.
    @discardableResult
    func recordAchievement(_ event: AchievementEvent) -> [AchievementID] {
        guard !isCanonicalProjection else { return [] }
        var progress = achievements
        let earned = progress.record(event, at: now())
        if progress != data.achievements { data.achievements = progress }
        announce(earned)
        return earned
    }

    /// Takes the achievements waiting to be shown, so they're announced once.
    func takeUnannouncedAchievements() -> [AchievementID] {
        defer { unannouncedAchievements = [] }
        return unannouncedAchievements
    }

    /// Marks every achievement earned: for Dev Mode and for tests that measure other moments.
    func earnAllAchievements() {
        var progress = achievements
        progress.earnAll(at: now())
        data.achievements = progress
        unannouncedAchievements = []
    }

    /// Only the player's own save reaches Game Center: never dev mode's, never a scratch copy.
    var reportsToFriends: Bool { !isCanonicalCandidate && saveKey == Self.playerSaveKey }

    /// Brings a shared sky up to date. Only the player's own save is ever shared.
    private func shareSky() {
        guard reportsToFriends else { return }
        let sky = publicSky(today: currentGameDay)
        Task { await SkySharing.publish(sky) }
    }

    /// Remembers that a friend gave a hint on this puzzle. The game counts it, whether it is
    /// open now or opened later.
    func noteFriendHint(puzzleID: String) {
        let ids = (defaults.stringArray(forKey: friendHintKey) ?? []).filter { $0 != puzzleID }
        defaults.set(Array((ids + [puzzleID]).suffix(200)), forKey: friendHintKey)
        friendHintedPuzzle = puzzleID
    }

    func isFriendHinted(_ puzzleID: String) -> Bool {
        defaults.stringArray(forKey: friendHintKey)?.contains(puzzleID) == true
    }

    private var friendHintKey: String { "\(saveKey).friend-hinted" }

    /// Sends what Game Center may have missed while signed out.
    func reportToFriends() {
        guard reportsToFriends else { return }
        shareSky()
        AchievementGameCenter.reportAll(achievements)
        // Old queued Daily/streak and opponent data had no fair admission proof.
        FriendScoreReporter.discardUnverifiedScores(defaults: defaults, saveKey: saveKey)
        LeagueGameCenter.discardLegacyCache(defaults: defaults)
    }

    private func announce(_ earned: [AchievementID]) {
        guard !earned.isEmpty else { return }
        unannouncedAchievements.append(contentsOf: earned.filter { !unannouncedAchievements.contains($0) })
        if reportsToFriends { AchievementGameCenter.report(earned) }
    }

    /// Solves from before achievements existed still count, quietly (nothing is announced).
    /// It runs once per save, while the save has no achievement record yet; after that every
    /// solve reports itself, so stats are never imported twice.
    private func catchUpAchievements() {
        guard data.achievements == nil else { return }
        var progress = AchievementProgress()
        let kinds = Set(data.stats.filter { Self.hasFreeSolve($0.value) }.keys)
        let firstLevels = Set((data.packsSolved ?? [:]).filter { $0.value.contains(0) }.keys)
        let hasDailies = data.dailyCompleted.values.contains { !$0.isEmpty }
        let earned = progress.catchUp(kindsSolved: kinds, firstLevelsSolved: firstLevels,
                                      streak: hasDailies ? streak(today: currentGameDay) : nil, at: now())
        if progress != AchievementProgress() { data.achievements = progress }
        if reportsToFriends { AchievementGameCenter.report(earned) }
    }

    /// Whether a puzzle type's record holds an achievement-eligible solve. All difficulty
    /// levels are now attainable without an entitlement; older unclassified solves count too.
    static func hasFreeSolve(_ stats: KindStats) -> Bool {
        let levels = stats.byDifficulty ?? [:]
        let tracked = levels.values.reduce(0) { $0 + $1.solved }
        if stats.solved > tracked { return true }
        return levels.contains { Achievements.counts($0.key) && $0.value.solved > 0 }
    }

    // MARK: League

    var league: LeagueState { data.league ?? LeagueState() }

    /// Local simulations must not grant competitive rewards or increase the ordinary Core.
    /// Canonical authority and the isolated Dev save have separate validated/test-only rules.
    private var permitsLeagueBenefits: Bool { isCanonicalCandidate || saveKey == Self.devSaveKey }

    /// Prepares trial attempts and settles every finished week. Settling a week with
    /// solves builds its rivals (seven boards), so it runs off the main thread. Returns false when
    /// the save changed meanwhile (dev mode turned on or off): `today` belonged to the old save's
    /// clock, so nothing is written and the caller stops.
    @discardableResult
    func settleLeague(today: DayKey) async -> Bool {
        let generation = saveGeneration
        // Anything that changes meanwhile (a try started, a solve, another settle) wins, and the
        // settle runs again on top of it.
        for _ in 0..<3 {
            guard saveGeneration == generation else { return false }
            let before = league
            let requestedDay = currentLeagueDay
            // Dev mode's save plays the ten-league ladder now; real saves switch on its Monday.
            let tenLeaguesNow = saveKey == Self.devSaveKey
            let (after, newResults) = await Task.detached(priority: .userInitiated) { () -> (LeagueState, [LeagueResult]) in
                var state = before
                state.join(today: requestedDay)
                // Ordinary legacy play is a local simulation. Only Dev exercises reward fixtures;
                // real competitive settlement is handled by canonical authority with proof.
                let results = state.settle(today: requestedDay, scoredPreview: tenLeaguesNow,
                                           allowSimulatedRewards: tenLeaguesNow)
                if tenLeaguesNow { state.devUseTenLeagues() }
                return (state, results)
            }.value
            guard saveGeneration == generation else { return false }
            guard league == before, currentLeagueDay == requestedDay else { continue }
            applyLeagueSettlement(after, results: newResults)
            return true
        }
        return false // no commit happened; caller must not start a paid action
    }

    /// One implementation of wallet and progression for both local and canonical candidates.
    private func applyLeagueSettlement(_ after: LeagueState, results: [LeagueResult]) {
        let expectedBonus = permitsLeagueBenefits ? after.leagueBonus : 0
        guard after != league || data.tokens?.leagueBonus != expectedBonus else { return }
        if !permitsLeagueBenefits {
            var updated = data
            updated.league = after
            updated.tokens = bank(at: now())
            data = updated
            flush()
            return
        }
        let date = now()
        var wallet = data.tokens ?? TokenBank(since: date, plan: tokenPlan)
        let deferredRank = leagueRankPending
        if deferredRank { wallet = bank(at: date) }
        for result in results {
            // A delayed verified rank changes capacity prospectively; no replay
            // of unverified historical regeneration or earlier solo spends.
            let boundary = deferredRank ? date : leagueBoundary(result.week.next.monday)
            wallet = wallet.changingLeagueBonus(to: result.leftLeague == true ? 0 : LeagueState.basePhotonReward(in: result.next), at: boundary)
            wallet = wallet.addingLeagueReward(result.photonReward ?? 0, at: boundary)
        }
        wallet = wallet.changingLeagueBonus(to: after.leagueBonus, at: date).changingPlan(to: tokenPlan, at: date)
        var updated = data
        updated.league = after
        updated.tokens = wallet
        data = updated
        flush()
        reportLeagueResults(results)
    }

    /// Settled weeks count toward Promoted, Event Horizon and Retrograde.
    private func reportLeagueResults(_ results: [LeagueResult]) {
        guard permitsLeagueBenefits else { return }
        for result in results where result.leftLeague != true {
            let move: LeagueMove = switch result.outcome {
            case .up: .promoted
            case .stay: .stayed
            case .down: .demoted
            }
            let tier = result.version.rank(result.next) - 1
            let top = result.version.order.count - 1
            let previous = league.results.first { $0.week.next == result.week }
            recordAchievement(.leagueWeekSettled(week: result.week.monday, move: move, tier: tier, topTier: top,
                                                  regainedPreviousLeague: result.regainsLeague(after: previous)))
        }
    }

    /// The try that tapping Start would spend on today's league puzzle, or nil when none are
    /// left. Opening its board spends nothing.
    func nextLeagueAttempt(today: DayKey) -> LeagueAttempt? {
        var state = league
        state.join(today: today)
        return state.nextAttempt(today: today)
    }

    /// The player tapped Start: spends `attempt` (today's next try) and starts its clock now. A
    /// try under way is abandoned and its board dropped. False, spending nothing, when `attempt`
    /// is no longer the next try (midnight passed, or another try was started meanwhile).
    func startLeagueAttempt(_ attempt: LeagueAttempt) -> Bool {
        let today = currentLeagueDay
        guard attempt.belongs(to: today) else { return false }
        var state = league
        state.join(today: today)
        if attempt.scored != nil {
            guard (saveKey == Self.devSaveKey || (isCanonicalCandidate && !isCanonicalProjection && attempt.scored?.weekly != nil)), state.startScoredAttempt(attempt, today: today, at: now().timeIntervalSince1970) else { return false }
            data.league = state
            flush()
            return true
        }
        guard !state.rulesVersion.isScoreBased else { return false }
        // A try spent by an older version before its board showed has no clock yet: Start starts
        // it without spending another.
        if state.openAttempt(today: today) == attempt, state.elapsed(attempt, at: 0) == nil {
            state.markOpened(attempt, at: now().timeIntervalSince1970)
            data.league = state
            flush()
            return true
        }
        guard state.nextAttempt(today: today) == attempt else { return false }
        if let open = state.openAttempt(today: today) {
            clearSession(id: LeagueRound.puzzleID(for: open))
        }
        guard state.startAttempt(today: today) == attempt else { return false }
        state.markOpened(attempt, at: now().timeIntervalSince1970)
        data.league = state
        flush()
        return true
    }

    /// Whether `attempt` is the try under way, with its clock running.
    func leagueTryStarted(_ attempt: LeagueAttempt) -> Bool { leagueElapsed(attempt) != nil }

    /// Seconds a league try has run, on the real clock: pausing or leaving the game never stops it.
    func leagueElapsed(_ attempt: LeagueAttempt) -> TimeInterval? {
        league.elapsed(attempt, at: now().timeIntervalSince1970)
    }

    /// Records a league solve. Returns true when it counted toward the week (an unaided solve of
    /// the try under way, on its own day).
    @discardableResult
    func recordLeagueSolve(_ session: GameSession) -> Bool {
        guard session.completed, let attempt = session.leagueAttempt else { return false }
        var state = league
        let counted: Bool
        if attempt.scored != nil {
            guard saveKey == Self.devSaveKey || (isCanonicalCandidate && !isCanonicalProjection && attempt.scored?.weekly != nil) else { return false }
            counted = state.recordScoredSolve(session, today: currentLeagueDay, at: now().timeIntervalSince1970)
        } else {
            counted = state.recordSolve(attempt, at: now().timeIntervalSince1970, played: session.elapsed,
                                        aided: session.hintsUsed > 0, today: currentLeagueDay,
                                        undoPenalty: session.undoPenaltySeconds)
        }
        guard counted else { return false }
        let date = now()
        let wallet = bank(at: date).changingLeagueBonus(to: permitsLeagueBenefits ? state.leagueBonus : 0, at: date)
        var updated = data
        updated.league = state
        updated.tokens = wallet
        data = updated
        flush() // membership, score and any verified/test-only Core eligibility persist together
        return true
    }

    func abandonScoredLeagueAttempt(_ attempt: LeagueAttempt) {
        guard saveKey == Self.devSaveKey else { return }
        var state = league
        guard state.abandonScoredAttempt(attempt, at: now().timeIntervalSince1970) else { return }
        data.league = state
        clearSession(id: LeagueRound.puzzleID(for: attempt))
        flush()
    }

    func acknowledgeLeagueResult() {
        var state = league
        state.markResultSeen()
        data.league = state
    }

    /// The promotion flight has played: it doesn't play again for that week.
    func markLeaguePromotionFlown(_ result: LeagueResult, generation: Int) {
        guard saveGeneration == generation else { return }
        var state = league
        state.markPromotionFlown(result)
        if state != data.league { data.league = state }
    }

    /// Dev mode: a promotion flight to show on League, from this league to the next. Not saved.
    private(set) var leagueFlightReplay: League?
    /// Changes when a League screen already showing should look at `leagueFlightReplay`.
    private(set) var leagueFlightCue = 0

    func replayLeaguePromotion(from league: League) {
        guard league < .singularity else { return }
        leagueFlightReplay = league
    }

    /// Hands the dev replay to the League screen that shows it. False if it's gone already.
    func takeLeagueFlightReplay() -> League? {
        defer { leagueFlightReplay = nil }
        return leagueFlightReplay
    }

    func cueLeagueFlight() { leagueFlightCue += 1 }

    // MARK: Journeys

    /// Where a flight goes, for `journeysFlown`: the next daily level, all five gathered, or a league.
    static func journeyKey(daily next: Difficulty?) -> String { "daily.\(next?.rawValue ?? "all")" }
    static func journeyKey(league: League) -> String { "league.\(league.rawValue)" }

    /// Whether the flight to `key` is the first, so a journey. Dev replays go by `replaysAsJourney`.
    func isFirstJourney(to key: String, replay: Bool = false) -> Bool {
        replay ? replaysAsJourney : !(data.journeysFlown ?? []).contains(key)
    }

    /// The journey to `key` has been flown: later flights there are the ordinary kind.
    func markJourneyFlown(_ key: String) {
        guard !(data.journeysFlown ?? []).contains(key) else { return }
        data.journeysFlown = (data.journeysFlown ?? []).union([key])
    }

    /// Dev mode: replays fly as a first time (a journey) or as a repeat. Not saved.
    var replaysAsJourney = true

    /// Dev mode: every level and league flies its journey again.
    func forgetJourneys() { data.journeysFlown = nil }

    /// True while the dev panel (a sheet) is open: a flight would play hidden under it, so
    /// screens wait for `cueLeagueFlight` when it closes.
    private(set) var flightsHeld = false

    func holdFlights(_ held: Bool) { flightsHeld = held }

    // MARK: In-progress games

    func savedSession(id: String) -> GameSession? { data.inProgress[id] }

    func canonicalHintMayDeepen(id: String) -> Bool {
        guard let attempt = data.canonicalAttemptIDs?[id] else { return false }
        return data.canonicalHintOpenAttempts?.contains(attempt) == true
    }

    /// Whether a daily of this type and tier was started on `day` and is waiting to be finished.
    func hasSavedDaily(_ kind: PuzzleKind, day: DayKey, tier: Difficulty) -> Bool {
        data.inProgress.values.contains { $0.dailyDay == day && $0.puzzle.kind == kind && $0.puzzle.difficulty == tier }
    }

    func hasSavedDaily(on day: DayKey) -> Bool { data.inProgress.values.contains { $0.dailyDay == day } }

    /// Unfinished games whose clock has started, the latest first. A puzzle that was only looked at
    /// isn't one, and a league try is picked up from League.
    private var startedGames: [GameSession] {
        data.recentIDs.reversed().compactMap { data.inProgress[$0] }
            .filter { $0.leagueAttempt == nil && ClockStart.isRunning($0) }
    }

    /// The game Today offers to continue: the latest one played, unless the player waved it away.
    var gameToContinue: GameSession? {
        startedGames.first.flatMap { data.hiddenFromContinue?.contains($0.puzzle.id) == true ? nil : $0 }
    }

    /// Every unfinished game of one puzzle type, wherever it was started, the latest first. This is
    /// where a game hidden from Continue can always be picked up again.
    func unfinishedGames(of kind: PuzzleKind) -> [GameSession] {
        data.recentIDs.reversed().compactMap { data.inProgress[$0] }.filter {
            $0.leagueAttempt == nil && $0.puzzle.kind == kind &&
            (ClockStart.isRunning($0) || data.paidSessionIDs?.contains($0.puzzle.id) == true)
        }
    }

    /// A paid start is not lost when generation finishes after leaving the screen; it is
    /// available from this puzzle's unfinished list, without changing Today's Continue order.
    func preservePaidAttempt(_ session: GameSession) {
        data.paidSessionIDs = (data.paidSessionIDs ?? []).union([session.puzzle.id])
        save(session)
        flush()
    }

    /// Takes the game off Today's Continue until it's played again; another game shows as usual.
    /// The saved game isn't touched.
    func hideFromContinue(id: String) {
        guard data.inProgress[id] != nil else { return }
        data.hiddenFromContinue = (data.hiddenFromContinue ?? []).intersection(data.inProgress.keys).union([id])
    }

    func save(_ session: GameSession) {
        guard !session.completed else { return }
        // Only opening a game changes nothing: neither which one was played last, nor whether it's
        // hidden from Continue. Playing on brings it back.
        guard data.inProgress[session.puzzle.id] != session else { return }
        data.hiddenFromContinue?.remove(session.puzzle.id)
        data.inProgress[session.puzzle.id] = session
        data.recentIDs.removeAll { $0 == session.puzzle.id }
        data.recentIDs.append(session.puzzle.id)
        // Paid attempts must remain resumable, even if the player hasn't made a move.
        // Keep the ordinary history bounded without silently throwing away a paid puzzle.
        while data.recentIDs.count > 12 {
            let candidates = data.recentIDs.dropLast().indices.filter { index in
                data.paidSessionIDs?.contains(data.recentIDs[index]) != true
            }
            let stale = candidates.first { !(data.inProgress[data.recentIDs[$0]].map(ClockStart.isRunning) ?? false) }
            guard let index = stale ?? candidates.first else { break }
            let removed = data.recentIDs.remove(at: index)
            data.inProgress.removeValue(forKey: removed)
        }
    }

    func clearSession(id: String) {
        data.inProgress.removeValue(forKey: id)
        data.paidSessionIDs?.remove(id)
        data.recentIDs.removeAll { $0 == id }
        data.hiddenFromContinue?.remove(id)
    }

    func resetAll() {
        let settings = data.settings
        let seed = data.playerSeed
        let wallet = walletReady ? tokensNow : data.tokens
        let receipts = data.creditedPhotonReceipts
        let voyageRewards = data.rewardedVoyages
        let honors = Dictionary(uniqueKeysWithValues: journeyHonors.map { ($0.id, $0) })
        let voyageStart = latestVoyageStart
        let league = data.league
        let latestHeadStartDay = data.dailyHeadStartLatestDay
        data = SaveData()
        data.dailyHeadStartLatestDay = latestHeadStartDay
        data.league = league // don't reset competitive membership or replay weekly awards
        data.settings = settings
        data.playerSeed = seed
        data.creditedPhotonReceipts = receipts
        data.rewardedVoyages = voyageRewards
        data.journeyHonors = honors
        data.latestVoyageStart = [voyageStart, latestVoyageStart].compactMap { $0 }.max()
        data.tokens = wallet // Core, Vault, rate and pending rollover survive a progress reset
        flush()
    }

    // MARK: Persistence

    private func scheduleSave() {
        guard !isCanonicalCandidate else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        guard !isCanonicalCandidate else { return }
        if let blob = try? JSONEncoder().encode(data) {
            defaults.set(blob, forKey: saveKey)
        }
    }
}

extension DayKey {
    /// Reads the `yyyy-mm-dd` form that `description` writes.
    init?(_ text: String) {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }
}
