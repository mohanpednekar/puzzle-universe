import PuzzleCore
import SwiftUI

/// A maze: walls from the puzzle's layout, the player's path drawn as a glowing line through
/// literal traversed edges. Swipe to draw, tap an existing edge to remove.
struct MazeBoard: View {
    let session: GameSession
    let conflicts: Set<Int>
    /// Cells the current hint points at.
    var hintCells: Set<Int> = []
    var gestureVersion: UUID? = nil
    var locked = false
    let onBegin: () -> UUID?
    let onCancel: (UUID) -> Void
    let onAction: (CanonicalBoardAction, TimeInterval, UUID) -> Void
    @State private var gestureID: UUID?

    @State private var points: [MazePoint] = []
    @State private var strokeStart: ContinuousClock.Instant?
    @State private var strokeInvalidated = false
    @FocusState private var keyboardCell: Int?
    /// Falls back to false when a drag ends or the system cancels it.
    @GestureState private var dragging = false

    private var puzzle: Puzzle { session.puzzle }
    private var n: Int { puzzle.size }
    private var layout: [Int] { puzzle.layout ?? Array(repeating: 15, count: puzzle.cellCount) }

    // Open-side bits, as stored in the puzzle's layout.
    private static let north = 1, east = 2, south = 4, west = 8

    /// The entrance opens through the left edge, the exit through the right.
    private var entrance: Int? { (0..<n).map { $0 * n }.first { layout[$0] & Self.west != 0 } }
    private var exit: Int? { (0..<n).map { $0 * n + n - 1 }.first { layout[$0] & Self.east != 0 } }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let cell = side / CGFloat(n)
            ZStack(alignment: .topLeading) {
                // Fixes the stack's size so offset cells line up with the board's corner.
                Color.clear.frame(width: side, height: side)
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.boardBackground)
                pathLayer(cell: cell)
                wallLayer(cell: cell)
                endMarkers(cell: cell)
                hintLayer(cell: cell)
                accessibilityCells(cell: cell)
            }
            .frame(width: side, height: side, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { value in
                        if points.isEmpty {
                            guard !locked, !strokeInvalidated, let id = onBegin() else { return }
                            gestureID = id
                            strokeStart = ContinuousClock().now
                            points.append(point(value.startLocation, cell))
                        }
                        if gestureID != nil, points.count < 8192 { points.append(point(value.location, cell)) }
                    }
                    .onEnded { value in
                        guard !locked, !strokeInvalidated, let id = gestureID, !points.isEmpty else { cancelStroke(); return }
                        if points.count < 8192 { points.append(point(value.location, cell)) }
                        let moved = points.contains {
                            hypot($0.x - points[0].x, $0.y - points[0].y) * Double(cell) >= 6
                        }
                        let cells = MazePath.trace(points, in: puzzle)
                        let duration = strokeStart.map { start in
                            let parts = start.duration(to: ContinuousClock().now).components
                            return max(0, Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
                        } ?? 0
                        points = []; strokeStart = nil; gestureID = nil
                        if moved {
                            guard cells.count >= 2 else { onCancel(id); return }
                            onAction(.mazeDraw(cells: cells), duration, id)
                        } else if let edge = MazePath.edge(at: point(value.startLocation, cell),
                                                          drawn: session.mazeEdges, in: puzzle) {
                            onAction(.mazeRemove(edge), 0, id)
                        } else { onCancel(id) }
                    }
            )
            .onChange(of: dragging) { _, active in
                if !active { cancelStroke(); strokeInvalidated = false }
            }
            .onChange(of: session.puzzle.id) { _, _ in invalidateStroke(); keyboardCell = nil }
            .onChange(of: gestureVersion) { _, _ in invalidateStroke() }
            .onChange(of: session.history) { _, _ in invalidateStroke() }
            .onChange(of: locked) { _, value in if value { invalidateStroke() } }
            .onDisappear { invalidateStroke() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func cancelStroke() {
        if let id = gestureID { onCancel(id) }
        gestureID = nil; points = []; strokeStart = nil
    }

    private func invalidateStroke() {
        if dragging || gestureID != nil { strokeInvalidated = true }
        cancelStroke()
    }

    private func namedAction(_ action: CanonicalBoardAction) {
        guard !locked, let id = onBegin() else { return }
        onAction(action, 0, id)
    }

    private func point(_ location: CGPoint, _ cell: CGFloat) -> MazePoint {
        MazePoint(x: Double(location.x / cell), y: Double(location.y / cell))
    }

    private func center(_ i: Int, _ cell: CGFloat) -> CGPoint {
        CGPoint(x: (CGFloat(i % n) + 0.5) * cell, y: (CGFloat(i / n) + 0.5) * cell)
    }

    private func pathLayer(cell: CGFloat) -> some View {
        let entries = session.entries
        let color = puzzle.kind.color
        let bad = conflicts
        let cells = MazePath.trace(points, in: puzzle)
        let preview = Set(zip(cells, cells.dropFirst()).map { MazeEdge($0.0, $0.1) })
        let edges = session.mazeEdges.union(preview)
        let n = self.n
        return Canvas { ctx, _ in
            var links = Path()
            for edge in edges {
                links.move(to: center(edge.from, cell))
                links.addLine(to: center(edge.to, cell))
            }
            ctx.stroke(links, with: .color(color.opacity(0.85)),
                       style: StrokeStyle(lineWidth: cell * 0.34, lineCap: .round, lineJoin: .round))
            for i in 0..<(n * n) where entries[i] == 1 {
                let p = center(i, cell), r = cell * 0.22
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                         with: .color(bad.contains(i) ? Theme.conflict : puzzle.kind.secondaryColor))
            }
        }
        .allowsHitTesting(false)

    }

    private func wallLayer(cell: CGFloat) -> some View {
        let layout = self.layout
        let n = self.n
        return Canvas { ctx, _ in
            var walls = Path()
            for i in 0..<(n * n) {
                let x = CGFloat(i % n) * cell, y = CGFloat(i / n) * cell
                if layout[i] & Self.north == 0 {
                    walls.move(to: CGPoint(x: x, y: y))
                    walls.addLine(to: CGPoint(x: x + cell, y: y))
                }
                if layout[i] & Self.west == 0 {
                    walls.move(to: CGPoint(x: x, y: y))
                    walls.addLine(to: CGPoint(x: x, y: y + cell))
                }
                if i / n == n - 1, layout[i] & Self.south == 0 {
                    walls.move(to: CGPoint(x: x, y: y + cell))
                    walls.addLine(to: CGPoint(x: x + cell, y: y + cell))
                }
                if i % n == n - 1, layout[i] & Self.east == 0 {
                    walls.move(to: CGPoint(x: x + cell, y: y))
                    walls.addLine(to: CGPoint(x: x + cell, y: y + cell))
                }
            }
            ctx.stroke(walls, with: .color(.white.opacity(0.8)),
                       style: StrokeStyle(lineWidth: max(2, cell * 0.09), lineCap: .round))
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func endMarkers(cell: CGFloat) -> some View {
        if let entrance {
            Image(systemName: "arrow.right")
                .font(.system(size: cell * 0.42, weight: .heavy))
                .foregroundStyle(Theme.given)
                .position(center(entrance, cell))
                .allowsHitTesting(false)
        }
        if let exit {
            Image(systemName: "flag.checkered")
                .font(.system(size: cell * 0.42, weight: .heavy))
                .foregroundStyle(Theme.given)
                .position(center(exit, cell))
                .allowsHitTesting(false)
        }
    }

    /// The squares the current hint points at, drawn over the walls and path.
    private func hintLayer(cell: CGFloat) -> some View {
        ForEach(hintCells.sorted(), id: \.self) { i in
            Color.clear
                .frame(width: cell, height: cell)
                .hintGlow(true, cornerRadius: cell * 0.2)
                .offset(x: CGFloat(i % n) * cell, y: CGFloat(i / n) * cell)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Invisible cells that describe the maze to VoiceOver and let it mark the path.
    private func accessibilityCells(cell: CGFloat) -> some View {
        ForEach(0..<(n * n), id: \.self) { i in
            Color.clear
                .frame(width: cell, height: cell)
                .offset(x: CGFloat(i % n) * cell, y: CGFloat(i / n) * cell)
                .focusable()
                .focused($keyboardCell, equals: i)
                .onKeyPress(keys: [.upArrow, .rightArrow, .downArrow, .leftArrow], phases: .down) { press in
                    let next: Int
                    switch press.key {
                    case .upArrow: next = i - n
                    case .rightArrow: next = i + 1
                    case .downArrow: next = i + n
                    case .leftArrow: next = i - 1
                    default: return .ignored
                    }
                    guard MazePath.neighbors(of: i, in: puzzle).contains(next) else { return .handled }
                    if press.modifiers.contains(.shift) && !press.modifiers.contains(.option) {
                        namedAction(.mazeDraw(cells: [i,next]))
                    } else if press.modifiers.contains(.option) && !press.modifiers.contains(.shift) {
                        namedAction(.mazeRemove(MazeEdge(i,next)))
                    }
                    keyboardCell = next
                    return .handled
                }
                .accessibilityElement()
                .accessibilityLabel(accessibilityLabel(i))
                .accessibilityIdentifier("maze-cell-\(i)")
                .accessibilityAddTraits(.isButton)
                .accessibilityActions {
                    ForEach(MazePath.neighbors(of: i, in: puzzle), id: \.self) { next in
                        let edge = MazeEdge(i, next)
                        if session.mazeEdges.contains(edge) {
                            Button("Remove " + direction(from: i, to: next) + (session.nextMazeRemovalPenaltySeconds > 0 ? " +\(session.nextMazeRemovalPenaltySeconds)s" : "")) { namedAction(.mazeRemove(edge)) }
                        } else {
                            Button("Draw " + direction(from: i, to: next)) { namedAction(.mazeDraw(cells: [i, next])) }
                        }
                    }
                }
        }
    }

    private func direction(from: Int, to: Int) -> String {
        switch to - from {
        case 1: return "east"
        case -1: return "west"
        case n: return "south"
        default: return "north"
        }
    }

    private func accessibilityLabel(_ i: Int) -> String {
        var parts = ["Row \(i / n + 1), column \(i % n + 1)"]
        if i == entrance { parts.append("entrance") }
        if i == exit { parts.append("exit") }
        let drawn = MazePath.neighbors(of: i, in: puzzle).filter { session.mazeEdges.contains(MazeEdge(i, $0)) }
        parts.append(drawn.isEmpty ? "no drawn edges" : "drawn " + drawn.map { direction(from: i, to: $0) }.joined(separator: ", "))
        let open = layout[i]
        let sides = [(Self.north, "north"), (Self.east, "east"), (Self.south, "south"), (Self.west, "west")]
            .filter { open & $0.0 != 0 }.map { $0.1 }
        parts.append(sides.isEmpty ? "walled in" : "open to the " + sides.joined(separator: ", "))
        if conflicts.contains(i) { parts.append("path branches here") }
        if hintCells.contains(i) { parts.append("the hint points here") }
        return parts.joined(separator: ", ")
    }
}
