import Foundation
import PuzzleCore
import XCTest
@testable import PuzzleUniverse

final class CanonicalLeagueReductionTests: XCTestCase {
    @MainActor
    func testV4CanonicalEntryAcrossDevicesAndVerifiedSettlementIsOneTransaction() throws {
        let week = LeagueWeek(containing: DayKey(year: 2027, month: 2, day: 8))
        let calendar = CanonicalCalendar.globalLeague
        let monday = calendar.boundary(of: week.monday)
        let start = monday.addingTimeInterval(60)
        let end = calendar.boundary(of: week.next.monday)
        let scope = CanonicalScope(cloudUser: "cloud-a", gamePlayer: "player-a", environment: .internalTest)
        let other = CanonicalScope(cloudUser: "cloud-b", gamePlayer: "player-b", environment: .internalTest)
        let key = try XCTUnwrap(LeagueScoring.playerKey(for: scope.gamePlayer))
        let map = try XCTUnwrap(WeeklyLeagueBoardMap(boards: Dictionary(uniqueKeysWithValues:
            League.allCases.map { ($0, "fixture-v4-\($0.rawValue)") })))
        var initial = SaveData()
        initial.canonicalTimeZoneID = "Etc/UTC"
        initial.canonicalLeagueCalendarVersion = CanonicalCalendar.leagueCalendarVersion
        initial.tokens = TokenBank(since: start)
        // Canonical bootstrap always assigns a stable player seed; a raw
        // unseeded SaveData is not an admitted account snapshot.
        let unseeded = try JSONEncoder().encode(initial)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: unseeded, command: .prepareWeeklyLeague,
            operationID: UUID(), trustedDate: start, authorityScope: scope, weeklyBoards: map)) {
            XCTAssertEqual($0 as? CanonicalSyncError, .invalidIntent)
        }
        initial.playerSeed = 42
        let original = try JSONEncoder().encode(initial)
        // Reject an otherwise valid initialized account without its dedicated
        // V4 board configuration, not merely a malformed fixture.
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: original, command: .prepareWeeklyLeague,
            operationID: UUID(), trustedDate: start, authorityScope: scope)) {
            XCTAssertEqual($0 as? CanonicalSyncError, .invalidIntent)
        }
        var progress = try ProgressStore.reduceCanonicalProgress(snapshot: original, command: .prepareWeeklyLeague,
            operationID: UUID(), trustedDate: start, authorityScope: scope, weeklyBoards: map)
        var events = progress.events
        XCTAssertTrue(events.contains("weekly-league-ready:\(key)"))
        let prepared = try JSONDecoder().decode(SaveData.self, from: progress.snapshot)
        XCTAssertEqual(prepared.playerSeed, 42)
        let state = try XCTUnwrap(prepared.league)
        let ledger = try XCTUnwrap(state.weeklyLedger)
        let entry = try XCTUnwrap(state.weeklyEntry)
        XCTAssertEqual(ledger.remaining(for: ledger.announced[0], entry: entry), 5)
        XCTAssertNil(ledger.preview(ledger.announced[4], at: start.timeIntervalSince1970, entry: entry))
        let attempt = try XCTUnwrap(ledger.preview(ledger.announced[0], at: start.timeIntervalSince1970, entry: entry))
        XCTAssertEqual(attempt.puzzle.kind, .sudoku, "The frozen Feb 8 Asteroid first slot is Sudoku")
        let wrapped = LeagueAttempt(scored: .init(weekly: attempt))
        let id = UUID()
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: progress.snapshot, command: .start(.league(wrapped), seed: 0),
            operationID: id, trustedDate: start, authorityScope: other, confirmedEvents: events, weeklyBoards: map))
        var result = try ProgressStore.reduceCanonicalSolo(snapshot: progress.snapshot, command: .start(.league(wrapped), seed: 0),
            operationID: id, trustedDate: start, authorityScope: scope, confirmedEvents: events, weeklyBoards: map)
        XCTAssertEqual(result.photonCost, 0)
        XCTAssertTrue(result.eventIDs.contains("weekly-league-first-entry:\(key)"))
        events.formUnion(result.eventIDs)
        let nextDay = start.addingTimeInterval(86_400)
        // Another device receives the same acknowledged snapshot (not a new local save).
        let reopened = try JSONDecoder().decode(SaveData.self, from: result.snapshot)
        XCTAssertEqual(reopened.league?.weeklyEntry?.firstWeek, week)
        XCTAssertEqual(reopened.league?.weeklyLedger?.openAttempt, attempt)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: result.snapshot, command: .start(.league(wrapped), seed: 0),
            operationID: UUID(), trustedDate: nextDay, authorityScope: scope, confirmedEvents: events, weeklyBoards: map))
        result = try ProgressStore.reduceCanonicalSolo(snapshot: result.snapshot,
            command: .checkpoint(id: attempt.puzzle.id, expectedAttempt: id), operationID: UUID(),
            trustedDate: nextDay, authorityScope: scope, confirmedEvents: events, weeklyBoards: map)
        events.formUnion(result.eventIDs)
        XCTAssertGreaterThanOrEqual(result.session.elapsed, 86_400)
        for cell in attempt.puzzle.givens.indices where attempt.puzzle.givens[cell] == nil {
            result = try ProgressStore.reduceCanonicalSolo(snapshot: result.snapshot,
                command: .board(id: attempt.puzzle.id, expectedAttempt: id, action: .set(cell: cell, value: attempt.puzzle.solution[cell])),
                operationID: UUID(), trustedDate: nextDay, authorityScope: scope, confirmedEvents: events, weeklyBoards: map)
            events.formUnion(result.eventIDs)
        }
        XCTAssertTrue(result.session.completed)
        let solved = try JSONDecoder().decode(SaveData.self, from: result.snapshot)
        let score = try XCTUnwrap(solved.canonicalWeeklyLeagueScores?[week.monday.description])
        XCTAssertTrue(events.contains("weekly-league-score:\(score.identity)"))
        XCTAssertNil(solved.canonicalLeagueScores?[week.monday.description])
        progress = try ProgressStore.reduceCanonicalProgress(snapshot: result.snapshot, command: .refresh, operationID: UUID(),
            trustedDate: end, authorityScope: scope, confirmedEvents: events, weeklyBoards: map)
        events.formUnion(progress.events)
        let held = try JSONDecoder().decode(SaveData.self, from: progress.snapshot)
        XCTAssertEqual(held.tokens?.earned, 0)
        XCTAssertTrue(held.league?.needsVerifiedRank(today: week.next.monday) == true)
        // The old occurrence can be held for three weeks, never guessed from
        // a missing provider row. After retention only a genuine later
        // previous occurrence permits an explicitly unpaid no-contest close.
        let laterStart = monday.addingTimeInterval(35 * 86_400)
        let currentStart = monday.addingTimeInterval(42 * 86_400)
        let laterProof = WeeklyLeagueExpiredStanding(scope: scope, score: score,
            current: .init(boardID: "fixture-v4-1", start: currentStart, end: currentStart.addingTimeInterval(7 * 86_400)),
            laterPrevious: .init(boardID: "fixture-v4-1", start: laterStart, end: currentStart),
            observedAt: currentStart.addingTimeInterval(60))
        XCTAssertFalse(laterProof.validates(scope: scope, score: score, boardID: "fixture-v4-1", trustedDate: end.addingTimeInterval(21 * 86_400)))
        XCTAssertFalse(laterProof.validates(scope: scope, score: score, boardID: "wrong", trustedDate: laterProof.observedAt))
        let noContest = try ProgressStore.reduceCanonicalProgress(snapshot: progress.snapshot,
            command: .settleExpiredWeeklyLeague(laterProof), operationID: UUID(), trustedDate: laterProof.observedAt,
            authorityScope: scope, confirmedEvents: events, weeklyBoards: map)
        let expired = try JSONDecoder().decode(SaveData.self, from: noContest.snapshot)
        XCTAssertEqual(expired.tokens?.earned, 0)
        XCTAssertEqual(expired.canonicalWeeklyLeagueExpired?[week.monday.description], laterProof)
        XCTAssertNil(expired.canonicalWeeklyLeagueSettlements?[week.monday.description])
        XCTAssertFalse(expired.league?.hasJoined ?? true)
        XCTAssertEqual(expired.league?.weeklyEntry?.firstWeek, week)
        XCTAssertFalse(expired.league?.results.contains { $0.week == week } ?? true)
        let context = WeeklyLeagueStanding.context(week: week, league: .asteroid)
        let proof = WeeklyLeagueStanding(scope: scope, boardID: "fixture-v4-1", week: week, league: .asteroid,
            start: monday, end: end, observedAt: end, population: 2, entries: [
                .init(player: scope.gamePlayer, points: score.points, context: context, submittedAt: nextDay),
                .init(player: "tie", points: score.points, context: context, submittedAt: nextDay)
            ])
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: progress.snapshot,
            command: .settleVerifiedWeeklyLeague(proof), operationID: UUID(), trustedDate: end,
            authorityScope: other, confirmedEvents: events, weeklyBoards: map))
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: progress.snapshot,
            command: .settleVerifiedWeeklyLeague(proof), operationID: UUID(), trustedDate: end,
            authorityScope: scope, confirmedEvents: events, weeklyBoards: nil))
        let settled = try ProgressStore.reduceCanonicalProgress(snapshot: progress.snapshot,
            command: .settleVerifiedWeeklyLeague(proof), operationID: UUID(), trustedDate: end,
            authorityScope: scope, confirmedEvents: events, weeklyBoards: map)
        events.formUnion(settled.events)
        let after = try JSONDecoder().decode(SaveData.self, from: settled.snapshot)
        XCTAssertEqual(after.canonicalWeeklyLeagueSettlements?[week.monday.description]?.rank, 1)
        XCTAssertEqual(after.tokens?.earned, 40) // first promotion to Comet doubles its 20
        let nextLedger = try XCTUnwrap(after.league?.weeklyLedger)
        let retained = try XCTUnwrap(after.league?.weeklyEntry)
        XCTAssertEqual(retained.firstWeek, week)
        XCTAssertEqual(nextLedger.remaining(for: nextLedger.announced[0], entry: retained), 4)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: settled.snapshot,
            command: .settleVerifiedWeeklyLeague(proof), operationID: UUID(), trustedDate: end,
            authorityScope: scope, confirmedEvents: events, weeklyBoards: map))
    }

    @MainActor
    func testFreeAdmissionContinuousCompetitiveTimeAndNoSyntheticWeeklySettlement() throws {
        let calendar = try XCTUnwrap(CanonicalCalendar(timeZoneID: "Etc/UTC"))
        let day = DayKey(year: 2027, month: 1, day: 4)
        let date = calendar.boundary(of: day).addingTimeInterval(3600)
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = "Etc/UTC"
        initial.tokens = TokenBank(stored: 10, since: date)
        let bytes = try JSONEncoder().encode(initial)
        let refreshed = try ProgressStore.reduceCanonicalRefresh(snapshot: bytes, trustedDate: date)
        let prepared = try JSONDecoder().decode(SaveData.self, from: refreshed.snapshot)
        let attempt = try XCTUnwrap(prepared.league?.nextAttempt(today: day))
        XCTAssertEqual(prepared.league?.hasJoined, false)
        let id = UUID()
        var result = try ProgressStore.reduceCanonicalSolo(snapshot: refreshed.snapshot,
            command: .start(.league(attempt), seed: 0), operationID: id, trustedDate: date)
        XCTAssertEqual(result.photonCost, 0)
        XCTAssertTrue(result.eventIDs.contains("league-try:\(attempt.canonicalIdentity)"))
        let puzzle = result.session.puzzle
        let started = try JSONDecoder().decode(SaveData.self, from: result.snapshot)
        XCTAssertEqual(started.league?.day(day).triesUsed, 1)
        XCTAssertEqual(started.tokens?.stored, 10)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: result.snapshot,
            command: .start(.league(attempt), seed: 0), operationID: UUID(), trustedDate: date))
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: result.snapshot,
            command: .restart(id: puzzle.id, expectedAttempt: id), operationID: UUID(), trustedDate: date))
        // The board was disconnected for an hour. Server time, not active local time,
        // remains the lower bound for the score.
        let returned = date.addingTimeInterval(3600)
        let actions: [CanonicalBoardAction] = puzzle.kind == .maze
            ? [.mazeDraw(cells: MazePath.solution(in: puzzle))]
            : puzzle.givens.indices.filter { puzzle.givens[$0] == nil }.map { .set(cell: $0, value: puzzle.solution[$0]) }
        for action in actions {
            result = try ProgressStore.reduceCanonicalSolo(snapshot: result.snapshot,
                command: .board(id: puzzle.id, expectedAttempt: id, action: action),
                operationID: UUID(), trustedDate: returned, activeElapsed: 0)
            if result.session.completed { break }
        }
        XCTAssertTrue(result.session.completed)
        let solved = try JSONDecoder().decode(SaveData.self, from: result.snapshot)
        XCTAssertTrue(solved.league?.hasJoined == true)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(solved.league?.day(day).bestSeconds), 3600)
        XCTAssertEqual(solved.canonicalLeagueScores?.count, 1)
        let nextWeek = calendar.boundary(of: day.offset(by: 7))
        let settled = try ProgressStore.reduceCanonicalRefresh(snapshot: result.snapshot, trustedDate: nextWeek)
        XCTAssertTrue(settled.events.filter({ $0.hasPrefix("league-settlement:") }).isEmpty)
        let after = try JSONDecoder().decode(SaveData.self, from: settled.snapshot)
        XCTAssertEqual(after.league, solved.league)
        XCTAssertEqual(after.tokens?.leagueBonus, 0)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(after.tokens?.stored), try XCTUnwrap(solved.tokens?.stored))
        XCTAssertEqual(after.tokens?.earned, solved.tokens?.earned)
        XCTAssertEqual(after.tokens?.purchased, solved.tokens?.purchased)
        XCTAssertEqual(after.canonicalLeagueScores, solved.canonicalLeagueScores)
        XCTAssertTrue(after.league?.needsVerifiedRank(today: day.offset(by: 7)) == true)
        let repeated = try ProgressStore.reduceCanonicalRefresh(snapshot: settled.snapshot, trustedDate: nextWeek)
        let again = try JSONDecoder().decode(SaveData.self, from: repeated.snapshot)
        XCTAssertTrue(repeated.events.filter({ $0.hasPrefix("league-settlement:") }).isEmpty)
        XCTAssertEqual(after.tokens, again.tokens)
        XCTAssertEqual(after.league, again.league)
        // Long return beyond Game Center retention: solo still spends only its
        // available balance, while the exact held League stays closed and unpaid.
        let later = nextWeek.addingTimeInterval(40 * 86400)
        let solo = try ProgressStore.reduceCanonicalSolo(snapshot: repeated.snapshot,
            command: .start(.new(.sudoku, .beginner), seed: 9), operationID: UUID(), trustedDate: later)
        let independent = try JSONDecoder().decode(SaveData.self, from: solo.snapshot)
        XCTAssertEqual(solo.photonCost, 1)
        XCTAssertEqual(independent.league, after.league)
        XCTAssertEqual(independent.tokens?.leagueBonus, 0)
        XCTAssertEqual(independent.tokens?.earned, after.tokens?.earned)
        XCTAssertNil(independent.league?.nextAttempt(today: calendar.day(at: later)))
        XCTAssertTrue(solo.eventIDs.filter { $0.hasPrefix("league-settlement:") }.isEmpty)
        let projected = ProgressStore.canonicalProjection()
        let scope = CanonicalScope(cloudUser: "test", gamePlayer: "test", environment: .internalTest)
        try projected.showCanonical(.init(state: CanonicalState(scope: scope, snapshot: solo.snapshot), versionToken: "1"))
        XCTAssertTrue(projected.walletReady)
        XCTAssertTrue(projected.leagueRankPending)
    }

    @MainActor
    func testLateJoinScoreIncludesEveryMissedDayAndAcknowledgedBasis() throws {
        let calendar = try XCTUnwrap(CanonicalCalendar(timeZoneID: "Etc/UTC"))
        let day = DayKey(year: 2027, month: 1, day: 10) // Sunday
        let date = calendar.boundary(of: day).addingTimeInterval(3600)
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = "Etc/UTC"
        let refreshed = try ProgressStore.reduceCanonicalRefresh(snapshot: JSONEncoder().encode(initial), trustedDate: date)
        let prepared = try JSONDecoder().decode(SaveData.self, from: refreshed.snapshot)
        let attempt = try XCTUnwrap(prepared.league?.nextAttempt(today: day))
        let id = UUID()
        var result = try ProgressStore.reduceCanonicalSolo(snapshot: refreshed.snapshot, command: .start(.league(attempt), seed: 0),
            operationID: id, trustedDate: date)
        let puzzle = result.session.puzzle
        let actions: [CanonicalBoardAction] = puzzle.kind == .maze
            ? [.mazeDraw(cells: MazePath.solution(in: puzzle))]
            : puzzle.givens.indices.filter { puzzle.givens[$0] == nil }.map { .set(cell: $0, value: puzzle.solution[$0]) }
        for action in actions {
            result = try ProgressStore.reduceCanonicalSolo(snapshot: result.snapshot,
                command: .board(id: puzzle.id, expectedAttempt: id, action: action),
                operationID: UUID(), trustedDate: date.addingTimeInterval(30))
            if result.session.completed { break }
        }
        XCTAssertTrue(result.session.completed)
        let solved = try JSONDecoder().decode(SaveData.self, from: result.snapshot)
        let week = LeagueWeek(containing: day)
        let statement = try XCTUnwrap(solved.canonicalLeagueScores?[week.monday.description])
        XCTAssertEqual(statement.basis, CanonicalLeagueScore.fullWeekBasis)
        XCTAssertEqual(statement.seconds, Int(6 * LeagueRules.dayCapSeconds) + 30)
        XCTAssertTrue(result.eventIDs.contains("league-score:\(statement.identity)"))
    }

    @MainActor
    func testExpiredLeagueBoardNotReopenedByOldDeviceClock() throws {
        let calendar = try XCTUnwrap(CanonicalCalendar(timeZoneID: "Etc/UTC"))
        let day = DayKey(year: 2027, month: 1, day: 4)
        let date = calendar.boundary(of: day)
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = "Etc/UTC"
        let prepared = try ProgressStore.reduceCanonicalRefresh(snapshot: JSONEncoder().encode(initial), trustedDate: date)
        let state = try JSONDecoder().decode(SaveData.self, from: prepared.snapshot)
        let attempt = try XCTUnwrap(state.league?.nextAttempt(today: day))
        let id = UUID()
        let started = try ProgressStore.reduceCanonicalSolo(snapshot: prepared.snapshot,
            command: .start(.league(attempt), seed: 0), operationID: id, trustedDate: date)
        let midnight = calendar.boundary(of: day.offset(by: 1))
        let refreshed = try ProgressStore.reduceCanonicalRefresh(snapshot: started.snapshot, trustedDate: midnight)
        let snapshot = try JSONDecoder().decode(SaveData.self, from: refreshed.snapshot)
        XCTAssertNil(snapshot.inProgress[started.session.puzzle.id])
        XCTAssertNil(snapshot.canonicalAttemptIDs?[started.session.puzzle.id])
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: refreshed.snapshot,
            command: .start(.league(attempt), seed: 0), operationID: UUID(), trustedDate: date))
    }

    @MainActor
    func testDailyAdmissionUsesPinnedCalendarAndRealDailyIdentity() throws {
        let calendar = try XCTUnwrap(CanonicalCalendar(timeZoneID: "Etc/UTC"))
        let day = DayKey(year: 2027, month: 1, day: 4)
        let date = calendar.boundary(of: day)
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = "Etc/UTC"
        let kind = try XCTUnwrap(DailyChallenge.kinds(on: day, tier: .beginner, player: 42).first)
        let id = UUID()
        let result = try ProgressStore.reduceCanonicalSolo(snapshot: JSONEncoder().encode(initial),
            command: .start(.daily(kind, day, tier: .beginner), seed: 99), operationID: id, trustedDate: date)
        XCTAssertEqual(result.session.dailyDay, day)
        XCTAssertEqual(result.session.puzzle, DailyChallenge.puzzle(for: kind, day: day, tier: .beginner))
        XCTAssertEqual(result.photonCost, 1)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalSolo(snapshot: result.snapshot,
            command: .start(.daily(kind, day.offset(by: 1), tier: .beginner), seed: 99), operationID: UUID(), trustedDate: date))
    }
    @MainActor
    func testGlobalLeagueMidnightIsIndependentOfPinnedDailyTimezone() throws {
        let local = try XCTUnwrap(CanonicalCalendar(timeZoneID: "Asia/Kolkata"))
        let monday = DayKey(year: 2027, month: 1, day: 4)
        let now = local.boundary(of: monday).addingTimeInterval(60)
        let utc = CanonicalCalendar.globalLeague
        let sunday = monday.offset(by: -1)
        XCTAssertEqual(local.day(at: now), monday)
        XCTAssertEqual(utc.day(at: now), sunday)
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = local.timeZoneID
        let refreshed = try ProgressStore.reduceCanonicalRefresh(snapshot: JSONEncoder().encode(initial), trustedDate: now)
        let state = try JSONDecoder().decode(SaveData.self, from: refreshed.snapshot)
        XCTAssertEqual(state.canonicalLeagueCalendarVersion, CanonicalCalendar.leagueCalendarVersion)
        XCTAssertEqual(state.league?.week, LeagueWeek(containing: sunday))
        let attempt = try XCTUnwrap(state.league?.nextAttempt(today: sunday))
        let started = try ProgressStore.reduceCanonicalSolo(snapshot: refreshed.snapshot,
            command: .start(.league(attempt), seed: 0), operationID: UUID(), trustedDate: now)
        XCTAssertEqual(started.session.leagueAttempt?.day, sunday)
        let dailyKind = try XCTUnwrap(DailyChallenge.kinds(on: monday, tier: .beginner, player: 42).first)
        let daily = try ProgressStore.reduceCanonicalSolo(snapshot: refreshed.snapshot,
            command: .start(.daily(dailyKind, monday, tier: .beginner), seed: 0), operationID: UUID(), trustedDate: now)
        XCTAssertEqual(daily.session.dailyDay, monday)
        let boundary = utc.boundary(of: monday)
        let advanced = try ProgressStore.reduceCanonicalRefresh(snapshot: started.snapshot, trustedDate: boundary)
        let after = try JSONDecoder().decode(SaveData.self, from: advanced.snapshot)
        XCTAssertNil(after.inProgress[started.session.puzzle.id])
        XCTAssertEqual(after.league?.week, LeagueWeek(containing: monday))
    }

    @MainActor
    func testRefusesToReinterpretRetainedLocalLeagueWeekWithoutCalendarProvenance() throws {
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = "Asia/Kolkata"
        var league = LeagueState()
        let day = DayKey(year: 2027, month: 1, day: 4)
        league.join(today: day)
        initial.league = league
        let now = CanonicalCalendar.globalLeague.boundary(of: day)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalRefresh(snapshot: JSONEncoder().encode(initial), trustedDate: now))
    }

}
