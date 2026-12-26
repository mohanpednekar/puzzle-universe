import PuzzleCore
import SwiftUI

/// Today's daily ladder (`DailyLadder`): five Lunar puzzles picked at random for the player;
/// finishing them opens five Solar, then Stellar, then Galactic and Cosmic (those two in Plus).
/// The last game with time on its clock waits in a bar above the tab bar, in reach however far the
/// page is scrolled, until it's finished or waved away.
struct TodayView: View {
    let today: DayKey
    @Environment(CanonicalSoloAuthority.self) private var authority: CanonicalSoloAuthority?
    @Environment(ProgressStore.self) private var store
    @Environment(Purchases.self) private var purchases
    @Environment(\.playGame) private var play
    @Environment(\.shoulderHUD) private var shoulderHUD
    @Environment(\.usesNativeResumeAccessory) private var usesNativeResumeAccessory

    var body: some View {
        let summary = store.streak(today: today)
        let streak = summary.current
        TabScreen(bar: (usesNativeResumeAccessory ? nil : store.gameToContinue).map { last in
            let generation = store.saveGeneration
            return ContinueBar(session: last) {
                guard generation == store.saveGeneration,
                      store.gameToContinue?.puzzle.id == last.puzzle.id else { return }
                play(.resume(last.puzzle.id))
            } hide: {
                guard generation == store.saveGeneration,
                      store.gameToContinue?.puzzle.id == last.puzzle.id else { return }
                if let authority {
                    Task {
                        guard generation == store.saveGeneration,
                              store.gameToContinue?.puzzle.id == last.puzzle.id else { return }
                        _ = await authority.perform(.hideContinue(id: last.puzzle.id), in: store)
                    }
                } else { store.hideFromContinue(id: last.puzzle.id) }
            }
            .id(last.puzzle.id)
        }) {
            TabHeader(title: "Logiverse", subtitle: today.date().formatted(date: .abbreviated, time: .omitted)) {
                NavigationLink {
                    StreakDetailView(today: today)
                } label: {
                    Label("\(streak)", systemImage: "flame.fill")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(.orange.opacity(0.15), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(streak) day streak, open streak")
                .accessibilityIdentifier("today-streak")
                if summary.freezes > 0 {
                    NavigationLink {
                        StreakDetailView(today: today)
                    } label: {
                        Label("\(summary.freezes)", systemImage: "snowflake")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 44)
                            .background(.cyan.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(summary.freezes) streak freezes, open streak")
                    .accessibilityIdentifier("today-freezes")
                }
            }

            if let missed = repairDay(summary) {
                NavigationLink {
                    ArchiveDayView(day: missed, today: today)
                } label: {
                    RepairCard(day: missed, today: today, window: purchases.rules.streak.repairWindowDays)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("today-repair")
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    SectionTitle(text: "Daily Challenge")
                    Spacer(minLength: 4)
                    if !shoulderHUD {
                        Label("\(store.dailyStardustCount(today)) Stardust", systemImage: "sparkle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.hint)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(store.dailyStardustCount(today)) Stardust")
                            .accessibilityIdentifier("daily-stardust")
                    }
                }
                DailyLadder(day: today)
            }
        }
        .shoulderReadout(ShoulderReadout(text: "\(store.dailyStardustCount(today))", symbol: "sparkle",
                                        label: "\(store.dailyStardustCount(today)) Stardust", identifier: "daily-stardust"))
    }

    /// The newest missed day that can still mend the streak: after the first day the player
    /// ever solved, and on or after launch.
    private func repairDay(_ summary: StreakSummary) -> DayKey? {
        guard let first = summary.stars.first else { return nil }
        return summary.repairable.first { $0 > first && $0 >= purchases.rules.launchDay }
    }
}

private struct RepairCard: View {
    let day: DayKey
    let today: DayKey
    let window: Int

    var body: some View {
        let lastChance = day.offset(by: window - 1)
        let daysLeft = today.days(to: lastChance)
        HStack(spacing: 12) {
            Image(systemName: "bandage.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Mend your streak")
                    .font(.subheadline.weight(.semibold))
                Text("\(day.date().formatted(.dateTime.weekday(.wide))) · 5 puzzles · \(daysLeft == 0 ? "Today" : "\(daysLeft + 1)d left")")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .cosmicCard(.orange, radius: 14)
    }
}

/// The game to go back to, in one short row. A swipe to either side or the close button puts it
/// away; the game itself stays saved (`ProgressStore.hideFromContinue`).
struct ContinueBar: View {
    let session: GameSession
    var native = false
    let resume: () -> Void
    let hide: () -> Void
    /// How far a finger has pulled it aside.
    @State private var pull: CGFloat = 0
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String { session.puzzle.kind.displayName }
    private var level: String { session.puzzle.difficulty.displayName }

    var body: some View {
        let color = session.puzzle.kind.color
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        HStack(spacing: 0) {
            Button(action: resume) { row }
                .buttonStyle(PressableStyle())
                .accessibilityShowsLargeContentViewer { Label("Continue \(name), \(level)", systemImage: "play.fill") }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(session.isTimed ? "Continue \(name), \(level), \(session.effectiveElapsed.clockString)" : "Continue \(name), \(level)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "Hide", hide)
                .accessibilityIdentifier("today-continue")
            // Like closing a sheet, putting it away plays no haptic: nothing is lost.
            Button { withAnimation(.easeOut(duration: 0.2)) { hide() } } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(minWidth: 44, minHeight: 44, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityShowsLargeContentViewer { Label("Hide Continue", systemImage: "xmark") }
            .accessibilityLabel("Hide Continue")
            .accessibilityHint("Your game stays saved")
            .accessibilityIdentifier("today-continue-hide")
        }
        .fixedSize(horizontal: false, vertical: true)
        // The native accessory supplies its own glass. Only the older/wide
        // Today inset needs the former card surface.
        .background {
            if !native {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Theme.space.opacity(0.75)))
                    .overlay(shape.fill(color.opacity(0.14)))
                    .overlay(shape.strokeBorder(Theme.panelStroke))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .offset(x: pull)
        .opacity(width > 0 ? 1 - min(abs(pull) / width, 1) * 0.8 : 1)
        // Ahead of the buttons, so letting go of a swipe never opens the game.
        .highPriorityGesture(swipe)
        // Past this size it would cover the page: touching and holding it shows it large instead,
        // as in the tab bar.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var row: some View {
        HStack(spacing: native ? 8 : 12) {
            PlanetDot(kind: session.puzzle.kind, size: native ? 28 : 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.isTimed ? "Continue · \(session.effectiveElapsed.clockString)" : "Continue")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                Text("\(name) · \(level)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                ProgressView(value: session.progress)
                    .tint(session.puzzle.kind.color)
            }
            Image(systemName: "play.fill")
                .foregroundStyle(session.puzzle.kind.color)
        }
        .padding(.leading, native ? 10 : 14)
        .padding(.trailing, 6)
        .padding(.vertical, native ? 4 : 8)
        .contentShape(Rectangle())
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { pull = $0.translation.width }
            .onEnded { drag in
                let reach = drag.predictedEndTranslation.width
                guard width > 0, abs(reach) > width * 0.4, reach * drag.translation.width > 0 else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { pull = 0 }
                    return
                }
                // Never leave an inaccessible empty accessory if dismissal is
                // rejected (for example while reconnecting) or the save changes.
                if reduceMotion {
                    pull = 0
                    hide()
                } else {
                    withAnimation(.easeOut(duration: 0.18)) {
                        pull = (reach < 0 ? -1 : 1) * (width + 40)
                    } completion: {
                        hide()
                        pull = 0
                    }
                }
            }
    }
}
