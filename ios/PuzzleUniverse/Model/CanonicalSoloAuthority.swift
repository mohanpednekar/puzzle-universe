import Foundation
import Observation
import PuzzleCore

/// Commands are built from visible UI intent. No supplied balance, arbitrary session or
/// chosen elapsed time can be accepted from a view. The coordinator generates the seed/ID.
enum CanonicalSoloCommand {
    case start(GameRoute, seed: UInt64, payment: AttemptPayment = .tokens)
    case restart(id: String, expectedAttempt: UUID)
    case board(id: String, expectedAttempt: UUID, action: CanonicalBoardAction)
    case checkpoint(id: String, expectedAttempt: UUID)
}

/// Non-board player actions use the same canonical journal and CAS as puzzle commands.
enum CanonicalProgressCommand {
    case refresh
    case visit
    case hideContinue(id: String)
    case travel(kind: PuzzleKind, cosmos: ExpeditionCosmos.ID)
    case beginVoyage(expected: ExpeditionCosmos.ID)
    case acknowledgeLeague(expected: LeagueWeek)
    case prepareWeeklyLeague
    case abandonWeeklyLeague(WeeklyLeagueAttempt)
    case settleVerifiedWeeklyLeague(WeeklyLeagueStanding)
    case settleExpiredWeeklyLeague(WeeklyLeagueExpiredStanding)
    case settleVerifiedLeague(CanonicalLeagueClosedEvidence)
    case settleExpiredLeague(CanonicalLeagueExpiredEvidence)
    case refillVault
    case mockPurchase(CanonicalMockProduct, receipt: UUID)
    case mockRefundAnnual
    case mockAdStart(id: UUID, cost: Int)
    case mockAdFinish(id: UUID)
}

struct CanonicalSoloReduction {
    let snapshot: Data
    let session: GameSession
    let eventIDs: Set<String>
    let photonCost: Int
}

/// Authoritative native solo transaction slice. The actual root still uses the old store
/// while rollout is false. Never enable this alongside the legacy mutation tree.
@MainActor
@Observable
final class CanonicalSoloAuthority {
    enum Phase: Equatable {
        case disconnected, synchronizing, ready, saving, occupied, blocked
    }

    private(set) var phase: Phase = .disconnected
    /// Read-only confirmed snapshot, not an optimistic candidate.
    private(set) var confirmed: CanonicalRead?
    private(set) var admittedSession: GameSession?
    private(set) var leaguePublicationStatus = "Game Center rankings are not connected."
    @ObservationIgnored private let leaguePublisher: CanonicalGameCenterPublisher?
    @ObservationIgnored private let weeklyBoards: WeeklyLeagueBoardMap?
    @ObservationIgnored private let weeklyPublisher: CanonicalWeeklyLeaguePublisher?
    @ObservationIgnored private let onLeagueSettlement: @MainActor (CanonicalRead) -> Void
    @ObservationIgnored private var leagueMirrorTask: Task<Void, Never>?
    @ObservationIgnored private var verifiedLeagueMirrorKey: String?
    @ObservationIgnored private var lastLeagueMirrorAttempt: (String, ContinuousClock.Instant)?

    @ObservationIgnored private let scope: CanonicalScope
    @ObservationIgnored private let mockScope: CanonicalScope?
    @ObservationIgnored private let deviceID: UUID
    @ObservationIgnored private let storage: any CanonicalStorage
    @ObservationIgnored private let committer: CanonicalCommitter
    /// The native adapter must supply a verified online time observation, never Date()
    /// as a fallback. No production factory exists until that evidence is integrated.
    @ObservationIgnored private let trustedDate: @Sendable () async throws -> Date
    @ObservationIgnored private let clock = ContinuousClock()
    private struct MazeGestureEvidence {
        let token: UUID
        let puzzleID: String
        let attemptID: UUID
        let generation: Int
        let revision: UInt64
        let since: ContinuousClock.Instant
    }
    @ObservationIgnored private var mazeGesture: MazeGestureEvidence?
    @ObservationIgnored private var activeSince: ContinuousClock.Instant?
    @ObservationIgnored private var watchLease: CanonicalWatchLease?
    @ObservationIgnored private var watchActiveSince: ContinuousClock.Instant?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pendingDisplay: (CanonicalIntent, GameSession)?

    init(scope: CanonicalScope, deviceID: UUID, storage: any CanonicalStorage,
         journal: any CanonicalJournal, trustedDate: @escaping @Sendable () async throws -> Date,
         allowMockCommerce: Bool = false, leaguePublisher: CanonicalGameCenterPublisher? = nil,
         weeklyBoards: WeeklyLeagueBoardMap? = nil,
         onLeagueSettlement: @escaping @MainActor (CanonicalRead) -> Void = { _ in }) {
        self.scope = scope
        self.leaguePublisher = leaguePublisher
        let validatedWeekly = scope.environment == .internalTest && (weeklyBoards?.ids.isDisjoint(with: leaguePublisher?.map.ids ?? []) ?? false) ? weeklyBoards : nil
        self.weeklyBoards = validatedWeekly
        self.weeklyPublisher = validatedWeekly.map { CanonicalWeeklyLeaguePublisher(map: $0) }
        self.onLeagueSettlement = onLeagueSettlement
        mockScope = allowMockCommerce && scope.environment == .internalTest ? scope : nil
        self.deviceID = deviceID
        self.storage = storage
        self.trustedDate = trustedDate
        committer = CanonicalCommitter(scope: scope, storage: storage, journal: journal,
                                       digest: CloudKitCanonicalStorage.digest, confirmedTime: trustedDate)
    }

    var weeklyLeagueConfigured: Bool { weeklyBoards != nil }

    private func acceptsWeekly(_ attempt: LeagueAttempt) -> Bool {
        guard let weekly = attempt.scored?.weekly else { return attempt.scored == nil }
        return weeklyBoards?.board(for: weekly.league) != nil && LeagueScoring.playerKey(for: scope.gamePlayer) == weekly.playerKey
    }

    var mayMockCommerce: Bool { mockScope != nil && mayMutate }

    var mayMutate: Bool { phase == .ready && confirmed?.state.writer?.deviceID == deviceID }

    /// Scope/account loss, background and known disconnect lock the board immediately.
    /// An in-flight operation may still commit: its durable intent is recovered later.
    func invalidate(clearAccount: Bool) {
        generation += 1
        mazeGesture = nil
        disconnectWatch()
        leagueMirrorTask?.cancel()
        leagueMirrorTask = nil
        verifiedLeagueMirrorKey = nil
        lastLeagueMirrorAttempt = nil
        leaguePublicationStatus = leaguePublisher == nil ? "Game Center rankings are not connected." : "Game Center rankings pending."
        phase = .disconnected
        activeSince = nil
        admittedSession = nil
        if clearAccount { confirmed = nil; pendingDisplay = nil }
    }

    /// A normal foreground connection will not take ownership from another live writer.
    /// Call with takeover only from an explicit Continue here confirmation.
    func connect(takeover: Bool = false, watchLink: (@MainActor () -> Bool)? = nil) async {
        mazeGesture = nil
        guard phase != .saving, phase != .synchronizing,
              watchLink?() ?? true else { return }
        disconnectWatch()
        let attempt = generation
        phase = .synchronizing
        activeSince = nil
        do {
            // Recover the same operation first. Do not create a fresh spend on reconnect.
            _ = try await committer.recover()
            guard attempt == generation else { return }
            guard watchLink?() ?? true else { throw CanonicalSyncError.staleWriter }
            guard let read = try await storage.load() else { throw CanonicalSyncError.missingState }
            try read.state.validate(scope: scope)
            let next = try read.state.acquire(deviceID: deviceID, expectedRevision: read.state.revision,
                                              takingOver: takeover)
            guard attempt == generation else { return }
            guard watchLink?() ?? true else { throw CanonicalSyncError.staleWriter }
            let acknowledged: CanonicalRead
            if next == read.state { acknowledged = read }
            else { acknowledged = try await storage.compareAndSwap(expected: read, replacing: next) }
            guard attempt == generation else { return }
            try acknowledged.state.validate(scope: scope)
            guard acknowledged.state == next, acknowledged.state.writer?.deviceID == deviceID else {
                throw CanonicalSyncError.ambiguousCommit
            }
            // No legacy data is read, copied or implicitly created here.
            let saved = try JSONDecoder().decode(SaveData.self, from: acknowledged.state.snapshot)
            if let commerce = saved.canonicalMockCommerce {
                guard let mockScope else { throw CanonicalSyncError.wrongAccount }
                try commerce.validate(scope: mockScope)
            }
            if let (pending, session) = pendingDisplay {
                if try acknowledged.state.receipt(for: pending) != nil {
                    admittedSession = saved.inProgress[session.puzzle.id] ?? (session.completed ? session : nil)
                }
                pendingDisplay = nil
            }
            confirmed = acknowledged
            phase = .ready
            if watchLink == nil { scheduleLeagueMirror() }
        } catch {
            guard attempt == generation else { return }
            phase = (error as? CanonicalSyncError) == .writerOccupied ? .occupied : .blocked
        }
    }

    /// Graceful handoff on background: first close a known active solo interval (or
    /// checkpoint competitive wall time), then release only this acknowledged writer.
    /// If an operation is in flight or the network is uncertain, do not force-release:
    /// fence the UI and recover the original journal on the next foreground connection.
    func gracefulRelease() async {
        mazeGesture = nil
        guard mayMutate else { invalidate(clearAccount: false); return }
        disconnectWatch()
        leagueMirrorTask?.cancel()
        let expectedGeneration = generation
        do {
            if let session = admittedSession, !session.completed,
               activeSince != nil || session.leagueAttempt != nil {
                try await checkpoint(pausing: true)
            }
            guard expectedGeneration == generation, mayMutate, let acknowledged = confirmed,
                  let owner = acknowledged.state.writer, owner.deviceID == deviceID else { return }
            // Lock before the next await: no UI input can sneak in behind the release.
            phase = .synchronizing
            activeSince = nil
            guard let current = try await storage.load(), current == acknowledged else {
                throw CanonicalSyncError.staleRevision
            }
            let released = try current.state.release(writer: owner, expectedRevision: current.state.revision)
            let result = try await storage.compareAndSwap(expected: current, replacing: released)
            guard expectedGeneration == generation, result.state == released else {
                throw CanonicalSyncError.ambiguousCommit
            }
            confirmed = result
            admittedSession = nil
            phase = .disconnected
        } catch {
            if expectedGeneration == generation { invalidate(clearAccount: false) }
        }
    }

    /// No local resume writes or debit; the acknowledged attempt is the only board on offer.
    func resume(id: String) {
        mazeGesture = nil
        disconnectWatch()
        admittedSession = nil
        activeSince = nil
        guard mayMutate, let confirmed,
              let save = try? JSONDecoder().decode(SaveData.self, from: confirmed.state.snapshot),
              save.canonicalAttemptIDs?[id] != nil,
              let session = save.inProgress[id], session.puzzle.id == id, !session.completed else { return }
        if let attempt = session.leagueAttempt {
            guard id == LeagueRound.puzzleID(for: attempt),
                  save.inProgress.values.filter({ $0.leagueAttempt == attempt }).count == 1,
                  let date = save.canonicalConfirmedAt,
                  save.canonicalLeagueCalendarVersion == CanonicalCalendar.leagueCalendarVersion,
                  acceptsWeekly(attempt), attempt.belongs(to: CanonicalCalendar.globalLeague.day(at: date)),
                  save.league?.openAttempt(today: CanonicalCalendar.globalLeague.day(at: date)) == attempt else { return }
        }
        admittedSession = session
        activeSince = nil // reopening must still wait for Resume
    }

    /// Fixed puzzle tiles are also resume entry points. Match only a saved, admitted
    /// session in the acknowledged snapshot, never regenerate an already-paid board.
    func resume(route: GameRoute) throws -> Bool {
        mazeGesture = nil
        disconnectWatch()
        admittedSession = nil
        activeSince = nil
        guard mayMutate, let confirmed,
              let save = try? JSONDecoder().decode(SaveData.self, from: confirmed.state.snapshot) else {
            throw CanonicalSyncError.staleWriter
        }
        let matches: [GameSession]
        switch route {
        case .resume(let id):
            guard let saved = save.inProgress[id] else { throw CanonicalSyncError.invalidIntent }
            matches = [saved]
        case let .daily(kind, day, tier):
            matches = save.inProgress.values.filter {
                $0.dailyDay == day && $0.puzzle.kind == kind && $0.puzzle.difficulty == tier
            }
        case .pack(let ref), .expedition(let ref):
            matches = save.inProgress.values.filter { $0.packLevel == ref }
        case .league(let attempt):
            guard let date = save.canonicalConfirmedAt,
                  save.canonicalLeagueCalendarVersion == CanonicalCalendar.leagueCalendarVersion,
                  acceptsWeekly(attempt), attempt.belongs(to: CanonicalCalendar.globalLeague.day(at: date)),
                  let state = save.league else { throw CanonicalSyncError.invalidIntent }
            matches = save.inProgress.values.filter { $0.leagueAttempt == attempt }
            if matches.isEmpty {
                // Only the true next try can show a private, unspent preview.
                // An abandoned/open-but-missing/wrong-day try must never be regenerated.
                let id = LeagueRound.puzzleID(for: attempt)
                let day = CanonicalCalendar.globalLeague.day(at: date)
                let valid: Bool
                if let weekly = attempt.scored?.weekly, let ledger = state.weeklyLedger, let entry = state.weeklyEntry {
                    valid = ledger.preview(weekly.slot, at: date.timeIntervalSince1970, entry: entry) == weekly
                } else { valid = state.nextAttempt(today: day) == attempt }
                guard valid, save.inProgress[id] == nil, save.canonicalAttemptIDs?[id] == nil else {
                    throw CanonicalSyncError.invalidIntent
                }
                return false
            }
            guard state.openAttempt(today: CanonicalCalendar.globalLeague.day(at: date)) == attempt else {
                throw CanonicalSyncError.invalidIntent
            }
        case .new: return false
        }
        if matches.isEmpty { return false }
        guard matches.count == 1, let match = matches.first,
              !match.completed, save.canonicalAttemptIDs?[match.puzzle.id] != nil,
              save.inProgress[match.puzzle.id] == match else { throw CanonicalSyncError.invalidIntent }
        switch route {
        case .resume, .league: break // resume(id:) validates the exact current open League attempt
        default:
            guard match.leagueAttempt == nil else { throw CanonicalSyncError.invalidIntent }
        }
        resume(id: match.puzzle.id)
        guard admittedSession == match else { throw CanonicalSyncError.invalidIntent }
        return true
    }

    /// UI explicitly resumes an already started game; new attempts wait for their first move.
    func resumeClock() {
        guard mayMutate, activeSince == nil, let admittedSession, admittedSession.isTimed, ClockStart.isRunning(admittedSession) else { return }
        activeSince = clock.now
    }

    func start(_ route: GameRoute, payment: AttemptPayment = .tokens) async throws {
        disconnectWatch()
        try await execute(.start(route, seed: UInt64.random(in: 1...UInt64.max), payment: payment), keepClock: false)
    }

    func restart() async throws {
        let (id, attempt) = try activeAttempt()
        try await execute(.restart(id: id, expectedAttempt: attempt), keepClock: false)
    }

    /// Transient evidence belongs to the acknowledged attempt and writer, not a
    /// view-supplied duration. Beginning/cancelling a stroke persists nothing.
    func beginMazeGesture(_ token: UUID) -> Bool {
        guard let session = admittedSession, session.puzzle.kind == .maze, !session.completed,
              let (id, attempt) = try? activeAttempt(), let revision = confirmed?.state.revision else { return false }
        guard session.leagueAttempt != nil || !session.isTimed || !ClockStart.isRunning(session) || activeSince != nil else { return false }
        mazeGesture = .init(token: token, puzzleID: id, attemptID: attempt,
                            generation: generation, revision: revision, since: clock.now)
        return true
    }

    func cancelMazeGesture(_ token: UUID) {
        if mazeGesture?.token == token { mazeGesture = nil }
    }

    enum MazeCheckpointDisposition: Equatable {
        case deferWhileDrawing, cancelStroke
    }

    /// A small margin is reserved within the existing strict 15-second budget for
    /// the one-second pulse and immediate checkpoint/commit work. This is not a
    /// client elapsed input: only the authority's monotonic clock is inspected.
    static func mazeCheckpointMayWait(elapsed: TimeInterval) -> Bool {
        elapsed.isFinite && elapsed >= 0 && elapsed < 12
    }

    func mazeCheckpointDisposition(_ token: UUID) -> MazeCheckpointDisposition {
        guard let evidence = mazeGesture, evidence.token == token,
              let (id, attempt) = try? activeAttempt(), evidence.puzzleID == id,
              evidence.attemptID == attempt, evidence.generation == generation,
              evidence.revision == confirmed?.state.revision, let admittedSession,
              admittedSession.puzzle.kind == .maze, !admittedSession.completed else { return .cancelStroke }
        // League's admitted UTC wall time is independently verified on commit;
        // its transient stroke is bounded too, without inventing paid/paused time.
        guard let origin = activeSince ?? (admittedSession.leagueAttempt != nil ? evidence.since : nil)
        else { return .cancelStroke }
        let parts = origin.duration(to: clock.now).components
        let elapsed = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        return Self.mazeCheckpointMayWait(elapsed: elapsed) ? .deferWhileDrawing : .cancelStroke
    }

    func play(_ action: CanonicalBoardAction, mazeToken: UUID? = nil) async throws {
        // Reopening an existing timed board must not silently resume.
        if let admittedSession, admittedSession.isTimed, admittedSession.leagueAttempt == nil,
           ClockStart.isRunning(admittedSession), activeSince == nil {
            throw CanonicalSyncError.invalidIntent
        }
        let (id, attempt) = try activeAttempt()
        var firstMazeOrigin: ContinuousClock.Instant?
        switch action {
        case .mazeDraw, .mazeRemove:
            guard let evidence = mazeGesture, evidence.token == mazeToken,
                  evidence.puzzleID == id, evidence.attemptID == attempt,
                  evidence.generation == generation, evidence.revision == confirmed?.state.revision,
                  let admittedSession, (try? action.replay(on: admittedSession, admittedLeague: admittedSession.leagueAttempt != nil)) != nil
            else { mazeGesture = nil; throw CanonicalSyncError.invalidIntent }
            mazeGesture = nil
            if admittedSession.isTimed, admittedSession.leagueAttempt == nil, !ClockStart.isRunning(admittedSession) {
                firstMazeOrigin = evidence.since
            }
        default:
            mazeGesture = nil
        }
        try await execute(.board(id: id, expectedAttempt: attempt, action: action), keepClock: true, firstMazeOrigin: firstMazeOrigin)
    }

    /// Periodic timer checkpoints (at most 15 s apart), and explicit pause/exit, share the
    /// same durable transaction. No render-frame mutations. The caller will need an actual
    /// visible-game timer/lifecycle integration before activation.
    func checkpoint(pausing: Bool) async throws {
        if pausing { mazeGesture = nil }
        if activeSince == nil && admittedSession?.leagueAttempt == nil { return }
        let (id, attempt) = try activeAttempt()
        try await execute(.checkpoint(id: id, expectedAttempt: attempt), keepClock: !pausing)
    }

    /// Refresh the trusted date before offering daily or league admission. No attempt
    /// or board is created here; settlement and its rewards are the same CAS transaction.
    func refreshCalendar() async throws { try await performProgress(.refresh) }

    func performProgress(_ command: CanonicalProgressCommand) async throws {
        switch command {
        case .refresh: break
        case .refillVault, .mockPurchase, .mockRefundAnnual, .mockAdStart, .mockAdFinish:
            guard admittedSession?.leagueAttempt == nil, activeSince == nil else { throw CanonicalSyncError.invalidIntent }
        default:
            guard admittedSession == nil || admittedSession?.completed == true else { throw CanonicalSyncError.invalidIntent }
        }
        guard mayMutate, let read = confirmed, let writer = read.state.writer else {
            throw CanonicalSyncError.staleWriter
        }
        let attempt = generation
        phase = .saving
        do {
            let date = try await trustedDate()
            guard attempt == generation else { throw CanonicalSyncError.staleWriter }
            let operation = UUID()
            let reduction: (snapshot: Data, events: Set<String>)
            do {
                reduction = try ProgressStore.reduceCanonicalProgress(snapshot: read.state.snapshot, command: command,
                    operationID: operation, trustedDate: date, mockScope: mockScope,
                    authorityScope: scope, confirmedEvents: read.state.eventIDs, leagueBoards: leaguePublisher?.map, weeklyBoards: weeklyBoards)
            } catch {
                // Known invalid route never entered the journal; keep the confirmed state.
                if attempt == generation { phase = .ready }
                throw error
            }
            let deadline = date.addingTimeInterval(30)
            let unsigned = CanonicalIntent(scope: scope, id: operation, parentRevision: read.state.revision,
                writer: writer, fingerprint: Data(), eventIDs: reduction.events, notAfter: deadline)
            let input = CanonicalPending(intent: unsigned, proposedSnapshot: reduction.snapshot)
            let intent = CanonicalIntent(scope: scope, id: operation, parentRevision: read.state.revision,
                writer: writer, fingerprint: CloudKitCanonicalStorage.digest(try input.fingerprintInput()),
                eventIDs: reduction.events, notAfter: deadline)
            let acknowledged = try await committer.commit(.init(intent: intent, proposedSnapshot: reduction.snapshot))
            guard attempt == generation, try acknowledged.state.receipt(for: intent) != nil else {
                throw CanonicalSyncError.ambiguousCommit
            }
            confirmed = acknowledged
            phase = .ready
            scheduleLeagueMirror()
        } catch {
            if attempt == generation, phase != .ready { phase = .blocked; activeSince = nil }
            throw error
        }
    }

    @discardableResult
    func perform(_ command: CanonicalProgressCommand, in store: ProgressStore) async -> Bool {
        do {
            try await performProgress(command)
            guard let confirmed, mayMutate else { return false }
            try store.showCanonical(confirmed)
            return true
        } catch { return false }
    }

    func reconnect(in store: ProgressStore, takingOver: Bool = false) async {
        await connect(takeover: takingOver)
        guard mayMutate else { return }
        _ = await perform(.refresh, in: store)
    }

    /// Immediate paired-phone relay: no queue, local fallback or Watch-supplied
    /// identity/board/time. Bounded live runtime and actual paired reachability are rechecked
    /// by the caller across cloud awaits.
    func disconnectWatch() {
        watchLease = nil
        watchActiveSince = nil
    }

    private var canRelayWatch: Bool {
        mayMutate && scope.environment == .internalTest && activeSince == nil &&
            (admittedSession == nil || admittedSession?.completed == true)
    }

    func watchHello(client: UUID, link: @escaping @MainActor () -> Bool) async throws -> CanonicalWatchReply {
        guard link(), scope.environment == .internalTest else { throw CanonicalSyncError.wrongAccount }
        if phase == .blocked || phase == .disconnected { await connect(watchLink: link) } // recover the same journal, never takeover
        guard link(), canRelayWatch, let acknowledged = confirmed, let owner = acknowledged.state.writer else {
            throw CanonicalSyncError.staleWriter
        }
        let expected = generation
        do {
            guard try await storage.load() == acknowledged else { throw CanonicalSyncError.staleRevision }
            _ = try await trustedDate()
            guard try await storage.load() == acknowledged,
                  expected == generation, link(), canRelayWatch, confirmed == acknowledged else { throw CanonicalSyncError.staleWriter }
        } catch {
            if expected == generation, phase == .ready, confirmed == acknowledged { invalidate(clearAccount: false) }
            throw error
        }
        let practice = try JSONDecoder().decode(SaveData.self, from: acknowledged.state.snapshot).canonicalTinyPractice ?? .init()
        try practice.validate()
        let token = UUID()
        watchLease = .init(client: client, token: token, scope: scope, writer: owner)
        watchActiveSince = nil
        return .confirmed(client: client, token: token, operation: nil, practice: .init(practice))
    }

    func watchOperation(client: UUID, token: UUID, command: CanonicalWatchOperation,
                        link: @MainActor () -> Bool) async throws -> CanonicalWatchReply {
        guard link(), canRelayWatch, let read = confirmed, let writer = read.state.writer,
              let lease = watchLease, lease.authorizes(client: client, token: token, scope: scope, writer: writer) else {
            throw CanonicalSyncError.staleWriter
        }
        let expected = generation
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let commandHash = CloudKitCanonicalStorage.digest(try encoder.encode(command)).map { String(format: "%02x", Int($0)) }.joined()
        let event = "watch-op:\(command.id.uuidString):\(commandHash)"
        var save = try JSONDecoder().decode(SaveData.self, from: read.state.snapshot)
        var practice = save.canonicalTinyPractice ?? .init()
        try practice.validate()
        // Exact repeated callback/command can only return confirmed state. Reusing
        // the UUID for any different command is rejected.
        if let receipt = read.state.receipts[command.id] {
            guard receipt.intent.eventIDs.contains(event), try await storage.load() == read,
                  expected == generation, link(), canRelayWatch, confirmed == read, watchLease == lease else {
                throw CanonicalSyncError.operationCollision
            }
            return .confirmed(client: client, token: token, operation: command.id, practice: .init(practice))
        }
        if let board = practice.board, !board.session.completed, ClockStart.isRunning(board.session),
           watchActiveSince == nil {
            switch command.action {
            case .resume, .pause, .begin: break
            default: throw CanonicalSyncError.invalidIntent
            }
        }
        var elapsed: TimeInterval = 0
        if let started = watchActiveSince {
            let parts = started.duration(to: clock.now).components
            elapsed = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
            guard elapsed <= 15 else { disconnectWatch(); throw CanonicalSyncError.expiredIntent }
        }
        phase = .saving
        watchActiveSince = nil
        var knownInvalid = false
        do {
            let date = try await trustedDate()
            guard expected == generation, link(), watchLease == lease,
                  save.canonicalConfirmedAt.map({ date >= $0 }) ?? true,
                  date.timeIntervalSinceReferenceDate.isFinite, try await storage.load() == read else { throw CanonicalSyncError.staleWriter }
            var events: Set<String>
            do { events = try practice.apply(command, seed: UInt64.random(in: 1...UInt64.max), elapsed: elapsed) }
            catch { knownInvalid = true; throw error }
            events.insert(event)
            save.canonicalTinyPractice = practice
            save.canonicalConfirmedAt = date
            let snapshot = try encoder.encode(save)
            let unsigned = CanonicalIntent(scope: scope, id: command.id, parentRevision: read.state.revision,
                writer: writer, fingerprint: Data(), eventIDs: events, notAfter: date.addingTimeInterval(15))
            let input = CanonicalPending(intent: unsigned, proposedSnapshot: snapshot)
            let intent = CanonicalIntent(scope: scope, id: command.id, parentRevision: read.state.revision,
                writer: writer, fingerprint: CloudKitCanonicalStorage.digest(try input.fingerprintInput()),
                eventIDs: events, notAfter: unsigned.notAfter)
            guard expected == generation, link(), watchLease == lease else { throw CanonicalSyncError.staleWriter }
            let committed = try await committer.commit(.init(intent: intent, proposedSnapshot: snapshot))
            guard expected == generation, try committed.state.receipt(for: intent) != nil,
                  committed.state.snapshot == snapshot else { throw CanonicalSyncError.ambiguousCommit }
            // Phone and Watch projection only after authoritative acknowledgement.
            confirmed = committed
            phase = .ready
            guard link(), watchLease == lease else { disconnectWatch(); throw CanonicalSyncError.staleWriter }
            if case .pause = command.action {} else if let board = practice.board,
                !board.session.completed, ClockStart.isRunning(board.session) { watchActiveSince = clock.now }
            return .confirmed(client: client, token: token, operation: command.id, practice: .init(practice))
        } catch {
            if expected == generation {
                disconnectWatch()
                if phase != .ready { phase = knownInvalid ? .ready : .blocked }
            }
            throw error
        }
    }

    private func scheduleWeeklyLeagueMirror(read: CanonicalRead, save: SaveData) {
        guard let publisher = weeklyPublisher else {
            leaguePublicationStatus = "Weekly rankings await a configured V4 provider."
            return
        }
        guard mayMutate, activeSince == nil, let ledger = save.league?.weeklyLedger,
              let score = WeeklyLeagueScoreStatement(ledger),
              save.canonicalWeeklyLeagueScores?[score.week.monday.description] == score,
              read.state.eventIDs.contains("weekly-league-score:\(score.identity)"),
              let date = save.canonicalConfirmedAt else { return }
        let closed = date >= CanonicalCalendar.globalLeague.boundary(of: score.week.next.monday)
        let key = score.identity + (closed ? ":closed" : ":current")
        guard key != verifiedLeagueMirrorKey, leagueMirrorTask == nil else { return }
        if let last = lastLeagueMirrorAttempt, last.0 == key,
           last.1.duration(to: clock.now) < .seconds(30) { return }
        lastLeagueMirrorAttempt = (key, clock.now)
        leaguePublicationStatus = "Weekly score confirmation pending."
        let expected = generation
        leagueMirrorTask = Task { [weak self] in
            guard let self else { return }
            defer { if expected == self.generation { self.leagueMirrorTask = nil } }
            do {
                let outcome = try await publisher.publish(score: score, scope: self.scope) {
                    guard !Task.isCancelled, expected == self.generation, self.mayMutate, self.confirmed == read,
                          try await self.storage.load() == read else { throw CanonicalSyncError.staleWriter }
                    let date = try await self.trustedDate()
                    guard !Task.isCancelled, expected == self.generation, self.mayMutate, self.confirmed == read,
                          try await self.storage.load() == read else { throw CanonicalSyncError.staleWriter }
                    return date
                }
                guard !Task.isCancelled, expected == self.generation, self.confirmed == read else { return }
                switch outcome {
                case .currentVerified:
                    self.verifiedLeagueMirrorKey = key
                    self.leaguePublicationStatus = "Weekly score confirmed."
                case let .closedVerified(proof):
                    self.leaguePublicationStatus = "Saving verified weekly result…"
                    try await self.performProgress(.settleVerifiedWeeklyLeague(proof))
                    guard expected == self.generation, self.mayMutate, let settled = self.confirmed,
                          settled.state.eventIDs.contains("weekly-league-settlement:\(score.week.monday.description)")
                          else { throw CanonicalSyncError.ambiguousCommit }
                    self.verifiedLeagueMirrorKey = key
                    self.leaguePublicationStatus = "Weekly League result confirmed."
                    self.onLeagueSettlement(settled)
                case let .expiredNoContest(proof):
                    try await self.performProgress(.settleExpiredWeeklyLeague(proof))
                    guard expected == self.generation, self.mayMutate, let settled = self.confirmed,
                          settled.state.eventIDs.contains("weekly-league-no-contest:\(score.week.monday.description)")
                          else { throw CanonicalSyncError.ambiguousCommit }
                    self.verifiedLeagueMirrorKey = key
                    self.leaguePublicationStatus = "Expired weekly result closed without rank or reward."
                    self.onLeagueSettlement(settled)
                }
            } catch {
                if expected == self.generation {
                    self.leaguePublicationStatus = "Weekly ranking awaiting verified provider evidence."
                }
            }
        }
    }

    /// Mirror only a current writer's exact acknowledged ledger statement. This
    /// task never changes gameplay or holds the board's transaction/clock open.
    private func scheduleLeagueMirror() {
        if let read = confirmed, let save = try? JSONDecoder().decode(SaveData.self, from: read.state.snapshot),
           save.league?.rulesVersion == .weeklyScored {
            // V4 statements are not seconds and never flow to the legacy publisher.
            scheduleWeeklyLeagueMirror(read: read, save: save)
            return
        }
        guard let leaguePublisher else { leaguePublicationStatus = "Game Center rankings are not connected."; return }
        guard mayMutate, activeSince == nil, let read = confirmed,
              let save = try? JSONDecoder().decode(SaveData.self, from: read.state.snapshot),
              let league = save.league, let week = league.week,
              let score = save.canonicalLeagueScores?[week.monday.description],
              score.week == week, score.league == league.league, score.version == league.rulesVersion,
              read.state.eventIDs.contains("league-score:\(score.identity)"),
              save.canonicalLeagueCalendarVersion == CanonicalCalendar.leagueCalendarVersion,
              let date = save.canonicalConfirmedAt else { return }
        let calendar = CanonicalCalendar.globalLeague
        let closed = date >= calendar.boundary(of: week.next.monday)
        let key = score.identity + (closed ? ":closed" : ":current")
        guard key != verifiedLeagueMirrorKey else { return }
        leaguePublicationStatus = "Game Center score confirmation pending."
        guard leagueMirrorTask == nil else { return }
        if let last = lastLeagueMirrorAttempt, last.0 == key,
           last.1.duration(to: clock.now) < .seconds(30) { return }
        lastLeagueMirrorAttempt = (key, clock.now)
        let expected = generation
        leagueMirrorTask = Task { [weak self] in
            guard let self else { return }
            defer { if expected == self.generation { self.leagueMirrorTask = nil } }
            do {
                let outcome = try await leaguePublisher.publish(score: score, scope: self.scope, calendar: calendar) {
                    guard !Task.isCancelled, expected == self.generation, self.mayMutate, self.confirmed == read,
                          try await self.storage.load() == read else { throw CanonicalSyncError.staleWriter }
                    let date = try await self.trustedDate()
                    guard !Task.isCancelled, expected == self.generation, self.mayMutate, self.confirmed == read,
                          try await self.storage.load() == read else { throw CanonicalSyncError.staleWriter }
                    return date
                }
                guard !Task.isCancelled, expected == self.generation, self.confirmed == read else { return }
                switch outcome {
                case .currentVerified:
                    self.verifiedLeagueMirrorKey = key
                    self.leaguePublicationStatus = "Game Center score confirmed."
                case let .closedVerified(proof):
                    // Never cache a closed success before the CAS settles it.
                    self.leaguePublicationStatus = "Game Center score confirmed. Saving League result…"
                    try await self.performProgress(.settleVerifiedLeague(proof))
                    guard expected == self.generation, self.mayMutate, let settled = self.confirmed,
                          settled.state.eventIDs.contains("league-settlement:\(week.monday.description)") else {
                        throw CanonicalSyncError.ambiguousCommit
                    }
                    self.verifiedLeagueMirrorKey = key
                    self.leaguePublicationStatus = "League result confirmed."
                    self.onLeagueSettlement(settled)
                case let .expiredNoContest(proof):
                    self.leaguePublicationStatus = "Previous League ranking expired. Saving no-contest result…"
                    try await self.performProgress(.settleExpiredLeague(proof))
                    guard expected == self.generation, self.mayMutate, let settled = self.confirmed,
                          settled.state.eventIDs.contains("league-settlement:\(week.monday.description)"),
                          settled.state.eventIDs.contains("league-no-contest:\(week.monday.description)") else {
                        throw CanonicalSyncError.ambiguousCommit
                    }
                    self.verifiedLeagueMirrorKey = key
                    self.leaguePublicationStatus = "Expired League result closed without a ranking or reward."
                    self.onLeagueSettlement(settled)
                }
            } catch {
                guard expected == self.generation else { return }
                self.leaguePublicationStatus = "Game Center score confirmation pending."
            }
        }
    }

    private func activeAttempt() throws -> (String, UUID) {
        guard mayMutate, let admittedSession, let confirmed,
              let save = try? JSONDecoder().decode(SaveData.self, from: confirmed.state.snapshot),
              let id = save.canonicalAttemptIDs?[admittedSession.puzzle.id] else {
            throw CanonicalSyncError.staleWriter
        }
        return (admittedSession.puzzle.id, id)
    }

    private func execute(_ command: CanonicalSoloCommand, keepClock: Bool, firstMazeOrigin: ContinuousClock.Instant? = nil) async throws {
        guard mayMutate, let read = confirmed, let writer = read.state.writer else {
            throw CanonicalSyncError.staleWriter
        }
        let attempt = generation
        let previousClock = activeSince
        mazeGesture = nil
        // Physical monotonic active interval only. Waiting for acknowledgement is paused;
        // if a checkpoint was missed, do not silently grant an unbounded/tampered timer.
        let elapsed: TimeInterval
        if admittedSession?.leagueAttempt != nil { elapsed = 0 }
        else if let origin = previousClock ?? firstMazeOrigin {
            let parts = origin.duration(to: clock.now).components
            elapsed = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        } else { elapsed = 0 }
        // No first-stroke write if it exceeded the strict checkpoint budget.
        // The board remains unchanged and a new bounded stroke can be attempted.
        if firstMazeOrigin != nil && (!elapsed.isFinite || elapsed <= 0 || elapsed > 15) {
            throw CanonicalSyncError.invalidIntent
        }
        activeSince = nil
        phase = .saving
        do {
            let now = try await trustedDate()
            guard attempt == generation else { throw CanonicalSyncError.staleWriter }
            let operation = UUID()
            let reduction: CanonicalSoloReduction
            do {
                reduction = try ProgressStore.reduceCanonicalSolo(snapshot: read.state.snapshot,
                    command: command, operationID: operation, trustedDate: now, activeElapsed: elapsed, firstMazeStroke: firstMazeOrigin != nil, mockScope: mockScope,
                    authorityScope: scope, confirmedEvents: read.state.eventIDs, weeklyBoards: weeklyBoards)
            } catch {
                // A known invalid command never entered the journal. Keep the original
                // active clock and board, unless the checkpoint budget was already missed.
                if attempt == generation, elapsed <= 15 {
                    phase = .ready
                    activeSince = previousClock
                }
                throw error
            }
            var deadline = now.addingTimeInterval(30)
            if let weekly = reduction.session.leagueAttempt?.scored?.weekly {
                deadline = min(deadline, CanonicalCalendar.globalLeague.boundary(of: weekly.week.next.monday))
            } else if reduction.session.leagueAttempt != nil {
                let calendar = CanonicalCalendar.globalLeague
                deadline = min(deadline, calendar.boundary(of: calendar.day(at: now).offset(by: 1)))
            } else if reduction.session.dailyDay != nil,
                      let save = try? JSONDecoder().decode(SaveData.self, from: reduction.snapshot),
                      let zone = save.canonicalTimeZoneID, let calendar = CanonicalCalendar(timeZoneID: zone) {
                deadline = min(deadline, calendar.boundary(of: calendar.day(at: now).offset(by: 1)))
            }
            let incomplete = CanonicalIntent(scope: scope, id: operation, parentRevision: read.state.revision,
                                             writer: writer, fingerprint: Data(), eventIDs: reduction.eventIDs, notAfter: deadline)
            let input = CanonicalPending(intent: incomplete, proposedSnapshot: reduction.snapshot)
            let intent = CanonicalIntent(scope: scope, id: operation, parentRevision: read.state.revision,
                writer: writer, fingerprint: CloudKitCanonicalStorage.digest(try input.fingerprintInput()),
                eventIDs: reduction.eventIDs, notAfter: deadline)
            pendingDisplay = (intent, reduction.session)
            let acknowledged = try await committer.commit(.init(intent: intent, proposedSnapshot: reduction.snapshot))
            guard attempt == generation else { throw CanonicalSyncError.staleWriter }
            guard acknowledged.state.snapshot == reduction.snapshot,
                  try acknowledged.state.receipt(for: intent) != nil else { throw CanonicalSyncError.ambiguousCommit }
            confirmed = acknowledged
            admittedSession = reduction.session
            pendingDisplay = nil
            phase = .ready
            if keepClock, reduction.session.leagueAttempt == nil, !reduction.session.completed, reduction.session.isTimed,
               ClockStart.isRunning(reduction.session) {
                activeSince = clock.now
            }
            if reduction.session.completed, reduction.session.leagueAttempt != nil { scheduleLeagueMirror() }
        } catch {
            // A failed or uncertain write must not expose the candidate. Recovery consults
            // the original journal; no optimistic haptic, solve reward or navigation.
            if attempt == generation, phase != .ready { phase = .blocked; activeSince = nil }
            throw error
        }
    }
}
