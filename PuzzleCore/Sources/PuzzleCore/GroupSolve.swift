import Foundation

/// Several players filling one board together, over SharePlay. One of them orders everybody's
/// commands, so every board stays the same: whoever has had the board longest and is still there.
/// Players can join and leave part way. A newcomer asks for the board and takes the last seat.
public struct GroupSolve: Sendable {
    public enum Message: Codable, Sendable {
        /// A newcomer, or someone who missed a command, asks for the board.
        case needState
        case state(GameSession, sequence: Int, seats: [String], provisional: Bool)
        /// A player's command, for the one in charge to order.
        case request(CanonicalBoardAction)
        /// An ordered command, with the shared clock at that moment.
        case applied(sequence: Int, action: CanonicalBoardAction, elapsed: Double, provisional: Bool)
    }

    public let puzzle: SharedPuzzle
    public let me: String
    public private(set) var session: GameSession
    public private(set) var sequence = 0
    public private(set) var players: Set<String>
    /// Who has the board, longest first. The first one still here is in charge.
    public private(set) var seats: [String]
    /// False until a newcomer has received the board.
    public private(set) var isSynced: Bool
    /// True on a board started afresh because nobody answered. Any first board outranks it.
    public private(set) var isProvisional = false

    /// `starting` is true for the player who opened the activity: they hold the first board.
    public init?(me: String, puzzle: SharedPuzzle, starting: Bool) {
        guard let board = puzzle.puzzle() else { return nil }
        self.me = me
        self.puzzle = puzzle
        session = GameSession(puzzle: board)
        players = [me]
        seats = starting ? [me] : []
        isSynced = starting
    }

    private var inCharge: String? { seats.first(where: players.contains) }
    public var isInCharge: Bool { isSynced && inCharge == me }

    /// The clock starts with the first command, as every solo clock does.
    public var clockRunning: Bool { sequence > 0 && !session.completed }

    /// Messages to send to everyone after the players change.
    public mutating func setPlayers(_ ids: Set<String>) -> [Message] {
        players = ids.union([me])
        if isSynced { seats.removeAll { !players.contains($0) } }
        return isSynced ? [] : [.needState]
    }

    /// Starts a fresh board when whoever held the first one seems to have gone.
    public mutating func restart() {
        guard !isSynced else { return }
        seats = [me]
        isSynced = true
        isProvisional = true
    }

    /// Gives up a board started afresh: the first one turned up after all.
    private mutating func rejoin() -> [Message] {
        isSynced = false
        isProvisional = false
        seats = []
        sequence = 0
        return [.needState]
    }

    /// Shows someone on a board started afresh that the first one is still going, even when it
    /// has no move left to send.
    private mutating func correct(_ sender: String) -> [Message] {
        guard isInCharge else { return [] }
        players.insert(sender)
        if !seats.contains(sender) { seats.append(sender) }
        return [.state(session, sequence: sequence, seats: seats, provisional: false)]
    }

    public mutating func tick() {
        if clockRunning { session.elapsed += 1 }
    }

    /// This player's own command. Returns what to send to everyone.
    public mutating func play(_ action: CanonicalBoardAction) -> [Message] {
        guard isSynced, action.isPlainBoardMove else { return [] }
        return isInCharge ? order(action) : [.request(action)]
    }

    private mutating func order(_ action: CanonicalBoardAction) -> [Message] {
        guard let next = action.played(on: session) else { return [] }
        session = next
        sequence += 1
        return [.applied(sequence: sequence, action: action, elapsed: session.elapsed, provisional: isProvisional)]
    }

    public mutating func receive(_ message: Message, from sender: String) -> [Message] {
        switch message {
        case .needState:
            players.insert(sender)
            seats.removeAll { $0 == sender }
            guard isInCharge else { return [] }
            seats.append(sender)
            return [.state(session, sequence: sequence, seats: seats, provisional: isProvisional)]
        case .state(let board, let number, let order, let provisional):
            // A first board replaces one started afresh, never the other way round.
            let outranks = isSynced && isProvisional && !provisional
            if outranks, !order.contains(me) { return rejoin() }
            if isSynced, provisional, !isProvisional { return correct(sender) }
            guard order.contains(me), order.count <= 64, !isSynced || outranks || number >= sequence,
                  board.puzzle == session.puzzle,
                  board.entries.count == session.puzzle.cellCount,
                  board.notes.count == session.puzzle.cellCount, board.hasValidMazeState,
                  board.history.allSatisfy({ board.entries.indices.contains($0.cell) }),
                  board.elapsed.isFinite, board.elapsed >= 0, board.leagueAttempt == nil else { return [] }
            session = board
            sequence = number
            seats = order
            players.formUnion([sender])
            isSynced = true
            isProvisional = provisional
        case .request(let action):
            guard isInCharge else { return [] }
            return self.order(action)
        case .applied(let number, let action, let elapsed, let provisional):
            if isSynced, isProvisional, !provisional { return rejoin() }
            if isSynced, provisional, !isProvisional { return correct(sender) }
            guard isSynced, provisional == isProvisional, sender == inCharge, number > sequence else { return [] }
            guard number == sequence + 1, let next = action.played(on: session) else {
                isSynced = false
                return [.needState]
            }
            session = next
            sequence = number
            if elapsed.isFinite, elapsed >= 0 { session.elapsed = elapsed }
        }
        return []
    }
}
