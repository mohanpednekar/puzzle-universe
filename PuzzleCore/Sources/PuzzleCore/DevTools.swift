import Foundation

// Tools for the dev mode in internal TestFlight builds (see CLAUDE.md, "Dev mode"). Nothing
// here is reachable from a player's build: the app only calls it from dev mode, which is
// compiled out of every build that can reach external testers or the App Store.

extension GameSession {
    /// Finishes the puzzle the way a player could: writes the solution into every open cell, or
    /// plays the remaining moves of a move puzzle. It counts as hinted, so a dev solve never
    /// sets a best time. Returns whether the puzzle is now complete.
    @discardableResult
    public mutating func solveForDev() -> Bool {
        guard !completed else { return true }
        recordHint()
        if puzzle.kind == .maze {
            let solution = MazePath.solution(in: puzzle)
            for edge in mazeEdges.subtracting(MazePath.edges(in: solution)) { removeMaze(edge) }
            if !completed { drawMaze(solution) }
        } else if puzzle.kind.isMoveBased {
            // Take moves back until the position can be finished again, as Check does.
            _ = clearMistakes()
            while !completed, let move = MoveRules.nextMove(in: puzzle, entries: entries, movesMade: movesMade) {
                guard make(move) else { break }
            }
        } else {
            beginBatch()
            for cell in 0..<puzzle.cellCount where !isGiven(cell) && !cellIsCorrect(cell) {
                set(cell, to: puzzle.solution[cell])
            }
            endBatch()
        }
        return completed
    }
}
