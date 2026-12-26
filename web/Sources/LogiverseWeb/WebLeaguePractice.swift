import Foundation
import PuzzleCore

// Independent local practice; never a ranking, trophy or Photon reward source.
struct WebLeaguePractice: Codable {
    var weeks: [String: WeeklyLeagueLedger]? = nil
    var isValid: Bool {
        let saved = weeks ?? [:]
        return saved.count <= 20_000 && saved.allSatisfy { key, value in
            !value.isRanked && value.isValid && key == self.key(value.week.monday, value.league)
        }
    }
    func key(_ day: DayKey, _ league: League) -> String { "\(LeagueWeek(containing: day).monday.description)|\(league.rawValue)" }
    func week(_ day: DayKey, league: League, player: UInt64) -> WeeklyLeagueLedger {
        weeks?[key(day, league)] ?? .init(week: LeagueWeek(containing: day), league: league, playerKey: player, ranked: false)
    }
    mutating func store(_ ledger: WeeklyLeagueLedger) {
        var values = weeks ?? [:]; values[key(ledger.week.monday, ledger.league)] = ledger; weeks = values
    }
    mutating func start(day today: DayKey, league: League, slot: Int, player: UInt64,
                        at timestamp: Double) -> LeagueScoring.Attempt? {
        var value = week(today, league: league, player: player)
        var entry = WeeklyLeagueEntry(playerKey: player)
        guard !(weeks ?? [:]).values.contains(where: { $0.week == value.week && $0.openAttempt != nil }),
              value.playerKey == player, let challenge = value.announced.first(where: { $0.number == slot }),
              let attempt = value.preview(challenge, at: timestamp, entry: entry),
              value.start(attempt, at: timestamp, entry: &entry) else { return nil }
        store(value)
        return .init(weekly: attempt)
    }
    mutating func finish(_ attempt: LeagueScoring.Attempt, session: GameSession,
                         at timestamp: Double) -> WeeklyLeagueLedger.Result? {
        guard let weekly = attempt.weekly, var ledger = weeks?[key(attempt.day, attempt.league)],
              let result = ledger.finish(weekly, session: session, at: timestamp) else { return nil }
        store(ledger)
        return result
    }
    mutating func abandon(_ attempt: LeagueScoring.Attempt, at timestamp: Double) -> Bool {
        guard let weekly = attempt.weekly, var ledger = weeks?[key(attempt.day, attempt.league)] else { return false }
        // A closed occurrence can no longer resume or submit. Release only the
        // local menu's stale session; the expired ledger is not rewritten.
        if let today = WeeklyLeaguePolicy.utcDay(at: timestamp), !ledger.week.contains(today), today > ledger.week.sunday {
            return ledger.openAttempt == weekly
        }
        guard ledger.abandon(weekly, at: timestamp) else { return false }
        store(ledger)
        return true
    }
}
struct WebPracticeLeague: Encodable {
    let id: Int
    let name: String
    let slots: Int
    let attempts: Int
    let undoMultiplier: Int
}
struct WebPracticeChallenge: Encodable {
    let slot: Int
    let kind: String
    let difficulty: String
    let available: Bool
    let solved: Bool
    let score: Double?
    let referenceSeconds: Double?
    let remaining: Int
    let released: Bool
    let releaseAt: Double
    let maximum: Int
    let active: Bool
    let benchmark: Int
}
struct WebPracticeSummary: Encodable {
    let league: Int
    let name: String
    let leagues: [WebPracticeLeague]
    let challenges: [WebPracticeChallenge]
    let weekScore: Double
    let benchmark: Int
    let startsAt: Double
    let closesAt: Double
    init(_ practice: WebLeaguePractice, today: DayKey, league: League, player: UInt64, region: String?, timestamp: Double) {
        self.league = league.rawValue
        self.name = league.displayName
        leagues = League.allCases.map {
            WebPracticeLeague(id: $0.rawValue, name: $0.displayName, slots: 5,
                attempts: WeeklyLeaguePolicy.maxAttempts(in: $0, firstEntry: false),
                undoMultiplier: LeagueRules.undoPenaltyMultiplier(in: $0))
        }
        let ledger = practice.week(today, league: league, player: player)
        let entry = WeeklyLeagueEntry(playerKey: player)
        startsAt = CanonicalCalendar.globalLeague.boundary(of: ledger.week.monday).timeIntervalSince1970
        closesAt = CanonicalCalendar.globalLeague.boundary(of: ledger.week.next.monday).timeIntervalSince1970
        let open = (practice.weeks ?? [:]).values.contains { $0.week == ledger.week && $0.openAttempt != nil }
        challenges = ledger.announced.map { slot in
            let reference = ledger.openAttempt.flatMap { $0.slot == slot ? $0.reference.seconds : nil } ?? ledger.reference(for: slot, entry: entry)?.seconds ?? ledger.best[slot.number]?.reference.seconds
            return WebPracticeChallenge(slot: slot.number, kind: slot.family.displayName(regionCode: region),
                difficulty: slot.tier.title, available: !open && ledger.available(slot, at: timestamp, entry: entry) && reference != nil,
                solved: ledger.completedSlots.contains(slot.number), score: ledger.best[slot.number].map { Double($0.score)/Double(LeagueScoring.scale) },
                referenceSeconds: reference, remaining: ledger.remaining(for: slot, entry: entry),
                released: today >= slot.releasedOn,
                releaseAt: slot.releaseInstant.timeIntervalSince1970,
                maximum: WeeklyLeaguePolicy.maxAttempts(in: league, firstEntry: false),
                active: ledger.openAttempt?.slot == slot, benchmark: slot.tier.benchmark)
        }
        weekScore = Double(ledger.total)/Double(LeagueScoring.scale)
        benchmark = ledger.announced.reduce(0) { $0 + $1.tier.benchmark }
    }
}
