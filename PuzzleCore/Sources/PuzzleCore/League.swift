import Foundation

// Legacy weekly leagues (V1/V2): a ladder of ten leagues ported from the Tens Hackathon ladder (groups of
// 100, the top moves up, the bottom drops, fewer tries the higher you climb).
//
// - League puzzles are their own puzzles, apart from the dailies: one round a day, the same for
//   everyone, in their own seed namespace. They are always free, and are played with no Hint and
//   no Check, so paying never helps a rank (see CLAUDE.md, "Paying never buys an edge").
// - Time is the score. A week's score is the sum of each day's best solve time; a day without a
//   solve, or a solve slower than `LeagueRules.dayCapSeconds`, counts as that cap. Lower wins.
//   In the week a player joins, only the days from the join day count, for the rivals too.
// - Until there are enough real players, each group is filled with seeded rivals drawn from the
//   ladder's long-run distribution, as in Tens. Everything here is pure and deterministic.

/// Stable league identities. Raw values are saved and shared; never renumber or use them as ranks.
public enum League: Int, Codable, CaseIterable, Comparable, Identifiable, Sendable {
    case asteroid = 1
    case comet
    case moon
    case planet
    case magnetar
    case pulsar
    case quasar
    case singularity
    case protostar = 9
    case hypergiant = 10

    public static let allCases: [League] = [.asteroid, .comet, .moon, .planet, .protostar, .hypergiant, .pulsar, .magnetar, .quasar, .singularity]

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .asteroid: "Asteroid"
        case .comet: "Comet"
        case .moon: "Moon"
        case .planet: "Planet"
        case .magnetar: "Pulsar"
        case .pulsar: "Supernova"
        case .quasar: "Quasar"
        case .singularity: "Singularity"
        case .protostar: "Protostar"
        case .hypergiant: "Hypergiant"
        }
    }

    public static func < (a: League, b: League) -> Bool {
        LeagueRulesVersion.expanded.rank(a) < LeagueRulesVersion.expanded.rank(b)
    }

    public var up: League? { LeagueRulesVersion.expanded.neighbor(of: self, step: 1) }
    public var down: League? { LeagueRulesVersion.expanded.neighbor(of: self, step: -1) }
    public var triesPerDay: Int { LeagueRulesVersion.expanded.tries(in: self) }
}

/// A week's rules are frozen, including order, boards and rival pace. Missing version fields
/// in old saves are classic, even for a week started on an older build after the cutover.
public enum LeagueRulesVersion: Int, Codable, Hashable, Sendable {
    case classic = 1
    case expanded = 2
    /// Higher-is-better scored competition; only activates in isolated Dev preview
    /// until separately configured, verified provider boards and cutover.
    case scored = 3
    /// V4 weekly, higher-is-better score; separate provider occurrence from V3.
    case weeklyScored = 4
    public var isScoreBased: Bool { self == .scored || self == .weeklyScored }

    /// First Monday for the ten-league ladder. No week already in play changes its rules.
    public static let expansionMonday = DayKey(year: 2026, month: 12, day: 28)

    public static func starting(_ week: LeagueWeek) -> Self {
        week.monday < expansionMonday ? .classic : .expanded
    }

    public var order: [League] {
        switch self {
        case .classic: [.asteroid, .comet, .moon, .planet, .magnetar, .pulsar, .quasar, .singularity]
        case .expanded, .scored, .weeklyScored: League.allCases
        }
    }

    /// One-based rank within this ruleset, not the persisted enum ID.
    public func rank(_ league: League) -> Int { (order.firstIndex(of: league) ?? 0) + 1 }
    public func neighbor(of league: League, step: Int) -> League? {
        guard let index = order.firstIndex(of: league), order.indices.contains(index + step) else { return nil }
        return order[index + step]
    }
    public func tries(in league: League) -> Int {
        if self == .weeklyScored { return WeeklyLeaguePolicy.maxAttempts(in: league, firstEntry: false) }
        return self == .scored ? LeagueScoring.dailySlots(in: league) : order.count + 1 - rank(league)
    }
    public func difficulty(in league: League) -> Difficulty {
        if self == .classic { return .medium }
        let tiers: [Difficulty] = [.beginner, .easy, .medium, .hard, .expert]
        return tiers[(rank(league) - 1) / 2]
    }
}

/// The ladder's numbers. Provisional balance: change them here, never ad hoc.
public enum LeagueRules {
    public static let leagueCount = League.allCases.count

    /// Four gentle Undo bands, based on the expanded ladder, not saved IDs.
    public static func undoPenaltyMultiplier(in league: League) -> Int {
        switch LeagueRulesVersion.expanded.rank(league) {
        case 1...4: 1
        case 5...7: 2
        case 8...9: 3
        default: 4
        }
    }
    /// The player plus this many minus one rivals.
    public static let groupSize = 100
    /// A day with no solve, or a slower one, counts as this many seconds (30 minutes).
    public static let dayCapSeconds: Double = 30 * 60
    /// Seconds per open cell a typical player takes, by kind, on a league puzzle. Gives each
    /// day's reference time, which paces the seeded rivals (it isn't shown as a target).
    static let secondsPerOpenCell: [PuzzleKind: Double] = [
        .sudoku: 10, .jigsawSudoku: 11, .sumCages: 12, .futoshiki: 9, .latinSquare: 5,
        .skyscrapers: 9, .kropki: 9, .cageMath: 10, .takuzu: 4, .nonogram: 3,
    ]
    /// How far rival skill spreads, in powers of ten of solve time: the median rival matches the
    /// reference, the extremes take about 1.58x and 0.63x as long (Tens' value).
    static let skillSpanDecades = 0.4
    /// Day-to-day wobble of a rival's time, in powers of ten.
    static let rivalJitterDecades = 0.06
    /// The chance a rival solves a given day (the rest count the cap, like a missed day).
    static let rivalPlayChance = 0.85
    /// Settled weeks kept for the history.
    public static let resultHistory = 10

    /// Movement after a week in rank n: the top (count - n) shares move up, the bottom
    /// (n - 1) shares drop, the remaining share stays. Classic eighths are frozen.
    public static func bands(in league: League, version: LeagueRulesVersion = .expanded) -> (up: Int, stay: Int, down: Int) {
        bands(in: league, version: version, population: groupSize)
    }

    /// Apply the existing relative bands to the actual cohort. Floor each
    /// movement band separately; every remaining seat stays. No synthetic players.
    public static func bands(in league: League, version: LeagueRulesVersion, population: Int) -> (up: Int, stay: Int, down: Int) {
        guard population > 0, version.order.contains(league) else { return (0, 0, 0) }
        let n = version.rank(league), count = version.order.count
        // Split quotient/remainder to avoid overflow for an untrusted provider count.
        func seats(_ shares: Int) -> Int { (population / count) * shares + (population % count) * shares / count }
        let up = seats(count - n), down = seats(n - 1)
        return (up, population - up - down, down)
    }

    /// Where a week finished at `rank` (1 = best) in `league` leads.
    public static func league(after rank: Int, in league: League, version: LeagueRulesVersion = .expanded) -> League {
        Self.league(after: rank, in: league, version: version, population: groupSize) ?? league
    }

    public static func league(after rank: Int, in league: League, version: LeagueRulesVersion, population: Int) -> League? {
        guard population > 0, (1...population).contains(rank), version.order.contains(league) else { return nil }
        let (up, stay, _) = bands(in: league, version: version, population: population)
        if rank <= up { return version.neighbor(of: league, step: 1) ?? league }
        if rank <= up + stay { return league }
        return version.neighbor(of: league, step: -1) ?? league
    }

    /// Long-run share for random ranks: Binomial(count - 1, 1/2), so expanded
    /// Singularity settles at the top 1 in 512 (classic: 1 in 128).
    public static func stationaryShare(_ league: League, version: LeagueRulesVersion = .expanded) -> Double {
        let n = version.order.count - 1, k = version.rank(league) - 1
        var c = 1.0
        for i in 0..<k { c = c * Double(n - i) / Double(i + 1) }
        return c / pow(2, Double(n))
    }

    /// The skill band [low, high) a league's rivals come from (0 = slowest, 1 = fastest).
    public static func skillBand(_ league: League, version: LeagueRulesVersion = .expanded) -> ClosedRange<Double> {
        let low = version.order.prefix(version.rank(league) - 1).reduce(0) { $0 + stationaryShare($1, version: version) }
        return low...(low + stationaryShare(league, version: version))
    }

    /// Solve time as a multiple of the reference for a skill quantile.
    static func timeMultiplier(skill: Double) -> Double { pow(10, skillSpanDecades * (0.5 - skill)) }

    /// A day's counted time: the solve time, or the cap for none or a slower one.
    public static func countedSeconds(_ best: Double?) -> Double {
        guard let best, best.isFinite, best > 0 else { return dayCapSeconds }
        return min(best, dayCapSeconds)
    }
}

/// A league week: Monday to Sunday on the player's own calendar, the same days the dailies use.
public struct LeagueWeek: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let monday: DayKey

    public init(containing day: DayKey) {
        monday = day.offset(by: 1 - day.isoWeekday)
    }

    public var days: [DayKey] { (0..<7).map { monday.offset(by: $0) } }
    public var next: LeagueWeek { LeagueWeek(containing: monday.offset(by: 7)) }
    public var sunday: DayKey { monday.offset(by: 6) }

    public func contains(_ day: DayKey) -> Bool { monday <= day && day <= sunday }

    /// ISO week id, such as "2026-W52".
    public var description: String {
        let thursday = monday.offset(by: 3)
        let ordinal = DayKey(year: thursday.year, month: 1, day: 1).days(to: thursday)
        return String(format: "%04d-W%02d", thursday.year, ordinal / 7 + 1)
    }

    public static func < (a: LeagueWeek, b: LeagueWeek) -> Bool { a.monday < b.monday }
}

/// One try at a day's league puzzle. Each try is a fresh board (the same for everyone), so a
/// retry never replays a puzzle the player has already seen.
public struct LeagueAttempt: Codable, Hashable, Sendable {
    public let day: DayKey
    /// 1-based.
    public let number: Int
    /// Nil means a classic attempt; its old encoded identity and seed stay unchanged.
    public let league: League?
    /// Nil for every legacy attempt; old Codable identities and seeds stay unchanged.
    public let scored: LeagueScoring.Attempt?

    public init(day: DayKey, number: Int, league: League? = nil) {
        self.day = day
        self.number = max(1, number)
        self.league = league
        self.scored = nil
    }

    public init(scored: LeagueScoring.Attempt) {
        day = scored.day
        number = scored.challenge.slot
        league = scored.league
        self.scored = scored
    }

    public var version: LeagueRulesVersion { scored?.weekly != nil ? .weeklyScored : scored != nil ? .scored : league == nil ? .classic : .expanded }
    public var isSingular: Bool { scored?.weekly?.slot.tier == .singular }
    public func belongs(to day: DayKey) -> Bool { scored?.weekly?.week.contains(day) ?? (self.day == day) }
    public var difficulty: Difficulty { scored?.challenge.difficulty ?? version.difficulty(in: league ?? .asteroid) }
}

/// The league puzzles: one kind a day, picked from a frozen pool, at the league's free difficulty.
public enum LeagueRound {
    /// Grid puzzles where every open cell needs an answer, so solve times compare fairly.
    /// Frozen: append only, and only from a day nobody has played (it changes the pick).
    public static let pool: [PuzzleKind] = [
        .sudoku, .futoshiki, .takuzu, .nonogram, .latinSquare,
        .skyscrapers, .kropki, .jigsawSudoku, .sumCages, .cageMath,
    ]
    static let salt: UInt64 = 0x4C45_4147_5545 // "LEAGUE"

    private static func dayCode(_ day: DayKey) -> UInt64 { UInt64(bitPattern: Int64(day.dayNumber)) }

    /// The day's kind, the same for every try and league; the board and difficulty depend on the attempt's rules.
    public static func kind(on day: DayKey) -> PuzzleKind {
        pool[Int(Seeds.combine(salt, dayCode(day)) % UInt64(pool.count))]
    }

    public static func kind(for attempt: LeagueAttempt) -> PuzzleKind {
        attempt.scored?.challenge.kind ?? kind(on: attempt.day)
    }

    public static func seed(for attempt: LeagueAttempt) -> UInt64 {
        if let scored = attempt.scored { return scored.seed }
        let classic = Seeds.combine(salt, Seeds.code(for: kind(on: attempt.day)), dayCode(attempt.day), UInt64(attempt.number))
        guard let league = attempt.league else { return classic }
        return Seeds.combine(classic, UInt64(LeagueRulesVersion.expanded.rawValue), UInt64(league.rawValue))
    }

    /// The board for a try. Uses the dailies' generator history so every app version builds the
    /// same board on the same day.
    public static func puzzle(for attempt: LeagueAttempt) -> Puzzle {
        if let scored = attempt.scored { return scored.puzzle() }
        return PuzzleGenerator.generate(kind: kind(on: attempt.day), difficulty: attempt.difficulty, seed: seed(for: attempt),
                                 version: DailyChallenge.generatorVersion(on: attempt.day))
    }

    /// The board's id without building it (the same as `puzzle(for:).id`).
    public static func puzzleID(for attempt: LeagueAttempt) -> String {
        if let scored = attempt.scored { return scored.puzzleID }
        return "\(kind(on: attempt.day).rawValue)-\(attempt.difficulty.rawValue)-\(seed(for: attempt))"
    }

    /// A typical solve time for a board (see `LeagueRules.secondsPerOpenCell`).
    public static func referenceSeconds(for puzzle: Puzzle) -> Double {
        let open = puzzle.givens.filter { $0 == nil }.count
        return Double(max(open, 1)) * (LeagueRules.secondsPerOpenCell[puzzle.kind] ?? 8)
    }

    /// The day's reference time (its first board's).
    public static func referenceSeconds(on day: DayKey, league: League, version: LeagueRulesVersion) -> Double {
        referenceSeconds(for: puzzle(for: LeagueAttempt(day: day, number: 1, league: version == .classic ? nil : league)))
    }
}

/// Someone else in a group: a real player from Game Center, or a seeded rival filling a place.
public struct LeagueRival: Codable, Hashable, Sendable {
    public let name: String
    /// Each day's counted seconds, Monday first.
    public let days: [Double]

    /// Used by the app's deterministic promotion UI fixture as well as the engine.
    public init(name: String, days: [Double]) {
        self.name = name
        self.days = days
    }

    /// A real player, from their board score: the whole week's total, with unsolved days at the
    /// cap, and how many days in their last solve was (0 if unknown). The time before that is
    /// spread evenly, since the board holds only the total. Nil for a score no week can have.
    public init?(player name: String, weekSeconds total: Double, playedThrough: Int) {
        let cap = LeagueRules.dayCapSeconds
        guard total.isFinite, total > 0, total <= cap * 7 else { return nil }
        let played = (1...7).contains(playedThrough) ? playedThrough : 7
        let solving = total - Double(7 - played) * cap
        guard solving > 0 else { return nil }
        self.init(name: name, days: (0..<7).map { $0 < played ? solving / Double(played) : cap })
    }

    /// The total over days `from` (0 = Monday) up to, not including, `count`.
    public func seconds(from first: Int = 0, throughDay count: Int) -> Double {
        let upper = min(max(0, count), days.count)
        let lower = min(max(0, first), upper)
        return days[lower..<upper].reduce(0, +)
    }
}

public enum LeagueField {
    private static let names = [
        "Altair", "Antares", "Aurora", "Betelgeuse", "Capella", "Castor", "Cygnus", "Deneb", "Draco", "Electra",
        "Fomalhaut", "Halley", "Hydra", "Lyra", "Maia", "Mira", "Nebula", "Orion", "Pegasus", "Perseus",
        "Phoenix", "Polaris", "Pollux", "Procyon", "Rigel", "Sirius", "Spica", "Tycho", "Vega", "Zenith",
    ]

    /// The 99 rivals of a (week, league) group, the same for everyone. Skill is spread evenly
    /// across the league's band; each rival plays most days at its pace with a little wobble.
    /// `references` gives each day's reference seconds (Monday first); it defaults to the real
    /// league puzzles.
    public static func rivals(week: LeagueWeek, league: League, version: LeagueRulesVersion? = nil,
                              references: [Double]? = nil) -> [LeagueRival] {
        let rules = version ?? LeagueRulesVersion.starting(week)
        let refs = references ?? week.days.map { LeagueRound.referenceSeconds(on: $0, league: league, version: rules) }
        let band = LeagueRules.skillBand(league, version: rules)
        let count = LeagueRules.groupSize - 1
        let classic = Seeds.combine(LeagueRound.salt, UInt64(bitPattern: Int64(week.monday.dayNumber)), UInt64(league.rawValue))
        var rng = SeededRandom(seed: rules == .classic ? classic : Seeds.combine(classic, UInt64(rules.rawValue)))
        return (0..<count).map { i in
            let skill = band.lowerBound + (Double(i) + 0.5) / Double(count) * (band.upperBound - band.lowerBound)
            let pace = LeagueRules.timeMultiplier(skill: skill)
            let days = refs.map { ref -> Double in
                let plays = rng.unit() < LeagueRules.rivalPlayChance
                let wobble = pow(10, LeagueRules.rivalJitterDecades * (2 * rng.unit() - 1))
                return plays ? LeagueRules.countedSeconds((ref * pace * wobble).rounded()) : LeagueRules.dayCapSeconds
            }
            let name = "\(names[rng.int(below: names.count)]) \(10 + rng.int(below: 90))"
            return LeagueRival(name: name, days: days)
        }
    }

    /// The others in the player's group: real players first, and seeded rivals, spread across
    /// the league's skill band, only in the places still empty.
    public static func group(players: [LeagueRival], rivals: [LeagueRival]) -> [LeagueRival] {
        let size = LeagueRules.groupSize - 1
        let real = Array(players.prefix(size))
        let empty = min(size - real.count, rivals.count)
        guard empty > 0 else { return real }
        return real + (0..<empty).map { rivals[$0 * rivals.count / empty] }
    }

    /// 1-based rank among the rivals by total seconds (lower is better); the player wins ties.
    public static func rank(seconds: Double, among rivals: [Double]) -> Int {
        1 + rivals.filter { $0 < seconds }.count
    }
}

/// One day's tries.
public struct LeagueDay: Codable, Hashable, Sendable {
    public var triesUsed = 0
    /// The fastest solve that day, in seconds.
    public var bestSeconds: Double?
    /// The try under way (started and not solved), if any.
    public var openTry: Int?
    /// When the player tapped Start on the open try (seconds since 1970). Its time runs from here on
    /// the real clock, so pausing, leaving the game or losing the saved board never stops it.
    public var openedAt: Double?

    public init() {}

    private enum CodingKeys: String, CodingKey { case triesUsed, bestSeconds, openTry, openedAt }

    /// Lenient, so a field added later never makes an older save unreadable.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        triesUsed = try c.decodeIfPresent(Int.self, forKey: .triesUsed) ?? 0
        bestSeconds = try c.decodeIfPresent(Double.self, forKey: .bestSeconds)
        openTry = try c.decodeIfPresent(Int.self, forKey: .openTry)
        openedAt = try c.decodeIfPresent(Double.self, forKey: .openedAt)
    }
}

/// How a settled week ended.
public struct LeagueResult: Codable, Hashable, Sendable {
    public enum Outcome: String, Codable, Sendable { case up, stay, down }

    public let week: LeagueWeek
    public let league: League
    public let rank: Int
    public let seconds: Double
    public let next: League
    /// Nil in old results, whose historical ordering is the classic one.
    public var rulesVersion: LeagueRulesVersion? = nil
    /// Asteroid with no completed round leaves the ladder.
    public var leftLeague: Bool? = nil
    /// New results carry the granted weekly award; old result history is not replayed as credit.
    public var photonReward: Int? = nil
    /// Provider population, only present for a verified played occurrence.
    public var rankedPopulation: Int? = nil
    /// V3 hundredths of a point; seconds remains legacy-only and is never compared.
    public var scorePoints: Int? = nil

    public var version: LeagueRulesVersion { rulesVersion ?? .classic }
    public var outcome: Outcome {
        if leftLeague == true { return .down }
        let before = version.rank(league), after = version.rank(next)
        return after > before ? .up : after < before ? .down : .stay
    }

    /// Retrograde means regaining the same league, not merely promoting after a demotion
    /// when the ladder order changes between those two weeks.
    public func regainsLeague(after previous: LeagueResult?) -> Bool {
        guard let previous, previous.outcome == .down, previous.leftLeague != true, previous.week.next == week else { return false }
        return outcome == .up && previous.next == league && previous.league == next
    }
}

/// The player's place on the ladder. A pure value: the app saves it and passes `today` in.
public struct LeagueState: Codable, Hashable, Sendable {
    public private(set) var league: League = .asteroid
    public private(set) var rulesVersion: LeagueRulesVersion = .classic
    public var triesPerDay: Int { rulesVersion.tries(in: league) }
    public var difficulty: Difficulty { rulesVersion.difficulty(in: league) }
    /// The attempt week, including an unjoined player's trial attempts; earlier weeks are settled.
    /// It only moves forward, so a clock set back never reopens or resettles a week.
    public private(set) var week: LeagueWeek?
    /// True only after a valid League completion; nil only in older saves.
    private var member: Bool? = nil
    /// Persistent, not bounded by result history: each destination doubles only once.
    private var promotionRewards: Set<League>? = nil
    /// Tries by day (`DayKey.description`), for the week being played.
    public private(set) var days: [String: LeagueDay] = [:]
    public private(set) var scoredWeek: ScoredLeagueWeek?
    public private(set) var weeklyLedger: WeeklyLeagueLedger?
    public private(set) var weeklyEntry: WeeklyLeagueEntry?
    public private(set) var weeklyHonors: WeeklyLeagueHonors?
    /// Settled weeks, oldest first.
    public private(set) var results: [LeagueResult] = []
    /// The newest result the player has acknowledged.
    public private(set) var seenResult: LeagueWeek?
    /// The day the player joined. In that first week only the days from it on count, for the
    /// player and the rivals alike, so joining midweek doesn't start with missed days.
    public private(set) var joinedDay: DayKey?
    /// The latest day the league has seen. Tries and solves on any earlier day are refused, so
    /// setting the date back never reopens a missed day.
    public private(set) var latestDay: DayKey?
    /// The newest week whose promotion flight has played, so the flight plays only once.
    public private(set) var flownResult: LeagueWeek?

    public init() {}

    private enum CodingKeys: String, CodingKey { case league, rulesVersion, week, member, promotionRewards, days, results, seenResult, joinedDay, latestDay, flownResult, scoredWeek, weeklyLedger, weeklyEntry, weeklyHonors }

    /// Lenient, so a field added later never makes an older save unreadable.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        league = try c.decodeIfPresent(League.self, forKey: .league) ?? .asteroid
        rulesVersion = try c.decodeIfPresent(LeagueRulesVersion.self, forKey: .rulesVersion) ?? .classic
        week = try c.decodeIfPresent(LeagueWeek.self, forKey: .week)
        days = try c.decodeIfPresent([String: LeagueDay].self, forKey: .days) ?? [:]
        scoredWeek = try c.decodeIfPresent(ScoredLeagueWeek.self, forKey: .scoredWeek)
        weeklyLedger = try c.decodeIfPresent(WeeklyLeagueLedger.self, forKey: .weeklyLedger)
        weeklyEntry = try c.decodeIfPresent(WeeklyLeagueEntry.self, forKey: .weeklyEntry)
        weeklyHonors = try c.decodeIfPresent(WeeklyLeagueHonors.self, forKey: .weeklyHonors)
        results = try c.decodeIfPresent([LeagueResult].self, forKey: .results) ?? []
        seenResult = try c.decodeIfPresent(LeagueWeek.self, forKey: .seenResult)
        joinedDay = try c.decodeIfPresent(DayKey.self, forKey: .joinedDay)
        latestDay = try c.decodeIfPresent(DayKey.self, forKey: .latestDay)
        flownResult = try c.decodeIfPresent(LeagueWeek.self, forKey: .flownResult)
        member = try c.decodeIfPresent(Bool.self, forKey: .member)
        promotionRewards = try c.decodeIfPresent(Set<League>.self, forKey: .promotionRewards)
    }

    /// Whether `today` is a day the league can still be played on: in the week being played and
    /// not before the latest day seen.
    private func isPlayable(_ today: DayKey) -> Bool {
        guard let week, week.contains(today) else { return false }
        return latestDay.map { today >= $0 } ?? true
    }

    private mutating func see(_ today: DayKey) {
        if latestDay.map({ today > $0 }) ?? true { latestDay = today }
    }

    public var hasJoined: Bool {
        // Legacy saves may have joined merely by opening League. Keep earned membership,
        // including higher ranks, but don't treat an untouched Asteroid preview as a join.
        member ?? (week != nil && (league != .asteroid || days.values.contains { $0.bestSeconds != nil }
            || results.contains { $0.rank < LeagueRules.groupSize || $0.league != .asteroid }))
    }

    /// Reached leagues remain recognizable after a demotion. This is a
    /// presentation fact only; it does not permit playing any other league.
    public func hasReached(_ candidate: League) -> Bool {
        guard rulesVersion.order.contains(candidate) else { return false }
        if hasJoined && rulesVersion.rank(candidate) <= rulesVersion.rank(league) { return true }
        if promotionRewards?.contains(candidate) == true { return true }
        return results.contains { $0.league == candidate || $0.next == candidate }
    }

    public static func basePhotonReward(in league: League) -> Int { LeagueRulesVersion.expanded.rank(league) * 10 }
    public var leagueBonus: Int { hasJoined ? Self.basePhotonReward(in: league) : 0 }

    /// Prepares Asteroid trial attempts. A valid completed try, not opening this screen,
    /// is what actually enrolls the player.
    public mutating func join(today: DayKey) {
        guard week == nil else { return }
        let joining = LeagueWeek(containing: today)
        week = joining
        member = false
        rulesVersion = LeagueRulesVersion.starting(joining)
        joinedDay = today
        see(today)
    }

    /// Canonical competition must not substitute generated opponents for a real
    /// ranked occurrence. Until the provider verifies a rank, retain the actual
    /// played week and its score. Unplayed/trial weeks can still expire under
    /// the existing deterministic inactivity rules.
    public func needsVerifiedRank(today: DayKey) -> Bool {
        guard hasJoined, let week, week < LeagueWeek(containing: today) else { return false }
        if rulesVersion == .weeklyScored { return weeklyLedger?.played == true }
        if rulesVersion == .scored { return scoredWeek?.played == true }
        let boundary = LeagueWeek(containing: today).monday
        return days.contains { key, record in
            guard record.bestSeconds != nil, let day = DayKey(leagueKey: key) else { return false }
            return day >= week.monday && day < boundary
        }
    }

    @discardableResult
    public mutating func settleWithoutSyntheticRanking(today: DayKey) -> [LeagueResult] {
        guard !needsVerifiedRank(today: today) else { return [] }
        if rulesVersion == .weeklyScored { return settleWeeklyInactivity(today: today) }
        guard !rulesVersion.isScoreBased else { return [] }
        return settle(today: today)
    }

    private mutating func migratePromotionRewardsIfNeeded() {
        if promotionRewards == nil {
            // Migrate before pruning any bounded result history.
            // The newly inserted Protostar/Hypergiant are not implied by an old
            // player's classic rank. Infer old identities along the classic path,
            // and only explicit recorded promotions into inserted identities.
            let classic = LeagueRulesVersion.classic
            var attained = Set(results.filter { $0.outcome == .up }.map(\.next))
            let observed = [league] + results.flatMap { [$0.league, $0.next] }
            for identity in observed where classic.order.contains(identity) {
                attained.formUnion(classic.order.prefix(classic.rank(identity)))
            }
            promotionRewards = attained
        }
    }

    /// The caller has validated the closed provider proof against the canonical
    /// ledger. Apply only that held played week, then existing inactivity rules.
    /// Repeated/stale evidence fails rather than returning a second reward.
    public mutating func settleVerified(score: CanonicalLeagueScore, rank: Int, population: Int,
                                        today: DayKey) throws -> [LeagueResult] {
        guard !rulesVersion.isScoreBased, hasJoined, let playing = week, playing == score.week,
              league == score.league, rulesVersion == score.version,
              score.basis == CanonicalLeagueScore.fullWeekBasis,
              playing < LeagueWeek(containing: today),
              playing.days.contains(where: { day($0).bestSeconds != nil }),
              Int(weekSeconds(playing, from: 0).rounded()) == score.seconds,
              !results.contains(where: { $0.week == playing }),
              let next = LeagueRules.league(after: rank, in: league, version: rulesVersion, population: population) else {
            throw CanonicalSyncError.invalidIntent
        }

        migratePromotionRewardsIfNeeded()
        var reward = Self.basePhotonReward(in: next)
        if rulesVersion.rank(next) > rulesVersion.rank(league) {
            var rewarded = promotionRewards ?? []
            if rewarded.insert(next).inserted { reward *= 2 }
            promotionRewards = rewarded
        }
        let result = LeagueResult(week: playing, league: league, rank: rank,
            seconds: Double(score.seconds), next: next,
            rulesVersion: rulesVersion == .classic ? nil : rulesVersion, photonReward: reward,
            rankedPopulation: population)
        results = Array((results + [result]).suffix(LeagueRules.resultHistory))
        league = next
        week = playing.next
        rulesVersion = LeagueRulesVersion.starting(playing.next)
        // Played week stays recorded in results, not in the next week's daily attempts.
        days = days.filter { key, _ in DayKey(leagueKey: key).map { $0 >= playing.next.monday } ?? false }
        return [result] + settleWithoutSyntheticRanking(today: today)
    }

    /// Caller must supply separately verified expired-provider evidence. Retire only
    /// this played week without claiming a placement, payout or change of league;
    /// subsequent genuinely empty weeks follow the existing inactivity rules.
    public mutating func settleExpiredNoContest(score: CanonicalLeagueScore, today: DayKey) throws -> [LeagueResult] {
        guard !rulesVersion.isScoreBased, hasJoined, let playing = week, playing == score.week,
              league == score.league, rulesVersion == score.version,
              score.basis == CanonicalLeagueScore.fullWeekBasis,
              today >= playing.next.monday.offset(by: 31),
              playing.days.contains(where: { day($0).bestSeconds != nil }),
              Int(weekSeconds(playing, from: 0).rounded()) == score.seconds,
              !results.contains(where: { $0.week == playing }) else {
            throw CanonicalSyncError.invalidIntent
        }
        migratePromotionRewardsIfNeeded()
        // No LeagueResult for the unverified week: no fake rank or achievement.
        // Its no-contest evidence is separately retained in the canonical ledger.
        week = playing.next
        rulesVersion = LeagueRulesVersion.starting(playing.next)
        days = days.filter { key, _ in DayKey(leagueKey: key).map { $0 >= playing.next.monday } ?? false }
        return settleWithoutSyntheticRanking(today: today)
    }

    /// Settles every finished week before `today`'s, in order, and returns the new results.
    /// `players` gives the real players known for a week; `rivals` is replaceable in tests.
    @discardableResult
    public mutating func settle(today: DayKey,
                                rivals: ((LeagueWeek, League) -> [LeagueRival])? = nil,
                                players: ((LeagueWeek, League) -> [LeagueRival])? = nil,
                                scoredPreview: Bool = false,
                                allowSimulatedRewards: Bool = false) -> [LeagueResult] {
        if rulesVersion == .weeklyScored { return settleWeeklyInactivity(today: today) }
        if rulesVersion == .scored { return scoredPreview ? settleScoredPreview(today: today) : [] }
        guard var playing = week else { return [] }
        let current = LeagueWeek(containing: today)
        guard playing < current else {
            if playing == current { see(today) }
            return []
        }
        var added: [LeagueResult] = []
        if !hasJoined {
            // Trial attempts expire at the week boundary without results or membership.
            week = current
            rulesVersion = LeagueRulesVersion.starting(current)
            member = false
            joinedDay = nil
            days.removeAll()
            see(today)
            return []
        }
        member = true
        migratePromotionRewardsIfNeeded()
        while playing < current {
            let played = playing.days.contains { day($0).bestSeconds != nil }
            let first = firstDay(of: playing)
            let seconds = weekSeconds(playing, from: first)
            // A week without a solve finishes last, without building the rivals.
            let rank = played
                ? LeagueField.rank(seconds: seconds, among: LeagueField.group(
                    players: players?(playing, league) ?? [],
                    rivals: rivals?(playing, league) ?? LeagueField.rivals(week: playing, league: league, version: rulesVersion))
                    .map { $0.seconds(from: first, throughDay: 7) })
                : LeagueRules.groupSize
            let next = LeagueRules.league(after: rank, in: league, version: rulesVersion)
            let leaves = !played && league == .asteroid
            var reward = allowSimulatedRewards && played && !leaves ? Self.basePhotonReward(in: next) : 0
            if allowSimulatedRewards, played && rulesVersion.rank(next) > rulesVersion.rank(league) {
                var rewarded = promotionRewards ?? []
                if rewarded.insert(next).inserted { reward *= 2 }
                promotionRewards = rewarded
            }
            added.append(LeagueResult(week: playing, league: league, rank: rank, seconds: seconds, next: next,
                                      rulesVersion: rulesVersion == .classic ? nil : rulesVersion, leftLeague: leaves ? true : nil,
                                      photonReward: reward))
            league = next
            playing = playing.next
            rulesVersion = LeagueRulesVersion.starting(playing)
            // A full missed Asteroid week drops membership. A demotion TO Asteroid
            // is not enough; one more missed week is required. No fictitious results after leaving.
            if leaves {
                member = false
                joinedDay = nil
                break
            }
        }
        week = current
        rulesVersion = LeagueRulesVersion.starting(current)
        see(today)
        days = days.filter { key, _ in DayKey(leagueKey: key).map(current.contains) ?? false }
        results = Array((results + added).suffix(LeagueRules.resultHistory))
        return added
    }

    public func day(_ day: DayKey) -> LeagueDay { days[day.description] ?? LeagueDay() }

    /// Tries left on `today`'s puzzle (none while a past week is unsettled or before joining).
    public func triesLeft(today: DayKey) -> Int {
        guard isPlayable(today) else { return 0 }
        if rulesVersion == .weeklyScored, let ledger = weeklyLedger, let entry = weeklyEntry {
            return ledger.announced.filter { $0.releasedOn <= today }.reduce(0) { $0 + ledger.remaining(for: $1, entry: entry) }
        }
        if rulesVersion == .scored, let scoredWeek { return max(0, triesPerDay - scoredWeek.day(today).startedSlots.count) }
        return max(0, triesPerDay - day(today).triesUsed)
    }

    private func attempt(day: DayKey, number: Int) -> LeagueAttempt {
        LeagueAttempt(day: day, number: number, league: rulesVersion == .classic ? nil : league)
    }

    /// The try under way today, if any.
    public func openAttempt(today: DayKey) -> LeagueAttempt? {
        if rulesVersion == .weeklyScored {
            guard isPlayable(today), let attempt = weeklyLedger?.openAttempt else { return nil }
            return LeagueAttempt(scored: .init(weekly: attempt))
        }
        if rulesVersion == .scored {
            guard isPlayable(today), let attempt = scoredWeek?.day(today).openAttempt else { return nil }
            return LeagueAttempt(scored: attempt)
        }
        guard isPlayable(today), let n = day(today).openTry else { return nil }
        return attempt(day: today, number: n)
    }

    /// The try that starting a new one would spend (its board can be shown before it's spent),
    /// or nil when none are left. Changes nothing.
    public func nextAttempt(today: DayKey) -> LeagueAttempt? {
        guard triesLeft(today: today) > 0 else { return nil }
        if rulesVersion == .weeklyScored, let ledger = weeklyLedger, let entry = weeklyEntry {
            let end = Double(today.dayNumber) * 86_400 + 86_399
            for slot in ledger.announced {
                if let attempt = ledger.preview(slot, at: end, entry: entry) { return LeagueAttempt(scored: .init(weekly: attempt)) }
            }
            return nil
        }
        if rulesVersion == .scored, let scoredWeek {
            guard let challenge = scoredWeek.day(today).descriptors.first(where: { scoredWeek.available($0, day: today) }),
                  let scored = LeagueScoring.Attempt(day: today, league: league, challenge: challenge,
                                                    playerKey: scoredWeek.playerKey, completedSlots: scoredWeek.day(today).completedSlots) else { return nil }
            return LeagueAttempt(scored: scored)
        }
        return attempt(day: today, number: day(today).triesUsed + 1)
    }

    /// Spends a try on today's puzzle and returns it, or nil when none are left. A try under way
    /// is abandoned (it never scores). Its clock starts when the player taps Start (`markOpened`).
    public mutating func startAttempt(today: DayKey) -> LeagueAttempt? {
        guard !rulesVersion.isScoreBased, triesLeft(today: today) > 0 else { return nil }
        var record = day(today)
        record.triesUsed += 1
        record.openTry = record.triesUsed
        record.openedAt = nil
        days[today.description] = record
        see(today)
        return attempt(day: today, number: record.triesUsed)
    }

    /// Starts the open try's clock at `time` (seconds since 1970), when the player taps Start.
    /// Later calls change nothing, so reopening the board never restarts the clock.
    public mutating func markOpened(_ attempt: LeagueAttempt, at time: Double) {
        guard !rulesVersion.isScoreBased else { return }
        var record = day(attempt.day)
        guard openAttempt(today: attempt.day) == attempt, record.openedAt == nil else { return }
        record.openedAt = time
        days[attempt.day.description] = record
    }

    /// Seconds the open try has run at `time`, on the real clock (0 before it opened).
    public func elapsed(_ attempt: LeagueAttempt, at time: Double) -> Double? {
        if let weekly = attempt.scored?.weekly, rulesVersion == .weeklyScored { return weeklyLedger?.elapsed(weekly, at: time) }
        if let scored = attempt.scored, rulesVersion == .scored {
            return scoredWeek?.day(attempt.day).elapsed(scored, at: time)
        }
        let record = day(attempt.day)
        guard openAttempt(today: attempt.day) == attempt, let opened = record.openedAt else { return nil }
        return max(0, (time - opened).rounded(.down))
    }

    /// Records a solve finished at `time` after `played` seconds of play counted by the game
    /// itself. It counts only for the open try, finished on its own day (`today`), and only
    /// unaided. Its time is the longer of the real time since Start and the time
    /// played, so pausing doesn't shorten it and neither does setting the clock back during
    /// play; a clock set back past Start doesn't count at all. (Leaving the game,
    /// solving elsewhere and then setting the clock back can't be caught on the device alone.) A faster time replaces the day's best. Returns
    /// true when it counted.
    @discardableResult
    public mutating func recordSolve(_ attempt: LeagueAttempt, at time: Double, played: Double, aided: Bool,
                                     today: DayKey, undoPenalty: TimeInterval = 0) -> Bool {
        var record = day(today)
        guard !rulesVersion.isScoreBased, attempt.day == today, isPlayable(today), !aided, openAttempt(today: today) == attempt else { return false }
        if let opened = record.openedAt, time < opened { return false }
        let wall = record.openedAt.map { (time - $0).rounded(.down) } ?? 0
        // Add after choosing the longer clock; the wall clock cannot absorb the penalty.
        let seconds = max(wall, played.isFinite ? played : 0, 1) + (undoPenalty.isFinite ? max(0, undoPenalty) : 0)
        let wasMember = hasJoined
        record.openTry = nil
        record.openedAt = nil
        if record.bestSeconds.map({ seconds < $0 }) ?? true { record.bestSeconds = seconds }
        days[today.description] = record
        if !wasMember { // New enrollment starts on the first valid completion.
            member = true
            joinedDay = today
        } else {
            member = true
        }
        return true
    }

    /// The first day of `week` that counts (0 = Monday): the join day in the week the player
    /// joined, Monday otherwise.
    public func firstDay(of week: LeagueWeek) -> Int {
        guard let joinedDay, week.contains(joinedDay) else { return 0 }
        return week.monday.days(to: joinedDay)
    }

    /// The week's total so far: each day's counted time from day `from` (0 = Monday) up to and
    /// including `throughDay` (1 = Monday ... 7 = Sunday).
    public func weekSeconds(_ week: LeagueWeek, from first: Int = 0, throughDay count: Int = 7) -> Double {
        let upper = min(max(0, count), 7)
        let lower = min(max(0, first), upper)
        return week.days[lower..<upper].reduce(0) { $0 + LeagueRules.countedSeconds(day($1).bestSeconds) }
    }

    /// How many days into the week the last solve was (1 = Monday), or 0 without one.
    public func playedThrough(_ week: LeagueWeek) -> Int {
        (week.days.lastIndex { day($0).bestSeconds != nil } ?? -1) + 1
    }

    /// How many of this week's days count in the standings today: the days before today, plus
    /// today once it's solved or out of tries, so nobody looks behind for a day not yet played.
    public func countedDays(today: DayKey) -> Int {
        guard let week, week.contains(today) else { return 7 }
        let index = week.monday.days(to: today) // 0 = Monday
        let record = day(today)
        let todayDone = record.bestSeconds != nil || (record.triesUsed >= triesPerDay && record.openTry == nil)
        return index + (todayDone ? 1 : 0)
    }

    /// The newest settled week the player hasn't acknowledged yet.
    public var unseenResult: LeagueResult? {
        guard let last = results.last, seenResult.map({ $0 < last.week }) ?? true else { return nil }
        return last
    }

    public mutating func markResultSeen() {
        seenResult = results.last?.week ?? seenResult
    }

    /// The newest result, when it's a promotion the player hasn't been flown through yet: the
    /// space flight from the old league to the new one plays once, the first time it shows.
    public var promotionToFly: LeagueResult? {
        guard let last = unseenResult, last.outcome == .up,
              flownResult.map({ $0 < last.week }) ?? true else { return nil }
        return last
    }

    public mutating func markPromotionFlown(_ result: LeagueResult) {
        guard promotionToFly == result else { return }
        flownResult = result.week
    }
}

// MARK: Versioned score-only competition (isolated Dev preview until provider cutover)

extension LeagueState {
    /// Explicit Dev-only activation. It does not rewrite a real in-progress week,
    /// legacy attempts, previous results, or public leaderboard data.
    public mutating func devUseScoredLeagues(today: DayKey, playerKey: UInt64) {
        guard playerKey != 0 else { return }
        let current = LeagueWeek(containing: today)
        if rulesVersion == .scored, scoredWeek?.week == current,
           scoredWeek?.playerKey == playerKey, scoredWeek?.league == league { return }
        if rulesVersion != .scored { member = hasJoined }
        week = current
        rulesVersion = .scored
        scoredWeek = .init(week: current, league: league, playerKey: playerKey)
        see(today)
    }

    public mutating func devLeaveScoredLeagues() {
        guard rulesVersion.isScoreBased else { return }
        rulesVersion = .expanded
        scoredWeek = nil
        // Keep the weekly ledger and entry receipt: reopening preview cannot restore retries.
    }

    public mutating func startScoredAttempt(_ expected: LeagueAttempt, today: DayKey, at time: Double) -> Bool {
        if rulesVersion == .weeklyScored {
            guard isPlayable(today), let requested = expected.scored?.weekly,
                  var ledger = weeklyLedger, var entry = weeklyEntry, ledger.start(requested, at: time, entry: &entry) else { return false }
            weeklyLedger = ledger; weeklyEntry = entry; see(today)
            return true
        }
        guard rulesVersion == .scored, isPlayable(today), let requested = expected.scored, expected.day == today,
              var ledger = scoredWeek, ledger.playerKey == requested.playerKey,
              ledger.league == requested.league,
              let next = ledger.start(requested.challenge, day: today, at: time), next == requested else { return false }
        scoredWeek = ledger
        see(today)
        return true
    }

    public mutating func abandonScoredAttempt(_ expected: LeagueAttempt, at time: Double? = nil) -> Bool {
        if rulesVersion == .weeklyScored {
            guard let attempt = expected.scored?.weekly, let time, var ledger = weeklyLedger,
                  ledger.abandon(attempt, at: time) else { return false }
            weeklyLedger = ledger
            return true
        }
        guard rulesVersion == .scored, let scored = expected.scored, var ledger = scoredWeek,
              ledger.abandon(scored) else { return false }
        scoredWeek = ledger
        return true
    }

    @discardableResult
    public mutating func recordScoredSolve(_ session: GameSession, today: DayKey, at time: Double) -> Bool {
        if rulesVersion == .weeklyScored {
            guard isPlayable(today), let attempt = session.leagueAttempt?.scored?.weekly,
                  var ledger = weeklyLedger, ledger.finish(attempt, session: session, at: time) != nil else { return false }
            let wasMember = hasJoined
            weeklyLedger = ledger; member = true; see(today)
            if !wasMember { joinedDay = today }
            return true
        }
        guard rulesVersion == .scored, isPlayable(today), let attempt = session.leagueAttempt?.scored, attempt.day == today,
              var ledger = scoredWeek, ledger.finish(attempt, session: session, at: time) != nil else { return false }
        let wasMember = hasJoined
        scoredWeek = ledger
        member = true
        if !wasMember { joinedDay = today }
        return true
    }


    /// Canonical-only V4 cutover at a fresh occurrence; never import a local
    /// Dev entry, reinterpret a played time week, or reset an existing receipt.
    public mutating func prepareCanonicalWeekly(today: DayKey, playerKey: UInt64) -> Bool {
        guard playerKey != 0 else { return false }
        if rulesVersion == .weeklyScored {
            return weeklyLedger?.playerKey == playerKey && weeklyEntry?.playerKey == playerKey
        }
        guard weeklyLedger == nil, weeklyEntry == nil, !rulesVersion.isScoreBased,
              week == nil || week == LeagueWeek(containing: today),
              days.values.allSatisfy({ $0.bestSeconds == nil && $0.triesUsed == 0 && $0.openTry == nil }) else { return false }
        let current = LeagueWeek(containing: today)
        let joined = hasJoined
        league = joined ? league : .asteroid
        week = current; rulesVersion = .weeklyScored; member = joined
        weeklyEntry = .init(playerKey: playerKey)
        weeklyLedger = .init(week: current, league: league, playerKey: playerKey, ranked: true)
        see(today)
        return true
    }

    public mutating func devUseWeeklyLeagues(today: DayKey, playerKey: UInt64) {
        guard playerKey != 0 else { return }
        let current = LeagueWeek(containing: today)
        if rulesVersion == .weeklyScored, weeklyLedger?.week == current, weeklyLedger?.playerKey == playerKey { return }
        // A played scored occurrence is immutable until verified/settled; never
        // reinterpret its totals as V4. Dev preview may enter a fresh occurrence.
        if rulesVersion == .scored, scoredWeek?.week == current, scoredWeek?.played == true { return }
        if let ledger = weeklyLedger, ledger.played, ledger.week < current {
            // Closing a played week needs provider proof even if the dev toggle
            // had briefly returned to legacy preview.
            week = ledger.week; league = ledger.league; rulesVersion = .weeklyScored
            return
        }
        guard weeklyEntry == nil || weeklyEntry?.playerKey == playerKey else { return }
        if weeklyLedger?.week == current, weeklyLedger?.playerKey == playerKey {
            week = current; rulesVersion = .weeklyScored; see(today); return
        }
        member = hasJoined
        week = current; rulesVersion = .weeklyScored
        if weeklyEntry == nil { weeklyEntry = .init(playerKey: playerKey) }
        weeklyLedger = .init(week: current, league: league, playerKey: playerKey, ranked: true)
        see(today)
    }

    /// V4 proof reducer; caller must obtain genuinely verified provider evidence
    /// and persist the new LeagueState and Vault delta in one canonical CAS.
    /// No configured V4 board/adapter means this route cannot pay out.
    mutating func settleVerifiedWeekly(_ evidence: WeeklyLeagueStanding, scope: CanonicalScope,
                                               configuredBoardID: String, trustedDate: Date) throws -> [LeagueResult] {
        guard rulesVersion == .weeklyScored, let ledger = weeklyLedger, ledger.league == league, ledger.week == week,
              let today = WeeklyLeaguePolicy.utcDay(at: trustedDate.timeIntervalSince1970),
              let rank = evidence.rank(for: ledger, scope: scope, boardID: configuredBoardID, trustedDate: trustedDate),
              let next = LeagueRules.league(after: rank, in: league, version: .weeklyScored, population: evidence.population),
              let score = Int(exactly: ledger.total), !results.contains(where: { $0.week == ledger.week }) else {
            throw CanonicalSyncError.invalidIntent
        }
        var honors = weeklyHonors ?? .init()
        var bonus = 0
        if league == .singularity {
            guard let value = honors.award(week: ledger.week, playerKey: ledger.playerKey, rank: rank) else { throw CanonicalSyncError.duplicateEvent }
            bonus = value
        }
        migratePromotionRewardsIfNeeded()
        var reward = Self.basePhotonReward(in: next)
        if rulesVersion.rank(next) > rulesVersion.rank(league) {
            var rewarded = promotionRewards ?? []
            if rewarded.insert(next).inserted { reward *= 2 }
            promotionRewards = rewarded
        }
        let result = LeagueResult(week: ledger.week, league: league, rank: rank, seconds: 0, next: next,
            rulesVersion: .weeklyScored, photonReward: reward + bonus, rankedPopulation: evidence.population, scorePoints: score)
        weeklyHonors = honors; league = next; week = ledger.week.next
        weeklyLedger = .init(week: ledger.week.next, league: next, playerKey: ledger.playerKey, ranked: true)
        results = Array((results + [result]).suffix(LeagueRules.resultHistory))
        return [result] + settleWeeklyInactivity(today: today)
    }

    /// Explicit expired-provider no contest: caller must first verify genuine
    /// successor occurrence evidence and the confirmed score. The played week
    /// grants no rank, trophy, photons, promotion or demotion.
    public mutating func settleExpiredWeeklyNoContest(score: WeeklyLeagueScoreStatement, today: DayKey) throws -> [LeagueResult] {
        guard rulesVersion == .weeklyScored, let ledger = weeklyLedger,
              WeeklyLeagueScoreStatement(ledger) == score, week == score.week, league == score.league,
              today >= score.week.next.monday.offset(by: 31),
              !results.contains(where: { $0.week == score.week }) else { throw CanonicalSyncError.invalidIntent }
        week = score.week.next
        weeklyLedger = .init(week: score.week.next, league: league, playerKey: ledger.playerKey, ranked: true)
        return settleWeeklyInactivity(today: today)
    }

    private mutating func settleWeeklyInactivity(today: DayKey) -> [LeagueResult] {
        guard var ledger = weeklyLedger, ledger.week < LeagueWeek(containing: today), !ledger.played else { return [] }
        let current = LeagueWeek(containing: today)
        var added: [LeagueResult] = []
        while ledger.week < current, hasJoined {
            let next = LeagueRulesVersion.weeklyScored.neighbor(of: league, step: -1) ?? league
            let leaves = league == .asteroid
            // No standing or points fabricated: a missed entire week uses only the
            // deterministic inactivity outcome, with no Vault reward.
            added.append(LeagueResult(week: ledger.week, league: league, rank: 0, seconds: 0,
                next: next, rulesVersion: .weeklyScored, leftLeague: leaves ? true : nil, photonReward: 0, scorePoints: 0))
            league = next
            ledger = .init(week: ledger.week.next, league: league, playerKey: ledger.playerKey, ranked: true)
            if leaves { member = false; joinedDay = nil; break }
        }
        week = current; weeklyLedger = .init(week: current, league: league, playerKey: ledger.playerKey, ranked: true)
        see(today); results = Array((results + added).suffix(LeagueRules.resultHistory))
        return added
    }

    /// Isolated Dev ranking against labelled synthetic preview scores. Never called
    /// by normal/canonical settlement or submitted to the legacy time board.
    private mutating func settleScoredPreview(today: DayKey) -> [LeagueResult] {
        guard var ledger = scoredWeek else { return [] }
        let current = LeagueWeek(containing: today)
        guard ledger.week < current else { if ledger.week == current { see(today) }; return [] }
        var added: [LeagueResult] = []
        if !hasJoined {
            week = current
            scoredWeek = .init(week: current, league: league, playerKey: ledger.playerKey)
            see(today)
            return []
        }
        migratePromotionRewardsIfNeeded()
        while ledger.week < current {
            let played = ledger.played
            let rank = played ? LeagueScoring.rank(score: ledger.total, among: ledger.previewRivalScores()) : LeagueRules.groupSize
            let next = LeagueRules.league(after: rank, in: league, version: .scored)
            let leaves = !played && league == .asteroid
            var reward = played && !leaves ? Self.basePhotonReward(in: next) : 0
            if played && rulesVersion.rank(next) > rulesVersion.rank(league) {
                var rewarded = promotionRewards ?? []
                if rewarded.insert(next).inserted { reward *= 2 }
                promotionRewards = rewarded
            }
            added.append(LeagueResult(week: ledger.week, league: league, rank: rank, seconds: 0,
                                      next: next, rulesVersion: .scored, leftLeague: leaves ? true : nil,
                                      photonReward: reward, scorePoints: ledger.total))
            league = next
            ledger = .init(week: ledger.week.next, league: league, playerKey: ledger.playerKey)
            if leaves { member = false; joinedDay = nil; break }
        }
        week = current
        scoredWeek = .init(week: current, league: league, playerKey: ledger.playerKey)
        see(today)
        results = Array((results + added).suffix(LeagueRules.resultHistory))
        return added
    }
}

// MARK: Dev mode

extension LeagueState {
    /// Dev mode only: moves straight to another league, settling nothing.
    public mutating func devSetLeague(_ league: League) {
        self.league = league
        member = true
        if let ledger = weeklyLedger, rulesVersion == .weeklyScored {
            weeklyLedger = .init(week: ledger.week, league: league, playerKey: ledger.playerKey, ranked: true)
        }
        if let ledger = scoredWeek, rulesVersion == .scored {
            scoredWeek = .init(week: ledger.week, league: league, playerKey: ledger.playerKey)
        }
        if !rulesVersion.order.contains(league) { rulesVersion = .expanded }
    }

    /// Dev mode only: plays the week under way by the ten-league ladder at once, before its
    /// cutover (`LeagueRulesVersion.expansionMonday`), keeping the league, the days' times and the
    /// results. A try opened under the eight-league rules is given up.
    public mutating func devUseTenLeagues() {
        guard rulesVersion == .classic else { return }
        rulesVersion = .expanded
        // Its board belonged to the old rules; the try stays spent.
        for (key, var record) in days where record.openTry != nil {
            record.openTry = nil
            record.openedAt = nil
            days[key] = record
        }
    }

    /// Dev mode only: sets a day's best time (nil clears it), as if it had been solved.
    public mutating func devSetBest(_ seconds: Double?, on day: DayKey) {
        guard !rulesVersion.isScoreBased else { return }
        var record = self.day(day)
        record.bestSeconds = seconds
        if seconds != nil { member = true }
        days[day.description] = record
    }

    /// Dev mode only: shows the newest settled week's result again.
    public mutating func devShowLastResult() {
        seenResult = nil
        flownResult = nil
    }
}

extension DayKey {
    /// Reads `description`'s `yyyy-mm-dd`.
    init?(leagueKey text: String) {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }
}
