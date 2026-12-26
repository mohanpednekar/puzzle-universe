import PuzzleCore
import SwiftUI

/// The board for any puzzle type. The game screen and friend play both draw with it.
struct PuzzleBoard: View {
    let session: GameSession
    var selected: Int?
    var conflicts: Set<Int> = []
    var hintCells: Set<Int> = []
    var highlightPeers = true
    var showRuleColors = true
    var onTap: (Int) -> Void = { _ in }
    var onPaint: (Int, Bool) -> Void = { _, _ in }
    var onPaintEnd: () -> Void = {}
    var mazeGestureVersion: UUID? = nil
    var mazeLocked = false
    var onMazeBegin: () -> UUID? = { UUID() }
    var onMazeCancel: (UUID) -> Void = { _ in }
    var onMaze: (CanonicalBoardAction, TimeInterval, UUID) -> Void = { _, _, _ in }

    var body: some View {
        switch session.puzzle.kind {
        case .sudoku, .futoshiki, .latinSquare, .magicSquare, .knightsTour, .skyscrapers, .kropki, .jigsawSudoku, .sumCages, .cageMath:
            NumberGridBoard(session: session, selected: selected, conflicts: conflicts,
                            highlightPeers: highlightPeers, showRuleColors: showRuleColors, hintCells: hintCells, onTap: onTap)
        case .takuzu:
            TakuzuBoard(session: session, conflicts: conflicts, hintCells: hintCells, onTap: onTap)
        case .queens:
            QueensBoard(session: session, conflicts: conflicts, hintCells: hintCells, onTap: onTap)
        case .lightUp:
            LightUpBoard(session: session, conflicts: conflicts, hintCells: hintCells, onTap: onTap)
        case .slidingTiles:
            SlidingTilesBoard(session: session, hintCells: hintCells, onTap: onTap)
        case .loneNumbers:
            LoneNumbersBoard(session: session, conflicts: conflicts, hintCells: hintCells, tint: session.puzzle.kind.color, onTap: onTap)
        case .mapColouring:
            MapBoard(session: session, conflicts: conflicts, hintCells: hintCells, onTap: onTap)
        case .nonogram:
            NonogramBoard(session: session, conflicts: conflicts, selected: selected, hintCells: hintCells,
                          onPaint: onPaint, onEnd: onPaintEnd)
        case .maze:
            MazeBoard(session: session, conflicts: conflicts, hintCells: hintCells,
                      gestureVersion: mazeGestureVersion, locked: mazeLocked, onBegin: onMazeBegin,
                      onCancel: onMazeCancel, onAction: onMaze)
        case .shapeFit:
            ShapeFitBoard(session: session, conflicts: conflicts, hintCells: hintCells, onPaint: onPaint, onEnd: onPaintEnd)
        case .pegSolitaire:
            PegBoard(session: session, selected: selected, hintCells: hintCells, onTap: onTap)
        case .sowing:
            SowingBoard(session: session, hintCells: hintCells, onTap: onTap)
        case .storehouseSowing:
            StorehouseBoard(session: session, hintCells: hintCells, onTap: onTap)
        case .towerOfHanoi:
            HanoiBoard(session: session, selected: selected, hintCells: hintCells, onTap: onTap)
        case .waterJugs:
            JugsBoard(session: session, selected: selected, hintCells: hintCells, onTap: onTap)
        }
    }
}
