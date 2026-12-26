import Foundation
import PuzzleCore
import JavaScriptKit

struct WebSave: Codable {
    var schema = 4
    var bank: TokenBank
    var session: GameSession? = nil
    var started = false
    var best: [String: Double] = [:]
    var cleared: Set<Difficulty> = []
    var clearedByKind: [String: Set<Difficulty>]? = nil
    var regionCode: String? = nil
    var selectedKind: PuzzleKind? = nil
    var mode: String? = nil
    var daily: WebDailyProgress? = nil
    var selectedDay: DayKey? = nil
    var today: DayKey? = nil
    var suspended: [String: WebSuspended]? = nil
    var journey: WebJourneyProgress? = nil
    var selectedWorld: String? = nil
    var selectedCollection: Int? = nil
    var selectedMap: Int? = nil
    var selectedPlanet: PuzzleKind? = nil
    var practice: WebLeaguePractice? = nil
    var selectedLeague: League? = nil
    var equippedHonor: String? = nil
    var bestByKind: [String: Double]? = nil
    var profile: WebProfileProgress? = nil
    var solved = 0
    var attempted = Set<String>()
    var pendingAd: String? = nil
    /// The board a paid hint was shown on and how far it is open. Showing its rule on the same
    /// board is free (CLAUDE.md: revealing the rest of an already-paid hint costs nothing).
    var hintEntries: [Int?]? = nil
    var hintDepth: HintDepth? = nil
}

struct WebSuspended: Codable {
    let session: GameSession
    let started: Bool
    let hintEntries: [Int?]?
    let hintDepth: HintDepth?
}
struct WebResume: Encodable {
    let id: String
    let name: String
    let difficulty: String
    let day: String?
}
func sessionMode(_ s: GameSession) -> String {
    if s.leagueAttempt != nil { return "practice" }
    if s.dailyDay != nil { return "today" }
    if let ref = s.packLevel { return Expedition.isExpedition(ref.packID) ? "journey" : "worlds" }
    return "explore"
}
func resumeKey(_ s: GameSession) -> String {
    if let attempt = s.leagueAttempt?.scored { return "practice|\(attempt.day.description)|\(attempt.league.rawValue)|\(attempt.challenge.slot)" }
    if let ref = s.packLevel { return "pack|\(ref.packID)|\(ref.index)" }
    if let day = s.dailyDay { return "daily|\(day.description)|\(s.puzzle.kind.rawValue)|\(s.puzzle.difficulty.rawValue)" }
    return "explore|\(s.puzzle.id)"
}
// The public build remains at released v1. An isolated internal WASM build can
// exercise the actual solo puzzle without changing public artifact eligibility.
#if LOGIVERSE_INTERNAL_PUZZLES
let webSoloKinds = PuzzleKind.internalSoloKindsV1
#else
let webSoloKinds = PuzzleKind.releasedKindsV1
#endif

struct WebKind: Encodable {
    let id: String
    let name: String
    let credit: String?
    let branded: Bool
}
struct WebReply: Encodable {
    let kind: String
    let kindName: String
    let catalog: [WebKind]
    let mode: String
    let daily: WebDailySummary?
    let resume: [WebResume]
    let activeDay: String?
    let timed: Bool
    let chapter: String
    let worlds: WebWorldSummary?
    let journey: WebJourneySummary?
    let practice: WebPracticeSummary?
    let referenceSeconds: Double?
    let themeHue: Double?
    let themeKind: String?
    let profile: WebProfileSummary?
    let streak: Int
    let reducedMotion: Bool
    let haptics: Bool
    let symbols: [Int]
    let usesNumberPad: Bool
    let moveBased: Bool
    let layout: [Int]
    let inequalities: [Inequality]
    let cages: [Cage]
    let rowClues: [[Int]]
    let columnClues: [[Int]]
    let pieces: [[[Int]]]
    let magicConstant: Int?
    let target: [Int]
    let litCells: [Int]
    let legalMoves: [PuzzleMove]
    let movesLeft: Int?

    let save: String
    let error: String?
    let size: Int
    let entries: [Int?]
    let mazeEdges: [MazeEdge]
    let mazeNoOp: Bool
    let nextMazeRemovalPenalty: Int
    let givens: [Int?]
    let notes: [[Int]]
    let conflicts: [Int]
    let completed: Bool
    let started: Bool
    let canUndo: Bool
    let puzzleID: String?
    let difficulty: String?
    let elapsed: Double
    let undoPenalty: Double
    let nextUndoPenalty: Int
    let erasePenalties: [Int]
    let checkCount: Int
    let checkSeconds: Int
    let core: Int
    let capacity: Int
    let vault: Int
    let nextRefill: Double?
    let refillInterval: Double
    let hint: String?
    let hintCells: [Int]
    /// How far the hint paid for on this board is open ("look" or "rule"), or nil if none is.
    let hintShown: String?
    let rules: [String]
    let solved: Int
    let best: Double?
    let unlocked: [String]
    let adCredit: Int?
}

func encode<T: Encodable>(_ value: T) throws -> String {
    String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
}

func cleared(_ state: WebSave, _ kind: PuzzleKind) -> Set<Difficulty> {
    kind == .sudoku ? state.cleared : state.clearedByKind?[kind.rawValue] ?? []
}
func unlocked(_ state: WebSave, _ kind: PuzzleKind, _ difficulty: Difficulty) -> Bool {
    Difficulty.allCases.filter { $0 < difficulty }.allSatisfy { cleared(state, kind).contains($0) }
}
func reply(_ state: WebSave, now: Date, error: String? = nil, hint: Hint? = nil, depth: HintDepth = .look,
           adCredit: Int? = nil, selectedKind: PuzzleKind? = nil, profileRequest: WebCommand? = nil, mazeNoOp: Bool = false) -> String {
    let s = state.session, b = state.bank.settled(at: now)
    let kind = s?.puzzle.kind ?? selectedKind ?? state.selectedKind ?? .sudoku
    let p = s?.puzzle
    let mode = s.map(sessionMode) ?? state.mode ?? "explore"
    let journey = state.journey ?? WebJourneyProgress()
    let practice = state.practice ?? WebLeaguePractice()
    let utcToday = DayKey(dayNumber: Int(now.timeIntervalSince1970 / 86_400))
    let openMenu = s?.completed != false
    let day = state.today ?? utcToday
    let profile = mode == "profile" || profileRequest != nil ? WebProfileSummary(state: state, today: day, request: profileRequest) : nil
    let streak = state.daily?.streak(day).current ?? 0
    // Worlds remains a distinct saved-session route but both modes share one menu.
    let worlds: WebWorldSummary? = (mode == "worlds" || mode == "explore") && openMenu ? WebWorldSummary(journey, selected: state.selectedWorld, cycle: state.selectedCollection, region: state.regionCode) {
        unlocked(state, $0.kind, $0.difficulty) || journey.finished($0.ref)
    } : nil
    let exploration: WebJourneySummary? = mode == "journey" && openMenu ? WebJourneySummary(journey, mapIndex: state.selectedMap, planet: state.selectedPlanet, region: state.regionCode, now: now, equipped: state.equippedHonor) {
        unlocked(state, $0.kind, $0.difficulty) || journey.finished($0.ref)
    } : nil
    let equipped = state.equippedHonor.flatMap { id in journey.honors.first { $0.id == id && equippableHonor($0) } }
    let localLeague: WebPracticeSummary? = mode == "practice" && openMenu ? state.daily.map {
        WebPracticeSummary(practice, today: utcToday, league: state.selectedLeague ?? .asteroid, player: $0.player, region: state.regionCode, timestamp: now.timeIntervalSince1970)
    } : nil
    let referenceSeconds: Double? = s.flatMap { game in game.leagueAttempt?.scored?.weekly?.reference.seconds ?? (game.isTimed ? practiceReference(game.puzzle) : nil) }
    let wallElapsed: Double
    if let attempt = s?.leagueAttempt?.scored?.weekly {
        wallElapsed = practice.weeks?[practice.key(attempt.week.monday, attempt.league)]?.elapsed(attempt, at: now.timeIntervalSince1970) ?? 0
    } else { wallElapsed = 0 }
    let daily: WebDailySummary? = mode == "today" && s?.completed != false ? state.daily.flatMap { progress in
        state.today.map { today in WebDailySummary(progress, day: state.selectedDay ?? today, today: today, region: state.regionCode) }
    } : nil
    let suspended = (state.suspended ?? [:]).sorted { $0.key < $1.key }.map { key, saved in
        WebResume(id: key, name: saved.session.puzzle.kind.displayName(regionCode: state.regionCode),
            difficulty: saved.session.puzzle.difficulty.displayName, day: saved.session.dailyDay?.description)
    }
    let target: [Int]
    switch p?.kind {
    case .pegSolitaire: target = p?.solution.firstIndex(of: 1).map { [$0] } ?? []
    case .waterJugs: target = p.map { Array($0.solution.prefix(3)) } ?? []
    default: target = []
    }
    let hintShown = s.flatMap { s -> String? in
        guard !s.completed, state.hintEntries == s.entries, let depth = state.hintDepth else { return nil }
        return depth == .rule ? "rule" : "look"
    }
    return (try? encode(WebReply(kind: kind.rawValue, kindName: kind.displayName(regionCode: state.regionCode),
        catalog: webSoloKinds.map { WebKind(id: $0.rawValue, name: $0.displayName(regionCode: state.regionCode), credit: $0.credit, branded: $0.isBranded) },
        mode: mode, daily: daily, resume: suspended, activeDay: s?.dailyDay?.description,
        timed: s?.isTimed ?? true, chapter: journey.chapter, worlds: worlds, journey: exploration, practice: localLeague, referenceSeconds: referenceSeconds, themeHue: equipped?.cosmeticHue, themeKind: equipped?.kind.rawValue,
        profile: profile, streak: streak, reducedMotion: state.profile?.reducedMotion ?? false, haptics: state.profile?.haptics ?? true,
        symbols: p?.symbols ?? [], usesNumberPad: kind.usesNumberPad, moveBased: kind.isMoveBased,
        layout: p?.layout ?? [], inequalities: p?.inequalities ?? [], cages: p?.cages ?? [],
        rowClues: p?.rowClues ?? [], columnClues: p?.columnClues ?? [],
        pieces: p?.shapePieces.map { $0.map { [$0.row, $0.column] } } ?? [],
        magicConstant: p?.magicConstant, target: target,
        litCells: s.map { Rules.litCells(in: $0.puzzle, entries: $0.entries).sorted() } ?? [], legalMoves: s?.legalMoves ?? [], movesLeft: s?.movesLeft,
        save: try encode(state), error: error,
        size: s?.puzzle.size ?? 0, entries: s?.entries ?? [],
        mazeEdges: (s?.mazeEdges ?? []).sorted { ($0.from, $0.to) < ($1.from, $1.to) }, mazeNoOp: mazeNoOp, nextMazeRemovalPenalty: s?.nextMazeRemovalPenaltySeconds ?? 0, givens: s?.puzzle.givens ?? [],
        notes: s?.notes.map { $0.sorted() } ?? [], conflicts: s?.conflicts.sorted() ?? [],
        completed: s?.completed ?? false, started: state.started, canUndo: s?.canUndo ?? false,
        puzzleID: s?.puzzle.id, difficulty: s?.puzzle.difficulty.rawValue,
        elapsed: max(s?.elapsed ?? 0, wallElapsed), undoPenalty: s?.isTimed == false ? 0 : s?.undoPenaltySeconds ?? 0,
        nextUndoPenalty: s?.isTimed == false ? 0 : s?.nextUndoPenaltySeconds ?? 0,
        erasePenalties: s.map { s in s.entries.indices.map { s.isTimed ? s.editPenaltySeconds($0, to: nil) : 0 } } ?? [], checkCount: s?.checkFinding?.count ?? 0, checkSeconds: s?.checkFinding?.seconds ?? 0,
        core: b.stored, capacity: b.capacity, vault: b.reserve, nextRefill: b.nextRefill(at: now)?.timeIntervalSince1970, refillInterval: b.plan.refill,
        hint: hint?.text(at: depth), hintCells: hint?.cells(at: depth) ?? [], hintShown: hintShown,
        rules: kind.rules, solved: state.solved,
        best: s.flatMap { $0.puzzle.kind == .sudoku ? state.best[$0.puzzle.difficulty.rawValue] : state.bestByKind?["\($0.puzzle.kind.rawValue)-\($0.puzzle.difficulty.rawValue)"] },
        unlocked: Difficulty.allCases.filter { unlocked(state, kind, $0) }.map(\.rawValue), adCredit: adCredit))) ?? "{}"
}

struct WebCommand: Decodable {
    let type: String
    var region: String? = nil
    var today: Int? = nil
    var day: Int? = nil
    var mode: String? = nil
    var playerSeed: String? = nil
    var resumeID: String? = nil
    var packID: String? = nil
    var index: Int? = nil
    var cycle: Int? = nil
    var map: Int? = nil
    var league: Int? = nil
    var slot: Int? = nil
    var honorID: String? = nil
    var month: Int? = nil
    var localHour: Int? = nil
    var localMinute: Int? = nil
    var includeSky: Bool? = nil
    var skyYaw: Double? = nil
    var skyPitch: Double? = nil
    var skyTravel: Double? = nil
    var skyFocus: String? = nil
    var reducedMotion: Bool? = nil
    var haptics: Bool? = nil
    var kind: String? = nil
    var to: Int? = nil
    var seed: String? = nil
    var difficulty: String? = nil
    var cell: Int? = nil
    var cells: [Int]? = nil
    var gestureElapsed: Double? = nil
    var mazePoints: [MazePoint]? = nil
    var mazeEdge: MazeEdge? = nil
    var value: Int? = nil
    var elapsed: Double? = nil
    var cost: Int? = nil
    var adID: String? = nil
}

// Cache only deterministic, regenerated puzzle metadata. Never trust a board from browser storage.
nonisolated(unsafe) private var verifiedPuzzle: Puzzle?
nonisolated(unsafe) private var cachedPracticeReference: (Puzzle, Double)?
func practiceReference(_ puzzle: Puzzle) -> Double {
    if let cache = cachedPracticeReference, cache.0 == puzzle { return cache.1 }
    let result = LeagueScoring.reference(for: puzzle).seconds
    cachedPracticeReference = (puzzle, result)
    return result
}
func validSoloSession(_ s: GameSession) -> Bool {
    let p = s.puzzle
    guard webSoloKinds.contains(p.kind) else { return false }
    if p.kind == .slidingTiles {
        guard webSoloKinds.contains(p.kind), s.dailyDay == nil, s.packLevel == nil, s.leagueAttempt == nil,
              PuzzleValidator.isReachableSlidingTilesPosition(s.entries) else { return false }
    }
    guard (1...20).contains(p.size),
          [s.dailyDay != nil, s.packLevel != nil, s.leagueAttempt != nil].filter({ $0 }).count <= 1,
          s.entries.count == p.cellCount, s.notes.count == p.cellCount else { return false }
    if verifiedPuzzle != p {
        if let day = s.dailyDay {
            guard (1970...2100).contains(day.year), (1...12).contains(day.month),
                  (1...31).contains(day.day), DayKey(dayNumber: day.dayNumber) == day else { return false }
        }
        let reference: Puzzle
        if let ref = s.packLevel {
            guard let level = PackCatalog.bundled.level(ref) ?? Expedition.level(ref) else { return false }
            reference = level.puzzle()
        } else if let attempt = s.leagueAttempt {
            guard let scored = attempt.scored, let weekly = scored.weekly, weekly.slot.tier != .singular,
                  weekly.puzzle == p, weekly.version == WeeklyLeaguePolicy.version,
                  WeeklyLeaguePolicy.announced(week: weekly.week, league: weekly.league).contains(weekly.slot),
                  (1970...2100).contains(scored.day.year),
                  (1...12).contains(scored.day.month), (1...31).contains(scored.day.day),
                  DayKey(dayNumber: scored.day.dayNumber) == scored.day else { return false }
            reference = scored.puzzle()
        } else if let day = s.dailyDay {
            reference = DailyChallenge.puzzle(for: p.kind, day: day, tier: p.difficulty)
        } else { reference = PuzzleGenerator.generate(kind: p.kind, difficulty: p.difficulty, seed: p.seed) }
        guard reference == p else { return false }
        verifiedPuzzle = p
    }
    let symbols = Set(p.symbols)
    let validValues: (Int?) -> Bool = { $0.map { p.kind.isMoveBased ? (0...32).contains($0) : symbols.contains($0) } ?? true }
    let validNotes: (Set<Int>) -> Bool = { $0.allSatisfy { p.symbols.contains($0) } && (p.kind.usesNumberPad || $0.isEmpty) }
    return zip(p.givens, s.entries).allSatisfy { pair in
        pair.0.map { $0 == pair.1 } ?? validValues(pair.1)
    } && s.notes.allSatisfy(validNotes)
        && s.history.count <= 100_000 && s.history.allSatisfy { (0...1_000_000).contains($0.group) && (0..<p.cellCount).contains($0.cell) && p.givens[$0.cell] == nil && validValues($0.oldValue) && validNotes($0.oldNotes) }
        && s.hasValidMazeState && s.hintsUsed >= 0 && s.checksUsed >= 0 && s.elapsed.isFinite && s.elapsed >= 0
}

@JS func sudokuCommand(_ saved: String, _ command: String, _ timestamp: Double) -> String {
    guard timestamp.isFinite, timestamp >= 0, timestamp < 4102444800 else { return "{}" }
    let now = Date(timeIntervalSince1970: timestamp)
    var state: WebSave
    if saved.isEmpty { state = WebSave(bank: TokenBank(since: now)) }
    else {
        // A malformed private pending edit index must never reach GameSession.
        let raw = (try? JSONSerialization.jsonObject(with: Data(saved.utf8))) as? [String: Any]
        guard let decoded = try? JSONDecoder().decode(WebSave.self, from: Data(saved.utf8)),
              [1, 2, 3, 4].contains(decoded.schema), decoded.bank.plan == .standard, decoded.bank.leagueBonus == 0,
              (0...TokenBank.capacity).contains(decoded.bank.stored), decoded.bank.purchased == 0, decoded.bank.earned == 0,
              decoded.bank.since.timeIntervalSince1970.isFinite, decoded.solved >= 0,
              decoded.daily.map({ $0.isValid }) ?? true,
              decoded.journey.map({ $0.isValid }) ?? true, decoded.practice.map({ $0.isValid }) ?? true,
              decoded.profile.map({ $0.isValid }) ?? true,
              decoded.practice?.weeks?.values.allSatisfy({ $0.playerKey == decoded.daily?.player }) ?? true,
              decoded.mode.map({ ["explore","today","worlds","journey","practice","profile"].contains($0) }) ?? true,
              (decoded.suspended?.count ?? 0) <= 100,
              decoded.session.map(validSoloSession) ?? true else { return "{}" }
        func safePrivateFields(_ rawSession: [String: Any]?, _ game: GameSession) -> Bool {
            guard (1...20).contains(game.puzzle.size), let fields = rawSession else { return false }
            if let pending = fields["pendingCells"] as? [Int], !pending.allSatisfy(game.entries.indices.contains) { return false }
            for key in ["nextGroup", "lastEntryGroup", "penalisedGroup", "mistakesCount", "checksCount", "openedCount", "manualUndoCount", "takeBackCount", "scoringMoveCount"] {
                if let value = fields[key] as? Int, !(0...1_000_000).contains(value) { return false }
            }
            return true
        }
        if let game = decoded.session, !safePrivateFields(raw?["session"] as? [String: Any], game) { return "{}" }
        let rawParked = raw?["suspended"] as? [String: Any]
        for (key, parked) in decoded.suspended ?? [:] {
            guard key.utf8.count <= 500, resumeKey(parked.session) == key,
                  safePrivateFields((rawParked?[key] as? [String: Any])?["session"] as? [String: Any], parked.session)
            else { return "{}" }
        }
        state = decoded
        state.schema = 4 // Older clients must reject rather than overwrite new progression.
    }
    guard let c = try? JSONDecoder().decode(WebCommand.self, from: Data(command.utf8)) else {
        return reply(state, now: now, error: "Invalid command")
    }
    state.bank = state.bank.settled(at: now)
    if let region = c.region, region.utf8.count == 2 { state.regionCode = region }
    let utcDay = Int(timestamp / 86_400)
    let today = DayKey(dayNumber: c.today.flatMap { abs(Double($0) - Double(utcDay)) <= 1 ? $0 : nil } ?? utcDay)
    state.today = today
    if state.session?.completed != false, let day = state.selectedDay,
       !AccessPolicy(entitlements: .none).access(toDaily: day, today: today).isPlayable { state.selectedDay = today }
    if state.daily == nil, let seed = c.playerSeed.flatMap({ UInt64($0) }), seed != 0 {
        state.daily = WebDailyProgress(player: seed)
    }
    if state.profile == nil {
        var profile = WebProfileProgress()
        profile.catchUp(state, today: today, at: now)
        state.profile = profile
    }
    // Practice occurrence uses UTC, independent of the player's local Daily date.
    // Expire only unfinished boards, retaining historical ledger/score bytes.
    func expiredPractice(_ session: GameSession) -> Bool {
        guard !session.completed, let week = session.leagueAttempt?.scored?.weekly?.week,
              let day = WeeklyLeaguePolicy.utcDay(at: timestamp) else { return false }
        return day > week.sunday
    }
    let expiredMessage = "This practice week ended. Start a puzzle from the new week."
    if let parked = state.suspended {
        let expired = parked.filter { expiredPractice($0.value.session) }
        if !expired.isEmpty {
            state.suspended = parked.filter { !expiredPractice($0.value.session) }
            if c.type == "resume", let id = c.resumeID, expired[id] != nil {
                return reply(state, now: now, error: expiredMessage)
            }
        }
    }
    if let session = state.session, expiredPractice(session) {
        state.session = nil; state.started = false
        state.hintEntries = nil; state.hintDepth = nil
        state.mode = "practice"
        return reply(state, now: now, error: expiredMessage)
    }
    if c.type == "profileSnapshot" {
        return reply(state, now: now, profileRequest: c)
    }
    if c.type == "settings" {
        if let motion = c.reducedMotion { state.profile?.reducedMotion = motion }
        if let haptics = c.haptics { state.profile?.haptics = haptics }
        return reply(state, now: now)
    }
    if c.type == "restart" {
        guard let old = state.session, !old.completed, old.leagueAttempt == nil else {
            return reply(state, now: now, error: "Restart unavailable")
        }
        let cost = AccessPolicy(entitlements: .none).attemptCost(old.puzzle.difficulty, retry: true)
        guard let bank = state.bank.spending(cost, at: now) else {
            return reply(state, now: now, error: "Not enough Core Photons")
        }
        state.bank = bank
        state.session = GameSession(puzzle: old.puzzle, dailyDay: old.dailyDay, packLevel: old.packLevel)
        state.started = false; state.hintEntries = nil; state.hintDepth = nil
        return reply(state, now: now)
    }
    if c.type == "abandonPractice" {
        guard let attempt = state.session?.leagueAttempt?.scored, state.session?.completed == false
        else { return reply(state, now: now, error: "No active practice attempt") }
        var practice = state.practice ?? WebLeaguePractice()
        guard practice.abandon(attempt, at: timestamp) else { return reply(state, now: now, error: "Practice already closed") }
        state.practice = practice; state.session = nil; state.started = false
        state.hintEntries = nil; state.hintDepth = nil
        return reply(state, now: now)
    }
    if c.type == "leave" {
        if let s = state.session, !s.completed {
            var suspended = state.suspended ?? [:]
            guard suspended.count < 100 || suspended[resumeKey(s)] != nil else {
                return reply(state, now: now, error: "Finish a saved puzzle first")
            }
            var parked = s
            if let elapsed = c.elapsed, elapsed.isFinite, state.started, parked.isTimed { parked.elapsed = max(s.elapsed, min(max(elapsed, 0), 31_536_000)) }
            suspended[resumeKey(s)] = WebSuspended(session: parked, started: state.started,
                hintEntries: state.hintEntries, hintDepth: state.hintDepth)
            state.suspended = suspended
        }
        state.session = nil; state.started = false; state.hintEntries = nil; state.hintDepth = nil
        return reply(state, now: now)
    }
    if c.type == "resume" {
        guard state.session?.completed != false, let key = c.resumeID,
              let saved = state.suspended?[key], resumeKey(saved.session) == key,
              validSoloSession(saved.session) else { return reply(state, now: now, error: "Saved puzzle unavailable") }
        if let attempt = saved.session.leagueAttempt?.scored?.weekly {
            guard let practice = state.practice,
                  practice.weeks?[practice.key(attempt.week.monday, attempt.league)]?.elapsed(attempt, at: timestamp) != nil else {
                return reply(state, now: now, error: "Practice attempt unavailable at this time")
            }
        }
        state.session = saved.session; state.started = saved.started
        state.hintEntries = saved.hintEntries; state.hintDepth = saved.hintDepth
        state.suspended?.removeValue(forKey: key)
        state.mode = sessionMode(saved.session)
        if let attempt = saved.session.leagueAttempt?.scored { state.selectedLeague = attempt.league }
        if let ref = saved.session.packLevel {
            if let parsed = ExpeditionCosmos.ID.parse(packID: ref.packID) { state.selectedPlanet = parsed.kind; state.selectedMap = state.journey?.maps.firstIndex(of: parsed.id) }
            else if let parsed = WorldCollectionID.parse(ref.packID) { state.selectedWorld = parsed.baseID; state.selectedCollection = parsed.cycle }
        }
        state.selectedDay = saved.session.dailyDay ?? today
        return reply(state, now: now)
    }
    if c.type == "viewMode" {
        guard state.session?.completed != false, let mode = c.mode, ["explore", "today", "worlds", "journey", "practice", "profile"].contains(mode)
        else { return reply(state, now: now, error: "Return to the puzzle list first") }
        state.session = nil; state.started = false
        state.mode = mode
        state.selectedDay = today
        if mode == "journey" { state.selectedPlanet = nil }
        return reply(state, now: now)
    }
    if c.type == "viewWorld" {
        guard state.session?.completed != false, let world = c.packID,
              PackCatalog.bundled.packs.contains(where: { $0.id == world }) else {
            return reply(state, now: now, error: "World unavailable")
        }
        state.session = nil; state.started = false; state.mode = "worlds"
        state.selectedWorld = world; state.selectedCollection = c.cycle
        return reply(state, now: now)
    }
    if c.type == "viewJourney" {
        let progress = state.journey ?? WebJourneyProgress()
        let index = c.map ?? state.selectedMap ?? progress.maps.count - 1
        guard state.session?.completed != false, progress.maps.indices.contains(index)
        else { return reply(state, now: now, error: "Map unavailable") }
        let map = ExpeditionCosmos(id: progress.maps[index])
        let kind = c.kind.flatMap(PuzzleKind.init(rawValue:))
        guard kind.map({ map.kinds.contains($0) }) ?? true else { return reply(state, now: now, error: "Planet unavailable") }
        state.session = nil; state.started = false; state.mode = "journey"
        state.selectedMap = index; state.selectedPlanet = kind
        return reply(state, now: now)
    }
    if c.type == "equipHonor" {
        guard let id = c.honorID, (state.journey ?? WebJourneyProgress()).honors.contains(where: { $0.id == id && equippableHonor($0) })
        else { return reply(state, now: now, error: "Theme not earned") }
        state.equippedHonor = state.equippedHonor == id ? nil : id
        return reply(state, now: now)
    }
    if c.type == "advanceJourney" {
        var progress = state.journey ?? WebJourneyProgress()
        guard state.session?.completed != false, progress.advance(now: now)
        else { return reply(state, now: now, error: "Complete the current map first") }
        state.journey = progress; state.mode = "journey"
        state.session = nil; state.started = false; state.selectedMap = nil; state.selectedPlanet = nil
        return reply(state, now: now)
    }
    if c.type == "viewPractice" {
        guard state.session?.completed != false, let raw = c.league, let league = League(rawValue: raw)
        else { return reply(state, now: now, error: "Practice league unavailable") }
        state.session = nil; state.started = false; state.mode = "practice"; state.selectedLeague = league
        return reply(state, now: now)
    }
    if c.type == "viewDay" {
        guard state.session?.completed != false, let n = c.day,
              abs(Double(n) - Double(today.dayNumber)) <= 3660
        else { return reply(state, now: now, error: "Date unavailable") }
        let day = DayKey(dayNumber: n)
        guard AccessPolicy(entitlements: .none).access(toDaily: day, today: today).isPlayable
        else { return reply(state, now: now, error: "Date unavailable") }
        state.session = nil; state.started = false
        state.selectedDay = day
        return reply(state, now: now)
    }
    if c.type == "view" {
        if let kind = c.kind.flatMap(PuzzleKind.init(rawValue:)), webSoloKinds.contains(kind), state.session?.completed != false {
            if state.session?.puzzle.kind != kind { state.session = nil; state.started = false }
            state.selectedKind = kind
        }
        return reply(state, now: now)
    }
    if c.type == "refill" {
        if let next = state.bank.refillingFromReserve(at: now) { state.bank = next }
        return reply(state, now: now)
    }
    // Authorize a single provider placement at the actual shortfall boundary.
    // A naturally refilled Photon while the video plays cannot invalidate it.
    if c.type == "adReset" {
        state.profile?.achievements.record(.opened(day: today), at: now)
        state.pendingAd = nil
        return reply(state, now: now)
    }
    if c.type == "adAuthorize" {
        guard let id = c.adID, UUID(uuidString: id) != nil,
              state.pendingAd == nil, let cost = c.cost, (1...3).contains(cost),
              state.bank.canOfferAd(for: cost, at: now)
        else { return reply(state, now: now, error: "Reserve or Core can cover this action") }
        state.pendingAd = id
        return reply(state, now: now)
    }
    if c.type == "adCancel" || c.type == "adViewed" {
        guard let id = c.adID, state.pendingAd == id
        else { return reply(state, now: now, error: "No matching ad placement") }
        state.pendingAd = nil
        if c.type == "adViewed" {
            let previous = state.bank.stored
            state.bank = state.bank.addingAdTokens(at: now)
            return reply(state, now: now, adCredit: state.bank.stored - previous)
        }
        return reply(state, now: now)
    }
    if c.type == "startPack" {
        let progress = state.journey ?? WebJourneyProgress()
        let policy = AccessPolicy(entitlements: .none)
        guard state.session?.completed != false, let packID = c.packID, packID.utf8.count <= 300,
              let index = c.index, (0..<5000).contains(index) else { return reply(state, now: now, error: "Level unavailable") }
        let ref = PackLevelRef(packID: packID, index: index)
        let journey = Expedition.isExpedition(packID)
        guard let level = journey ? Expedition.level(ref) : PackCatalog.bundled.level(ref),
              journey ? progress.journeyOpen(ref) : progress.worldOpen(ref),
              (journey ? policy.access(toSite: level, started: progress.finished(ref)) : policy.access(to: ref)).isPlayable,
              progress.finished(ref) || unlocked(state, level.kind, level.difficulty)
        else { return reply(state, now: now, error: "Clear the previous difficulty or level first") }
        let key = "pack|\(packID)|\(index)"
        if state.suspended?[key] != nil { return reply(state, now: now, error: "Resume the saved level") }
        let puzzle = level.puzzle()
        guard PuzzleValidator.validate(puzzle).isValid else { return reply(state, now: now, error: "Invalid generated puzzle") }
        let cost = policy.attemptCost(level.difficulty, retry: state.attempted.contains(key) || progress.finished(ref))
        if [.hard, .expert].contains(level.difficulty), var daily = state.daily, daily.freeAttempts(today) > 0 {
            daily.freeAttemptsUsed[today, default: 0] += 1; state.daily = daily
        } else {
            guard let bank = state.bank.spending(cost, at: now) else { return reply(state, now: now, error: "Not enough Core Photons") }
            state.bank = bank
        }
        state.journey = progress; verifiedPuzzle = puzzle; state.attempted.insert(key)
        state.session = GameSession(puzzle: puzzle, packLevel: ref)
        state.mode = journey ? "journey" : "worlds"; state.started = false
        state.selectedKind = level.kind; state.hintEntries = nil; state.hintDepth = nil
        return reply(state, now: now)
    }
    if c.type == "startPractice" {
        guard state.session?.completed != false, let daily = state.daily, let raw = c.league, let league = League(rawValue: raw),
              let slot = c.slot else { return reply(state, now: now, error: "Practice challenge unavailable") }
        var practice = state.practice ?? WebLeaguePractice()
        let day = DayKey(dayNumber: utcDay)
        guard let attempt = practice.start(day: day, league: league, slot: slot, player: daily.player, at: timestamp)
        else { return reply(state, now: now, error: "Practice slot unavailable. Resume an open attempt instead.") }
        let puzzle = attempt.puzzle()
        guard PuzzleValidator.validate(puzzle).isValid else { return reply(state, now: now, error: "Invalid generated puzzle") }
        state.practice = practice; verifiedPuzzle = puzzle
        state.session = GameSession(puzzle: puzzle, leagueAttempt: LeagueAttempt(scored: attempt))
        state.mode = "practice"; state.selectedLeague = league; state.started = true
        state.selectedKind = puzzle.kind; state.hintEntries = nil; state.hintDepth = nil
        return reply(state, now: now)
    }
    if c.type == "startDaily" {
        guard state.session?.completed != false,
              var progress = state.daily, let kind = c.kind.flatMap(PuzzleKind.init(rawValue:)),
              let difficulty = c.difficulty.flatMap(Difficulty.init(rawValue:)) else { return reply(state, now: now, error: "Daily unavailable") }
        let day = state.selectedDay ?? today
        let policy = AccessPolicy(entitlements: .none)
        guard policy.access(toDaily: day, today: today).isPlayable, progress.open(day).contains(difficulty),
              progress.kinds(day, difficulty).contains(kind) else { return reply(state, now: now, error: "Clear the previous difficulty first") }
        let key = "daily|\(day.description)|\(kind.rawValue)|\(difficulty.rawValue)"
        if state.suspended?[key] != nil { return reply(state, now: now, error: "Resume the saved puzzle") }
        let puzzle = DailyChallenge.puzzle(for: kind, day: day, tier: difficulty)
        guard PuzzleValidator.validate(puzzle).isValid else { return reply(state, now: now, error: "Invalid generated puzzle") }
        let cost = policy.attemptCost(difficulty, retry: state.attempted.contains(key))
        if [.hard, .expert].contains(difficulty), progress.freeAttempts(today) > 0 {
            progress.freeAttemptsUsed[today, default: 0] += 1
        } else {
            guard let bank = state.bank.spending(cost, at: now) else { return reply(state, now: now, error: "Not enough Core Photons") }
            state.bank = bank
        }
        verifiedPuzzle = puzzle
        state.attempted.insert(key); state.daily = progress
        state.session = GameSession(puzzle: puzzle, dailyDay: day)
        state.mode = "today"; state.selectedKind = kind; state.started = false
        state.hintEntries = nil; state.hintDepth = nil
        return reply(state, now: now)
    }
    if c.type == "start" {
        let kind = c.kind.flatMap(PuzzleKind.init(rawValue:)) ?? .sudoku
        guard webSoloKinds.contains(kind), let seedString = c.seed, let seed = UInt64(seedString),
              let difficultyString = c.difficulty, let difficulty = Difficulty(rawValue: difficultyString),
              unlocked(state, kind, difficulty) else { return reply(state, now: now, error: "Clear the previous difficulty first") }
        if let active = state.session, !active.completed { return reply(state, now: now, error: "Finish the current puzzle first") }
        let puzzle = PuzzleGenerator.generate(kind: kind, difficulty: difficulty, seed: seed)
        guard PuzzleValidator.validate(puzzle).isValid else { return reply(state, now: now, error: "Invalid generated puzzle") }
        verifiedPuzzle = puzzle
        let cost = AccessPolicy(entitlements: .none).attemptCost(difficulty, retry: state.attempted.contains(puzzle.id))
        guard state.suspended?["explore|\(puzzle.id)"] == nil else { return reply(state, now: now, error: "Resume the saved puzzle") }
        if [.hard, .expert].contains(difficulty), var daily = state.daily, daily.freeAttempts(today) > 0 {
            daily.freeAttemptsUsed[today, default: 0] += 1
            state.daily = daily
        } else {
            guard let next = state.bank.spending(cost, at: now) else { return reply(state, now: now, error: "Not enough Core Photons") }
            state.bank = next
        }
        state.mode = "explore"
        state.attempted.insert(puzzle.id)
        state.selectedKind = kind
        state.session = GameSession(puzzle: puzzle)
        state.started = false
        state.hintEntries = nil
        state.hintDepth = nil
        return reply(state, now: now)
    }
    guard var session = state.session, !session.completed else { return reply(state, now: now, error: "No active puzzle") }
    if let attempt = session.leagueAttempt?.scored?.weekly {
        // A stale, missing or future-clock admission may not mutate even a
        // single cell. UTC expiry is handled above; clock rollback preserves
        // the board so it can resume when the admission is valid again.
        guard let practice = state.practice,
              let wall = practice.weeks?[practice.key(attempt.week.monday, attempt.league)]?.elapsed(attempt, at: timestamp) else {
            return reply(state, now: now, error: "Practice attempt unavailable at this time")
        }
        session.elapsed = wall
    } else if let elapsed = c.elapsed, elapsed.isFinite, state.started, session.isTimed {
        session.elapsed = max(session.elapsed, min(max(elapsed, 0), 31_536_000))
    }
    var hint: Hint?
    var depth = HintDepth.look
    switch c.type {
    case "tick": break
    case "set", "note":
        guard session.puzzle.kind != .maze, !session.puzzle.kind.isMoveBased, let cell = c.cell, session.entries.indices.contains(cell),
              c.value.map({ session.puzzle.symbols.contains($0) }) ?? true else { return reply(state, now: now, error: "Invalid cell") }
        let changed: Bool
        if c.type == "set" && session.puzzle.kind == .mapColouring { changed = session.setRegion(of: cell, to: c.value) }
        else if c.type == "set" { changed = session.set(cell, to: c.value) }
        else if session.puzzle.kind.usesNumberPad, let value = c.value { changed = session.toggleNote(value, at: cell) }
        else { changed = false }
        if changed { state.started = true }
    case "paint":
        guard [.nonogram, .shapeFit].contains(session.puzzle.kind), let cells = c.cells,
              !cells.isEmpty, cells.count <= session.puzzle.cellCount else {
            return reply(state, now: now, error: "Invalid stroke")
        }
        if session.leagueAttempt == nil, session.isTimed, !state.started, let t = c.gestureElapsed, t.isFinite {
            session.elapsed = max(0, min(t, 31_536_000))
        }
        do { session = try CanonicalBoardAction.paint(cells: cells, value: c.value).replay(on: session, admittedLeague: session.leagueAttempt != nil) }
        catch { return reply(state, now: now, error: "Invalid stroke") }
        state.started = true
    case "mazeStroke", "mazeTap", "mazeDraw", "mazeRemove":
        guard session.puzzle.kind == .maze else { return reply(state, now: now, error: "Invalid Maze action") }
        let action: CanonicalBoardAction
        switch c.type {
        case "mazeStroke":
            guard let points = c.mazePoints else { return reply(state, now: now, error: "Invalid Maze stroke") }
            action = .mazeDraw(cells: MazePath.trace(points, in: session.puzzle))
        case "mazeTap":
            guard let point = c.mazePoints?.first,
                  let edge = MazePath.edge(at: point, drawn: session.mazeEdges, in: session.puzzle) else {
                return reply(state, now: now, mazeNoOp: true)
            }
            action = .mazeRemove(edge)
        case "mazeDraw":
            guard let cells = c.cells, cells.count == 2 else { return reply(state, now: now, error: "Invalid Maze direction") }
            action = .mazeDraw(cells: cells)
        default:
            guard let edge = c.mazeEdge else { return reply(state, now: now, error: "Invalid Maze edge") }
            action = .mazeRemove(edge)
        }
        guard let next = try? action.replay(on: session, admittedLeague: session.leagueAttempt != nil) else {
            return reply(state, now: now, mazeNoOp: true)
        }
        session = next
        if session.leagueAttempt == nil, session.isTimed, !state.started, let t = c.gestureElapsed, t.isFinite {
            session.elapsed = max(0, min(t, 31_536_000))
        }
        state.hintEntries = nil; state.hintDepth = nil
        state.started = true
    case "move":
        guard let from = c.cell, let to = c.to, session.legalMoves.contains(PuzzleMove(from: from, to: to)) else { return reply(state, now: now, error: "Invalid move") }
        if session.make(PuzzleMove(from: from, to: to)) { state.started = true }
    case "undo":
        if session.undo() != nil && session.puzzle.kind == .maze {
            state.hintEntries = nil; state.hintDepth = nil
        }
    case "hint":
        guard session.leagueAttempt == nil else { return reply(state, now: now, error: "Hints are unavailable in League practice") }
        guard let next = session.nextHint else { return reply(state, now: now, error: "No hint available") }
        if state.hintEntries == session.entries, state.hintDepth == .rule {
            // Already fully open: show it again, at no cost.
            depth = .rule
        } else if state.hintEntries == session.entries, state.hintDepth == .look {
            // The same board, so the same hint: open its rule without charging again.
            session.recordHint(deepening: true)
            state.hintDepth = .rule
            depth = .rule
        } else {
            guard let bank = state.bank.spending(TokenBank.perHint, at: now) else {
                return reply(state, now: now, error: "Not enough Core Photons")
            }
            state.bank = bank; session.recordHint()
            state.hintEntries = session.entries
            state.hintDepth = .look
        }
        hint = next
    case "check":
        guard session.leagueAttempt == nil else { return reply(state, now: now, error: "Checks are unavailable in League practice") }
        guard let bank = state.bank.spending(TokenBank.perCheck, at: now) else {
            return reply(state, now: now, error: "Not enough Core Photons")
        }
        state.bank = bank; session.check()
    case "fix":
        guard session.leagueAttempt == nil else { return reply(state, now: now, error: "Checks are unavailable in League practice") }
        _ = session.takeBackMistakes()
    default: return reply(state, now: now, error: "Unknown command")
    }
    if session.completed {
        var clearedDaily = false
        if let attempt = session.leagueAttempt?.scored {
            var practice = state.practice ?? WebLeaguePractice()
            guard practice.finish(attempt, session: session, at: timestamp) != nil else {
                return reply(state, now: now, error: "Practice score could not be confirmed")
            }
            state.practice = practice; state.session = session
            return reply(state, now: now)
        }
        if let ref = session.packLevel {
            var journey = state.journey ?? WebJourneyProgress(); journey.finish(ref); state.journey = journey
        }
        if let day = session.dailyDay, let daily = state.daily {
            if daily.clears(day, session.puzzle.difficulty).contains(session.puzzle.kind) {
                state.session = session
                return reply(state, now: now)
            }
            let wasCleared = daily.cleared(day, session.puzzle.difficulty)
            state.daily?.finish(session, today: today)
            clearedDaily = !wasCleared && (state.daily?.cleared(day, session.puzzle.difficulty) ?? false)
        }
        var profile = state.profile ?? WebProfileProgress()
        profile.finished(session, state: state, today: today, at: now, localHour: c.localHour, localMinute: c.localMinute, clearedDaily: clearedDaily)
        state.profile = profile
        state.solved += 1
        let difficulty = session.puzzle.difficulty
        let kind = session.puzzle.kind
        let key = difficulty.rawValue
        if kind == .sudoku {
            state.cleared.insert(difficulty)
            if session.isTimed && session.hintsUsed == 0 && session.checksUsed == 0,
               state.best[key].map({ session.effectiveElapsed < $0 }) ?? true { state.best[key] = session.effectiveElapsed }
        } else {
            var clears = state.clearedByKind ?? [:]
            clears[kind.rawValue, default: []].insert(difficulty)
            state.clearedByKind = clears
            var best = state.bestByKind ?? [:]
            let record = "\(kind.rawValue)-\(key)"
            if session.isTimed && session.hintsUsed == 0 && session.checksUsed == 0,
               best[record].map({ session.effectiveElapsed < $0 }) ?? true { best[record] = session.effectiveElapsed }
            state.bestByKind = best
        }
    }
    state.session = session
    return reply(state, now: now, hint: hint, depth: depth)
}

@JS func webEngineSmoke() -> String {
    let puzzle = PuzzleGenerator.generate(kind: .sudoku, difficulty: .beginner, seed: 42)
    return (try? encode(["valid": String(PuzzleValidator.validate(puzzle).isValid),
        "size": String(puzzle.size), "packCount": String(PackCatalog.bundled.packs.count),
        "kindCount": String(webSoloKinds.count), "id": puzzle.id])) ?? "{}"
}

@JS func webSaveNamespace() -> String {
#if LOGIVERSE_INTERNAL_PUZZLES
    "logiverse.web.internal-puzzles.v1"
#else
    "logiverse.web.v1"
#endif
}


/// Pure visual preview: no save decoding, game mutation, timer, history, or receipt.
private struct WebMazeTrace: Decodable {
    let size: Int
    let layout: [Int]
    let points: [MazePoint]
}

@JS func mazeTracePreview(_ request: String) -> String {
    guard let input = try? JSONDecoder().decode(WebMazeTrace.self, from: Data(request.utf8)) else { return "[]" }
    let path = MazePath.trace(input.points, size: input.size, layout: input.layout)
    let edges = Set(zip(path, path.dropFirst()).map { MazeEdge($0.0, $0.1) })
    return (try? encode(edges.sorted { ($0.from, $0.to) < ($1.from, $1.to) })) ?? "[]"
}
