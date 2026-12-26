import Foundation
import PuzzleCore
import XCTest
@testable import PuzzleUniverse

final class CanonicalSoloAuthorityTests: XCTestCase {
    private let scope = CanonicalScope(cloudUser: "icloud-test", gamePlayer: "game-test", environment: .internalTest)
    private let date = DayKey(year: 2027, month: 1, day: 4).date()

    private func initialState() throws -> CanonicalState {
        var save = SaveData()
        save.playerSeed = 42
        save.tokens = TokenBank(stored: 10, since: date)
        return try CanonicalState(scope: scope, snapshot: JSONEncoder().encode(save))
    }

    @MainActor
    func testLostStartAcknowledgementKeepsOldBoardAndRecoversExactlyOnce() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let journal = FileCanonicalJournal(file: dir.appendingPathComponent("journal"))
        let storage = SoloTestCAS(try initialState())
        let controller = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: storage,
                                                journal: journal, trustedDate: { [date] in date })
        await controller.connect()
        XCTAssertTrue(controller.mayMutate)
        let before = controller.confirmed
        await storage.loseNextAcknowledgement()
        do {
            try await controller.start(.new(.sudoku, .beginner))
            XCTFail("The simulated network did not acknowledge this start")
        } catch {}
        XCTAssertEqual(controller.phase, .blocked)
        XCTAssertEqual(controller.confirmed, before)
        XCTAssertNil(controller.admittedSession)
        let pending = try await journal.read()
        XCTAssertNotNil(pending)

        await controller.connect()
        XCTAssertTrue(controller.mayMutate)
        let after = try XCTUnwrap(controller.confirmed)
        let save = try JSONDecoder().decode(SaveData.self, from: after.state.snapshot)
        XCTAssertEqual(save.tokens?.stored, 9)
        XCTAssertEqual(save.inProgress.count, 1)
        XCTAssertEqual(after.state.receipts.count, 1)
        let cleared = try await journal.read()
        XCTAssertNil(cleared)
        let id = try XCTUnwrap(save.inProgress.keys.first)
        controller.resume(id: id)
        XCTAssertEqual(controller.admittedSession, save.inProgress[id])
    }

    @MainActor
    func testMazeGestureEvidenceIsAttemptScopedOneUseAndMonotonic() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let journal = FileCanonicalJournal(file: dir.appendingPathComponent("maze-journal"))
        let storage = SoloTestCAS(try initialState())
        let controller = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: storage,
                                                journal: journal, trustedDate: { [date] in date })
        await controller.connect()
        try await controller.start(.new(.maze, .beginner))
        let puzzle = try XCTUnwrap(controller.admittedSession?.puzzle)
        let complete = CanonicalBoardAction.mazeDraw(cells: MazePath.solution(in: puzzle))
        let before = controller.confirmed
        let cancelled = UUID()
        XCTAssertTrue(controller.beginMazeGesture(cancelled))
        controller.cancelMazeGesture(cancelled)
        do { try await controller.play(complete, mazeToken: cancelled); XCTFail("cancelled gesture committed") } catch {}
        XCTAssertEqual(controller.confirmed, before)
        let stale = UUID()
        XCTAssertTrue(controller.beginMazeGesture(stale))
        try await controller.restart()
        XCTAssertEqual(controller.admittedSession?.puzzle.id, puzzle.id)
        let restarted = controller.confirmed
        do { try await controller.play(complete, mazeToken: stale); XCTFail("stale gesture committed") } catch {}
        XCTAssertEqual(controller.confirmed, restarted)
        let valid = UUID()
        XCTAssertTrue(controller.beginMazeGesture(valid))
        try await Task.sleep(for: .milliseconds(25))
        try await controller.play(complete, mazeToken: valid)
        let solved = try XCTUnwrap(controller.admittedSession)
        XCTAssertTrue(solved.completed)
        XCTAssertGreaterThanOrEqual(solved.elapsed, 0.02)
        XCTAssertLessThanOrEqual(solved.elapsed, 15)
        let after = controller.confirmed
        do { try await controller.play(complete, mazeToken: valid); XCTFail("replayed gesture committed") } catch {}
        XCTAssertEqual(controller.confirmed, after)
    }

    @MainActor
    func testMazeAccessibleSingleEdgeStartsClockWithoutViewDuration() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let controller = CanonicalSoloAuthority(scope: scope, deviceID: UUID(),
            storage: SoloTestCAS(try initialState()), journal: FileCanonicalJournal(file: dir.appendingPathComponent("maze-accessible")),
            trustedDate: { [date] in date })
        await controller.connect()
        try await controller.start(.new(.maze, .beginner))
        let puzzle = try XCTUnwrap(controller.admittedSession?.puzzle)
        let route = MazePath.solution(in: puzzle)
        // Same synchronous evidence reservation/one-direction command as a
        // VoiceOver or hardware keyboard action, without a touch or view duration.
        let token = UUID()
        XCTAssertTrue(controller.beginMazeGesture(token))
        try await controller.play(.mazeDraw(cells: Array(route.prefix(2))), mazeToken: token)
        let partial = try XCTUnwrap(controller.admittedSession)
        XCTAssertEqual(partial.mazeEdges.count, 1)
        XCTAssertTrue(ClockStart.isRunning(partial))
        XCTAssertGreaterThan(partial.elapsed, 0)
        let next = UUID()
        XCTAssertTrue(controller.beginMazeGesture(next))
        try await controller.play(.mazeDraw(cells: Array(route.dropFirst())), mazeToken: next)
        XCTAssertTrue(controller.admittedSession?.completed == true)
    }

    @MainActor
    func testMazeRunningStrokeDefersCheckpointOnlyWithCurrentEvidence() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let controller = CanonicalSoloAuthority(scope: scope, deviceID: UUID(),
            storage: SoloTestCAS(try initialState()), journal: FileCanonicalJournal(file: dir.appendingPathComponent("maze-checkpoint")),
            trustedDate: { [date] in date })
        await controller.connect()
        try await controller.start(.new(.maze, .beginner))
        let puzzle = try XCTUnwrap(controller.admittedSession?.puzzle)
        let route = MazePath.solution(in: puzzle)
        let first = UUID()
        XCTAssertTrue(controller.beginMazeGesture(first))
        try await controller.play(.mazeDraw(cells: Array(route.prefix(2))), mazeToken: first)
        let token = UUID()
        XCTAssertTrue(controller.beginMazeGesture(token))
        let before = controller.confirmed
        XCTAssertEqual(controller.mazeCheckpointDisposition(token), .deferWhileDrawing)
        XCTAssertEqual(controller.confirmed, before, "deferring is not a save")
        XCTAssertEqual(controller.mazeCheckpointDisposition(UUID()), .cancelStroke)
        XCTAssertTrue(CanonicalSoloAuthority.mazeCheckpointMayWait(elapsed: 5))
        XCTAssertTrue(CanonicalSoloAuthority.mazeCheckpointMayWait(elapsed: 11.999))
        for overBudget in [12.0, 15.0, 20.0, -1.0, .infinity, .nan] {
            XCTAssertFalse(CanonicalSoloAuthority.mazeCheckpointMayWait(elapsed: overBudget))
        }
        controller.cancelMazeGesture(token)
        XCTAssertEqual(controller.mazeCheckpointDisposition(token), .cancelStroke)
        try await Task.sleep(for: .milliseconds(25))
        try await controller.checkpoint(pausing: false)
        let checkpointed = controller.confirmed
        XCTAssertNotEqual(checkpointed, before)
        XCTAssertEqual(controller.admittedSession?.mazeEdges.count, 1)
        do {
            try await controller.play(.mazeDraw(cells: Array(route.dropFirst())), mazeToken: token)
            XCTFail("expired/cancelled stroke committed after checkpoint")
        } catch {}
        XCTAssertEqual(controller.confirmed, checkpointed)
        let next = UUID()
        XCTAssertTrue(controller.beginMazeGesture(next))
        try await controller.play(.mazeDraw(cells: Array(route.dropFirst())), mazeToken: next)
        XCTAssertTrue(controller.admittedSession?.completed == true)
    }

    @MainActor
    func testVerifiedLeagueSettlementLostAckRecoversOnceAndRetainsProof() async throws {
        let calendar = CanonicalCalendar.globalLeague
        let monday = DayKey(year: 2027, month: 1, day: 4)
        let week = LeagueWeek(containing: monday)
        let observed = calendar.boundary(of: week.next.monday).addingTimeInterval(5)
        let playedAt = calendar.boundary(of: monday).addingTimeInterval(30)
        var league = LeagueState()
        league.join(today: monday)
        let attempt = try XCTUnwrap(league.startAttempt(today: monday))
        league.markOpened(attempt, at: 1000)
        XCTAssertTrue(league.recordSolve(attempt, at: 1030, played: 30, aided: false, today: monday))
        let score = CanonicalLeagueScore(week: week, league: league.league, version: league.rulesVersion,
            seconds: Int(league.weekSeconds(week, from: 0).rounded()))
        let map = try XCTUnwrap(CanonicalLeagueBoardMap(boards: ["2:1": "test-asteroid"]))
        let plan = try XCTUnwrap(CanonicalLeaguePublication(score: score, scope: scope, calendar: calendar, map: map))
        let provider = CanonicalLeagueProviderEntry(player: scope.gamePlayer, seconds: score.seconds,
            context: plan.context, date: playedAt, rank: 1, participants: 17)
        let neighbor = CanonicalLeagueNeighbor(rank: 2, seconds: score.seconds + 1, context: plan.context, date: playedAt)
        let proof = try plan.closedEvidence(provider, observed: plan.occurrence, neighbors: [neighbor], at: observed)
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = "Etc/UTC"
        initial.canonicalLeagueCalendarVersion = CanonicalCalendar.leagueCalendarVersion
        initial.canonicalConfirmedAt = playedAt
        initial.league = league
        initial.tokens = TokenBank(stored: 10, since: playedAt, leagueBonus: 10)
        initial.canonicalLeagueScores = [week.monday.description: score]
        let bytes = try JSONEncoder().encode(initial)

        let device = UUID()
        let opened = try CanonicalState(scope: scope, snapshot: bytes).acquire(deviceID: device, expectedRevision: 0)
        let writer = try XCTUnwrap(opened.writer)
        let scoreIntent = CanonicalIntent(scope: scope, id: UUID(), parentRevision: opened.revision,
            writer: writer, fingerprint: Data(repeating: 1, count: 32), eventIDs: ["league-score:\(score.identity)"])
        let prior = try opened.applying(scoreIntent, snapshot: bytes)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: bytes,
            command: .settleVerifiedLeague(proof), operationID: UUID(), trustedDate: observed,
            authorityScope: scope, confirmedEvents: [], leagueBoards: map))
        let operation = UUID()
        let reduction = try ProgressStore.reduceCanonicalProgress(snapshot: bytes,
            command: .settleVerifiedLeague(proof), operationID: operation, trustedDate: observed,
            authorityScope: scope, confirmedEvents: prior.eventIDs, leagueBoards: map)
        let settlement = "league-settlement:\(week.monday.description)"
        XCTAssertTrue(reduction.events.contains(settlement))
        let unsigned = CanonicalIntent(scope: scope, id: operation, parentRevision: prior.revision,
            writer: writer, fingerprint: Data(), eventIDs: reduction.events)
        let input = CanonicalPending(intent: unsigned, proposedSnapshot: reduction.snapshot)
        let intent = CanonicalIntent(scope: scope, id: operation, parentRevision: prior.revision,
            writer: writer, fingerprint: CloudKitCanonicalStorage.digest(try input.fingerprintInput()), eventIDs: reduction.events)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = FileCanonicalJournal(file: directory.appendingPathComponent("settlement"))
        let storage = SoloTestCAS(prior)
        let committer = CanonicalCommitter(scope: scope, storage: storage, journal: journal,
                                            digest: CloudKitCanonicalStorage.digest)
        await storage.loseNextAcknowledgement()
        do {
            _ = try await committer.commit(.init(intent: intent, proposedSnapshot: reduction.snapshot))
            XCTFail("No acknowledgement")
        } catch { XCTAssertEqual(error as? CanonicalSyncError, .ambiguousCommit) }
        let pending = try await journal.read()
        XCTAssertNotNil(pending)
        let recovered = try await committer.recover()
        let after = try XCTUnwrap(recovered)
        let saved = try JSONDecoder().decode(SaveData.self, from: after.state.snapshot)
        XCTAssertEqual(saved.league?.league, .comet)
        XCTAssertEqual(saved.league?.leagueBonus, 20)
        XCTAssertEqual(saved.tokens?.earned, 40)
        XCTAssertEqual(saved.canonicalLeagueSettlementProofs?[week.monday.description], proof)
        XCTAssertTrue(after.state.eventIDs.contains(settlement))
        let cleared = try await journal.read()
        XCTAssertNil(cleared)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: after.state.snapshot,
            command: .settleVerifiedLeague(proof), operationID: UUID(), trustedDate: observed,
            authorityScope: scope, confirmedEvents: after.state.eventIDs, leagueBoards: map))
    }

    @MainActor
    func testExpiredLeagueNoContestIsAtomicLeavesNoRankOrRewardAndResumesCurrentCompetition() async throws {
        let calendar = CanonicalCalendar.globalLeague
        let day = DayKey(year: 2027, month: 1, day: 4)
        let week = LeagueWeek(containing: day)
        let playedAt = calendar.boundary(of: day).addingTimeInterval(30)
        var league = LeagueState()
        league.join(today: day)
        let attempt = try XCTUnwrap(league.startAttempt(today: day))
        league.markOpened(attempt, at: 1000)
        XCTAssertTrue(league.recordSolve(attempt, at: 1030, played: 30, aided: false, today: day))
        let score = CanonicalLeagueScore(week: week, league: league.league, version: league.rulesVersion,
            seconds: Int(league.weekSeconds(week, from: 0).rounded()))
        let map = try XCTUnwrap(CanonicalLeagueBoardMap(boards: ["2:1": "test-asteroid"]))
        let plan = try XCTUnwrap(CanonicalLeaguePublication(score: score, scope: scope, calendar: calendar, map: map))
        let observed = plan.noContestEligibleAt.addingTimeInterval(1)
        let currentWeek = LeagueWeek(containing: calendar.day(at: observed))
        let current = CanonicalLeagueOccurrence(boardID: plan.occurrence.boardID,
            start: calendar.boundary(of: currentWeek.monday), end: calendar.boundary(of: currentWeek.next.monday))
        let previous = CanonicalLeagueOccurrence(boardID: plan.occurrence.boardID,
            start: calendar.boundary(of: currentWeek.monday.offset(by: -7)), end: current.start)
        let proof = try plan.expiredEvidence(current: current, laterPrevious: previous, at: observed)
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = "Etc/UTC"
        initial.canonicalLeagueCalendarVersion = CanonicalCalendar.leagueCalendarVersion
        initial.canonicalConfirmedAt = playedAt
        initial.league = league
        initial.tokens = TokenBank(stored: 15, since: playedAt, earned: 4, leagueBonus: 10)
        initial.canonicalLeagueScores = [week.monday.description: score]
        let bytes = try JSONEncoder().encode(initial)
        let device = UUID()
        let opened = try CanonicalState(scope: scope, snapshot: bytes).acquire(deviceID: device, expectedRevision: 0)
        let writer = try XCTUnwrap(opened.writer)
        let statement = CanonicalIntent(scope: scope, id: UUID(), parentRevision: opened.revision,
            writer: writer, fingerprint: Data(repeating: 1, count: 32), eventIDs: ["league-score:\(score.identity)"])
        let prior = try opened.applying(statement, snapshot: bytes)

        let threeWeeks = plan.occurrence.end.addingTimeInterval(21 * 86400)
        let held = try ProgressStore.reduceCanonicalRefresh(snapshot: bytes, trustedDate: threeWeeks)
        let heldSave = try JSONDecoder().decode(SaveData.self, from: held.snapshot)
        XCTAssertEqual(heldSave.league?.week, week)
        XCTAssertEqual(heldSave.tokens?.earned, 4)
        XCTAssertTrue(held.events.filter { $0.hasPrefix("league-settlement:") }.isEmpty)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: bytes, command: .settleExpiredLeague(proof),
            operationID: UUID(), trustedDate: threeWeeks, authorityScope: scope, confirmedEvents: prior.eventIDs, leagueBoards: map))
        // No successful provider proof: an ordinary refresh after retention still holds.
        let outage = try ProgressStore.reduceCanonicalRefresh(snapshot: bytes, trustedDate: observed)
        XCTAssertEqual(try JSONDecoder().decode(SaveData.self, from: outage.snapshot).league?.week, week)
        let operation = UUID()
        let reduction = try ProgressStore.reduceCanonicalProgress(snapshot: bytes, command: .settleExpiredLeague(proof),
            operationID: operation, trustedDate: observed, authorityScope: scope, confirmedEvents: prior.eventIDs, leagueBoards: map)
        XCTAssertTrue(reduction.events.contains("league-no-contest:\(week.monday.description)"))
        let unsigned = CanonicalIntent(scope: scope, id: operation, parentRevision: prior.revision,
            writer: writer, fingerprint: Data(), eventIDs: reduction.events)
        let input = CanonicalPending(intent: unsigned, proposedSnapshot: reduction.snapshot)
        let intent = CanonicalIntent(scope: scope, id: operation, parentRevision: prior.revision,
            writer: writer, fingerprint: CloudKitCanonicalStorage.digest(try input.fingerprintInput()), eventIDs: reduction.events)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = SoloTestCAS(prior)
        let committer = CanonicalCommitter(scope: scope, storage: storage,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("no-contest")), digest: CloudKitCanonicalStorage.digest)
        await storage.loseNextAcknowledgement()
        do {
            _ = try await committer.commit(.init(intent: intent, proposedSnapshot: reduction.snapshot))
            XCTFail("Expected lost acknowledgement")
        } catch {}
        let recovered = try await committer.recover()
        let after = try XCTUnwrap(recovered)
        let saved = try JSONDecoder().decode(SaveData.self, from: after.state.snapshot)
        XCTAssertEqual(saved.tokens?.earned, 4)
        XCTAssertEqual(saved.tokens?.leagueBonus, 0)
        XCTAssertEqual(saved.tokens?.stored, try JSONDecoder().decode(SaveData.self, from: outage.snapshot).tokens?.stored)
        XCTAssertEqual(saved.canonicalLeagueScores?[week.monday.description], score)
        XCTAssertEqual(saved.canonicalLeagueExpiredProofs?[week.monday.description], proof)
        XCTAssertNil(saved.canonicalLeagueSettlementProofs?[week.monday.description])
        XCTAssertFalse(saved.league?.results.contains { $0.week == week } ?? true)
        XCTAssertEqual(saved.league?.results.first?.week, week.next)
        XCTAssertEqual(saved.league?.results.first?.photonReward, 0)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: after.state.snapshot, command: .settleExpiredLeague(proof),
            operationID: UUID(), trustedDate: observed, authorityScope: scope, confirmedEvents: after.state.eventIDs, leagueBoards: map))
        let next = try XCTUnwrap(saved.league?.nextAttempt(today: calendar.day(at: observed)))
        let newAttempt = try ProgressStore.reduceCanonicalSolo(snapshot: after.state.snapshot,
            command: .start(.league(next), seed: 0), operationID: UUID(), trustedDate: observed)
        XCTAssertEqual(newAttempt.photonCost, 0)
    }

    @MainActor
    func testWatchRouteAcknowledgedOnlyLostReplyRecoveryAndNoWalletOrLeagueMutation() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let journal = FileCanonicalJournal(file: dir.appendingPathComponent("watch"))
        let storage = SoloTestCAS(try initialState())
        let authority = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: storage,
            journal: journal, trustedDate: { [date] in date })
        await authority.connect()
        let client = UUID()
        do {
            _ = try await authority.watchHello(client: client, link: { false })
            XCTFail("Disconnected Watch must not get a lease")
        } catch {}
        let hello = try await authority.watchHello(client: client, link: { true })
        guard case let .confirmed(_, token, nil, initial) = hello else { return XCTFail("Missing confirmed lease") }
        let begin = CanonicalWatchOperation(id: UUID(), expectedRevision: initial.revision,
            expectedAttempt: nil, action: .begin(.latin, replace: false))
        let started = try await authority.watchOperation(client: client, token: token, command: begin, link: { true })
        guard case let .confirmed(_, _, _, first) = started else { return XCTFail("Missing board") }
        let board = try XCTUnwrap(first.board)
        let cell = try XCTUnwrap(board.entries.indices.first(where: { !board.given.contains($0) }))
        let repeated = try await authority.watchOperation(client: client, token: token, command: begin, link: { true })
        XCTAssertEqual(repeated, started)
        let move = CanonicalWatchOperation(id: UUID(), expectedRevision: first.revision,
            expectedAttempt: board.attempt, action: .tap(cell))
        await storage.loseNextAcknowledgement()
        do {
            _ = try await authority.watchOperation(client: client, token: token, command: move, link: { true })
            XCTFail("No acknowledged move")
        } catch {}
        XCTAssertEqual(authority.phase, .blocked)
        let old = try JSONDecoder().decode(SaveData.self, from: XCTUnwrap(authority.confirmed).state.snapshot)
        XCTAssertEqual(old.canonicalTinyPractice?.revision, 1)
        let newClient = UUID()
        let recovered = try await authority.watchHello(client: newClient, link: { true })
        guard case let .confirmed(_, _, nil, projection) = recovered else { return XCTFail("Missing recovered board") }
        XCTAssertEqual(projection.revision, 2)
        XCTAssertEqual(projection.board?.entries[cell], 1)
        let saved = try JSONDecoder().decode(SaveData.self, from: XCTUnwrap(authority.confirmed).state.snapshot)
        XCTAssertEqual(saved.tokens, old.tokens)
        XCTAssertEqual(saved.league, old.league)
        XCTAssertEqual(saved.stats, old.stats)
        XCTAssertEqual(saved.canonicalTinyPractice?.board?.session.history.count, 1)
        let cleared = try await journal.read()
        XCTAssertNil(cleared)
        do {
            _ = try await authority.watchOperation(client: client, token: token, command: move, link: { true })
            XCTFail("Old connection capability must be refused")
        } catch {}
    }

    @MainActor
    func testWatchReacquiresReleasedPhoneWriterOnlyWhileLive() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = SoloTestCAS(try initialState())
        let authority = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: storage,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("watch-handoff")), trustedDate: { [date] in date })
        await authority.connect()
        let client = UUID()
        let hello = try await authority.watchHello(client: client, link: { true })
        guard case let .confirmed(_, oldToken, nil, _) = hello else { return XCTFail("Missing old lease") }

        await authority.gracefulRelease()
        XCTAssertEqual(authority.phase, .disconnected)
        let released = try XCTUnwrap(authority.confirmed)
        XCTAssertNil(released.state.writer)

        // Expire the assertion after admission but before reacquiring the writer.
        var linkChecks = 0
        do {
            _ = try await authority.watchHello(client: client, link: {
                linkChecks += 1
                return linkChecks <= 2
            })
            XCTFail("Expired request must not reacquire the writer")
        } catch {}
        let afterExpiry = try await storage.load()
        XCTAssertEqual(afterExpiry, released)

        let newClient = UUID()
        let fresh = try await authority.watchHello(client: newClient, link: { true })
        guard case let .confirmed(_, token, nil, practice) = fresh else { return XCTFail("Missing new lease") }
        XCTAssertNotEqual(token, oldToken)
        let action = CanonicalWatchOperation(id: UUID(), expectedRevision: practice.revision,
            expectedAttempt: nil, action: .begin(.latin, replace: false))
        do {
            _ = try await authority.watchOperation(client: client, token: oldToken, command: action, link: { true })
            XCTFail("Released writer's token must not work")
        } catch {}
        _ = try await authority.watchOperation(client: newClient, token: token, command: action, link: { true })
        let saved = try JSONDecoder().decode(SaveData.self, from: XCTUnwrap(authority.confirmed).state.snapshot)
        XCTAssertEqual(saved.tokens?.stored, 10)
        XCTAssertNotNil(saved.canonicalTinyPractice?.board)
    }

    @MainActor
    func testMockPurchaseLostAckAndRepeatRefillPreserveLedger() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = SoloTestCAS(try initialState())
        let authority = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: storage,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("commerce")), trustedDate: { [date] in date }, allowMockCommerce: true)
        let store = ProgressStore.canonicalProjection()
        await authority.connect()
        try store.showCanonical(try XCTUnwrap(authority.confirmed))
        let id = UUID()
        await storage.loseNextAcknowledgement()
        let pending = await authority.perform(.mockPurchase(.glimmer, receipt: id), in: store)
        XCTAssertFalse(pending)
        XCTAssertEqual(store.tokensNow.reserve, 0)
        await authority.reconnect(in: store)
        XCTAssertEqual(store.tokensNow.reserve, 50)
        let duplicate = await authority.perform(.mockPurchase(.glimmer, receipt: id), in: store)
        XCTAssertFalse(duplicate)
        XCTAssertEqual(store.tokensNow.reserve, 50)
        try await authority.start(.new(.sudoku, .beginner))
        try store.showCanonical(try XCTUnwrap(authority.confirmed))
        XCTAssertEqual(store.tokensNow.stored, 9)
        let refilled = await authority.perform(.refillVault, in: store)
        XCTAssertTrue(refilled)
        XCTAssertEqual(store.tokensNow.stored, 10)
        XCTAssertEqual(store.tokensNow.reserve, 49)
        let repeated = await authority.perform(.refillVault, in: store)
        XCTAssertFalse(repeated)
        XCTAssertEqual(store.tokensNow.reserve, 49)
    }

    @MainActor
    func testMockEntitlementAdmissionAndProductionIsolation() throws {
        let initial = try initialState().snapshot
        let id = UUID()
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: initial,
            command: .mockPurchase(.annual, receipt: id), operationID: UUID(), trustedDate: date))
        let bought = try ProgressStore.reduceCanonicalProgress(snapshot: initial,
            command: .mockPurchase(.annual, receipt: id), operationID: UUID(), trustedDate: date, mockScope: scope)
        let decoded = try JSONDecoder().decode(SaveData.self, from: bought.snapshot)
        XCTAssertEqual(decoded.tokens?.plan, .infinity)
        XCTAssertTrue(decoded.canonicalMockCommerce?.hasEternity == true)
        XCTAssertTrue(decoded.dailyPrecleared?.values.contains(where: { !$0.isEmpty }) == true)
        let denied = CanonicalScope(cloudUser: "icloud-test", gamePlayer: "other", environment: .internalTest)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: bought.snapshot,
            command: .refresh, operationID: UUID(), trustedDate: date, mockScope: denied))
        let attempt = try ProgressStore.reduceCanonicalSolo(snapshot: bought.snapshot,
            command: .start(.new(.sudoku, .beginner), seed: 42), operationID: UUID(), trustedDate: date, mockScope: scope)
        XCTAssertEqual(attempt.photonCost, 0)
        let refunded = try ProgressStore.reduceCanonicalProgress(snapshot: attempt.snapshot,
            command: .mockRefundAnnual, operationID: UUID(), trustedDate: date, mockScope: scope)
        let after = try JSONDecoder().decode(SaveData.self, from: refunded.snapshot)
        XCTAssertEqual(after.tokens?.plan, .standard)
        XCTAssertFalse(after.canonicalMockCommerce?.hasEternity ?? true)
        XCTAssertThrowsError(try ProgressStore.reduceCanonicalProgress(snapshot: refunded.snapshot,
            command: .mockPurchase(.annual, receipt: id), operationID: UUID(), trustedDate: date, mockScope: scope))
    }

    @MainActor
    func testActualGameModelAdmissionMoveRestartAndSolve() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cloud = SoloTestCAS(try initialState())
        let authority = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: cloud,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("model")), trustedDate: { [date] in date })
        await authority.connect()
        let store = ProgressStore.canonicalProjection()
        try store.showCanonical(try XCTUnwrap(authority.confirmed))
        let model = GameModel(route: .new(.sudoku, .beginner), store: store, authority: authority)
        await model.load()
        defer { model.stop() }
        XCTAssertEqual(store.tokensNow.stored, 9)
        let before = try XCTUnwrap(model.session)
        let cell = try XCTUnwrap(before.puzzle.givens.firstIndex(where: { $0 == nil }))
        model.tap(cell)
        model.enter(before.puzzle.solution[cell])
        XCTAssertTrue(model.onlinePending)
        XCTAssertNil(model.session?.entries[cell]) // no optimistic board publication
        for _ in 0..<1000 where model.onlinePending { await Task.yield() }
        XCTAssertFalse(model.onlinePending)
        XCTAssertEqual(model.session?.entries[cell], before.puzzle.solution[cell])
        model.restartCanonical()
        XCTAssertTrue(model.onlinePending)
        for _ in 0..<1000 where model.onlinePending { await Task.yield() }
        XCTAssertFalse(model.onlinePending)
        XCTAssertEqual(store.tokensNow.stored, 8)
        XCTAssertNil(model.session?.entries[cell])
        let puzzle = try XCTUnwrap(model.session?.puzzle)
        for cell in puzzle.givens.indices where puzzle.givens[cell] == nil {
            model.tap(cell)
            model.enter(puzzle.solution[cell])
            for _ in 0..<1000 where model.onlinePending { await Task.yield() }
        XCTAssertFalse(model.onlinePending)
            if model.showCompletion { break }
        }
        XCTAssertTrue(model.showCompletion)
        XCTAssertEqual(store.stats(for: .sudoku).solved, 1)
        XCTAssertEqual(store.tokensNow.stored, 8)
    }

    @MainActor
    func testActualLeagueContinueAndGenericResumeKeepOneAdmittedTryUntilTrustedMidnight() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let calendar = CanonicalCalendar.globalLeague
        let day = DayKey(year: 2027, month: 1, day: 4)
        let instant = calendar.boundary(of: day).addingTimeInterval(60)
        let clock = SoloTestDate(instant)
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = "Etc/UTC"
        initial.tokens = TokenBank(stored: 10, since: instant)
        let cloud = SoloTestCAS(try CanonicalState(scope: scope, snapshot: JSONEncoder().encode(initial)))
        let authority = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: cloud,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("league-resume")), trustedDate: { await clock.now() })
        let store = ProgressStore.canonicalProjection()
        await authority.connect()
        try await authority.refreshCalendar()
        try store.showCanonical(try XCTUnwrap(authority.confirmed))
        let next = try XCTUnwrap(store.nextLeagueAttempt(today: day))
        let start = GameModel(route: .league(next), store: store, authority: authority)
        await start.load()
        XCTAssertTrue(start.leagueAwaitingStart)
        XCTAssertEqual(store.league.day(day).triesUsed, 0)
        start.startLeagueTry()
        for _ in 0..<1000 where start.onlinePending { await Task.yield() }
        XCTAssertFalse(start.onlinePending)
        XCTAssertFalse(start.leagueAwaitingStart)
        let admitted = try XCTUnwrap(start.session)
        XCTAssertEqual(admitted.leagueAttempt, next)
        XCTAssertEqual(store.league.day(day).triesUsed, 1)
        XCTAssertEqual(store.tokensNow.stored, 10)
        let original = try XCTUnwrap(authority.confirmed)
        let originalSave = try JSONDecoder().decode(SaveData.self, from: original.state.snapshot)
        let attemptID = try XCTUnwrap(originalSave.canonicalAttemptIDs?[admitted.puzzle.id])
        start.stop()
        await authority.connect()

        let continued = GameModel(route: .league(next), store: store, authority: authority)
        await continued.load()
        XCTAssertFalse(continued.onlineFailure)
        XCTAssertFalse(continued.leagueAwaitingStart)
        XCTAssertEqual(continued.session, admitted)
        XCTAssertEqual(store.league.day(day).triesUsed, 1)
        XCTAssertEqual(store.tokensNow.stored, 10)
        continued.stop()
        await authority.connect()

        let generic = GameModel(route: .resume(admitted.puzzle.id), store: store, authority: authority)
        await generic.load()
        XCTAssertFalse(generic.onlineFailure)
        XCTAssertEqual(generic.session, admitted)
        XCTAssertFalse(generic.isPaused, "League wall time is never paused by reopening")
        let resumed = try XCTUnwrap(authority.confirmed)
        let resumedSave = try JSONDecoder().decode(SaveData.self, from: resumed.state.snapshot)
        XCTAssertEqual(resumedSave.canonicalAttemptIDs?[admitted.puzzle.id], attemptID)
        XCTAssertEqual(resumed.state.eventIDs, original.state.eventIDs)
        XCTAssertEqual(store.league.day(day).triesUsed, 1)
        XCTAssertEqual(store.tokensNow.stored, 10)
        generic.stop()
        await authority.connect()

        let wrongLeague = LeagueAttempt(day: day, number: next.number, league: .comet)
        XCTAssertThrowsError(try authority.resume(route: .league(wrongLeague)))
        XCTAssertNil(authority.admittedSession)
        // The real UI route must obtain a fresh server observation before displaying
        // a saved board; the prior confirmed snapshot still belongs to yesterday.
        await clock.set(calendar.boundary(of: day.offset(by: 1)))
        let expired = GameModel(route: .league(next), store: store, authority: authority)
        await expired.load()
        XCTAssertTrue(expired.onlineFailure)
        XCTAssertNil(expired.session)
        XCTAssertFalse(expired.leagueAwaitingStart)
        XCTAssertNil(store.savedSession(id: admitted.puzzle.id))
        XCTAssertEqual(store.league.day(day.offset(by: 1)).triesUsed, 0)
        XCTAssertThrowsError(try authority.resume(route: .resume(admitted.puzzle.id)))
        expired.stop()
    }

    @MainActor
    func testActualModelReopensFixedDailyWorldAndVoyageTilesForFree() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var initial = SaveData()
        initial.playerSeed = 42
        initial.canonicalTimeZoneID = "Etc/UTC"
        initial.tokens = TokenBank(stored: 10, since: date)
        let day = CanonicalCalendar.globalLeague.day(at: date)
        let kind = try XCTUnwrap(DailyChallenge.kinds(on: day, tier: .beginner, player: 42).first)
        let world = try XCTUnwrap(PackCatalog.bundled.packs.first?.levels.first)
        let curated = ExpeditionCosmos(id: .curated)
        let completed = Dictionary(uniqueKeysWithValues: curated.kinds.map {
            (curated.packID(for: $0), Set(curated.siteDifficulties(for: $0).indices))
        })
        initial.packsSolved = completed
        var history = ExpeditionCosmosHistory()
        let voyage = try XCTUnwrap(history.advanceVoyageIfEligible(now: date, solved: { completed[$0] ?? [] }))
        initial.expeditionCosmosHistory = history
        let first = try XCTUnwrap(ExpeditionCosmos(id: voyage).systems.first?.kinds.first)
        let siteRef = PackLevelRef(packID: voyage.packID(for: first), index: 0)
        let site = try XCTUnwrap(Expedition.level(siteRef))
        // The real admission gate still requires prior mastery for each tile.
        for level in [world, site] {
            if let index = Difficulty.allCases.firstIndex(of: level.difficulty), index > 0 {
                let previous = Difficulty.allCases[index - 1]
                initial.stats[level.kind] = KindStats(started: 1, solved: 1,
                    byDifficulty: [previous: DifficultyStats(solved: 1)])
            }
        }
        let cloud = SoloTestCAS(try CanonicalState(scope: scope, snapshot: JSONEncoder().encode(initial)))
        let authority = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: cloud,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("fixed")), trustedDate: { [date] in date })
        let store = ProgressStore.canonicalProjection()
        await authority.connect()
        try store.showCanonical(try XCTUnwrap(authority.confirmed))
        let routes: [GameRoute] = [.daily(kind, day, tier: .beginner), .pack(world.ref), .expedition(siteRef)]
        for route in routes {
            let model = GameModel(route: route, store: store, authority: authority)
            await model.load()
            let firstSession = try XCTUnwrap(model.session)
            XCTAssertFalse(model.onlineFailure)
            let read = try XCTUnwrap(authority.confirmed)
            let costAfterStart = store.tokensNow.stored
            model.stop()
            await authority.connect()
            let reopened = GameModel(route: route, store: store, authority: authority)
            await reopened.load()
            XCTAssertFalse(reopened.onlineFailure)
            XCTAssertEqual(reopened.session, firstSession)
            XCTAssertEqual(authority.confirmed, read)
            XCTAssertEqual(store.tokensNow.stored, costAfterStart)
            reopened.stop()
            await authority.connect()
        }
    }

    @MainActor
    func testGracefulReleasePermitsOrdinaryNextDeviceWithoutTakeover() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = SoloTestCAS(try initialState())
        let first = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: storage,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("first")), trustedDate: { [date] in date })
        let next = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: storage,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("next")), trustedDate: { [date] in date })
        await first.connect()
        try await first.start(.new(.sudoku, .beginner))
        let id = try XCTUnwrap(first.admittedSession?.puzzle.id)
        let before = try XCTUnwrap(first.confirmed)
        await first.gracefulRelease()
        XCTAssertFalse(first.mayMutate)
        XCTAssertNil(first.confirmed?.state.writer)
        await next.connect()
        XCTAssertTrue(next.mayMutate)
        XCTAssertGreaterThan(try XCTUnwrap(next.confirmed).state.writerEpoch, before.state.writerEpoch)
        XCTAssertEqual(next.confirmed?.state.snapshot, before.state.snapshot)
        next.resume(id: id)
        XCTAssertEqual(next.admittedSession?.puzzle.id, id)
    }

    @MainActor
    func testSecondWriterNeedsTakeoverAndFencesFirstBeforeAnyDebit() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = SoloTestCAS(try initialState())
        let first = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: storage,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("first")), trustedDate: { [date] in date })
        let second = CanonicalSoloAuthority(scope: scope, deviceID: UUID(), storage: storage,
            journal: FileCanonicalJournal(file: dir.appendingPathComponent("second")), trustedDate: { [date] in date })

        await first.connect()
        await second.connect()
        XCTAssertEqual(second.phase, .occupied)
        XCTAssertFalse(second.mayMutate)
        await second.connect(takeover: true)
        XCTAssertTrue(second.mayMutate)

        do {
            try await first.start(.new(.sudoku, .beginner))
            XCTFail("A stale writer cannot debit or navigate into a new board")
        } catch {}
        XCTAssertEqual(first.phase, .blocked)
        XCTAssertNil(first.admittedSession)
        let loaded = await storage.load()
        let current = try XCTUnwrap(loaded)
        let value = try JSONDecoder().decode(SaveData.self, from: current.state.snapshot)
        XCTAssertEqual(value.tokens?.stored, 10)
        XCTAssertTrue(value.inProgress.isEmpty)
        XCTAssertTrue(current.state.receipts.isEmpty)
    }
}

private actor SoloTestDate {
    private var value: Date
    init(_ value: Date) { self.value = value }
    func now() -> Date { value }
    func set(_ value: Date) { self.value = value }
}

/// Test transport intentionally reproduces revision-token CAS and post-commit network loss;
/// never reachable from a production app path.
private actor SoloTestCAS: CanonicalStorage {
    private var state: CanonicalState
    private var loseAcknowledgement = false
    init(_ state: CanonicalState) { self.state = state }
    func loseNextAcknowledgement() { loseAcknowledgement = true }
    func load() -> CanonicalRead? {
        CanonicalRead(state: state, versionToken: String(state.revision))
    }
    func compareAndSwap(expected: CanonicalRead?, replacing: CanonicalState) throws -> CanonicalRead {
        guard expected == load() else { throw CanonicalSyncError.staleRevision }
        try replacing.validateTransition(from: state)
        state = replacing
        if loseAcknowledgement {
            loseAcknowledgement = false
            throw CanonicalSyncError.ambiguousCommit
        }
        return CanonicalRead(state: state, versionToken: String(state.revision))
    }
}
