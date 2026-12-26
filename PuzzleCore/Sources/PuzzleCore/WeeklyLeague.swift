import Foundation

/// V4 weekly competition. The ordinary difficulty catalogue is deliberately
/// unchanged: Singular is an exclusive ranked ability, never a solo tier.
public enum WeeklyLeagueTier: String, Codable, Hashable, Sendable {
    case lunar, solar, stellar, galactic, cosmic, singular

    public var difficulty: Difficulty? {
        switch self {
        case .lunar: .beginner
        case .solar: .easy
        case .stellar: .medium
        case .galactic: .hard
        case .cosmic: .expert
        case .singular: nil
        }
    }
    public var benchmark: Int {
        switch self {
        case .lunar: 100
        case .solar: 150
        case .stellar: 200
        case .galactic: 250
        case .cosmic: 300
        case .singular: 500
        }
    }
    public var title: String { difficulty?.displayName ?? "Singular" }
}

public enum WeeklyLeaguePolicy {
    public static let version = 4
    public static let generatorVersion = 1
    public static let ordinarySlotCount = 5
    /// A bounded number of fresh procedural candidates per retry. An unavailable
    /// valid, distinct board rejects admission without spending an attempt.
    static let candidateLimit = 32
    // Wall clock admission still expires at the exact UTC week boundary.
    // Undo penalties can make the scored effective time longer than that week.
    // GameSession bounds undo counts/penalty separately; cap only malformed
    // numeric input here, not a valid in-week solve's penalty.
    static let maxEffectiveSeconds: Double = 2_000_002_604_800

    public static func tiers(in league: League) -> [WeeklyLeagueTier] {
        switch league {
        case .asteroid: [.lunar, .lunar, .lunar, .lunar, .lunar]
        case .comet: [.lunar, .lunar, .lunar, .solar, .solar]
        case .moon: [.lunar, .solar, .solar, .solar, .stellar]
        case .planet: [.solar, .solar, .solar, .stellar, .stellar]
        case .protostar: [.solar, .stellar, .stellar, .stellar, .galactic]
        case .hypergiant: [.stellar, .stellar, .stellar, .galactic, .galactic]
        case .pulsar: [.stellar, .galactic, .galactic, .galactic, .cosmic]
        case .magnetar: [.galactic, .galactic, .galactic, .cosmic, .cosmic]
        case .quasar: [.cosmic, .cosmic, .cosmic, .cosmic, .cosmic]
        case .singularity: [.cosmic, .cosmic, .cosmic, .cosmic, .cosmic, .singular]
        }
    }
    public static func benchmark(in league: League) -> Int { tiers(in: league).reduce(0) { $0 + $1.benchmark } }

    public static func maxAttempts(in league: League, firstEntry: Bool) -> Int {
        if league == .asteroid && firstEntry { return 5 }
        return switch LeagueRulesVersion.expanded.rank(league) {
        case 1...4: 4
        case 5...7: 3
        case 8...9: 2
        default: 1
        }
    }

    public struct Slot: Codable, Hashable, Sendable, Identifiable {
        public let number: Int
        public let family: PuzzleKind
        public let tier: WeeklyLeagueTier
        public let releasedOn: DayKey
        public var id: Int { number }
        /// Cosmetic display only. Admission continues to use releasedOn/UTC.
        public var releaseInstant: Date { CanonicalCalendar.globalLeague.boundary(of: releasedOn) }
    }

    /// The five announced families/tier assignments are common per occurrence.
    /// The actual board seeds are player/slot/ordinal-specific and never published.
    public static func announced(week: LeagueWeek, league: League) -> [Slot] {
        var rng = SeededRandom(seed: Seeds.combine(0x5745_454B_4C59_0004,
            UInt64(bitPattern: Int64(week.monday.dayNumber)), UInt64(league.rawValue)))
        let kinds = rng.shuffled(LeagueRound.pool).prefix(ordinarySlotCount)
        let difficulties = rng.shuffled(Array(tiers(in: league).prefix(ordinarySlotCount)))
        return zip(kinds, difficulties).enumerated().map { index, pair in
            Slot(number: index + 1, family: pair.0, tier: pair.1, releasedOn: week.monday.offset(by: index))
        }
    }

    public static func utcDay(at seconds: TimeInterval) -> DayKey? {
        guard seconds.isFinite, seconds >= 0, seconds < 253_402_300_800 else { return nil }
        return DayKey(dayNumber: Int((seconds / 86_400).rounded(.down)))
    }

    /// Exact integer score in hundredths of a point. The elapsed clock is rounded
    /// once to milliseconds, minimum one second as in the existing scored rule.
    /// Ratios use six decimal fixed-point digits, nearest/half-up, followed by
    /// a final nearest/half-up conversion. No reference-point cap or Float rank.
    public static func score(reference: LeagueScoring.Reference, elapsedMilliseconds: Int64,
                             meaningfulMoves: Int?, tier: WeeklyLeagueTier) -> Int64? {
        guard elapsedMilliseconds > 0, elapsedMilliseconds <= Int64(maxEffectiveSeconds * 1_000),
              (1_000...86_400_000).contains(reference.milliseconds) else { return nil }
        let unit: Int64 = 1_000_000
        func roundRatio(_ n: Int64, _ d: Int64) -> Int64 { n / d + ((n % d) * 2 >= d ? 1 : 0) }
        let time = roundRatio(Int64(reference.milliseconds) * unit, max(1_000, elapsedMilliseconds))
        let weight = Int64(tier.benchmark * LeagueScoring.scale)
        if let ideal = reference.moves {
            guard (1...1_000_000).contains(ideal), let actual = meaningfulMoves, (1...1_000_000).contains(actual) else { return nil }
            let moves = roundRatio(Int64(ideal) * unit, Int64(actual))
            return roundRatio(weight * (8 * time + 2 * moves), 10 * unit)
        }
        return roundRatio(weight * time, unit)
    }

    public static func elapsedMilliseconds(_ seconds: TimeInterval) -> Int64? {
        guard seconds.isFinite, seconds >= 0, seconds <= maxEffectiveSeconds else { return nil }
        return max(1_000, Int64((seconds * 1_000).rounded(.toNearestOrAwayFromZero)))
    }
}

/// A durable first-ever entry marker scoped by authenticated player, not a
/// per-week flag. Admission writes it with the first attempt, even abandoned.
public struct WeeklyLeagueEntry: Codable, Hashable, Sendable {
    public let playerKey: UInt64
    public private(set) var firstWeek: LeagueWeek?
    public init(playerKey: UInt64) { self.playerKey = playerKey }
    public func isFirst(_ week: LeagueWeek) -> Bool { firstWeek == nil || firstWeek == week }
    mutating func mark(_ week: LeagueWeek) { if firstWeek == nil { firstWeek = week } }
}

/// A started ranked attempt owns its exact validated board and reference. The
/// board is persisted only once in the active attempt, not regenerated on resume.
public struct WeeklyLeagueAttempt: Codable, Hashable, Sendable {
    public let week: LeagueWeek
    public let league: League
    public let slot: WeeklyLeaguePolicy.Slot
    public let ordinal: Int
    public let playerKey: UInt64
    public let version: Int
    public let generatorVersion: Int
    public let puzzle: Puzzle
    public let reference: LeagueScoring.Reference
    public var identity: String { "v\(version)|\(week.monday)|\(league.rawValue)|\(playerKey)|\(slot.number)|\(ordinal)|\(puzzle.id)" }
}

/// One authoritative V4 week, with an independently persisted first-entry
/// receipt. Reads reveal descriptors without creating/consuming an attempt.
public struct WeeklyLeagueLedger: Codable, Hashable, Sendable {
    public struct Result: Codable, Hashable, Sendable {
        public let identity: String
        public let ordinal: Int
        public let score: Int64
        public let elapsedMilliseconds: Int64
        public let reference: LeagueScoring.Reference
        public let meaningfulMoves: Int?
    }
    public let week: LeagueWeek
    public let league: League
    public let playerKey: UInt64
    public let isRanked: Bool
    public let version: Int
    public private(set) var attempts: [Int: Int] = [:]
    public private(set) var best: [Int: Result] = [:]
    public private(set) var openAttempt: WeeklyLeagueAttempt?
    public private(set) var openedAt: TimeInterval?
    private var boardKeys: [Int: Set<UInt64>] = [:]
    private var latestAdmission: TimeInterval?

    public init(week: LeagueWeek, league: League, playerKey: UInt64, ranked: Bool) {
        self.week = week; self.league = league; self.playerKey = playerKey
        isRanked = ranked; version = WeeklyLeaguePolicy.version
    }

    public var completedSlots: Set<Int> { Set(best.keys) }
    public var played: Bool { !best.isEmpty }
    public var total: Int64 {
        best.values.reduce(0) { sum, result in
            let (value, overflow) = sum.addingReportingOverflow(result.score)
            return overflow ? Int64.max : value
        }
    }
    public var isValid: Bool {
        guard version == WeeklyLeaguePolicy.version, playerKey != 0,
              (1970...2100).contains(week.monday.year), (1...12).contains(week.monday.month), (1...31).contains(week.monday.day),
              DayKey(dayNumber: week.monday.dayNumber) == week.monday,
              week.monday.isoWeekday == 1, attempts.count <= 6, boardKeys.count == attempts.count,
              best.count <= 6, (openAttempt == nil) == (openedAt == nil) else { return false }
        let slots = announced
        let limit = WeeklyLeaguePolicy.maxAttempts(in: league, firstEntry: isRanked)
        guard attempts.allSatisfy({ key, count in slots.contains { $0.number == key } && (1...limit).contains(count) && boardKeys[key]?.count == count }),
              best.allSatisfy({ key, value in
                  guard let slot = slots.first(where: { $0.number == key }), let count = attempts[key],
                        (1...count).contains(value.ordinal) else { return false }
                  return value.score == WeeklyLeaguePolicy.score(reference: value.reference, elapsedMilliseconds: value.elapsedMilliseconds,
                                                                meaningfulMoves: value.meaningfulMoves, tier: slot.tier)
              }) else { return false }
        if let attempt = openAttempt {
            guard attempt.week == week, attempt.league == league, attempt.playerKey == playerKey,
                  attempt.version == version, attempt.generatorVersion == WeeklyLeaguePolicy.generatorVersion,
                  slots.contains(attempt.slot), attempts[attempt.slot.number] == attempt.ordinal,
                  attempt.puzzle.kind == attempt.slot.family, let key = Self.boardKey(attempt.puzzle),
                  boardKeys[attempt.slot.number]?.contains(key) == true, let openedAt,
                  let openedDay = WeeklyLeaguePolicy.utcDay(at: openedAt), week.contains(openedDay),
                  (1...20).contains(attempt.puzzle.size), attempt.puzzle.givens.count == attempt.puzzle.cellCount,
                  attempt.puzzle.solution.count == attempt.puzzle.cellCount,
                  openedDay >= attempt.slot.releasedOn else { return false }
        }
        return latestAdmission.map { WeeklyLeaguePolicy.utcDay(at: $0).map(week.contains) ?? false } ?? attempts.isEmpty
    }
    public var crossedEventHorizon: Bool {
        isRanked && league == .singularity && Set(1...5).isSubset(of: completedSlots)
    }

    public var announced: [WeeklyLeaguePolicy.Slot] {
        let first = WeeklyLeaguePolicy.announced(week: week, league: league)
        guard crossedEventHorizon else { return first }
        let family = WeeklySingularGenerator.family(week: week, league: league)
        return first + [.init(number: 6, family: family, tier: .singular, releasedOn: week.monday.offset(by: 4))]
    }

    public func remaining(for slot: WeeklyLeaguePolicy.Slot, entry: WeeklyLeagueEntry) -> Int {
        guard entry.playerKey == playerKey, announced.contains(slot) else { return 0 }
        let limit = WeeklyLeaguePolicy.maxAttempts(in: league, firstEntry: isRanked && entry.isFirst(week))
        return max(0, limit - (attempts[slot.number] ?? 0))
    }

    public func available(_ slot: WeeklyLeaguePolicy.Slot, at seconds: TimeInterval, entry: WeeklyLeagueEntry) -> Bool {
        guard isValid, playerKey != 0, version == WeeklyLeaguePolicy.version,
              let today = WeeklyLeaguePolicy.utcDay(at: seconds), week.contains(today), today >= slot.releasedOn,
              latestAdmission.map({ seconds >= $0 }) ?? true, announced.contains(slot),
              openAttempt == nil, remaining(for: slot, entry: entry) > 0 else { return false }
        return true
    }

    /// Reference values for the first announced five can be calculated before
    /// release, without making a board playable or charging an attempt. The
    /// next real admission uses exactly the same deterministic candidate.
    public func reference(for slot: WeeklyLeaguePolicy.Slot, entry: WeeklyLeagueEntry) -> LeagueScoring.Reference? {
        guard isValid, entry.playerKey == playerKey, announced.contains(slot), remaining(for: slot, entry: entry) > 0 else { return nil }
        return candidate(slot)?.reference
    }

    /// Returns an exact prospective board only for a released, admissible slot.
    /// The caller must still atomically write the matching start before playing.
    public func preview(_ slot: WeeklyLeaguePolicy.Slot, at seconds: TimeInterval,
                        entry: WeeklyLeagueEntry) -> WeeklyLeagueAttempt? {
        guard available(slot, at: seconds, entry: entry) else { return nil }
        return candidate(slot)
    }

    @discardableResult
    public mutating func start(_ expected: WeeklyLeagueAttempt, at seconds: TimeInterval,
                               entry: inout WeeklyLeagueEntry) -> Bool {
        guard available(expected.slot, at: seconds, entry: entry),
              expected == candidate(expected.slot), let key = Self.boardKey(expected.puzzle) else { return false }
        entry.mark(week)
        attempts[expected.slot.number] = expected.ordinal
        boardKeys[expected.slot.number, default: []].insert(key)
        openAttempt = expected; openedAt = seconds; latestAdmission = seconds
        return true
    }

    public func elapsed(_ expected: WeeklyLeagueAttempt, at seconds: TimeInterval) -> TimeInterval? {
        guard expected == openAttempt, let openedAt, let today = WeeklyLeaguePolicy.utcDay(at: seconds),
              week.contains(today), seconds >= openedAt, latestAdmission.map({ seconds >= $0 }) ?? true else { return nil }
        return seconds - openedAt
    }

    @discardableResult
    public mutating func abandon(_ expected: WeeklyLeagueAttempt, at seconds: TimeInterval) -> Bool {
        guard elapsed(expected, at: seconds) != nil else { return false }
        latestAdmission = seconds; openAttempt = nil; openedAt = nil
        return true
    }

    /// Recompute score from a genuinely solved, unaided board and wall clock.
    /// A slower valid retry completes but does not displace the better result.
    @discardableResult
    public mutating func finish(_ expected: WeeklyLeagueAttempt, session: GameSession, at seconds: TimeInterval) -> Result? {
        guard let wall = elapsed(expected, at: seconds), session.puzzle == expected.puzzle,
              session.leagueAttempt?.scored?.weekly == expected,
              session.completed, session.hintsUsed == 0, session.checksUsed == 0,
              session.elapsed.isFinite, session.elapsed >= 0, session.undoPenaltySeconds.isFinite,
              session.undoPenaltySeconds >= 0, let milliseconds = WeeklyLeaguePolicy.elapsedMilliseconds(max(wall, session.elapsed) + session.undoPenaltySeconds) else { return nil }
        let moves = expected.reference.moves == nil ? nil : session.meaningfulMovesMade
        guard let score = WeeklyLeaguePolicy.score(reference: expected.reference, elapsedMilliseconds: milliseconds,
                                                   meaningfulMoves: moves, tier: expected.slot.tier) else { return nil }
        let result = Result(identity: expected.identity, ordinal: expected.ordinal, score: score,
                            elapsedMilliseconds: milliseconds, reference: expected.reference, meaningfulMoves: moves)
        if best[expected.slot.number].map({ score > $0.score }) ?? true { best[expected.slot.number] = result }
        latestAdmission = seconds; openAttempt = nil; openedAt = nil
        return result
    }

    private func candidate(_ slot: WeeklyLeaguePolicy.Slot) -> WeeklyLeagueAttempt? {
        let ordinal = (attempts[slot.number] ?? 0) + 1
        guard (1...5).contains(ordinal) else { return nil }
        for variant in 0..<WeeklyLeaguePolicy.candidateLimit {
            let seed = Seeds.combine(0x5745_454B_4244_0004, UInt64(bitPattern: Int64(week.monday.dayNumber)),
                UInt64(league.rawValue), UInt64(slot.number), playerKey, UInt64(ordinal), UInt64(variant), UInt64(WeeklyLeaguePolicy.generatorVersion))
            let puzzle: Puzzle
            let reference: LeagueScoring.Reference
            if slot.tier == .singular {
                guard let generated = WeeklySingularGenerator.generate(family: slot.family, seed: seed) else { continue }
                puzzle = generated.puzzle; reference = generated.reference
            } else {
                guard let difficulty = slot.tier.difficulty else { continue }
                puzzle = PuzzleGenerator.generate(kind: slot.family, difficulty: difficulty, seed: seed, version: WeeklyLeaguePolicy.generatorVersion)
                guard PuzzleValidator.validate(puzzle).isValid else { continue }
                reference = LeagueScoring.reference(for: puzzle)
            }
            guard let key = Self.boardKey(puzzle), boardKeys[slot.number]?.contains(key) != true else { continue }
            return .init(week: week, league: league, slot: slot, ordinal: ordinal, playerKey: playerKey,
                         version: WeeklyLeaguePolicy.version, generatorVersion: WeeklyLeaguePolicy.generatorVersion, puzzle: puzzle, reference: reference)
        }
        return nil
    }

    /// Exclude RNG seed from the signature: distinct seeds that happen to yield
    /// exactly the same playable layout are not fresh boards. A collision is
    /// conservatively treated as unavailable, never as a repeated admission.
    static func boardKey(_ p: Puzzle) -> UInt64? {
        let board = Puzzle(kind: p.kind, difficulty: p.difficulty, seed: 0, size: p.size,
            givens: p.givens, solution: p.solution, inequalities: p.inequalities,
            rowClues: p.rowClues, columnClues: p.columnClues, layout: p.layout, cages: p.cages)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(board) else { return nil }
        return data.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }
}
