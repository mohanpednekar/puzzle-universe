import Foundation

/// What a Check found: the wrong entries (or, on move puzzles, the moves to step back) and
/// the seconds that putting them right would add.
public struct CheckFinding: Hashable, Sendable {
    public let count: Int
    public let seconds: Int
}

/// The player's progress on one puzzle: entries, pencil notes, undo history and stats.
/// Pure value type so it can be saved, restored and unit-tested without UI.
public struct GameSession: Codable, Hashable, Sendable {
    public struct Move: Codable, Hashable, Sendable {
        public let cell: Int
        public let oldValue: Int?
        public let oldNotes: Set<Int>
        /// Moves sharing a group are undone together (e.g. one drag stroke).
        public let group: Int
        var mazeEdge: MazeEdge? = nil
        var mazeWasDrawn: Bool? = nil
    }

    public let puzzle: Puzzle
    /// Stored with the session so Continue retains the original daily identity.
    /// Optional for compatibility with saves from the first app version.
    public private(set) var dailyDay: DayKey?
    /// The pack level this game belongs to, if it was opened from a puzzle pack.
    /// Optional for compatibility with saves from before packs existed.
    public private(set) var packLevel: PackLevelRef?
    /// The league try this game is, if any. League games have no hints and no Check.
    /// Optional for compatibility with saves from before leagues existed.
    public private(set) var leagueAttempt: LeagueAttempt?
    public private(set) var entries: [Int?]
    public private(set) var notes: [Set<Int>]
    public private(set) var history: [Move] = []
    public private(set) var hintsUsed = 0
    /// Checks run and mistakes made (see `mistakesMade`). Optional so older saves still decode.
    private var checksCount: Int?
    private var openedCount: Int?
    private var mistakesCount: Int?
    /// Cells changed by the latest move, settled as right or wrong when the player moves on.
    private var pendingCells: [Int]?
    private var batchTouched: Bool?
    /// Optional for older saves: successful manual Undo actions, not reverted cells.
    private var manualUndoCount: Int?
    /// Successful piece moves ever made, including moves later undone. New scored games
    /// use this counter; older sessions retain their history-based fallback.
    private var scoringMoveCount: Int?
    /// Times the player has gone back to an earlier entry or move: each adds a second more
    /// than the one before, for the whole game. Optional for older saves.
    private var takeBackCount: Int?
    /// The cells filled by the latest move that put an entry on the board: taking those back
    /// is free. Optional for older saves.
    private var lastEntryCells: Set<Int>?
    private var lastEntryGroup: Int?
    /// On boards where a tap steps through a value on the way to a mark, the latest entry
    /// before the cell just filled from empty.
    private var entryBeforeLast: Set<Int>?
    /// One stroke or region adds its time once.
    private var penalisedGroup: Int?
    /// A Check has been paid for and the board hasn't changed since.
    private var checkOpen: Bool?
    private var frozenUndoMultiplier: Int?
    public var elapsed: TimeInterval = 0
    public private(set) var completed = false
    private var nextGroup = 0
    private var batching = false
    private var drawnMazeEdges: [MazeEdge]?
    private var mazeRemovalCount: Int?
    private var pendingMazeEdges: [MazeEdge]?

    public var mazeEdges: Set<MazeEdge> {
        guard puzzle.kind == .maze else { return [] }
        return drawnMazeEdges.map(Set.init) ?? MazePath.legacyEdges(in: puzzle, entries: entries)
    }

    public var mazeRemovals: Int {
        min(1_000_000, max(0, mazeRemovalCount ?? (takeBacks + (takeBacks > 0 || undoCount > 0 ? 1 : 0))))
    }
    public var nextMazeRemovalPenaltySeconds: Int { mazeRemovals * undoMultiplier }

    /// Validate literal topology and the complete reversible history before a board
    /// can be replayed, including loaded/cross-device data. A legacy prefix may
    /// precede explicit edges, but can never share their group or reappear later.
    public var hasValidMazeState: Bool {
        guard puzzle.kind == .maze else {
            return drawnMazeEdges == nil && mazeRemovalCount == nil && pendingMazeEdges == nil
        }
        guard (2...100).contains(puzzle.size), entries.count == puzzle.cellCount,
              puzzle.givens.count == puzzle.cellCount, notes.count == puzzle.cellCount,
              history.count <= 100_000, (0...1_000_000).contains(nextGroup),
              mazeRemovalCount.map({ (0...1_000_000).contains($0) }) ?? true,
              mazeEdges.allSatisfy({ MazePath.isOpen($0, in: puzzle) }) else { return false }
        let groups = history.map(\.group)
        guard groups.allSatisfy({ $0 > 0 && $0 <= nextGroup }),
              zip(groups, groups.dropFirst()).allSatisfy({ $0.0 <= $0.1 }) else { return false }
        guard let drawn = drawnMazeEdges else {
            return history.allSatisfy { $0.mazeEdge == nil && $0.mazeWasDrawn == nil }
                && pendingMazeEdges == nil
        }
        guard mazeRemovalCount != nil, drawn.count == mazeEdges.count,
              entries == mazeEntries(for: mazeEdges),
              completed == (!mazeEdges.isEmpty && mazeEdges == MazePath.edges(in: MazePath.solution(in: puzzle))) else { return false }

        var position = mazeEdges
        var index = history.count
        var sawLegacy = false
        while index > 0 {
            let group = history[index - 1].group
            let end = index
            while index > 0, history[index - 1].group == group { index -= 1 }
            let moves = history[index..<end]
            guard let first = moves.first else { return false }
            if first.mazeEdge == nil {
                guard moves.allSatisfy({ $0.mazeEdge == nil && $0.mazeWasDrawn == nil }) else { return false }
                sawLegacy = true
                continue
            }
            guard !sawLegacy, let wasDrawn = first.mazeWasDrawn else { return false }
            var groupEdges = Set<MazeEdge>()
            for move in moves {
                guard let edge = move.mazeEdge, move.mazeWasDrawn == wasDrawn,
                      MazePath.isOpen(edge, in: puzzle), groupEdges.insert(edge).inserted,
                      move.cell == (isGiven(edge.from) ? edge.to : edge.from),
                      move.oldNotes.isEmpty, position.contains(edge) != wasDrawn else { return false }
                if wasDrawn { position.insert(edge) } else { position.remove(edge) }
            }
        }
        guard sawLegacy || position.isEmpty else { return false }
        if let pending = pendingMazeEdges {
            guard Set(pending).count == pending.count, Set(pending).isSubset(of: mazeEdges) else { return false }
            if !pending.isEmpty {
                guard let last = history.last, last.mazeWasDrawn == false,
                      Set(history.reversed().prefix(while: { $0.group == last.group }).compactMap(\.mazeEdge)) == Set(pending)
                else { return false }
            }
        }
        return true
    }

    private func sortedMazeEdges(_ edges: Set<MazeEdge>) -> [MazeEdge] {
        edges.sorted { ($0.from, $0.to) < ($1.from, $1.to) }
    }

    private func mazeEntries(for edges: Set<MazeEdge>) -> [Int?] {
        var next = puzzle.startEntries
        for edge in edges { next[edge.from] = 1; next[edge.to] = 1 }
        return next
    }

    /// Migrate historical cell marks exactly as they were rendered, only at the first
    /// changed edge. Old cell-level Undo cannot be replayed as a literal edge command.
    private mutating func prepareMazeEdit() {
        if drawnMazeEdges == nil {
            drawnMazeEdges = sortedMazeEdges(mazeEdges)
            mazeRemovalCount = min(1_000_000, max(0, takeBacks + (takeBacks > 0 || undoCount > 0 ? 1 : 0)))
        }
    }

    @discardableResult
    public mutating func drawMaze(_ cells: [Int]) -> Bool {
        guard puzzle.kind == .maze, !completed, cells.count >= 2, cells.count <= 8192,
              cells.allSatisfy({ entries.indices.contains($0) }) else { return false }
        let path = zip(cells, cells.dropFirst()).map { MazeEdge($0.0, $0.1) }
        guard path.allSatisfy({ MazePath.isOpen($0, in: puzzle) }) else { return false }
        let additions = Set(path).subtracting(mazeEdges)
        return editMaze(adding: additions, removing: [])
    }

    @discardableResult
    public mutating func removeMaze(_ edge: MazeEdge) -> Bool {
        guard puzzle.kind == .maze, mazeEdges.contains(edge), MazePath.isOpen(edge, in: puzzle) else { return false }
        return editMaze(adding: [], removing: [edge])
    }

    private mutating func editMaze(adding: Set<MazeEdge>, removing: Set<MazeEdge>) -> Bool {
        guard !completed, hasValidMazeState, nextGroup < 1_000_000,
              history.count <= 100_000 - adding.count - removing.count,
              mazeRemovals <= 1_000_000 - removing.count,
              !adding.isEmpty || !removing.isEmpty else { return false }
        prepareMazeEdit()
        var edges = mazeEdges
        nextGroup += 1
        for edge in adding.union(removing).sorted(by: { ($0.from, $0.to) < ($1.from, $1.to) }) {
            let cell = isGiven(edge.from) ? edge.to : edge.from
            history.append(Move(cell: cell, oldValue: entries[cell], oldNotes: [], group: nextGroup,
                                mazeEdge: edge, mazeWasDrawn: edges.contains(edge)))
            if removing.contains(edge) { edges.remove(edge) } else { edges.insert(edge) }
        }
        if let pending = pendingMazeEdges, pending.contains(where: {
            edges.contains($0) && !MazePath.edges(in: MazePath.solution(in: puzzle)).contains($0)
        }) { mistakesCount = mistakesMade + 1 }
        pendingMazeEdges = sortedMazeEdges(adding)
        mazeRemovalCount = min(1_000_000, mazeRemovals + removing.count)
        drawnMazeEdges = sortedMazeEdges(edges)
        entries = mazeEntries(for: edges)
        checkOpen = nil
        checkCompletion()
        return true
    }

    private var mazeUndoRemovals: Int {
        guard canUndo, let group = history.last?.group else { return 0 }
        return history.reversed().prefix(while: { $0.group == group })
            .filter { $0.mazeWasDrawn == false && $0.mazeEdge.map { mazeEdges.contains($0) } == true }.count
    }

    private mutating func undoMaze() -> Int? {
        guard canUndo, hasValidMazeState, drawnMazeEdges != nil, let group = history.last?.group else { return nil }
        let removed = mazeUndoRemovals
        guard mazeRemovals <= 1_000_000 - removed else { return nil }
        var edges = mazeEdges
        var cell: Int?
        while let move = history.last, move.group == group {
            guard let edge = move.mazeEdge, let wasDrawn = move.mazeWasDrawn else { return nil }
            history.removeLast()
            if wasDrawn { edges.insert(edge) } else { edges.remove(edge) }
            cell = move.cell
        }
        pendingMazeEdges = nil
        mazeRemovalCount = min(1_000_000, mazeRemovals + removed)
        manualUndoCount = min(1_000_000, undoCount + 1)
        drawnMazeEdges = sortedMazeEdges(edges)
        entries = mazeEntries(for: edges)
        checkOpen = nil
        return cell
    }

    public init(puzzle: Puzzle, dailyDay: DayKey? = nil, packLevel: PackLevelRef? = nil,
                leagueAttempt: LeagueAttempt? = nil) {
        self.puzzle = puzzle
        self.dailyDay = dailyDay
        self.packLevel = packLevel
        self.leagueAttempt = leagueAttempt
        entries = puzzle.startEntries
        notes = Array(repeating: [], count: puzzle.cellCount)
        scoringMoveCount = 0
        if puzzle.kind == .maze { drawnMazeEdges = []; mazeRemovalCount = 0 }
    }

    /// Reassociate an old saved daily puzzle when opened through its dated daily card.
    public mutating func identifyDaily(_ day: DayKey) {
        dailyDay = dailyDay ?? day
    }

    /// Expeditions are unhurried: no clock, so nothing to add time to either.
    public var isTimed: Bool { packLevel.map { !Expedition.isExpedition($0.packID) } ?? true }

    public func isGiven(_ cell: Int) -> Bool { puzzle.givens[cell] != nil }

    public var conflicts: Set<Int> {
        if puzzle.kind == .maze {
            return Set(entries.indices.filter { cell in
                mazeEdges.filter { $0.from == cell || $0.to == cell }.count > (isGiven(cell) ? 1 : 2)
            })
        }
        return Rules.conflicts(in: puzzle, entries: entries)
    }

    /// Rule groups (see `Rules.groups(of:)`) that are currently complete and valid.
    public var completedGroups: Set<Int> { Rules.completedGroups(in: puzzle, entries: entries) }

    public var canUndo: Bool { !history.isEmpty && !completed && (puzzle.kind != .maze || (history.last?.mazeEdge != nil && hasValidMazeState)) }

    // Defensive bound for corrupt saves, well beyond real play.
    public var undoCount: Int { min(1_000_000, max(0, manualUndoCount ?? 0)) }
    private var undoMultiplier: Int {
        guard isTimed else { return 0 }
        if let league = leagueAttempt?.league { return LeagueRules.undoPenaltyMultiplier(in: league) }
        return leagueAttempt == nil ? 1 : min(4, max(1, frozenUndoMultiplier ?? 1))
    }

    /// Older league attempts have no league ID. Freeze the week's rank on first opening.
    public mutating func identifyLegacyUndoLeague(_ league: League) {
        guard let attempt = leagueAttempt, attempt.league == nil, frozenUndoMultiplier == nil else { return }
        frozenUndoMultiplier = LeagueRules.undoPenaltyMultiplier(in: league)
    }

    /// What the next Undo adds: nothing for the latest entry or move, or a note.
    public var nextUndoPenaltySeconds: Int {
        if puzzle.kind == .maze {
            let n = Int64(mazeUndoRemovals), previous = Int64(mazeRemovals)
            guard previous + n <= 1_000_000 else { return 0 }
            let seconds = (n * previous + n * (n - 1) / 2) * Int64(undoMultiplier)
            return Int(clamping: seconds)
        }
        return undoTakesBackEarlier ? takeBackSeconds : 0
    }
    /// What erasing or overwriting `cell` with `value` (nil erases) adds: nothing for an empty
    /// cell, a mark or the latest entry.
    public func editPenaltySeconds(_ cell: Int, to value: Int?) -> Int {
        guard !completed, entries.indices.contains(cell), !isGiven(cell),
              takesBackEarlier(cell, becoming: value) else { return 0 }
        return takeBackSeconds
    }
    public var undoPenaltySeconds: TimeInterval {
        if puzzle.kind == .maze {
            let n = Double(mazeRemovals)
            return n * (n - 1) / 2 * Double(undoMultiplier)
        }
        let n = Double(takeBacks)
        return n * (n + 1) / 2 * Double(undoMultiplier)
    }

    // Saves from before this added 0, 1, 2… seconds for each Undo.
    private var takeBacks: Int { min(1_000_000, max(0, takeBackCount ?? undoCount - 1)) }
    private var takeBackSeconds: Int { (takeBacks + 1) * undoMultiplier }
    /// Recorded time, separate from the actual clock.
    public var effectiveElapsed: TimeInterval { elapsed + undoPenaltySeconds }

    /// Fraction of player-fillable cells that currently hold the right value. For move-based
    /// kinds: the share of pegs taken, or of seeds in the store.
    public var progress: Double {
        if puzzle.kind == .maze {
            let solution = MazePath.edges(in: MazePath.solution(in: puzzle))
            return solution.isEmpty ? 0 : Double(mazeEdges.intersection(solution).count) / Double(solution.count + mazeEdges.subtracting(solution).count)
        }
        if puzzle.kind == .pegSolitaire {
            let start = puzzle.startEntries.filter { $0 == 1 }.count
            let now = entries.filter { $0 == 1 }.count
            return start > 1 ? Double(start - now) / Double(start - 1) : 1
        }
        if puzzle.kind == .storehouseSowing, let store = StorehouseSowing.path(puzzle.size).first {
            let total = puzzle.solution[store]
            return total > 0 ? Double(entries[store] ?? 0) / Double(total) : 1
        }
        if puzzle.kind == .sowing, let store = Sowing.ring(puzzle.size).first {
            let total = puzzle.solution[store]
            return total > 0 ? Double(entries[store] ?? 0) / Double(total) : 1
        }
        let open = (0..<puzzle.cellCount).filter { !isGiven($0) }
        guard !open.isEmpty else { return 1 }
        let right = open.filter { cellIsCorrect($0) }.count
        return Double(right) / Double(open.count)
    }

    func cellIsCorrect(_ cell: Int) -> Bool {
        if [.nonogram, .maze, .queens, .lightUp, .loneNumbers].contains(puzzle.kind) {
            // Crossed (nonogram, queens, light up), kept (lone numbers), blank and off-path all mean "empty".
            return (entries[cell] == 1) == (puzzle.solution[cell] == 1)
        }
        return entries[cell] == puzzle.solution[cell]
    }

    // MARK: Editing

    // MARK: Moves (peg solitaire, sowing)

    /// Moves made so far: each one is a single undo step.
    public var movesMade: Int {
        guard puzzle.kind.isMoveBased else { return 0 }
        return Set(history.map(\.group)).count
    }

    /// Actual meaningfully executed piece moves, not selections, notes or Undo presses.
    /// Undo removes an active move but never rewrites the number already performed.
    public var meaningfulMovesMade: Int {
        guard puzzle.kind.isMoveBased else { return 0 }
        return min(1_000_000, max(0, scoringMoveCount ?? (movesMade + undoCount)))
    }

    /// Moves still allowed, for kinds with a limit.
    public var movesLeft: Int? { puzzle.moveLimit.map { max(0, $0 - movesMade) } }

    public var legalMoves: [PuzzleMove] {
        guard !completed, movesLeft != 0 else { return [] }
        return MoveRules.legalMoves(in: puzzle, entries: entries)
    }

    /// Not solved and no move can be made: the player has to undo.
    public var isStuck: Bool { puzzle.kind.isMoveBased && !completed && legalMoves.isEmpty }

    /// Makes a move (a jump or a sowing) as one undo step. Returns true if it was allowed.
    @discardableResult
    public mutating func make(_ move: PuzzleMove) -> Bool {
        guard !completed, movesLeft != 0,
              let next = MoveRules.result(of: move, in: puzzle, entries: entries) else { return false }
        scoringMoveCount = min(1_000_000, meaningfulMovesMade + 1)
        nextGroup += 1
        for cell in 0..<puzzle.cellCount where next[cell] != entries[cell] {
            history.append(Move(cell: cell, oldValue: entries[cell], oldNotes: notes[cell], group: nextGroup))
            entries[cell] = next[cell]
        }
        lastEntryGroup = nextGroup
        checkOpen = nil
        checkCompletion()
        if isStuck { mistakesCount = mistakesMade + 1 } // A move with nothing left after it.
        return true
    }

    /// Whether the position can still be finished (within the moves left).
    public var canStillFinish: Bool {
        completed || MoveRules.nextMove(in: puzzle, entries: entries, movesMade: movesMade) != nil
    }

    /// Starts grouping subsequent edits into a single undo step.
    public mutating func beginBatch() {
        nextGroup += 1
        batching = true
        batchTouched = false
    }

    public mutating func endBatch() {
        batching = false
    }

    private mutating func record(_ cell: Int, sameGroup: Bool = false) {
        if !batching && !sameGroup { nextGroup += 1 }
        history.append(Move(cell: cell, oldValue: entries[cell], oldNotes: notes[cell], group: nextGroup))
    }

    /// Sets (or clears, with nil) a cell. Returns true if anything changed.
    @discardableResult
    public mutating func set(_ cell: Int, to value: Int?) -> Bool {
        guard puzzle.kind != .maze, !completed, !isGiven(cell), entries[cell] != value else { return false }
        checkOpen = nil
        trackEdit(cell)
        record(cell)
        if takesBackEarlier(cell, becoming: value) && penalisedGroup != nextGroup {
            takeBackCount = takeBacks + 1
            penalisedGroup = nextGroup
        }
        trackLastEntry(cell, to: value)
        entries[cell] = value
        if value != nil { notes[cell] = [] }
        if let v = value, puzzle.kind.usesNumberPad {
            clearNotes(v, peersOf: cell)
        }
        checkCompletion()
        return true
    }

    /// Map colouring: colours (or clears, with nil) every cell of `cell`'s region as one move.
    @discardableResult
    public mutating func setRegion(of cell: Int, to value: Int?) -> Bool {
        let regions = puzzle.regions
        guard regions.indices.contains(cell), !completed, !isGiven(cell) else { return false }
        let cells = (0..<puzzle.cellCount).filter { regions[$0] == regions[cell] && entries[$0] != value }
        guard !cells.isEmpty else { return false }
        beginBatch()
        for c in cells { set(c, to: value) }
        endBatch()
        return true
    }

    /// Takuzu/Nonogram tap behaviour: cycle through empty → first symbol → second symbol → empty.
    @discardableResult
    public mutating func cycle(_ cell: Int, order: [Int?]) -> Bool {
        let current = entries[cell]
        let index = order.firstIndex(where: { $0 == current }) ?? -1
        return set(cell, to: order[(index + 1) % order.count])
    }

    @discardableResult
    public mutating func toggleNote(_ value: Int, at cell: Int) -> Bool {
        guard puzzle.kind != .maze, !completed, !isGiven(cell), entries[cell] == nil else { return false }
        record(cell)
        if notes[cell].contains(value) { notes[cell].remove(value) } else { notes[cell].insert(value) }
        return true
    }

    // MARK: Taking back earlier entries

    /// Crosses and circles are annotations, like pencil notes: changing them adds no time.
    private func isEntry(_ value: Int?) -> Bool {
        guard let value else { return false }
        return value != 0 || ![.nonogram, .queens, .lightUp, .loneNumbers].contains(puzzle.kind)
    }

    private func takesBackEarlier(_ cell: Int, becoming value: Int?) -> Bool {
        isEntry(entries[cell]) && entries[cell] != value && !(lastEntryCells ?? []).contains(cell)
    }

    private var undoTakesBackEarlier: Bool {
        guard canUndo, let group = history.last?.group else { return false }
        if puzzle.kind.isMoveBased { return group != lastEntryGroup }
        var restored: [Int: Int?] = [:]
        for move in history.reversed() {
            guard move.group == group else { break }
            restored.updateValue(move.oldValue, forKey: move.cell)
        }
        return restored.contains { takesBackEarlier($0.key, becoming: $0.value) }
    }

    private mutating func trackLastEntry(_ cell: Int, to value: Int?) {
        let before = entryBeforeLast
        entryBeforeLast = nil
        if isEntry(value) {
            if lastEntryGroup == nextGroup {
                lastEntryCells = (lastEntryCells ?? []).union([cell])
                return
            }
            if entries[cell] == nil && [.queens, .lightUp, .loneNumbers].contains(puzzle.kind) {
                entryBeforeLast = lastEntryCells ?? []
            }
            lastEntryCells = [cell]
            lastEntryGroup = nextGroup
        } else if value != nil, let before, lastEntryCells == [cell] {
            // A queen or bulb only passed through to reach a cross was never an entry: the
            // one before it is still latest, and this square is still being tried.
            lastEntryCells = before.union([cell])
            lastEntryGroup = nil
        }
    }

    @discardableResult
    public mutating func undo() -> Int? {
        if puzzle.kind == .maze { return undoMaze() }
        let earlier = undoTakesBackEarlier
        guard let cell = restoreLastMove() else { return nil }
        checkOpen = nil
        takeBackCount = takeBacks + (earlier ? 1 : 0) // Before `undoCount` moves on.
        manualUndoCount = min(1_000_000, undoCount + 1)
        return cell
    }

    /// Check is a separate paid aid; its internal rewind isn't manual Undo.
    private mutating func restoreLastMove() -> Int? {
        guard canUndo, let group = history.last?.group else { return nil }
        entryBeforeLast = nil
        var cell: Int?
        while let move = history.last, move.group == group {
            history.removeLast()
            entries[move.cell] = move.oldValue
            notes[move.cell] = move.oldNotes
            cell = move.cell
        }
        return cell
    }

    /// The easiest next step from here, as a hint that points at it without taking it: where
    /// to look, then which rule applies. It never changes the board (see `Hints`).
    public var nextHint: Hint? { leagueAttempt == nil ? Hints.next(for: self) : nil }

    /// Counts a hint the player opened. Each tap counts: the first shows where to look, the
    /// second names the rule. `deepening` marks the second tap on the same hint, so
    /// `hintsOpened` counts each hint once.
    public mutating func recordHint(deepening: Bool = false) {
        guard !completed, leagueAttempt == nil else { return }
        let opened = hintsOpened
        hintsUsed += 1
        openedCount = deepening ? opened : opened + 1
    }

    /// Different hints the player opened, however far (older saves: every tap).
    public var hintsOpened: Int { openedCount ?? hintsUsed }

    // MARK: Check

    /// Counts a Check and says what putting the board right would take, leaving it as it is:
    /// taking that out is the player's choice (`takeBackMistakes`). League games have no Check.
    @discardableResult
    public mutating func check() -> CheckFinding? {
        guard leagueAttempt == nil, !completed, puzzle.kind != .maze || hasValidMazeState else { return nil }
        settlePending()
        checksCount = checksUsed + 1
        checkOpen = true
        return checkFinding
    }

    /// A paid Check still applies: the board hasn't changed, so showing its result again is free.
    public var checkIsOpen: Bool { checkOpen == true && !completed }

    /// What the last Check found, until the board changes. Nil when nothing is wrong.
    public var checkFinding: CheckFinding? {
        guard checkOpen == true, !completed else { return nil }
        var trial = self
        let count = trial.removeMistakes()
        guard count > 0 else { return nil }
        let seconds = max(0, trial.undoPenaltySeconds - undoPenaltySeconds)
        if puzzle.kind == .maze { return CheckFinding(count: count, seconds: seconds >= Double(Int.max) ? Int.max : Int(seconds)) }
        return CheckFinding(count: count, seconds: Int(seconds))
    }

    /// Takes out what a Check found, adding the time that doing it by hand would add.
    /// Returns the wrong entries removed, or for move-based kinds the moves taken back.
    @discardableResult
    public mutating func takeBackMistakes() -> Int {
        guard checkOpen == true, puzzle.kind != .maze || hasValidMazeState else { return 0 }
        checkOpen = nil
        return removeMistakes()
    }

    /// A Check accepted at once, for tools and tests.
    @discardableResult
    public mutating func clearMistakes() -> Int {
        check()
        return takeBackMistakes()
    }

    private mutating func removeMistakes() -> Int {
        if puzzle.kind == .maze {
            let wrong = mazeEdges.subtracting(MazePath.edges(in: MazePath.solution(in: puzzle)))
            return editMaze(adding: [], removing: wrong) ? wrong.count : 0
        }
        if puzzle.kind.isMoveBased {
            var undone = 0
            while !canStillFinish {
                let earlier = undoTakesBackEarlier
                guard restoreLastMove() != nil else { break }
                if earlier { takeBackCount = takeBacks + 1 }
                undone += 1
            }
            return undone
        }
        if puzzle.kind == .mapColouring {
            // A wrong region is one mistake, however many cells it covers.
            var wrongRegions: [Int: Int] = [:]
            for cell in 0..<puzzle.cellCount where !isGiven(cell) && entries[cell] != nil && !cellIsCorrect(cell) {
                wrongRegions[puzzle.regions[cell]] = cell
            }
            for region in wrongRegions.keys.sorted() {
                if let cell = wrongRegions[region] { setRegion(of: cell, to: nil) }
            }
            return wrongRegions.count
        }
        var removed = 0
        for cell in 0..<puzzle.cellCount where !isGiven(cell) && entries[cell] != nil && !cellIsCorrect(cell) {
            if puzzle.kind == .nonogram && entries[cell] == 0 && puzzle.solution[cell] == 0 { continue }
            set(cell, to: nil)
            removed += 1
        }
        return removed
    }

    private mutating func clearNotes(_ value: Int, peersOf cell: Int) {
        let n = puzzle.size
        if puzzle.kind == .magicSquare || puzzle.kind == .knightsTour {
            // Every number appears once on the whole board.
            for other in 0..<puzzle.cellCount { clearPeerNote(value, at: other) }
            return
        }
        let r = cell / n, c = cell % n
        for k in 0..<n {
            clearPeerNote(value, at: r * n + k)
            clearPeerNote(value, at: k * n + c)
        }
        if puzzle.kind == .sudoku {
            let r0 = (r / 3) * 3, c0 = (c / 3) * 3
            for dr in 0..<3 { for dc in 0..<3 { clearPeerNote(value, at: (r0 + dr) * n + c0 + dc) } }
        }
        // Jigsaw regions, sum-cage boxes and sum cages also hold each number once.
        var groups: [[Int]] = []
        switch puzzle.kind {
        case .jigsawSudoku: groups = Regions.groups(puzzle.layout ?? [])
        case .sumCages: groups = SumCages.boxes(n) + (puzzle.cages ?? []).map(\.cells)
        default: break
        }
        for group in groups where group.contains(cell) {
            for other in group { clearPeerNote(value, at: other) }
        }
    }

    private mutating func clearPeerNote(_ value: Int, at cell: Int) {
        guard notes[cell].contains(value) else { return }
        // The automatic note cleanup belongs to the same move as the entry.
        record(cell, sameGroup: true)
        notes[cell].remove(value)
    }

    // MARK: Mistakes

    /// Checks the player has run on this puzzle.
    public var checksUsed: Int { checksCount ?? 0 }

    /// Wrong entries the player moved on from. A wrong value only counts once the player leaves
    /// it standing and touches another cell (or runs a check), so cycling a cell through its
    /// values, or fixing a slip straight away, is never a mistake. For move puzzles, each move
    /// that leaves nothing left to do counts.
    public var mistakesMade: Int { mistakesCount ?? 0 }

    private mutating func trackEdit(_ cell: Int) {
        let pending = pendingCells ?? []
        // Every cell of one batch (a drag stroke, a region colour) belongs to the same move.
        let sameMove = pending.contains(cell) || (batching && batchTouched == true)
        if !sameMove {
            settlePending()
        }
        if batching { batchTouched = true }
        if !(pendingCells ?? []).contains(cell) { pendingCells = (pendingCells ?? []) + [cell] }
    }

    private mutating func settlePending() {
        if puzzle.kind == .maze {
            let correct = MazePath.edges(in: MazePath.solution(in: puzzle))
            if (pendingMazeEdges ?? []).contains(where: { mazeEdges.contains($0) && !correct.contains($0) }) {
                mistakesCount = mistakesMade + 1
            }
            pendingMazeEdges = nil
            return
        }
        let wrong = (pendingCells ?? []).contains { entries[$0] != nil && !cellIsCorrect($0) }
        if wrong { mistakesCount = mistakesMade + 1 }
        pendingCells = nil
    }

    private mutating func checkCompletion() {
        if puzzle.kind == .maze {
            let solution = MazePath.edges(in: MazePath.solution(in: puzzle))
            completed = !solution.isEmpty && mazeEdges == solution
            return
        }
        completed = (0..<puzzle.cellCount).allSatisfy { isGiven($0) || cellIsCorrect($0) }
            && (puzzle.moveLimit.map { movesMade <= $0 } ?? true)
    }
}

extension GameSession {
    /// A session played to the finish: grids filled in from the answer, move puzzles replayed
    /// one hinted move at a time (`MoveRules.nextMove`). For tests and previews.
    public static func finished(_ puzzle: Puzzle, dailyDay: DayKey? = nil, packLevel: PackLevelRef? = nil) -> GameSession {
        var session = GameSession(puzzle: puzzle, dailyDay: dailyDay, packLevel: packLevel)
        if puzzle.kind == .maze {
            session.drawMaze(MazePath.solution(in: puzzle))
        } else if puzzle.kind.isMoveBased {
            while !session.completed,
                  let move = MoveRules.nextMove(in: puzzle, entries: session.entries, movesMade: session.movesMade) {
                session.make(move)
            }
        } else {
            for cell in 0..<puzzle.cellCount where puzzle.givens[cell] == nil {
                session.set(cell, to: puzzle.solution[cell])
            }
        }
        return session
    }
}
