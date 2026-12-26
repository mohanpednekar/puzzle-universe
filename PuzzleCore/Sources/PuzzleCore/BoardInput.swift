import Foundation

/// How a drag paints on a nonogram.
public enum PaintMode: String, CaseIterable, Sendable {
    case fill, cross
}

/// Turns taps and buttons into board commands for friend play, where the same command may have to
/// travel to other players. It holds only what is private to this player: the selection, the
/// brush and the input modes.
public struct BoardInput: Equatable, Sendable {
    public var selected: Int?
    public var noteMode = false
    public var paintMode = PaintMode.fill
    /// Shape fit: the piece being placed. Map colouring: the colour in hand.
    public var brush = 1
    private var stroke: Int??

    public init() {}

    /// A tap on the board. Returns the command to run, or nil when the tap only selects.
    public mutating func tap(_ cell: Int, on s: GameSession) -> CanonicalBoardAction? {
        guard !s.completed, s.entries.indices.contains(cell) else { return nil }
        switch s.puzzle.kind {
        case .sudoku, .futoshiki, .latinSquare, .magicSquare, .knightsTour, .skyscrapers, .kropki,
             .jigsawSudoku, .sumCages, .cageMath:
            selected = cell
            return nil
        case .takuzu, .queens, .lightUp, .loneNumbers:
            selected = cell
            guard !s.isGiven(cell) else { return nil }
            let order: [Int?] = [nil, 1, 0]
            let index = order.firstIndex(of: s.entries[cell]) ?? -1
            return .set(cell: cell, value: order[(index + 1) % order.count])
        case .nonogram:
            let target = paintMode == .fill ? 1 : 0
            return toggle(cell, to: target, on: s)
        case .maze:
            return nil // Maze actions name an actual edge, not a cell.
        case .shapeFit, .mapColouring:
            return toggle(cell, to: brush, on: s)
        case .pegSolitaire:
            if s.entries[cell] == 1 {
                selected = cell
                return nil
            }
            guard !s.isGiven(cell) else { return nil }
            let into = s.legalMoves.filter { $0.to == cell }
            guard let move = into.first(where: { $0.from == selected }) ?? (into.count == 1 ? into[0] : nil) else { return nil }
            selected = move.to
            return .move(move)
        case .sowing, .storehouseSowing:
            selected = nil
            let move = PuzzleMove(from: cell, to: cell)
            return s.legalMoves.contains(move) ? .move(move) : nil
        case .slidingTiles:
            selected = nil
            guard let move = s.legalMoves.first(where: { $0.from == cell }) else { return nil }
            return .move(move)
        case .towerOfHanoi, .waterJugs:
            let legal = s.legalMoves
            if let from = selected, from != cell, legal.contains(PuzzleMove(from: from, to: cell)) {
                selected = nil
                return .move(PuzzleMove(from: from, to: cell))
            }
            selected = selected == cell || !legal.contains(where: { $0.from == cell }) ? nil : cell
            return nil
        }
    }

    private mutating func toggle(_ cell: Int, to value: Int, on s: GameSession) -> CanonicalBoardAction? {
        selected = cell
        guard !s.isGiven(cell) else { return nil }
        return .set(cell: cell, value: s.entries[cell] == value ? nil : value)
    }

    /// A drag across nonogram, maze or shape-fit cells: the first cell decides whether the stroke
    /// paints or erases.
    public mutating func paint(_ cell: Int, isFirst: Bool, on s: GameSession) -> CanonicalBoardAction? {
        guard !s.completed, s.entries.indices.contains(cell),
              [.nonogram, .shapeFit].contains(s.puzzle.kind) else { return nil }
        let target: Int
        switch s.puzzle.kind {
        case .shapeFit: target = brush
        default: target = paintMode == .fill ? 1 : 0
        }
        if isFirst { stroke = s.entries[cell] == target ? .some(nil) : .some(target) }
        guard let value = stroke else { return nil }
        selected = cell
        guard !s.isGiven(cell), s.entries[cell] != value else { return nil }
        return .paint(cells: [cell], value: value)
    }

    public mutating func enter(_ value: Int, on s: GameSession) -> CanonicalBoardAction? {
        guard !s.completed, let cell = selected, s.entries.indices.contains(cell), !s.isGiven(cell) else { return nil }
        if noteMode { return .note(cell: cell, value: value) }
        return .set(cell: cell, value: s.entries[cell] == value ? nil : value)
    }

    public func erase(on s: GameSession) -> CanonicalBoardAction? {
        guard !s.completed, let cell = selected, s.entries.indices.contains(cell), !s.isGiven(cell),
              s.entries[cell] != nil else { return nil }
        return .set(cell: cell, value: nil)
    }
}

public extension CanonicalBoardAction {
    /// Friend play has no paid aids: only commands that move the board itself.
    var isPlainBoardMove: Bool {
        switch self {
        case .set, .paint, .mazeDraw, .mazeRemove, .note, .move, .undo: true
        case .hint, .deepenHint, .check, .takeBackMistakes: false
        }
    }

    /// The board after this command, or nil when it isn't allowed here.
    func played(on session: GameSession) -> GameSession? {
        guard isPlainBoardMove else { return nil }
        return try? replay(on: session)
    }

    /// The haptic for a command that went through.
    var haptic: HapticEvent {
        switch self {
        case .set(_, let value): value == nil ? .clear : .place
        case .paint, .mazeDraw: .paint
        case .mazeRemove: .clear
        case .note: .mark
        case .move: .move
        case .undo: .undo
        case .hint, .deepenHint: .hint
        case .check, .takeBackMistakes: .select
        }
    }
}
