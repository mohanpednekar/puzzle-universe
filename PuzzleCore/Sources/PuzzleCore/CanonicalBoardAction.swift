import Foundation

/// Online commands operate on the acknowledged board; no client-supplied solved board or
/// balance is accepted. Selection, paint palette and view visibility are not board changes.
public enum CanonicalBoardAction: Codable, Equatable, Sendable {
    case set(cell: Int, value: Int?)
    case paint(cells: [Int], value: Int?)
    case mazeDraw(cells: [Int])
    case mazeRemove(MazeEdge)
    case note(cell: Int, value: Int)
    case move(PuzzleMove)
    case undo
    case hint
    case deepenHint
    case check
    /// Accepts what the last Check found. The Photon was paid for the Check itself.
    case takeBackMistakes

    public var photonCost: Int {
        switch self {
        case .hint: TokenBank.perHint
        case .check: TokenBank.perCheck
        default: 0
        }
    }

    /// This command is deliberately board-only. A separate admitted-time checkpoint accounts
    /// elapsed time; never accept a wall-clock interval from an arbitrary view.
    public func replay(on original: GameSession, admittedLeague: Bool = false) throws -> GameSession {
        guard !original.completed, (original.leagueAttempt == nil || admittedLeague),
              original.puzzle.size > 0, original.puzzle.size <= 100,
              original.entries.count == original.puzzle.cellCount,
              original.notes.count == original.puzzle.cellCount,
              original.puzzle.givens.count == original.puzzle.cellCount,
              original.puzzle.solution.count == original.puzzle.cellCount,
              original.history.allSatisfy({ original.entries.indices.contains($0.cell) }),
              original.hasValidMazeState else {
            throw CanonicalSyncError.invalidIntent
        }
        if original.leagueAttempt != nil {
            // Never allow paid help in competition, even through a direct command.
            switch self {
            case .hint, .deepenHint, .check, .takeBackMistakes: throw CanonicalSyncError.invalidIntent
            default: break
            }
        }
        var session = original
        let puzzle = session.puzzle
        func valid(_ cell: Int, _ value: Int?) -> Bool {
            puzzle.givens.indices.contains(cell) && !puzzle.kind.isMoveBased &&
            (value.map { puzzle.symbols.contains($0) } ?? true)
        }

        switch self {
        case let .set(cell, value):
            guard valid(cell, value) else { throw CanonicalSyncError.invalidIntent }
            let changed = puzzle.kind == .mapColouring
                ? session.setRegion(of: cell, to: value) : session.set(cell, to: value)
            guard changed else { throw CanonicalSyncError.invalidIntent }
        case let .paint(cells, value):
            guard puzzle.kind != .maze, puzzle.kind != .mapColouring, !cells.isEmpty, cells.count <= puzzle.cellCount,
                  Set(cells).count == cells.count,
                  cells.allSatisfy({ valid($0, value) && !session.isGiven($0) }) else {
                throw CanonicalSyncError.invalidIntent
            }
            session.beginBatch()
            var changed = false
            for cell in cells where !session.completed {
                if session.set(cell, to: value) { changed = true }
            }
            session.endBatch()
            guard changed else { throw CanonicalSyncError.invalidIntent }
        case let .mazeDraw(cells):
            guard session.drawMaze(cells) else { throw CanonicalSyncError.invalidIntent }
        case let .mazeRemove(edge):
            guard session.removeMaze(edge) else { throw CanonicalSyncError.invalidIntent }
        case let .note(cell, value):
            guard valid(cell, value), puzzle.kind.usesNumberPad,
                  session.toggleNote(value, at: cell) else { throw CanonicalSyncError.invalidIntent }
        case let .move(move):
            guard puzzle.kind.isMoveBased, session.legalMoves.contains(move),
                  session.make(move) else { throw CanonicalSyncError.invalidIntent }
        case .undo:
            guard session.undo() != nil else { throw CanonicalSyncError.invalidIntent }
        case .hint:
            guard session.nextHint != nil else { throw CanonicalSyncError.invalidIntent }
            session.recordHint()
        case .deepenHint:
            guard session.nextHint != nil else { throw CanonicalSyncError.invalidIntent }
            session.recordHint(deepening: true)
        case .check:
            session.check()
        case .takeBackMistakes:
            guard session.takeBackMistakes() > 0 else { throw CanonicalSyncError.invalidIntent }
        }
        return session
    }
}
