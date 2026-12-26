import Foundation

/// How far a hint has been opened. The first tap shows where to look; the second names the rule
/// that decides the next step there. Neither ever shows the answer.
public enum HintDepth: Int, Codable, Hashable, Sendable, Comparable {
    case look = 1
    case rule = 2

    public static func < (a: HintDepth, b: HintDepth) -> Bool { a.rawValue < b.rawValue }
}

/// A nudge toward the easiest next step. It points at a part of the board and names the rule
/// that applies there, but never places a value or makes a move: the player still does that.
///
/// Every hint comes from the same logic the generators use to prove puzzles fair (singles,
/// line solving, forced moves, the solvers of the move puzzles), so it is always right.
public struct Hint: Hashable, Sendable {
    /// The kind of step a hint points at, roughly from easiest to hardest.
    public enum Step: String, Hashable, Sendable {
        /// An entry that can't be part of the solution.
        case mistake
        /// Move puzzles: the position can't be finished any more.
        case cannotFinish
        /// The last gap in a row, column, box or line.
        case lastCell
        /// A missing number fits only one cell of a group.
        case onlyPlace
        /// Only one number fits a cell.
        case onlyNumber
        /// Binary puzzle: a pair or a gap decides its neighbour (no three in a row).
        case noThreeInARow
        /// Binary puzzle: a line already holds half of one symbol.
        case balance
        /// Nonogram: a line's runs fill it from end to end.
        case fullLine
        /// Nonogram: a run covers the same squares however it's pushed.
        case overlap
        /// Every way of finishing a line agrees on a cell.
        case lineLogic
        /// Binary puzzle: finishing a line one way would copy another line.
        case distinctLines
        /// Trying one option runs into a broken rule, so the cell is decided.
        case tryBoth
        /// Nothing is forced by simple rules: the cell with the fewest options.
        case fewestOptions
        /// Maze: passages that lead only to dead ends.
        case deadEnd
        /// Maze: only one way on from the end of the path.
        case followPath
        /// Shape fit: the square the fewest piece placements can cover.
        case tightSpot
        /// Peg solitaire: the peg to take next.
        case clearPeg
        /// Sowing: where the next sowing starts.
        case sowing
        /// Tower of Hanoi and water jugs: where the next move or pour starts.
        case nextMove
        /// Eight queens: a queen here would leave a row or column with nowhere to go.
        case wouldBlock
        /// Light up: a bulb already shines on the cell, or only one cell can light another.
        case lightReach
        /// Light up: a numbered wall is full, or needs every open neighbour.
        case wallCount
        /// Lone numbers: a kept or paired number decides another copy in its line.
        case twinNumbers
        /// Lone numbers: shading the cell would cut the kept cells apart, or touch a shaded one.
        case keepJoined
    }

    public let step: Step
    /// Cells to look at first (the first tap): a row, column, box, line or part of the board.
    public let area: [Int]
    /// The narrower spot the rule applies to (the second tap). Never carries the value.
    public let focus: [Int]
    /// First tap: where to look, in plain words.
    public let look: String
    /// Second tap: the rule that decides the next step there.
    public let rule: String

    public func cells(at depth: HintDepth) -> [Int] { depth == .look ? area : focus }
    public func text(at depth: HintDepth) -> String { depth == .look ? look : rule }
}

/// Finds the easiest next step on a board and describes it as a `Hint`.
public enum Hints {
    /// The easiest next step from this position, or nil once the puzzle is solved.
    public static func next(for s: GameSession) -> Hint? {
        guard !s.completed else { return nil }
        if s.puzzle.kind.isMoveBased { return moveHint(s) }
        if let wrong = mistake(s) { return wrong }
        switch s.puzzle.kind {
        case .sudoku, .latinSquare, .futoshiki: return numberHint(s)
        case .magicSquare: return magicHint(s)
        case .takuzu: return binaryHint(s)
        case .nonogram: return nonogramHint(s)
        case .maze: return mazeHint(s)
        case .shapeFit: return shapeHint(s)
        case .queens: return queensHint(s)
        case .mapColouring: return mapHint(s)
        case .knightsTour: return knightHint(s)
        case .skyscrapers:
            return latinRuleHint(s, rule: Skyscrapers.rule(n: s.puzzle.size, rows: s.puzzle.rowClues, cols: s.puzzle.columnClues),
                                 words: "Count the towers seen from the clues at the ends of its row and column: only one height fits the highlighted cell.")
        case .kropki:
            return latinRuleHint(s, rule: Kropki.rule(n: s.puzzle.size, layout: s.puzzle.layout ?? []),
                                 words: "Check the dots around the highlighted cell, and the gaps with no dot too: only one number fits it.")
        case .jigsawSudoku:
            let layout = s.puzzle.layout ?? []
            return latinRuleHint(s, rule: JigsawSudoku.noRule, units: JigsawSudoku.units(n: s.puzzle.size, layout: layout),
                                 unitWord: "region",
                                 words: "Check the highlighted cell's row, column and region together: only one number fits it.")
        case .sumCages:
            let n = s.puzzle.size
            return latinRuleHint(s, rule: SumCages.rule(n: n, cages: s.puzzle.cages ?? []), units: SumCages.units(n),
                                 unitWord: "box",
                                 words: "Work out which numbers can make the total of the highlighted cell's cage: only one of them fits the cell.")
        case .lightUp: return lightUpHint(s)
        case .loneNumbers: return loneNumbersHint(s)
        case .cageMath:
            return latinRuleHint(s, rule: CageMath.rule(n: s.puzzle.size, cages: s.puzzle.cages ?? []),
                                 words: "Work out which numbers can make the target of the highlighted cell's cage with its sign: only one of them fits the cell.")
        case .pegSolitaire, .sowing, .storehouseSowing, .towerOfHanoi, .waterJugs, .slidingTiles: return nil
        }
    }

    // MARK: Words

    static func rowName(_ r: Int) -> String { "row \(r + 1)" }
    static func columnName(_ c: Int) -> String { "column \(c + 1)" }
    static func rowCells(_ r: Int, _ n: Int) -> [Int] { (0..<n).map { r * n + $0 } }
    static func columnCells(_ c: Int, _ n: Int) -> [Int] { (0..<n).map { $0 * n + c } }

    static func boxName(_ b: Int) -> String {
        if b == 4 { return "the centre box" }
        let v = ["top", "middle", "bottom"][b / 3], h = ["left", "centre", "right"][b % 3]
        return "the \(v)-\(h) box"
    }

    static func capitalized(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst()
    }

    /// The board cells within one step (diagonals too) of `cell`, kept to those `keep` allows.
    static func around(_ cell: Int, n: Int, keep: (Int) -> Bool = { _ in true }) -> [Int] {
        let r = cell / n, c = cell % n
        var out: [Int] = []
        for dr in -1...1 {
            for dc in -1...1 {
                let r2 = r + dr, c2 = c + dc
                guard (0..<n).contains(r2), (0..<n).contains(c2) else { continue }
                let i = r2 * n + c2
                if keep(i) { out.append(i) }
            }
        }
        return out
    }

    // MARK: Mistakes

    /// The first entry that can't be part of the solution, preferring one the rules already flag.
    static func mistake(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let wrong = (0..<p.cellCount).filter { c in
            guard !s.isGiven(c), let v = s.entries[c] else { return false }
            return p.kind == .maze ? p.solution[c] != 1 : v != p.solution[c]
        }
        let flagged = s.conflicts
        guard let cell = wrong.first(where: { flagged.contains($0) }) ?? wrong.first else { return nil }
        let r = cell / n
        if p.kind == .maze {
            return Hint(step: .mistake, area: around(cell, n: n), focus: [cell],
                        look: "A drawn passage leads the wrong way here.",
                        rule: "The highlighted passage is off the route. Tap its drawn edges to remove them.")
        }
        let thing: String
        switch p.kind {
        case .sudoku, .futoshiki, .latinSquare, .magicSquare, .knightsTour, .skyscrapers, .kropki, .jigsawSudoku, .sumCages, .cageMath:
            thing = "number"
        case .takuzu: thing = "symbol"
        case .maze: thing = "square on your path"
        case .shapeFit: thing = "piece square"
        case .queens: thing = s.entries[cell] == 1 ? "queen" : "cross"
        case .mapColouring: thing = "colour"
        case .lightUp: thing = s.entries[cell] == 1 ? "bulb" : "cross"
        case .loneNumbers: thing = s.entries[cell] == 1 ? "shaded cell" : "circled cell"
        default: thing = "square"
        }
        return Hint(
            step: .mistake, area: p.kind == .shapeFit || p.kind == .maze
                ? around(cell, n: n, keep: { !s.isGiven($0) }) : rowCells(r, n),
            focus: [cell],
            look: p.kind == .shapeFit || p.kind == .maze
                ? "Something around here isn't right yet."
                : "Something in \(rowName(r)) isn't right yet.",
            rule: "The highlighted \(thing) can't be part of the solution. Clear it and look again."
        )
    }

    // MARK: Number placement (Sudoku, Latin squares, Futoshiki)

    struct Group {
        let name: String
        let cells: [Int]
    }

    /// Boxes first (the easiest place to spot a single), then rows, then columns.
    static func numberGroups(_ p: Puzzle) -> [Group] {
        let n = p.size
        var groups: [Group] = []
        if p.kind == .sudoku {
            for b in 0..<9 {
                let r0 = (b / 3) * 3, c0 = (b % 3) * 3
                groups.append(Group(name: boxName(b), cells: (0..<9).map { (r0 + $0 / 3) * 9 + c0 + $0 % 3 }))
            }
        }
        for r in 0..<n { groups.append(Group(name: rowName(r), cells: rowCells(r, n))) }
        for c in 0..<n { groups.append(Group(name: columnName(c), cells: columnCells(c, n))) }
        return groups
    }

    /// Each empty cell's possible numbers as a bit mask (bit v set: v fits), from the same rules
    /// the generators' logic graders use. Filled cells get 0.
    static func numberCandidates(_ p: Puzzle, _ g: [Int]) -> [UInt16] {
        let n = p.size
        var rows = [UInt16](repeating: 0, count: n)
        var cols = rows
        var boxes = [UInt16](repeating: 0, count: 9)
        for i in 0..<(n * n) where g[i] != 0 {
            let bit = UInt16(1) << g[i]
            rows[i / n] |= bit
            cols[i % n] |= bit
            if p.kind == .sudoku { boxes[Sudoku.box(i / n, i % n)] |= bit }
        }
        let cons = Futoshiki.Constraints(n: n, inequalities: p.inequalities)
        return (0..<(n * n)).map { i in
            guard g[i] == 0 else { return 0 }
            if p.kind == .sudoku {
                return Sudoku.all & ~(rows[i / n] | cols[i % n] | boxes[Sudoku.box(i / n, i % n)])
            }
            return Futoshiki.candidates(i, n, cons, g, rows, cols)
        }
    }

    static func numberHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let g = s.entries.map { $0 ?? 0 }
        let groups = numberGroups(p)

        // The last gap in a group.
        for group in groups {
            let empty = group.cells.filter { g[$0] == 0 }
            if empty.count == 1 {
                return Hint(step: .lastCell, area: group.cells, focus: empty,
                            look: "Look at \(group.name).",
                            rule: "\(capitalized(group.name)) has one empty cell left, and only one number is missing from it.")
            }
        }

        let masks = numberCandidates(p, g)
        let peers: String, checks: String
        switch p.kind {
        case .sudoku: (peers, checks) = ("row, column or box", "row, column and box")
        case .futoshiki: (peers, checks) = ("row, column or neighbouring signs", "row, column and signs")
        default: (peers, checks) = ("row or column", "row and column")
        }

        // A missing number with only one place in a group.
        for group in groups {
            var used: UInt16 = 0
            for c in group.cells where g[c] != 0 { used |= UInt16(1) << g[c] }
            for v in 1...n where used & (UInt16(1) << v) == 0 {
                let places = group.cells.filter { masks[$0] & (UInt16(1) << v) != 0 }
                if places.count == 1 {
                    return Hint(step: .onlyPlace, area: group.cells, focus: places,
                                look: "Look at \(group.name).",
                                rule: "Of the numbers \(group.name) still needs, one can go only in the highlighted cell. Check each missing number against the cell's \(checks).")
                }
            }
        }

        // A cell with only one number left.
        let empty = (0..<(n * n)).filter { g[$0] == 0 }
        if let cell = empty.first(where: { masks[$0].nonzeroBitCount == 1 }) {
            let area = p.kind == .sudoku
                ? numberGroups(p)[Sudoku.box(cell / n, cell % n)]
                : Group(name: rowName(cell / n), cells: rowCells(cell / n, n))
            return Hint(step: .onlyNumber, area: area.cells, focus: [cell],
                        look: "Look at \(area.name).",
                        rule: "Only one number fits the highlighted cell: every other number is ruled out by its \(peers) already.")
        }

        // Nothing simple: the cell with the fewest options.
        guard let cell = empty.min(by: { (masks[$0].nonzeroBitCount, $0) < (masks[$1].nonzeroBitCount, $1) }) else { return nil }
        let k = masks[cell].nonzeroBitCount
        return Hint(step: .fewestOptions, area: rowCells(cell / n, n), focus: [cell],
                    look: "No cell is forced by the simple rules yet. Look at \(rowName(cell / n)).",
                    rule: "The highlighted cell has only \(k) numbers that fit. Try one and follow where it leads: if it runs into a clash, the answer is one of the others.")
    }

    // MARK: Magic squares

    static func magicLineName(_ k: Int, n: Int) -> String {
        if k < n { return rowName(k) }
        if k < 2 * n { return columnName(k - n) }
        return k == 2 * n ? "the diagonal from the top left" : "the diagonal from the top right"
    }

    static func magicHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let g = s.entries.map { $0 ?? 0 }
        guard let b = MagicSquare.Board(n: n, grid: g) else { return nil }
        let total = MagicSquare.constant(n)

        // The last gap in a line.
        for k in b.lines.indices {
            let empty = b.status(k).empty
            if empty.count == 1 {
                let name = magicLineName(k, n: n)
                return Hint(step: .lastCell, area: b.lines[k], focus: empty,
                            look: "Look at \(name).",
                            rule: "\(capitalized(name)) has one empty cell left. Its numbers must add up to \(total), so the gap can hold only one number.")
            }
        }

        let empty = g.indices.filter { g[$0] == 0 }
        var options: [Int: [Int]] = [:]
        for cell in empty { options[cell] = b.candidates(cell) }

        // A cell only one unused number can fill.
        if let cell = empty.first(where: { options[$0]?.count == 1 }) {
            let k = b.linesOf[cell].min { (b.status($0).empty.count, $0) < (b.status($1).empty.count, $1) } ?? cell / n
            let name = magicLineName(k, n: n)
            return Hint(step: .onlyNumber, area: b.lines[k], focus: [cell],
                        look: "Look at \(name).",
                        rule: "Only one of the numbers you haven't used yet lets every line through the highlighted cell still reach \(total).")
        }

        // An unused number with only one possible cell.
        for v in b.unused {
            let places = empty.filter { options[$0]?.contains(v) == true }
            if places.count == 1 {
                return Hint(step: .onlyPlace, area: empty, focus: places,
                            look: "Look at the numbers you haven't used yet, and where each could go.",
                            rule: "One of the unused numbers fits only in the highlighted cell: anywhere else, a line through it couldn't reach \(total).")
            }
        }

        guard let cell = empty.min(by: { (options[$0]?.count ?? 0, $0) < (options[$1]?.count ?? 0, $1) }) else { return nil }
        let count = options[cell]?.count ?? 0
        return Hint(step: .fewestOptions, area: rowCells(cell / n, n), focus: [cell],
                    look: "No cell is forced by the line totals yet. Look at \(rowName(cell / n)).",
                    rule: "The highlighted cell has only \(count) numbers that keep its lines within reach of \(total). Try one and follow where it leads.")
    }

    // MARK: Binary puzzle

    static func binaryHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let g = s.entries.map { $0 ?? -1 }
        let lines = Takuzu.lines(n)
        func name(_ k: Int) -> String { k < n ? rowName(k) : columnName(k - n) }

        // A pair or a gap decides its neighbour.
        for (k, line) in lines.enumerated() {
            for j in 0..<(n - 2) {
                let a = line[j], b = line[j + 1], c = line[j + 2]
                var cell: Int?
                var gap = false
                if g[a] != -1, g[a] == g[b], g[c] == -1 { cell = c }
                else if g[b] != -1, g[b] == g[c], g[a] == -1 { cell = a }
                else if g[a] != -1, g[a] == g[c], g[b] == -1 { cell = b; gap = true }
                if let cell {
                    return Hint(step: .noThreeInARow, area: line, focus: [cell],
                                look: "Look at \(name(k)).",
                                rule: gap
                                    ? "The highlighted cell sits between two matching symbols. It can't match them, or there'd be three in a row."
                                    : "Two matching symbols sit side by side next to the highlighted cell. It can't match them, or there'd be three in a row.")
                }
            }
        }

        // Half of one symbol already placed.
        for (k, line) in lines.enumerated() {
            let empty = line.filter { g[$0] == -1 }
            let ones = line.filter { g[$0] == 1 }.count, zeros = line.filter { g[$0] == 0 }.count
            if !empty.isEmpty, ones == n / 2 || zeros == n / 2 {
                return Hint(step: .balance, area: line, focus: empty,
                            look: "Look at \(name(k)).",
                            rule: "\(capitalized(name(k))) already holds its full \(n / 2) of one symbol, so its empty cells all take the other.")
            }
        }

        // Every way of finishing a line agrees on a cell.
        for distinct in [false, true] {
            for (k, line) in lines.enumerated() {
                let others = distinct ? completedLines(g, lines: lines, sameKindAs: k, n: n) : []
                guard let cell = forcedBinaryCell(g, line: line, n: n, avoiding: others) else { continue }
                let kind = k < n ? "rows" : "columns"
                return Hint(step: distinct ? .distinctLines : .lineLogic, area: line, focus: [cell],
                            look: "Look at \(name(k)).",
                            rule: distinct
                                ? "One way of finishing \(name(k)) would make it match another full line exactly, and no two \(kind) may match. That decides the highlighted cell."
                                : "Try both symbols in the highlighted cell: only one lets \(name(k)) be finished without three in a row or an uneven count.")
            }
        }

        // Follow the forced moves from a guess.
        let empty = (0..<(n * n)).filter { g[$0] == -1 }
        for cell in empty {
            for v in [0, 1] {
                var t = g
                t[cell] = v
                if !Takuzu.propagate(&t, n: n, lines: lines) {
                    return Hint(step: .tryBoth, area: rowCells(cell / n, n), focus: [cell],
                                look: "No cell is forced directly yet. Look at \(rowName(cell / n)).",
                                rule: "Put either symbol in the highlighted cell and follow the forced moves: one choice soon breaks a rule, so it must be the other.")
                }
            }
        }
        guard let cell = empty.first else { return nil }
        return Hint(step: .fewestOptions, area: rowCells(cell / n, n), focus: [cell],
                    look: "Look at \(rowName(cell / n)).",
                    rule: "Pick a symbol for the highlighted cell and follow it through. If it breaks a rule later, undo and take the other.")
    }

    /// The full lines of the same orientation as line `k` (rows for a row, columns for a column).
    static func completedLines(_ g: [Int], lines: [[Int]], sameKindAs k: Int, n: Int) -> Set<[Int]> {
        let range = k < n ? 0..<n : n..<(2 * n)
        var out = Set<[Int]>()
        for j in range where j != k {
            let values = lines[j].map { g[$0] }
            if !values.contains(-1) { out.insert(values) }
        }
        return out
    }

    /// An empty cell of `line` that every valid way of finishing it fills the same way.
    static func forcedBinaryCell(_ g: [Int], line: [Int], n: Int, avoiding: Set<[Int]>) -> Int? {
        let empty = line.indices.filter { g[line[$0]] == -1 }
        guard !empty.isEmpty else { return nil }
        var canBe = [[Bool]](repeating: [false, false], count: n)
        var found = false
        for bits in 0..<(1 << empty.count) {
            var values = line.map { g[$0] }
            for (j, index) in empty.enumerated() { values[index] = (bits >> j) & 1 }
            guard values.filter({ $0 == 1 }).count == n / 2 else { continue }
            var three = false
            for j in 0..<(n - 2) where values[j] == values[j + 1] && values[j] == values[j + 2] { three = true; break }
            if three || avoiding.contains(values) { continue }
            found = true
            for index in empty { canBe[index][values[index]] = true }
        }
        guard found else { return nil }
        return empty.first { canBe[$0][0] != canBe[$0][1] }.map { line[$0] }
    }

    // MARK: Nonogram

    static func nonogramHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let g = s.entries.map { $0 ?? -1 }
        // Best of: a line its runs fill end to end, an overlap in an untouched line, any other
        // filled square a line decides, then a square a line decides is empty.
        var best: (rank: Int, line: Int, cell: Int)?
        for k in 0..<(2 * n) {
            let idx = k < n ? rowCells(k, n) : columnCells(k - n, n)
            let clue = k < n ? p.rowClues[k] : p.columnClues[k - n]
            let line = idx.map { g[$0] }
            guard let solved = Nonogram.solveLine(clue, line) else { continue }
            let fills = idx.indices.filter { line[$0] == -1 && solved[$0] == 1 }
            let empties = idx.indices.filter { line[$0] == -1 && solved[$0] == 0 }
            let rank: Int
            let pick: Int
            if let first = fills.first {
                let span = clue.reduce(0, +) + max(0, clue.count - 1)
                rank = span == n ? 0 : (line.allSatisfy { $0 == -1 } ? 1 : 2)
                pick = first
            } else if let first = empties.first {
                rank = 3
                pick = first
            } else {
                continue
            }
            if best.map({ rank < $0.rank }) ?? true { best = (rank: rank, line: k, cell: idx[pick]) }
            if rank == 0 { break }
        }
        if let best {
            let k = best.line
            let name = k < n ? rowName(k) : columnName(k - n)
            let area = k < n ? rowCells(k, n) : columnCells(k - n, n)
            let rule: String
            let step: Hint.Step
            switch best.rank {
            case 0:
                step = .fullLine
                rule = "\(capitalized(name))'s runs and the single gaps between them fill it from end to end, so there's only one way to place them. That decides the highlighted square."
            case 1:
                step = .overlap
                let ways = k < n ? "as far left as they go, then as far right" : "as far up as they go, then as far down"
                rule = "Push \(name)'s runs \(ways). Where a run covers the same squares both ways, those squares are decided, and the highlighted one is among them."
            default:
                step = .lineLogic
                rule = "Place \(name)'s runs every way that fits the squares you've already decided. They all agree on the highlighted square."
            }
            return Hint(step: step, area: area, focus: [best.cell], look: "Look at \(name).", rule: rule)
        }

        // Follow the clues from a guess.
        let unknown = (0..<(n * n)).filter { g[$0] == -1 }
        for cell in unknown {
            for v in [1, 0] {
                var t = g
                t[cell] = v
                if !Nonogram.propagate(&t, n: n, rows: p.rowClues, cols: p.columnClues) {
                    return Hint(step: .tryBoth, area: rowCells(cell / n, n), focus: [cell],
                                look: "No line decides a square on its own yet. Look at \(rowName(cell / n)).",
                                rule: "Suppose the highlighted square is filled, then suppose it's empty, and follow the clues each way. One of them breaks a clue.")
                }
            }
        }
        return nil
    }

    // MARK: Maze

    static func mazeHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        guard let layout = p.layout else { return nil }
        let openings = Maze.openings(n: n, layout: layout)
        guard openings.count == 2 else { return nil }
        let entrance = openings.first { $0 % n == 0 } ?? openings[0]
        let exit = openings.first { $0 != entrance } ?? openings[1]
        guard let route = Maze.route(from: entrance, to: exit, n: n, layout: layout),
              let i = route.indices.dropFirst().first(where: { !s.mazeEdges.contains(MazeEdge(route[$0 - 1], route[$0])) }) else { return nil }
        let last = i > 0 ? route[i - 1] : route[0]
        let cameFrom = i > 1 ? route[i - 2] : nil
        let next = route[i]
        let area = [last] + Maze.neighbors(last, n: n, layout: layout)
        let look = "Carry on from the end of your path, here."
        let wrong = Maze.neighbors(last, n: n, layout: layout).filter { $0 != next && $0 != cameFrom && i > 0 }
        guard !wrong.isEmpty else {
            return Hint(step: .followPath, area: area, focus: [last], look: look,
                        rule: "There's only one way on from the highlighted square. Follow the corridor until it branches, then rule out the branches that end in dead ends.")
        }
        // Everything reachable through a wrong turn without coming back through `last`.
        var seen: Set<Int> = [last]
        var stack = wrong
        var branch: [Int] = []
        while let cell = stack.popLast() {
            guard seen.insert(cell).inserted else { continue }
            branch.append(cell)
            stack.append(contentsOf: Maze.neighbors(cell, n: n, layout: layout).filter { !seen.contains($0) })
        }
        return Hint(step: .deadEnd, area: area, focus: branch.sorted(), look: look,
                    rule: wrong.count == 1
                        ? "The highlighted passage only leads to dead ends, so the way on is the other one."
                        : "The highlighted passages only lead to dead ends, so the way on is the one left.")
    }

    // MARK: Shape fit

    // MARK: Latin squares with extra rules

    /// Skyscrapers and Dots: a line's last gap, then a cell its row and column decide, then a cell
    /// the extra rule decides, else the cell with the fewest numbers left.
    /// Hints for Latin-square kinds with an extra rule. `units` are the groups that hold every
    /// number once (rows and columns, then any regions or boxes, which `unitWord` names).
    static func latinRuleHint(_ s: GameSession, rule: LatinCSP.Rule, units: [[Int]]? = nil, unitWord: String = "region",
                              words: String) -> Hint? {
        let p = s.puzzle, n = p.size
        let g = s.entries.map { $0 ?? 0 }
        let all = units ?? LatinCSP.lines(n)
        func name(_ k: Int) -> String {
            k < n ? rowName(k) : k < 2 * n ? columnName(k - n) : "the highlighted \(unitWord)"
        }
        for (k, unit) in all.enumerated() {
            let empty = unit.filter { g[$0] == 0 }
            if empty.count == 1 {
                return Hint(step: .lastCell, area: unit, focus: empty, look: "Look at \(name(k)).",
                            rule: "\(capitalized(name(k))) has one empty cell left, and only one number is missing from it.")
            }
        }
        let open = (0..<(n * n)).filter { g[$0] == 0 }
        var basic = LatinCSP.masks(n: n, grid: g)
        if LatinCSP.latinRound(&basic, n: n, units: all), let cell = open.first(where: { basic[$0].nonzeroBitCount == 1 }) {
            let extra = all.count > 2 * n ? " and \(unitWord)" : ""
            return Hint(step: .onlyNumber, area: rowCells(cell / n, n), focus: [cell], look: "Look at \(rowName(cell / n)).",
                        rule: "Only one number fits the highlighted cell once you check its row, column\(extra).")
        }
        var full = LatinCSP.masks(n: n, grid: g)
        let consistent = LatinCSP.propagate(&full, n: n, units: all, rule: rule)
        if consistent, let cell = open.first(where: { full[$0].nonzeroBitCount == 1 }) {
            return Hint(step: .lineLogic, area: rowCells(cell / n, n) + columnCells(cell % n, n), focus: [cell],
                        look: "Look along \(rowName(cell / n)) and \(columnName(cell % n)).", rule: words)
        }
        let masks = consistent ? full : basic
        guard let cell = open.min(by: { (masks[$0].nonzeroBitCount, $0) < (masks[$1].nonzeroBitCount, $1) }) else { return nil }
        return Hint(step: .fewestOptions, area: rowCells(cell / n, n), focus: [cell],
                    look: "No cell is forced by the simple rules yet. Look at \(rowName(cell / n)).",
                    rule: "The highlighted cell has only \(masks[cell].nonzeroBitCount) numbers that fit. Try one and follow where it leads.")
    }

    // MARK: Knight's tour

    static func knightHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size, total = p.cellCount
        let grid = s.entries.map { $0 ?? 0 }
        let d = KnightsTour.distances(n, moves: KnightsTour.moves(n))
        let options = KnightsTour.candidates(n: n, grid: grid, distances: d)
        guard !options.isEmpty else { return nil }
        var square = [Int](repeating: -1, count: total + 1)
        for (i, v) in grid.enumerated() where v > 0 && v <= total { square[v] = i }
        // The placed numbers on either side of a missing one.
        func anchors(_ k: Int) -> [Int] {
            let below = stride(from: k - 1, through: 1, by: -1).first { square[$0] >= 0 }.map { square[$0] }
            let above = (k + 1 <= total ? Array((k + 1)...total) : []).first { square[$0] >= 0 }.map { square[$0] }
            return [below, above].compactMap { $0 }
        }
        let missing = options.keys.sorted()
        if let k = missing.first(where: { options[$0]?.count == 1 }), let target = options[k]?.first {
            return Hint(step: .onlyPlace, area: anchors(k) + [target], focus: [target],
                        look: "Look at the gap between the highlighted numbers.",
                        rule: "Only one empty square can be reached by knight's moves from both sides of the gap, in the right number of moves.")
        }
        var reachedBy: [Int: [Int]] = [:]
        for k in missing { for c in options[k] ?? [] { reachedBy[c, default: []].append(k) } }
        if let c = reachedBy.keys.sorted().first(where: { reachedBy[$0]?.count == 1 }), let k = reachedBy[c]?.first {
            return Hint(step: .onlyNumber, area: anchors(k) + [c], focus: [c],
                        look: "Look at the highlighted square and the numbers around it.",
                        rule: "Only one of the missing numbers can reach the highlighted square in time, so the square is its.")
        }
        let k = missing.min { a, b in (options[a]?.count ?? 0, a) < (options[b]?.count ?? 0, b) }!
        let squares = options[k] ?? []
        return Hint(step: .fewestOptions, area: anchors(k) + squares, focus: squares,
                    look: "Look at the gap between the highlighted numbers.",
                    rule: "The next missing number can only go on one of the \(squares.count) highlighted squares. Try each and see which lets the knight finish.")
    }

    // MARK: Map colouring

    static func mapHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let layout = p.regions
        guard layout.count == p.cellCount else { return nil }
        let cells = MapColouring.regionCells(layout)
        let edges = MapColouring.borders(n: n, layout: layout)
        let colour = MapColouring.regionColours(s.entries.map { $0 ?? 0 }, layout: layout)
        let open = colour.indices.filter { colour[$0] == 0 }
        guard !open.isEmpty else { return nil }
        let options = Dictionary(uniqueKeysWithValues: open.map { ($0, MapColouring.options($0, colour: colour, borders: edges)) })
        let neighbourhood = { (k: Int) in cells[k] + edges[k].sorted().flatMap { cells[$0] } }
        if let k = open.first(where: { options[$0]?.count == 1 }) {
            return Hint(step: .onlyNumber, area: neighbourhood(k), focus: cells[k],
                        look: "Look at this part of the map.",
                        rule: "The regions bordering the highlighted one already use three of the four colours, so only one colour is left for it.")
        }
        let k = open.min { a, b in (options[a]?.count ?? 0, a) < (options[b]?.count ?? 0, b) }!
        let ways = options[k]?.count ?? 0
        return Hint(step: .fewestOptions, area: neighbourhood(k), focus: cells[k],
                    look: "Start with the region that has the fewest colours left, around here.",
                    rule: "Only \(ways) colours fit the highlighted region. Try one and see whether the rest of the map can still be coloured.")
    }

    // MARK: Eight queens

    static func queensHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let grid = s.entries.map { $0 == 1 ? 1 : 0 }
        // Mistakes are pointed out first, so every cross left on the board is right.
        let crossed = Set((0..<p.cellCount).filter { s.entries[$0] == 0 })
        let lines = Queens.lines(n)
        func name(_ k: Int) -> String { k < n ? rowName(k) : columnName(k - n) }
        switch Queens.nextDeduction(n: n, grid: grid, ruledOut: crossed) {
        case .lastSquare(let k, let square):
            return Hint(step: .lastCell, area: lines[k], focus: [square],
                        look: "Look at \(name(k)): it still needs its queen.",
                        rule: "Queens already on the board attack every other square in \(name(k)), so its queen has one place left.")
        case .wouldBlock(let square, let k):
            return Hint(step: .wouldBlock, area: lines[k] + [square], focus: [square],
                        look: "Look at \(name(k)) and the squares that attack it.",
                        rule: "A queen on the highlighted square would attack every open square left in \(name(k)), so no queen can stand there.")
        case nil:
            // Nothing simple is forced: point at the row or column with the fewest open squares.
            let open = Queens.openSquares(n: n, grid: grid).subtracting(crossed)
            let needy = lines.indices.filter { k in !lines[k].contains { grid[$0] == 1 } }
            guard let k = needy.min(by: { a, b in
                (lines[a].filter(open.contains).count, a) < (lines[b].filter(open.contains).count, b)
            }) else { return nil }
            let room = lines[k].filter(open.contains)
            return Hint(step: .fewestOptions, area: lines[k], focus: room,
                        look: "\(capitalized(name(k))) has the fewest places left for its queen.",
                        rule: "Only \(room.count) squares are open in \(name(k)). Try a queen on each in turn and see which leaves room in every other row and column.")
        }
    }

    // MARK: Light up

    static func lightUpHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let b = LightUp.board(p)
        guard b.layout.count == p.cellCount else { return nil }
        let st = LightUp.state(s)
        func place(_ i: Int) -> String { "row \(i / n + 1), column \(i % n + 1)" }
        if case .deduce(let d) = LightUp.next(b, st) {
            switch d.reason {
            case .bulbSees(let bulb):
                return Hint(step: .lightReach, area: b.sight(bulb), focus: [d.cell],
                            look: "Look along the row and column of the bulb at \(place(bulb)).",
                            rule: "That bulb already lights the highlighted cell, and no bulb may shine on another, so no bulb can go there.")
            case .wallFull(let w):
                return Hint(step: .wallCount, area: [w] + b.whiteNeighbours(w), focus: [d.cell],
                            look: "Look at the wall numbered \(b.layout[w]) at \(place(w)).",
                            rule: "The bulbs beside this wall already make its number, so its other neighbours stay dark.")
            case .wallNeedsAll(let w):
                return Hint(step: .wallCount, area: [w] + b.whiteNeighbours(w), focus: [d.cell],
                            look: "Look at the wall numbered \(b.layout[w]) at \(place(w)).",
                            rule: "This wall needs a bulb in every open cell beside it to make its number.")
            case .onlyLight(let cell):
                return Hint(step: .lightReach, area: b.sight(cell), focus: [d.cell],
                            look: "Look at the dark cell at \(place(cell)) and everything that could light it.",
                            rule: "Only one cell can still light it, so that cell needs a bulb.")
            }
        }
        // Nothing simple is forced: the dark cell with the fewest cells that could light it.
        let dark = st.indices.filter { b.isWhite($0) && !b.sight($0).contains { st[$0] == 1 } }
        guard let cell = dark.min(by: { a, c in
            (b.sight(a).filter { st[$0] == -1 }.count, a) < (b.sight(c).filter { st[$0] == -1 }.count, c)
        }) else { return nil }
        let can = b.sight(cell).filter { st[$0] == -1 }
        return Hint(step: .fewestOptions, area: b.sight(cell), focus: can,
                    look: "Look at the dark cell at \(place(cell)).",
                    rule: "Only \(can.count) cells can still light it. Try a bulb in each in turn and see which one works.")
    }

    // MARK: Lone numbers

    static func loneNumbersHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let g = p.layout ?? []
        guard g.count == p.cellCount else { return nil }
        let st = LoneNumbers.state(s)
        func place(_ i: Int) -> String { "row \(i / n + 1), column \(i % n + 1)" }
        func lineOf(_ a: Int, _ b: Int) -> [Int] { a / n == b / n ? rowCells(a / n, n) : columnCells(a % n, n) }
        if case .deduce(let d) = LoneNumbers.nextWithTrial(n: n, numbers: g, st) {
            switch d.reason {
            case .besideShaded(let cell):
                return Hint(step: .keepJoined, area: [cell] + LoneNumbers.neighbours(cell, n: n), focus: [d.cell],
                            look: "Look around the shaded cell at \(place(cell)).",
                            rule: "Shaded cells never touch side by side, so the highlighted cell stays.")
            case .keptTwin(let cell):
                return Hint(step: .twinNumbers, area: lineOf(cell, d.cell), focus: [d.cell],
                            look: "Look at the kept \(g[cell]) at \(place(cell)).",
                            rule: "That \(g[cell]) stays, so the other \(g[cell]) in its line has to be shaded.")
            case .pairInLine(let a, let b):
                return Hint(step: .twinNumbers, area: lineOf(a, b), focus: [d.cell],
                            look: "Look at the two \(g[a])s side by side at \(place(a)).",
                            rule: "One of the pair must be shaded and the other kept, so any third \(g[a]) in that line has to be shaded.")
            case .sandwich(let a, let b):
                return Hint(step: .twinNumbers, area: lineOf(a, b), focus: [d.cell],
                            look: "Look at the two \(g[a])s with one cell between them.",
                            rule: "One of the two \(g[a])s will be shaded, and shaded cells never touch, so the cell between them stays.")
            case .tryBoth:
                return Hint(step: .tryBoth, area: LoneNumbers.neighbours(d.cell, n: n) + [d.cell], focus: [d.cell],
                            look: "Look at \(place(d.cell)) and the cells around it.",
                            rule: "Try shading the highlighted cell, then try keeping it, and follow the rules each time: one choice soon breaks a rule.")
            case .keepsJoined:
                return Hint(step: .keepJoined, area: LoneNumbers.neighbours(d.cell, n: n) + [d.cell], focus: [d.cell],
                            look: "Look at how the cells around \(place(d.cell)) connect.",
                            rule: "Shading the highlighted cell would cut the other cells into two pieces, so it stays.")
            }
        }
        // Nothing simple is forced: a number with copies left in its line.
        guard let cell = st.indices.first(where: { st[$0] == -1 }) else { return nil }
        return Hint(step: .fewestOptions, area: rowCells(cell / n, n) + columnCells(cell % n, n), focus: [cell],
                    look: "No cell is forced by the simple rules yet. Look at \(place(cell)).",
                    rule: "Try shading the highlighted cell and follow where it leads. If the rules break, it stays.")
    }

    static func shapeHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let inside = (0..<p.cellCount).filter { !s.isGiven($0) }
        let empty = Set(inside.filter { s.entries[$0] == nil })
        guard !empty.isEmpty else { return nil }
        // How many placements of the unfinished pieces could cover each empty square.
        var cover: [Int: Int] = [:]
        for (k, shape) in p.shapePieces.enumerated() {
            let piece = k + 1
            let placed = Set(inside.filter { s.entries[$0] == piece })
            guard placed.count < shape.count else { continue }
            for o in ShapeFit.orientations(shape) {
                let h = o.map(\.row).max() ?? 0, w = o.map(\.column).max() ?? 0
                guard h < n, w < n else { continue }
                for r0 in 0..<(n - h) {
                    for c0 in 0..<(n - w) {
                        let cells = o.map { (r0 + $0.row) * n + c0 + $0.column }
                        guard cells.allSatisfy({ empty.contains($0) || placed.contains($0) }),
                              placed.isSubset(of: cells) else { continue }
                        for c in cells where empty.contains(c) { cover[c, default: 0] += 1 }
                    }
                }
            }
        }
        guard let cell = empty.min(by: { (cover[$0] ?? 0, $0) < (cover[$1] ?? 0, $1) }) else { return nil }
        let ways = cover[cell] ?? 0
        return Hint(step: .tightSpot, area: around(cell, n: n, keep: { empty.contains($0) }), focus: [cell],
                    look: "Start with the tightest spot in the outline, around here.",
                    rule: ways == 1
                        ? "Only one of the pieces left, turned just one way, can cover the highlighted square."
                        : "The highlighted square can be covered in only \(ways) ways. Try the pieces that fit there and see which leaves room for the rest.")
    }

    // MARK: Move puzzles

    static func moveHint(_ s: GameSession) -> Hint? {
        let p = s.puzzle, n = p.size
        let word: String
        switch p.kind {
        case .pegSolitaire: word = "jump"
        case .towerOfHanoi, .slidingTiles: word = "move"
        case .waterJugs: word = "pour"
        default: word = "sowing"
        }
        if !s.canStillFinish {
            var t = s
            var undone = 0
            while !t.canStillFinish, t.undo() != nil { undone += 1 }
            return Hint(step: .cannotFinish, area: [], focus: [],
                        look: "This board can't be finished from here any more.",
                        rule: undone > 0
                            ? "Undo your last \(undone == 1 ? word : "\(undone) \(word)s") to get back to a board that can still be finished, or tap Check."
                            : "Restart to try a different order.")
        }
        guard let move = MoveRules.nextMove(in: p, entries: s.entries, movesMade: s.movesMade) else { return nil }

        if p.kind == .pegSolitaire {
            let over = (move.from + move.to) / 2
            return Hint(step: .clearPeg, area: around(over, n: n, keep: { !s.isGiven($0) }), focus: [over],
                        look: "Look at the pegs around here.",
                        rule: "Jump a peg over the highlighted one next, so it comes off the board.")
        }

        if p.kind == .slidingTiles {
            return Hint(step: .nextMove, area: [move.from, move.to], focus: [move.from], look: "Look at the tiles beside the blank.", rule: "Slide the highlighted tile into the blank. This reduces the shortest remaining route by one move.")
        }
        if p.kind == .towerOfHanoi {
            // Board cells 0, 1, 2 stand for the pegs here.
            return Hint(step: .nextMove, area: [move.from, move.to], focus: [move.from],
                        look: "The next move is between the highlighted pegs.",
                        rule: "Move the top disc of the highlighted peg next. Think about which disc has to reach the ringed peg first.")
        }
        if p.kind == .waterJugs {
            // Board cells 0, 1, 2 stand for the jugs here.
            return Hint(step: .nextMove, area: [move.from, move.to], focus: [move.from],
                        look: "The next pour is between the highlighted jugs.",
                        rule: "Pour out of the highlighted jug next. Work out which amount you need to measure first.")
        }
        if p.kind == .storehouseSowing {
            // Point at your row, then narrow to the pit and one other.
            let legal = s.legalMoves.map(\.from)
            let other = legal.filter { $0 != move.from }.min { (abs($0 - move.from), $0) < (abs($1 - move.from), $1) }
            return Hint(step: .sowing, area: legal, focus: [move.from] + (other.map { [$0] } ?? []),
                        look: "The next sowing starts from one of the pits on your row.",
                        rule: other == nil
                            ? "Only the highlighted pit can be sown."
                            : "Follow where each last seed lands: into the storehouse, onward from a pit with seeds, or a capture from an empty pit on your row. One of the highlighted pits starts the best sowing.")
        }

        // Sowing: point near the pit, then narrow to it and one other pit.
        let ring = Sowing.ring(n)
        guard let pos = ring.firstIndex(of: move.from) else { return nil }
        let legal = s.legalMoves.map(\.from)
        let near = ring.indices.filter { abs($0 - pos) <= 2 && legal.contains(ring[$0]) }.map { ring[$0] }
        let other = legal.filter { $0 != move.from }
            .min { (ringDistance($0, move.from, ring), $0) < (ringDistance($1, move.from, ring), $1) }
        let seeds = s.entries[move.from] ?? 0
        let intoStore = seeds == ring.count - pos
        return Hint(step: .sowing, area: near, focus: [move.from] + (other.map { [$0] } ?? []),
                    look: "The next sowing starts around here.",
                    rule: other == nil
                        ? "Only the highlighted pit can be sown."
                        : intoStore
                            ? "Count each pit's steps to the store: a pit with exactly that many seeds ends its sowing in the store. One of the highlighted pits is the right start."
                            : "Follow where each last seed lands: a sowing that ends on a pit with seeds carries on. One of the highlighted pits starts the best chain.")
    }

    static func ringDistance(_ a: Int, _ b: Int, _ ring: [Int]) -> Int {
        guard let i = ring.firstIndex(of: a), let j = ring.firstIndex(of: b) else { return .max }
        return abs(i - j)
    }
}
