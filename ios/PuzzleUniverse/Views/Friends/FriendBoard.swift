import PuzzleCore
import SwiftUI

/// The board and its plain tools for friend play: no Hint, no Check and no Restart, so nobody
/// gets help the others don't. What a command does is the caller's business.
struct FriendBoard: View {
    let session: GameSession
    @Binding var input: BoardInput
    var locked = false
    /// Runs a command; false when it didn't go through.
    let perform: @MainActor (CanonicalBoardAction) -> Bool

    /// The board while a drag is under way. The whole stroke is run as one command, so it
    /// costs and undoes as one, as in a solo game.
    @State private var preview: GameSession?
    @State private var stroke: [Int] = []
    @State private var strokeValue: Int?

    private var kind: PuzzleKind { session.puzzle.kind }

    var body: some View {
        VStack(spacing: 14) {
            PuzzleBoard(session: preview ?? session, selected: input.selected, conflicts: (preview ?? session).conflicts,
                        onTap: { tap($0) }, onPaint: { paint($0, isFirst: $1) }, onPaintEnd: { endStroke() }, mazeLocked: locked, onMazeBegin: { locked ? nil : UUID() }, onMaze: { action, _, _ in run(action) })
                .allowsHitTesting(!locked)
                .frame(maxWidth: 640)
            controls
                .frame(maxWidth: 560)
                .disabled(locked || session.completed)
        }
        .padding(.horizontal, 12)
    }

    private func tap(_ cell: Int) {
        let before = input.selected
        if let action = input.tap(cell, on: session) {
            run(action)
        } else if input.selected != before, input.selected != nil {
            Haptics.shared.play(.select)
        }
    }

    private func paint(_ cell: Int, isFirst: Bool) {
        // A drag the system cancelled never ended.
        if isFirst { endStroke() }
        let board = preview ?? session
        guard let action = input.paint(cell, isFirst: isFirst, on: board),
              case .paint(let cells, let value) = action, let next = action.played(on: board) else { return }
        preview = next
        stroke += cells
        strokeValue = value
        Haptics.shared.play(action.haptic)
        if next.completed { endStroke() }
    }

    private func endStroke() {
        guard !stroke.isEmpty else { return }
        let action = CanonicalBoardAction.paint(cells: stroke, value: strokeValue)
        stroke = []
        preview = nil
        _ = perform(action)
    }

    private func run(_ action: CanonicalBoardAction) {
        if !locked, (kind != .maze || action.played(on: session) != nil), perform(action) { Haptics.shared.play(action.haptic) }
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 10) {
            ToolButton(title: "Undo", symbol: "arrow.uturn.backward", tint: kind.color,
                       costSeconds: session.nextUndoPenaltySeconds) { run(.undo) }
                .disabled(!session.canUndo)
            if kind.usesNumberPad {
                ToolButton(title: "Erase", symbol: "eraser", tint: kind.color) {
                    if let action = input.erase(on: session) { run(action) }
                }
                ToolButton(title: "Notes", symbol: input.noteMode ? "pencil.circle.fill" : "pencil.circle",
                           tint: kind.color, isOn: input.noteMode) {
                    input.noteMode.toggle()
                    Haptics.shared.play(.toggle)
                }
            }
        }
        if kind == .maze, session.nextMazeRemovalPenaltySeconds > 0 {
            Text("Remove edge +\(session.nextMazeRemovalPenaltySeconds)s")
                .font(.caption.monospacedDigit())
        }
        if kind.usesNumberPad {
            NumberPad(session: session, tint: kind.color, noteMode: input.noteMode) { value in
                if let action = input.enter(value, on: session) { run(action) }
            }
        } else if kind == .nonogram {
            Picker("Paint mode", selection: $input.paintMode) {
                Label("Fill", systemImage: "square.fill").tag(PaintMode.fill)
                Label("Cross", systemImage: "xmark").tag(PaintMode.cross)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 24)
            .onChange(of: input.paintMode) { _, _ in Haptics.shared.play(.toggle) }
        } else if kind == .mapColouring {
            ColourTray(colours: session.puzzle.symbols, selected: input.brush) { choose($0) }
        } else if kind == .shapeFit {
            PieceTray(pieces: session.puzzle.shapePieces, selected: input.brush,
                      placed: session.completedGroups) { choose($0) }
        } else if let limit = session.puzzle.moveLimit {
            Text("Moves: \(session.movesMade) of \(limit)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(kind.color)
        }
    }

    private func choose(_ piece: Int) {
        guard piece != input.brush else { return }
        input.brush = piece
        Haptics.shared.play(.toggle)
    }
}
