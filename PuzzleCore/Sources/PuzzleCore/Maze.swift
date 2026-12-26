import Foundation

/// Mazes: draw the one path from the entrance to the exit.
///
/// Every maze is "perfect": its passages form a tree that reaches every cell, so exactly one
/// route joins any two cells. The validator proves that directly (the passages connect all
/// cells and there is one fewer passage than cells, so there is no loop), which makes the path
/// between the two openings in the outer wall unique.
///
/// `Puzzle.layout` holds each cell's open sides as a bit mask (`north`, `east`, `south`,
/// `west`). The entrance and exit open through the outer wall and are given as part of the
/// path. Entries: 1 = on the player's path, nil = not.
enum Maze {
    static let north = 1, east = 2, south = 4, west = 8

    static func size(for difficulty: Difficulty) -> Int {
        switch difficulty {
        case .beginner: 5
        case .easy: 7
        case .medium: 10
        case .hard: 13
        case .expert: 16
        }
    }

    /// How often the carver extends its newest corridor rather than branching from an older
    /// spot: high values give long winding corridors, low values many short dead ends.
    static func newestBias(for difficulty: Difficulty) -> Double {
        switch difficulty {
        case .beginner: 0.9
        case .easy: 0.85
        case .medium: 0.6
        case .hard: 0.35
        case .expert: 0.2
        }
    }

    /// Cells reachable in one step through an open side (never through the outer wall).
    static func neighbors(_ cell: Int, n: Int, layout: [Int]) -> [Int] {
        let r = cell / n, c = cell % n, open = layout[cell]
        var out: [Int] = []
        if open & north != 0, r > 0 { out.append(cell - n) }
        if open & east != 0, c < n - 1 { out.append(cell + 1) }
        if open & south != 0, r < n - 1 { out.append(cell + n) }
        if open & west != 0, c > 0 { out.append(cell - 1) }
        return out
    }

    /// Cells with a side open through the outer wall: the entrance and the exit.
    static func openings(n: Int, layout: [Int]) -> [Int] {
        (0..<(n * n)).filter { cell in
            outwardSides(cell, n: n, layout: layout) > 0
        }
    }

    private static func outwardSides(_ cell: Int, n: Int, layout: [Int]) -> Int {
        let r = cell / n, c = cell % n, open = layout[cell]
        var count = 0
        if open & north != 0, r == 0 { count += 1 }
        if open & east != 0, c == n - 1 { count += 1 }
        if open & south != 0, r == n - 1 { count += 1 }
        if open & west != 0, c == 0 { count += 1 }
        return count
    }

    // MARK: Generation

    static func generate(difficulty: Difficulty, seed: UInt64) -> Puzzle {
        var rng = SeededRandom(seed: seed)
        let n = size(for: difficulty)
        let bias = newestBias(for: difficulty)
        var layout = [Int](repeating: 0, count: n * n)
        var visited = [Bool](repeating: false, count: n * n)

        // Growing tree: carve from a list of active cells, mostly the newest.
        let first = rng.int(below: n * n)
        visited[first] = true
        var active = [first]
        while !active.isEmpty {
            let index = rng.unit() < bias ? active.count - 1 : rng.int(below: active.count)
            let cell = active[index]
            let r = cell / n, c = cell % n
            var options: [(next: Int, side: Int, back: Int)] = []
            if r > 0, !visited[cell - n] { options.append((cell - n, north, south)) }
            if c < n - 1, !visited[cell + 1] { options.append((cell + 1, east, west)) }
            if r < n - 1, !visited[cell + n] { options.append((cell + n, south, north)) }
            if c > 0, !visited[cell - 1] { options.append((cell - 1, west, east)) }
            if options.isEmpty {
                active.remove(at: index)
                continue
            }
            let pick = options[rng.int(below: options.count)]
            layout[cell] |= pick.side
            layout[pick.next] |= pick.back
            visited[pick.next] = true
            active.append(pick.next)
        }

        // The entrance on the left edge, the exit on the right.
        let entrance = rng.int(below: n) * n
        let exit = rng.int(below: n) * n + n - 1
        layout[entrance] |= west
        layout[exit] |= east

        let path = route(from: entrance, to: exit, n: n, layout: layout) ?? []
        let onPath = Set(path)
        return Puzzle(
            kind: .maze, difficulty: difficulty, seed: seed, size: n,
            givens: (0..<(n * n)).map { $0 == entrance || $0 == exit ? 1 : nil },
            solution: (0..<(n * n)).map { onPath.contains($0) ? 1 : 0 },
            layout: layout
        )
    }

    /// The route between two cells by breadth-first search, or nil if they don't connect.
    static func route(from start: Int, to goal: Int, n: Int, layout: [Int]) -> [Int]? {
        var previous = [Int](repeating: -1, count: n * n)
        previous[start] = start
        var queue = [start]
        var head = 0
        while head < queue.count {
            let cell = queue[head]
            head += 1
            if cell == goal { break }
            for next in neighbors(cell, n: n, layout: layout) where previous[next] == -1 {
                previous[next] = cell
                queue.append(next)
            }
        }
        guard previous[goal] != -1 else { return nil }
        var path = [goal]
        while path[path.count - 1] != start { path.append(previous[path[path.count - 1]]) }
        return path.reversed()
    }

    // MARK: Validation

    /// Walls agree from both sides, and exactly two sides open through the outer wall, in two
    /// different cells.
    static func isWellFormed(n: Int, layout: [Int]) -> Bool {
        guard n >= 2, layout.count == n * n, layout.allSatisfy({ (0...15).contains($0) }) else { return false }
        for cell in 0..<(n * n) {
            let r = cell / n, c = cell % n, open = layout[cell]
            if c < n - 1, (open & east != 0) != (layout[cell + 1] & west != 0) { return false }
            if r < n - 1, (open & south != 0) != (layout[cell + n] & north != 0) { return false }
        }
        let ends = openings(n: n, layout: layout)
        return ends.count == 2 && ends.allSatisfy { outwardSides($0, n: n, layout: layout) == 1 }
    }

    /// The number of routes between the openings, capped at 2: 1 for a perfect maze
    /// (connected, no loops), 0 if the exit can't be reached, 2 if a loop could offer a choice.
    static func countRoutes(n: Int, layout: [Int]) -> Int {
        guard isWellFormed(n: n, layout: layout) else { return 0 }
        let ends = openings(n: n, layout: layout)
        guard route(from: ends[0], to: ends[1], n: n, layout: layout) != nil else { return 0 }
        var passages = 0
        for cell in 0..<(n * n) {
            let r = cell / n, c = cell % n
            if c < n - 1, layout[cell] & east != 0 { passages += 1 }
            if r < n - 1, layout[cell] & south != 0 { passages += 1 }
        }
        let reachable = Set(reach(from: 0, n: n, layout: layout))
        // A connected graph with exactly one fewer edge than vertices is a tree.
        return reachable.count == n * n && passages == n * n - 1 ? 1 : 2
    }

    private static func reach(from start: Int, n: Int, layout: [Int]) -> [Int] {
        var seen = [Bool](repeating: false, count: n * n)
        seen[start] = true
        var stack = [start], out: [Int] = []
        while let cell = stack.popLast() {
            out.append(cell)
            for next in neighbors(cell, n: n, layout: layout) where !seen[next] {
                seen[next] = true
                stack.append(next)
            }
        }
        return out
    }

    /// The marked cells are exactly the route between the openings.
    static func isValidSolution(n: Int, _ s: [Int], layout: [Int]) -> Bool {
        guard s.count == n * n, isWellFormed(n: n, layout: layout) else { return false }
        let ends = openings(n: n, layout: layout)
        guard let path = route(from: ends[0], to: ends[1], n: n, layout: layout) else { return false }
        let onPath = Set(path)
        return (0..<(n * n)).allSatisfy { s[$0] == (onPath.contains($0) ? 1 : 0) }
    }

    // MARK: Rules

    /// Marked cells where the path branches: more than two marked neighbours through open
    /// sides, or more than one at the entrance or exit.
    static func conflicts(n: Int, _ entries: [Int?], layout: [Int]) -> Set<Int> {
        guard layout.count == n * n else { return [] }
        let ends = Set(openings(n: n, layout: layout))
        var bad = Set<Int>()
        for cell in 0..<(n * n) where entries[cell] == 1 {
            let linked = neighbors(cell, n: n, layout: layout).filter { entries[$0] == 1 }.count
            if linked > (ends.contains(cell) ? 1 : 2) { bad.insert(cell) }
        }
        return bad
    }
}

/// A literal open undirected edge. Its canonical orientation is low cell to high cell.
public struct MazeEdge: Codable, Hashable, Sendable {
    public let from: Int
    public let to: Int

    public init(_ a: Int, _ b: Int) {
        from = min(a, b); to = max(a, b)
    }
}

/// Board coordinates measured in cells, not pixels. Straight segments between actual
/// touch samples are traced by boundary intersections; an exact corner is ambiguous.
public struct MazePoint: Codable, Hashable, Sendable {
    public let x: Double
    public let y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public enum MazePath {
    public static func neighbors(of cell: Int, in puzzle: Puzzle) -> [Int] {
        guard puzzle.kind == .maze, let layout = puzzle.layout,
              layout.count == puzzle.cellCount, layout.indices.contains(cell) else { return [] }
        return Maze.neighbors(cell, n: puzzle.size, layout: layout)
    }

    public static func isOpen(_ edge: MazeEdge, in puzzle: Puzzle) -> Bool {
        edge.from < edge.to && neighbors(of: edge.from, in: puzzle).contains(edge.to)
            && neighbors(of: edge.to, in: puzzle).contains(edge.from)
    }

    public static func solution(in puzzle: Puzzle) -> [Int] {
        guard let layout = puzzle.layout, layout.count == puzzle.cellCount else { return [] }
        let ends = Maze.openings(n: puzzle.size, layout: layout)
        guard ends.count == 2 else { return [] }
        let entrance = ends.first { $0 % puzzle.size == 0 } ?? ends[0]
        let exit = ends.first { $0 != entrance } ?? ends[1]
        return Maze.route(from: entrance, to: exit, n: puzzle.size, layout: layout) ?? []
    }

    static func edges(in cells: [Int]) -> Set<MazeEdge> {
        Set(zip(cells, cells.dropFirst()).map { MazeEdge($0.0, $0.1) })
    }

    /// Legacy saves stored marked cells. Convert only that already-rendered path once;
    /// all new sessions explicitly store edges, and never infer links from cells.
    static func legacyEdges(in puzzle: Puzzle, entries: [Int?]) -> Set<MazeEdge> {
        guard entries.count == puzzle.cellCount else { return [] }
        return Set(entries.indices.filter { entries[$0] == 1 }.flatMap { cell in
            neighbors(of: cell, in: puzzle).filter { entries[$0] == 1 }.map { MazeEdge(cell, $0) }
        })
    }

    /// The original weekly reference trace filled marked cells (including empty
    /// annotations), weighting follow-path, dead-end and correction decisions.
    /// Keep this score calibration independent of the new literal gameplay edges.
    static func frozenReferencePercent(in p: Puzzle) -> Int {
        let route = solution(in: p)
        guard !route.isEmpty else { return 100 }
        let layout = p.layout ?? []
        let n = p.size
        var marks = p.startEntries
        var total = 0, count = 0
        for _ in 0..<min(max(1, p.givens.filter { $0 == nil }.count), 256) {
            if route.allSatisfy({ marks[$0] == 1 }) { break }
            var focus: [Int] = []
            var weight = 150 // mistake
            if !marks.indices.contains(where: { p.givens[$0] == nil && marks[$0] != nil && p.solution[$0] != 1 }),
               let i = route.firstIndex(where: { marks[$0] != 1 }) {
                let last = route[max(0, i - 1)]
                let cameFrom = i > 1 ? route[i - 2] : nil
                let wrong = Maze.neighbors(last, n: n, layout: layout).filter { $0 != route[i] && $0 != cameFrom && i > 0 }
                if wrong.isEmpty { focus = [last]; weight = 100 }
                else {
                    var seen: Set<Int> = [last], stack = wrong
                    while let cell = stack.popLast() {
                        guard seen.insert(cell).inserted else { continue }
                        focus.append(cell)
                        stack += Maze.neighbors(cell, n: n, layout: layout).filter { !seen.contains($0) }
                    }
                    focus.sort(); weight = 125
                }
            }
            guard let target = (focus + Array(marks.indices)).first(where: {
                p.givens[$0] == nil && marks[$0] != p.solution[$0]
            }) else { break }
            marks[target] = p.solution[target]
            total += weight; count += 1
        }
        return count > 0 ? min(200, max(100, (total + count / 2) / count)) : 100
    }

    private static func cell(_ p: MazePoint, n: Int) -> Int? {
        guard p.x.isFinite, p.y.isFinite, p.x >= 0, p.y >= 0,
              p.x < Double(n), p.y < Double(n) else { return nil }
        return Int(p.y) * n + Int(p.x)
    }

    /// Return the traversed legal prefix only. Neither a wall, leaving the board nor
    /// ambiguous corner contact may bridge two separate portions of the stroke.
    public static func trace(_ points: [MazePoint], in puzzle: Puzzle) -> [Int] {
        guard puzzle.kind == .maze, let layout = puzzle.layout else { return [] }
        return trace(points, size: puzzle.size, layout: layout)
    }

    /// View-only preview uses the same boundary traversal with the generated board's
    /// visible wall masks. Replay always validates against the authoritative Puzzle.
    public static func trace(_ points: [MazePoint], size n: Int, layout: [Int]) -> [Int] {
        guard (2...100).contains(n), layout.count == n*n,
              layout.allSatisfy({ (0...15).contains($0) }), points.count <= 8192, let first = points.first, let start = cell(first, n: n) else { return [] }
        var path = [start]
        for (a, b) in zip(points, points.dropFirst()) {
            guard let end = cell(b, n: n), let initial = cell(a, n: n), initial == path.last else { break }
            let dx = b.x - a.x, dy = b.y - a.y
            var row = initial / n, col = initial % n
            while row * n + col != end {
                let tx = dx == 0 ? Double.infinity : (Double(col + (dx > 0 ? 1 : 0)) - a.x) / dx
                let ty = dy == 0 ? Double.infinity : (Double(row + (dy > 0 ? 1 : 0)) - a.y) / dy
                if abs(tx - ty) < 1e-9 { return path }
                if tx < ty { col += dx > 0 ? 1 : -1 } else { row += dy > 0 ? 1 : -1 }
                guard (0..<n).contains(row), (0..<n).contains(col) else { return path }
                let next = row * n + col
                guard let last = path.last, Maze.neighbors(last, n: n, layout: layout).contains(next),
                      Maze.neighbors(next, n: n, layout: layout).contains(last) else { return path }
                path.append(next)
                if path.count == 8192 { return path }
            }
        }
        return path
    }

    /// A tap must actually meet one drawn segment, never a neighbouring empty corridor.
    /// At a junction's exact centre the direction is ambiguous, so do nothing.
    public static func edge(at p: MazePoint, drawn: Set<MazeEdge>, in puzzle: Puzzle) -> MazeEdge? {
        guard cell(p, n: puzzle.size) != nil else { return nil }
        let n = puzzle.size
        let hits = drawn.compactMap { edge -> (MazeEdge, Double)? in
            let x = Double(edge.from % n) + 0.5, y = Double(edge.from / n) + 0.5
            let dx = Double(edge.to % n) + 0.5 - x, dy = Double(edge.to / n) + 0.5 - y
            let t = (p.x - x) * dx + (p.y - y) * dy
            guard t >= 0, t <= 1 else { return nil }
            let distance = hypot(p.x - x - t * dx, p.y - y - t * dy)
            return distance <= 0.22 ? (edge, distance) : nil
        }.sorted { $0.1 < $1.1 }
        guard let best = hits.first, hits.count == 1 || hits[1].1 - best.1 > 1e-9 else { return nil }
        return best.0
    }
}
