import PuzzleCore
import SwiftUI

extension League {
    var symbol: String {
        switch self {
        case .asteroid: "circle.hexagongrid.fill"
        case .comet: "sparkle"
        case .moon: "moon.fill"
        case .planet: "globe.europe.africa.fill"
        case .magnetar: "dot.radiowaves.left.and.right"
        case .pulsar: "sun.max.fill"
        case .quasar: "rays"
        case .singularity: "smallcircle.filled.circle.fill"
        case .protostar: "sparkle"
        case .hypergiant: "sun.max.fill"
        }
    }

    var color: Color {
        switch self {
        case .asteroid: Color(red: 0.62, green: 0.58, blue: 0.54)
        case .comet: Color(red: 0.45, green: 0.80, blue: 1.0)
        case .moon: Color(red: 0.82, green: 0.84, blue: 0.95)
        case .planet: Color(red: 0.40, green: 0.85, blue: 0.62)
        case .magnetar: Color(red: 1.0, green: 0.50, blue: 0.70)
        case .pulsar: Color(red: 1.0, green: 0.78, blue: 0.35)
        case .quasar: Color(red: 0.70, green: 0.55, blue: 1.0)
        case .singularity: Color(red: 0.95, green: 0.95, blue: 1.0)
        case .protostar: Color(red: 1.0, green: 0.58, blue: 0.30)
        case .hypergiant: Color(red: 0.48, green: 0.74, blue: 1.0)
        }
    }
}

/// The League tab: today's league puzzle, this week's standings and the ladder. League play
/// starts only here, so a player always knows when a solve counts (and that it has no Hint or
/// Check). Everything shown comes from `LeagueState` and the seeded field in PuzzleCore.
struct LeagueView: View {
    @Environment(\.timeZone) private var timeZone
    let today: DayKey
    @Environment(CanonicalSoloAuthority.self) private var authority: CanonicalSoloAuthority?
    @Environment(ProgressStore.self) private var store
    @Environment(\.playGame) private var play
    @Environment(FlightDeck.self) private var deck
    /// Where the week's result shows its league, for the promotion flight to land on.
    @State private var resultEmblem: CGRect?
    @State private var viewportFrame: CGRect?
    @State private var isOnScreen = false
    /// Whether a promotion flight from this screen is in the air.
    @State private var isFlying = false
    /// The others in this week's group; rivals are built off the main thread (each day's reference needs its puzzle).
    @State private var field: [LeagueRival] = []
    @State private var fieldKey = ""
    /// Bumped at local midnight so an open League screen moves on to the new day by itself.
    @State private var midnightTick = 0
    /// True while a new try is being started, so a second tap can't spend another try.
    @State private var starting = false
    @State private var rulesLeague: League?

    /// The real day: `today` only refreshes when the app comes back, so an app left
    /// open past midnight would otherwise show yesterday's round.
    private var day: DayKey { authority != nil ? store.currentLeagueDay : max(today, store.currentGameDay) }

    var body: some View {
        let _ = timeZone
        if store.league.rulesVersion.isScoreBased,
           store.saveKey == ProgressStore.devSaveKey || authority?.weeklyLeagueConfigured == true {
            ScoredLeagueScreen()
                // The persistent Dev dock queues a deliberate visual replay
                // while minimizing. Weekly preview must consume that cue too.
                .onAppear { isOnScreen = true; flyIfPromoted() }
                .onDisappear { isOnScreen = false }
                .onChange(of: deck.isActive) { _, active in if active { flyIfPromoted() } }
                .onChange(of: store.leagueFlightCue) { flyIfPromoted() }
        } else if let authority, authority.weeklyLeagueConfigured {
            legacyBody.task {
                // Cut over only from a fresh occurrence, using the authenticated
                // player identity. No local Dev state or UI toggle is involved.
                _ = await authority.perform(.prepareWeeklyLeague, in: store)
            }
        } else if store.league.rulesVersion == .weeklyScored {
            TabScreen {
                TabHeader(title: "League", subtitle: "Ranked play unavailable")
                Text("Weekly ranking configuration is not connected. Your saved progress is safe.").font(.caption)
            }
        } else {
            legacyBody
        }
    }

    private var legacyBody: some View {
        let state = { var snapshot = store.league; snapshot.join(today: day); return snapshot }()
        let _ = midnightTick
        let _ = store.clockRevision // dev mode's time skips move the day
        let today = day
        let week = state.week ?? LeagueWeek(containing: today)
        let version = state.rulesVersion
        let practiceOnly = authority == nil && store.saveKey != ProgressStore.devSaveKey
        return TabScreen {
            TabHeader(title: "League", subtitle: authority == nil ? "Practice · \(subtitle(week))" : subtitle(week)) {
                LeagueDeadlineFallback(week: week)
            }
            if practiceOnly {
                Text("Simulated opponents · no live rank or rewards")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("league-practice-notice")
            }
            LadderStrip(state: state) { rulesLeague = $0 }
            let standings = state.hasJoined && authority == nil
                ? WeekStandings(state: state, week: week, today: today,
                                field: fieldKey == key(week, state.league, version) ? field : nil) : nil
            AdaptivePair {
                if store.leagueRankPending {
                    Text("Previous League result awaiting verification. Solo play remains available.")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("canonical-league-rank-pending")
                } else {
                    RoundCard(state: state, today: today, starting: starting, start: start, resume: { play(.league($0)) })
                }
                if let result = state.unseenResult {
                    // Until its flight hides the screen, a promotion still shows the league it leaves.
                    ResultCard(result: result, shown: authority == nil && state.promotionToFly == result ? result.league : result.next,
                               canonical: authority != nil, practiceOnly: practiceOnly,
                               // While a journey carries the screen, keep the place it lands back in.
                               emblemFrame: Binding(get: { resultEmblem }, set: { if deck.flight?.journey != true { resultEmblem = $0 } })) {
                        acknowledge(result)
                    }
                }
                if authority != nil, let expired = store.latestLeagueNoContest {
                    Text("Week of \(expired.monday.description): No contest · Game Center ranking expired. No rank or reward.")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("canonical-league-no-contest")
                }
                // The rank and benefit follow the current puzzle.
                LeagueHero(league: state.league, version: version, joined: state.hasJoined, canonical: authority != nil,
                           practiceOnly: practiceOnly, standings: standings, loading: state.hasJoined && authority == nil && standings == nil)
            } trailing: {
                if state.hasJoined, authority == nil {
                    StandingsCard(state: state, version: version, standings: standings)
                }
                if let authority {
                    Text(authority.leaguePublicationStatus)
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("canonical-league-publication-status")
                    if state.needsVerifiedRank(today: today) {
                        Text("Waiting for verified weekly settlement. Rewards are pending.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                // Rules are presented on every league's own sheet, including unreached leagues.
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewportFrame = $0 }
        .sheet(item: $rulesLeague) { league in
            LeagueRulesSheet(league: league, version: version, canonical: authority != nil,
                             practiceOnly: practiceOnly, current: state.hasJoined && state.league == league, reached: state.hasReached(league))
                .presentationDragIndicator(.visible)
                .presentationBackground(.ultraThinMaterial)
        }
        .leagueCountdown(week: week, store: store)
        .onAppear {
            isOnScreen = true
            flyIfPromoted()
        }
        .onDisappear { isOnScreen = false }
        .onChange(of: deck.isActive) { _, active in if active { flyIfPromoted() } }
        .onChange(of: store.leagueFlightCue) { flyIfPromoted() }
        .onChange(of: store.league.promotionToFly?.week) { flyIfPromoted() }
        .task(id: day) {
            guard authority == nil else { return }
            await store.settleLeague(today: day)
            // Redraw at midnight: `day` then changes, and this task runs again for the new day.
            let wait = store.leagueBoundary(day.offset(by: 1)).timeIntervalSince(store.now())
            try? await Task.sleep(for: .seconds(max(1, wait + 1)))
            if !Task.isCancelled { midnightTick += 1 }
        }
        .task(id: key(week, state.league, version) + "-\(state.hasJoined)") {
            guard authority == nil, state.hasJoined else { return }
            let league = state.league
            let built = await Task.detached(priority: .userInitiated) {
                LeagueField.rivals(week: week, league: league, version: version)
            }.value
            guard !Task.isCancelled else { return }
            field = LeagueField.group(players: [], rivals: built)
            fieldKey = key(week, league, version)
        }
    }

    private func key(_ week: LeagueWeek, _ league: League, _ version: LeagueRulesVersion) -> String { "\(week)-\(league.rawValue)-\(version.rawValue)" }

    private func subtitle(_ week: LeagueWeek) -> String {
        let start = store.leagueBoundary(week.monday).formatted(.dateTime.month(.abbreviated).day())
        return "Week of \(start)"
    }

    /// Opens the next try's board, hidden behind Start. Nothing is spent until the player taps
    /// Start there, which also gives up any try under way. Settles first in case midnight passed
    /// since the screen was drawn.
    private func start() {
        guard !starting else { return }
        starting = true
        let now = day
        Task {
            defer { starting = false }
            // A save switch meanwhile (dev mode on or off) ends this tap: its day was the old save's.
            if let authority {
                guard await authority.perform(.refresh, in: store) else { return }
            } else {
                guard await store.settleLeague(today: now) else { return }
            }
            guard let attempt = store.nextLeagueAttempt(today: store.currentLeagueDay) else { return }
            play(.league(attempt))
        }
    }

    /// What tapping Onward on a week's result feels like. A climb was already felt when its
    /// flight landed (`promoted`); a drop is felt here; staying is navigation and plays nothing.
    nonisolated static func haptic(for outcome: LeagueResult.Outcome) -> HapticEvent? {
        switch outcome {
        case .down: .relegated
        case .up, .stay: nil
        }
    }

    // MARK: The promotion flight

    /// A week that ended in promotion flies the player through space from the old league's body
    /// to the new one, the first time its result shows (and when dev mode replays one), and
    /// stays on the arrival until the player taps; a tap before then skips to it. The first
    /// promotion to a league is a journey. Reduce Motion gets a cross-fade inside `SpaceFlightView`.
    private func flyIfPromoted() {
        guard authority == nil, deck.isActive, isOnScreen, !isFlying, !store.flightsHeld else { return }
        let weeklyPreview = store.league.rulesVersion.isScoreBased
        // A weekly score screen has no provider-settled promotion to simulate.
        // Only the explicit isolated sandbox replay may run here.
        if weeklyPreview && store.saveKey != ProgressStore.devSaveKey { return }
        if let from = store.takeLeagueFlightReplay(), let to = from.up {
            fly(from: from, to: to, subtitle: "A replay from dev mode", landing: nil,
                journey: store.isFirstJourney(to: ProgressStore.journeyKey(league: to), replay: true), onHidden: {})
            return
        }
        guard !weeklyPreview, let result = store.league.promotionToFly else { return }
        let generation = store.saveGeneration
        Task {
            // Let the screen settle first, so the flight lifts off from the result as it shows.
            try? await Task.sleep(for: .seconds(0.6))
            guard deck.isActive, isOnScreen, !isFlying, !store.flightsHeld, store.saveGeneration == generation,
                  store.league.promotionToFly == result else { return }
            // The emblem draws its body a quarter larger than its frame (`LeagueEmblem`).
            // The current puzzle now leads the page. If the result has scrolled
            // below the visible viewport, use the flight's centered fallback,
            // not an offscreen landing coordinate.
            let landing: CGRect? = resultEmblem.flatMap { emblem in
                guard let viewportFrame, viewportFrame.contains(emblem) else { return nil }
                return emblem.insetBy(dx: -emblem.width / 8, dy: -emblem.height / 8)
            }
            // The first promotion to a league is a journey: the whole screen flies into space.
            let key = ProgressStore.journeyKey(league: result.next)
            let journey = store.isFirstJourney(to: key)
            fly(from: result.league, to: result.next,
                subtitle: store.saveKey == ProgressStore.devSaveKey ? "Dev simulation: finished \(ordinal(result.rank))"
                    : "Practice: finished \(ordinal(result.rank)) against simulated opponents", landing: landing,
                journey: journey) {
                // Hidden behind the flight, the result changes to the new league's body.
                store.markLeaguePromotionFlown(result, generation: generation)
                if journey, store.saveGeneration == generation { store.markJourneyFlown(key) }
            }
        }
    }

    /// Higher leagues fly grander: Comet is the first step up, the top league the last.
    static func grandeur(to league: League) -> FlightGrandeur {
        FlightGrandeur.promotion(league)
    }

    /// What landing in `league` feels like.
    static func arrival(to league: League) -> HapticEvent { grandeur(to: league).isGrand ? .promotedGrand : .promoted }

    private func fly(from: League, to: League, subtitle: String, landing: CGRect?, journey: Bool, onHidden: @escaping () -> Void) {
        isFlying = true
        let generation = store.saveGeneration
        // Drawn as `LeagueEmblem` draws them, so nothing changes as the flight lands.
        deck.fly(SpaceFlight(route: .travel(from: FlightBody { LeagueBody(league: from, size: $0) },
                                            to: FlightBody { LeagueBody(league: to, size: $0) }),
                             title: "Promoted to \(to.displayName)", subtitle: subtitle,
                             grandeur: Self.grandeur(to: to), journey: journey,
                             // The arrival stays on screen until the player taps.
                             waitsForTap: true,
                             departure: journey ? .voyage : .launch, arrival: Self.arrival(to: to),
                             onHidden: onHidden,
                             onFinish: {
                                 isFlying = false
                                 // Let the deck finish updating its current flight before trying
                                 // the next pending promotion.
                                 Task { @MainActor in
                                     guard store.saveGeneration == generation else { return }
                                     flyIfPromoted()
                                 }
                             }), from: landing)
    }

    /// Feeling the week's outcome is the player's own tap, never a surprise on opening League.
    private func acknowledge(_ result: LeagueResult) {
        if let authority {
            Task {
                guard await authority.perform(.acknowledgeLeague(expected: result.week), in: store) else { return }
                if result.outcome == .up {
                    Haptics.shared.play(Self.arrival(to: result.next), grandeur: Self.grandeur(to: result.next))
                } else if let event = Self.haptic(for: result.outcome) { Haptics.shared.play(event) }
            }
            return
        }
        // Onward tapped before the flight took off: the climb is still felt, once.
        if store.league.promotionToFly == result {
            store.markLeaguePromotionFlown(result, generation: store.saveGeneration)
            Haptics.shared.play(Self.arrival(to: result.next), grandeur: Self.grandeur(to: result.next))
        }
        store.acknowledgeLeagueResult()
        if let event = Self.haptic(for: result.outcome) { Haptics.shared.play(event) }
    }
}

private struct ResultCard: View {
    let result: LeagueResult
    /// The league whose body the card shows.
    let shown: League
    let canonical: Bool
    let practiceOnly: Bool
    @Binding var emblemFrame: CGRect?
    let onDone: () -> Void

    private var headline: String {
        if result.leftLeague == true { return "Out of the league" }
        return switch result.outcome {
        case .up: "Up to \(result.next.displayName)!"
        case .down: "Down to \(result.next.displayName)"
        case .stay: "Staying in \(result.next.displayName)"
        }
    }

    private var detail: String {
        if result.leftLeague == true { return "No completed League puzzle last week. Complete one to rejoin Asteroid." }
        if practiceOnly {
            return "Practice: finished \(ordinal(result.rank)) against simulated opponents, with \(result.seconds.clockString) in all."
        }
        if let population = result.rankedPopulation {
            return "Finished \(ordinal(result.rank)) of \(population) in \(result.league.displayName) · \(result.seconds.clockString)."
        }
        if canonical { return "No completed League puzzle that week." }
        return "You finished \(ordinal(result.rank)) of \(LeagueRules.groupSize) in \(result.league.displayName), with \(result.seconds.clockString) in all."
    }

    var body: some View {
        Panel(tint: result.next.color) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    LeagueEmblem(league: shown, size: 44)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { emblemFrame = $0 }
                        .onDisappear { emblemFrame = nil }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(practiceOnly ? "Last week · practice" : "Last week")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.6))
                        Text(headline)
                            .font(.title3.bold())
                    }
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                if !practiceOnly, let reward = result.photonReward, reward > 0 {
                    Label("+\(reward) Photons to Vault", systemImage: "sun.max.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.hint)
                        .accessibilityIdentifier("league-photon-reward")
                }
                Button(action: onDone) {
                    Text("Onward")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(result.next.color.opacity(0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("league-result-done")
            }
        }
        .accessibilityIdentifier("league-result")
    }
}

/// The player's league and their place in it this week: the emblem, the league's rules in a
/// line, the rank, and a bar of the week's three zones (up, stay, drop) with the player on it.
private struct LeagueHero: View {
    let league: League
    let version: LeagueRulesVersion
    let joined: Bool
    let canonical: Bool
    let practiceOnly: Bool
    /// This week's table so far; nil before joining, online, or while the rivals are built.
    let standings: WeekStandings?
    let loading: Bool

    var body: some View {
        let bands = LeagueRules.bands(in: league, version: version)
        let tries = version.tries(in: league)
        let player = standings?.player
        Panel(tint: league.color) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 14) {
                    LeagueEmblem(league: league, size: 60)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(practiceOnly ? (joined ? "Practice league" : "Start practice") : (joined ? "Your league" : "Join the league"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.65))
                        Text(league.displayName)
                            .font(.title2.bold())
                        Text("\(version.difficulty(in: league).displayName) · \(tries) \(tries == 1 ? "try" : "tries") a day")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(league.color)
                    }
                    Spacer(minLength: 0)
                    if let player {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(ordinal(player.rank))
                                .font(.title.bold().monospacedDigit())
                            Text(practiceOnly ? "of \(LeagueRules.groupSize) simulated" : "of \(LeagueRules.groupSize)")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    } else if loading {
                        ProgressView()
                    }
                }
                if joined, !canonical {
                    ZoneBar(bands: bands, rank: player?.rank, color: league.color)
                }
                Text(caption(bands: bands, player: player))
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
                if joined, !practiceOnly {
                    Label("\(LeagueState.basePhotonReward(in: league)) extra Core capacity", systemImage: "sun.max.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.hint)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("league-current")
    }

    private func caption(bands: (up: Int, stay: Int, down: Int), player: WeekStandings.Row?) -> String {
        guard joined else { return "Complete a League puzzle to join Asteroid." }
        if canonical { return movement(bands) }
        guard let standings, let player else {
            return loading ? movement(bands) : "\(movement(bands)) Your place shows once you've played today's puzzle."
        }
        if standings.days <= 0 { return "\(movement(bands)) Your place shows once you've played today's puzzle." }
        let zone = player.rank <= bands.up ? "in the promotion zone"
            : player.rank > bands.up + bands.stay ? "in the drop zone" : "safe for now"
        let days = standings.days
        return "\(practiceOnly ? "Practice · " : "")\(player.seconds.clockString) over \(days) \(days == 1 ? "day" : "days"), \(zone). \(movement(bands))"
    }

    private func movement(_ bands: (up: Int, stay: Int, down: Int)) -> String {
        if canonical {
            let count = Double(version.order.count)
            let rank = Double(version.rank(league))
            let up = ((count - rank) / count).formatted(.percent.precision(.fractionLength(0...1)))
            let down = ((rank - 1) / count).formatted(.percent.precision(.fractionLength(0...1)))
            if rank == count { return "Slowest \(down) drop; others stay." }
            if rank == 1 { return "Fastest \(up) move up." }
            return "Fastest \(up) move up; slowest \(down) drop."
        }
        if bands.up == 0 { return "The top league: the fastest \(bands.stay) stay." }
        if bands.down == 0 { return "The fastest \(bands.up) move up." }
        return "The fastest \(bands.up) move up, the slowest \(bands.down) drop."
    }
}

/// The week's three zones as one bar, fastest on the left, with the player's place on it.
private struct ZoneBar: View {
    let bands: (up: Int, stay: Int, down: Int)
    let rank: Int?
    let color: Color

    var body: some View {
        let total = Double(LeagueRules.groupSize)
        VStack(spacing: 4) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    HStack(spacing: 2) {
                        if bands.up > 0 { zone(Theme.lineDone, width * Double(bands.up) / total - 2) }
                        if bands.stay > 0 { zone(.white.opacity(0.25), width * Double(bands.stay) / total - 2) }
                        if bands.down > 0 { zone(Theme.conflict, width * Double(bands.down) / total) }
                    }
                    if let rank {
                        let x = width * (Double(rank) - 0.5) / total
                        Circle()
                            .fill(.white)
                            .overlay(Circle().strokeBorder(color, lineWidth: 3))
                            .frame(width: 16, height: 16)
                            .shadow(color: color.opacity(0.8), radius: 6)
                            .position(x: min(max(x, 8), width - 8), y: 5)
                    }
                }
            }
            .frame(height: 10)
            HStack {
                if bands.up > 0 { Label("Up", systemImage: "arrow.up").foregroundStyle(Theme.lineDone) }
                Spacer(minLength: 0)
                if bands.down > 0 { Label("Drop", systemImage: "arrow.down").foregroundStyle(Theme.conflict) }
            }
            .font(.caption2.weight(.semibold))
            .labelStyle(.titleAndIcon)
        }
        .accessibilityHidden(true)
    }

    private func zone(_ color: Color, _ width: Double) -> some View {
        Capsule().fill(color).frame(width: max(width, 4), height: 6).frame(height: 10)
    }
}

private struct RoundCard: View {
    @Environment(ProgressStore.self) private var store
    let state: LeagueState
    let today: DayKey
    /// A new try is being started: its buttons wait.
    let starting: Bool
    let start: () -> Void
    let resume: (LeagueAttempt) -> Void

    var body: some View {
        let kind = LeagueRound.kind(on: today)
        let day = state.day(today)
        let left = state.triesLeft(today: today)
        let open = state.openAttempt(today: today)
        Panel(tint: kind.color) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    PlanetDot(kind: kind, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Today's puzzle · \(state.difficulty.displayName)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.65))
                        Text(kind.displayName)
                            .font(.title3.bold())
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(day.bestSeconds?.clockString ?? "–")
                            .font(.title3.bold().monospacedDigit())
                        Text("Best today")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .accessibilityElement(children: .combine)
                }
                AttemptPips(remaining: left, maximum: state.triesPerDay, identifier: "league-legacy-remaining")
                if let open, store.leagueTryStarted(open) {
                    RunningClock(attempt: open, tries: "")
                } else {
                    Text(status(day: day, left: left, open: open))
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let open {
                    primary("Continue try \(open.number)", color: kind.color, id: "league-continue") { resume(open) }
                        .disabled(starting)
                    if left > 0 {
                        secondary("Start a new try instead", id: "league-new-try", action: start)
                            .disabled(starting)
                    }
                } else if left > 0 {
                    primary(day.bestSeconds == nil ? "Play" : "Try again for a faster time", color: kind.color,
                            id: "league-play", action: start)
                        .disabled(starting)
                }
            }
        }
    }

    private func status(day: LeagueDay, left: Int, open: LeagueAttempt?) -> String {
        // A board opened but not yet started: its clock waits for Start.
        if open != nil { return "Not started yet" }
        if left == 0 {
            return "No tries left · Next puzzle \(store.leagueBoundary(today.offset(by: 1)).formatted(date: .abbreviated, time: .shortened))"
        }
        return "No Hint or Check"
    }

    private func primary(_ title: String, color: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier(id)
    }

    private func secondary(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.panelStroke))
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier(id)
    }
}

/// The try under way, ticking: a league try runs on the real clock from Start, so it keeps
/// going while the player is away from the board.
private struct RunningClock: View {
    @Environment(ProgressStore.self) private var store
    let attempt: LeagueAttempt
    let tries: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let _ = store.clockRevision // dev mode's time skips
            let seconds = store.leagueElapsed(attempt) ?? 0
            HStack(spacing: 8) {
                Image(systemName: "timer")
                    .foregroundStyle(Theme.hint)
                    .accessibilityHidden(true)
                Text(seconds.clockString)
                    .font(.title3.bold().monospacedDigit())
                    .contentTransition(.numericText())
                Text(tries.isEmpty ? "Clock running" : "Clock running · \(tries)")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Clock running, \(seconds.clockString). \(tries)")
            .accessibilityIdentifier("league-clock")
        }
    }
}

/// This week's table so far: everyone's total over the days that count, fastest first.
private struct WeekStandings {
    struct Row: Identifiable {
        let rank: Int
        let name: String
        let seconds: Double
        let isPlayer: Bool
        var id: Int { rank }
    }

    /// Days that count so far for the player and the rivals.
    let days: Int
    let rows: [Row]
    var player: Row? { rows.first { $0.isPlayer } }

    /// The player wins ties. Without a solve yet the player is last, as settling the week would
    /// place them. Nil while the rivals are still being built.
    init?(state: LeagueState, week: LeagueWeek, today: DayKey, field: [LeagueRival]?) {
        let first = state.firstDay(of: week)
        let counted = state.countedDays(today: today)
        days = counted - first
        // Nothing played yet: no table, and no need to wait for the rivals.
        guard days > 0 else { rows = []; return }
        guard let field else { return nil }
        let mine = state.weekSeconds(week, from: first, throughDay: counted)
        let solved = week.days.prefix(counted).dropFirst(first).contains { state.day($0).bestSeconds != nil }
        var entries = field.map { (name: $0.name, seconds: $0.seconds(from: first, throughDay: counted), isPlayer: false) }
        entries.sort { $0.seconds < $1.seconds }
        let place = solved ? (entries.firstIndex(where: { $0.seconds >= mine }) ?? entries.count) : entries.count
        entries.insert((name: "You", seconds: mine, isPlayer: true), at: place)
        rows = entries.enumerated().map { Row(rank: $0.offset + 1, name: $0.element.name, seconds: $0.element.seconds, isPlayer: $0.element.isPlayer) }
    }
}

/// Seven rows of the week's table around the player, with the promotion and drop lines drawn
/// where they fall.
private struct StandingsCard: View {
    let state: LeagueState
    let version: LeagueRulesVersion
    let standings: WeekStandings?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Simulation · this week")
            if let standings {
                if standings.days <= 0 {
                    note("The table starts once you've played today's puzzle.")
                } else {
                    let bands = LeagueRules.bands(in: state.league, version: version)
                    let shown = window(standings.rows, around: standings.player?.rank ?? 1)
                    VStack(spacing: 0) {
                        ForEach(shown) { row in
                            if row.rank == bands.up + 1, row.rank != shown.first?.rank, bands.up > 0 {
                                line("Promotion line", color: Theme.lineDone, symbol: "arrow.up")
                            }
                            if row.rank == bands.up + bands.stay + 1, row.rank != shown.first?.rank, bands.down > 0 {
                                line("Drop line", color: Theme.conflict, symbol: "arrow.down")
                            }
                            rowView(row, bands: bands)
                        }
                    }
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.panelStroke))
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .accessibilityIdentifier("league-standings")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.65))
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Seven rows around the player.
    private func window(_ rows: [WeekStandings.Row], around rank: Int) -> [WeekStandings.Row] {
        let low = min(max(1, rank - 3), max(1, rows.count - 6))
        return Array(rows.filter { $0.rank >= low }.prefix(7))
    }

    /// Where the zones meet, said in words as well as colour.
    private func line(_ text: String, color: Color, symbol: String) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(color.opacity(0.6)).frame(height: 1)
            Label(text, systemImage: symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
                .fixedSize()
            Rectangle().fill(color.opacity(0.6)).frame(height: 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private func rowView(_ row: WeekStandings.Row, bands: (up: Int, stay: Int, down: Int)) -> some View {
        let up = row.rank <= bands.up, down = row.rank > bands.up + bands.stay
        let zone: Color? = up ? Theme.lineDone : down ? Theme.conflict : nil
        return HStack(spacing: 10) {
            Text("\(row.rank)")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(zone ?? .white.opacity(0.7))
                .frame(width: 34, alignment: .trailing)
            Text(row.isPlayer ? row.name : "Bot · \(row.name)")
                .font(.subheadline.weight(row.isPlayer ? .bold : .regular))
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(row.seconds.clockString)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(row.isPlayer ? state.league.color.opacity(0.22) : .clear)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(ordinal(row.rank)), \(row.isPlayer ? row.name : "Bot · " + row.name), \(row.seconds.clockString)\(up ? ", moving up" : down ? ", dropping" : "")")
    }
}

/// The whole ladder as one path, bottom league on the left, scrolled to the player's league.
/// Leagues already reached are lit; the ones above wait in the dark.
/// The complete ladder comes before the daily round. Locked nodes are still
/// buttons: a player can inspect their rules without joining that league.
private struct LadderStrip: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focus: League?
    let state: LeagueState
    let inspect: (League) -> Void

    private var order: [League] { state.rulesVersion.order }
    private var centered: League { focus.flatMap { order.contains($0) ? $0 : nil } ?? state.league }
    private var centerIndex: Int { order.firstIndex(of: centered) ?? 0 }

    var body: some View {
        VStack(spacing: 6) {
            if typeSize.isAccessibilitySize || typeSize >= .xxxLarge {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                    ForEach(order, id: \.self) { league in node(league, distance: league == centered ? 0 : 1) }
                }
            } else {
                HStack(spacing: 1) {
                    ForEach(-2...2, id: \.self) { distance in
                        let index = centerIndex + distance
                        if order.indices.contains(index) {
                            node(order[index], distance: abs(distance)).id(order[index])
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: 84).accessibilityHidden(true)
                        }
                    }
                }
                .background {
                    Ellipse().strokeBorder(Theme.hint.opacity(0.38), lineWidth: 1)
                        .frame(height: 30).offset(y: 2).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 26).onEnded { drag in
                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    step(drag.translation.width < 0 ? 1 : -1)
                })
                HStack {
                    Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                        .disabled(centerIndex == 0).accessibilityLabel("Previous league").accessibilityIdentifier("league-previous")
                    Spacer()
                    if centered != state.league {
                        Button(state.hasJoined ? "Your league · \(state.league.displayName)" : "Entry · \(state.league.displayName)") { select(state.league) }
                            .font(.caption.weight(.semibold)).frame(minHeight: 44)
                            .accessibilityIdentifier("league-return-current")
                    } else {
                        Text(state.hasJoined ? "Your league" : "Entry league").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                        .disabled(centerIndex == order.count - 1).accessibilityLabel("Next league").accessibilityIdentifier("league-next")
                }.buttonStyle(.plain)
            }
        }
        .onChange(of: state.league) { _, _ in focus = nil }
        .accessibilityIdentifier("league-ladder")
    }

    private func select(_ league: League) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { focus = league }
    }

    private func step(_ offset: Int) {
        guard order.indices.contains(centerIndex + offset) else { return }
        select(order[centerIndex + offset])
    }

    private func node(_ league: League, distance: Int) -> some View {
        let here = league == state.league
        let reached = state.hasReached(league)
        let available = reached || here
        let size: CGFloat = distance == 0 ? 58 : distance == 1 ? 36 : 24
        return Button { inspect(league) } label: {
            VStack(spacing: 5) {
                LeagueEmblem(league: league, size: size)
                    .saturation(available ? 1 : 0)
                    .opacity(available ? 1 : 0.55)
                    .background {
                        if here { Circle().strokeBorder(Theme.hint, lineWidth: 1.5).padding(-5) }
                    }
                    .frame(height: 68)
                Text(league.displayName)
                    .font(distance == 0 ? .caption.bold() : .caption2)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(available ? .white : .white.opacity(0.65))
            }
            .frame(maxWidth: .infinity, minHeight: 84)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(league.displayName), \(state.rulesVersion.difficulty(in: league).displayName)" +
                            (here ? (state.hasJoined ? ", your league" : ", entry league") : (reached ? ", reached" : ", not yet reached")))
        .accessibilityAddTraits(here && state.hasJoined ? .isSelected : [])
        .accessibilityIdentifier("league-ladder-\(league.rawValue)")
    }
}

/// Isolated score-only gameplay preview. The real provider is not activated by this view.
private struct ScoredLeagueScreen: View {
    @Environment(\.timeZone) private var timeZone
    @Environment(CanonicalSoloAuthority.self) private var authority: CanonicalSoloAuthority?
    @Environment(ProgressStore.self) private var store
    @Environment(\.playGame) private var play
    @State private var inspected: League?
    @State private var abandoning: LeagueAttempt?
    @State private var selectedSlot: Int?
    @State private var tick = 0

    var body: some View {
        let _ = timeZone
        let _ = tick
        let _ = store.clockRevision
        let state = store.league
        let today = store.currentLeagueDay
        TabScreen {
            TabHeader(title: "League", subtitle: authority == nil ? "Weekly score · Internal preview" : "Weekly score") {
                LeagueDeadlineFallback(week: state.weeklyLedger?.week ?? LeagueWeek(containing: today))
            }
            LadderStrip(state: state) { inspected = $0 }
            if let authority {
                Text(authority.leaguePublicationStatus).font(.caption).foregroundStyle(.secondary)
                if let expired = store.latestLeagueNoContest {
                    Text("Week of \(expired.monday.description): No contest · ranking expired. No rank or reward.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let ledger = state.weeklyLedger, let entry = state.weeklyEntry {
                if ledger.week.contains(today) {
                    let selection = ledger.announced.first { $0.number == selectedSlot }
                        ?? ledger.openAttempt?.slot ?? ledger.announced.first
                    WeeklyLeagueOrbit(ledger: ledger, entry: entry, today: today, selected: selection?.number, choose: { selectedSlot = $0 })
                    if let selection {
                        WeeklySlotCard(ledger: ledger, entry: entry, slot: selection, today: today,
                            play: { play(.league($0)) }, abandon: { abandoning = $0 })
                            .id("\(ledger.week.monday)|\(ledger.league.rawValue)|\(selection.number)|\(ledger.attempts[selection.number] ?? 0)|\(ledger.openAttempt?.identity ?? "")")
                    }
                    // The sixth node is absent until all five real Cosmic solves are complete.
                    if ledger.crossedEventHorizon, let singular = ledger.announced.first(where: { $0.number == 6 }) {
                        Button { selectedSlot = singular.number } label: {
                            Label("Event Horizon · Singular", systemImage: "sparkles")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.borderedProminent)
                         .accessibilityIdentifier("league-event-horizon")
                    }

                } else {
                    Text("Weekly score \((Double(ledger.total) / Double(LeagueScoring.scale)).formatted(.number.precision(.fractionLength(2))))")
                        .font(.headline.monospacedDigit()).accessibilityIdentifier("league-week-points")
                    Text("Awaiting verified weekly ranking. No rank or reward claimed.").font(.caption).foregroundStyle(.secondary)
                }
                if let honors = state.weeklyHonors, !honors.trophies.isEmpty {
                    Panel(tint: state.league.color) {
                        HStack {
                            Label("\(honors.crowns)", systemImage: "crown.fill").accessibilityLabel("\(honors.crowns) Crowns")
                            Spacer()
                            Label("\(honors.halos)", systemImage: "circle.dotted").accessibilityLabel("\(honors.halos) Halos")
                            Spacer()
                            Label("\(honors.orbits)", systemImage: "orbit").accessibilityLabel("\(honors.orbits) Orbits")
                        }.font(.subheadline.monospacedDigit())
                    }
                }
            } else {
                Text("Weekly preview unavailable.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .leagueCountdown(week: state.weeklyLedger?.week ?? LeagueWeek(containing: today), store: store)
        .onChange(of: state.weeklyLedger?.week) { _, _ in selectedSlot = nil }
        .sheet(item: $inspected) { league in
            LeagueRulesSheet(league: league, version: .weeklyScored, canonical: true, practiceOnly: false, current: state.league == league, reached: state.hasReached(league))
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog("Abandon this puzzle?", isPresented: Binding(get: { abandoning != nil }, set: { if !$0 { abandoning = nil } }), titleVisibility: .visible) {
            Button("Abandon attempt", role: .destructive) {
                if let attempt = abandoning {
                    if let authority, let weekly = attempt.scored?.weekly {
                        Task { _ = await authority.perform(.abandonWeeklyLeague(weekly), in: store) }
                    } else { store.abandonScoredLeagueAttempt(attempt) }
                }
                abandoning = nil
            }
            Button("Cancel", role: .cancel) { abandoning = nil }
        }
        .task(id: today) {
            if let authority { _ = await authority.perform(.refresh, in: store) }
            else { await store.settleLeague(today: today) }
            let boundary = CanonicalCalendar.globalLeague.boundary(of: today.offset(by: 1))
            try? await Task.sleep(for: .seconds(max(1, boundary.timeIntervalSince(store.now()) + 0.1)))
            if !Task.isCancelled { tick += 1 }
        }
    }
}

/// An open retry is the primary state even when a previous best solve is
/// present or the final permitted attempt has already debited the try bank.
struct LeagueOrbitSlotAppearance {
    let label: String
    let badgeSymbol: String?
    let isLit: Bool
    let isSuccess: Bool

    init(active: Bool, solved: Bool, released: Bool, exhausted: Bool) {
        isLit = active || (released && !exhausted)
        isSuccess = solved && !active
        if active {
            label = solved ? "Open attempt, prior solve recorded" : "Open attempt"
            badgeSymbol = "timer.circle.fill"
        } else if solved {
            label = exhausted ? "Solved, no attempts remaining" : "Solved"
            badgeSymbol = "checkmark.circle.fill"
        } else if !released {
            label = "Locked"
            badgeSymbol = "lock.circle.fill"
        } else if exhausted {
            label = "Exhausted"
            badgeSymbol = "minus.circle.fill"
        } else {
            label = "Released"
            badgeSymbol = nil
        }
    }
}

/// Weekly tournament uses the same clockwise five-point layout as Daily,
/// but an angular gold route, named weekday badges and an earned score body.
private struct WeeklyLeagueOrbit: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let ledger: WeeklyLeagueLedger
    let entry: WeeklyLeagueEntry
    let today: DayKey
    let selected: Int?
    let choose: (Int) -> Void
    @State private var width: CGFloat = 300

    private var slots: [WeeklyLeaguePolicy.Slot] { Array(ledger.announced.prefix(5)) }
    private var height: CGFloat { min(370, max(270, width * 0.99)) }
    private var usesList: Bool { typeSize.isAccessibilitySize || typeSize >= .xxxLarge }

    var body: some View {
        Group {
            if usesList {
                VStack(spacing: 8) {
                    scoreBody
                    ForEach(slots) { slot in node(slot, compact: false) }
                }
            } else {
                ZStack {
                    Path { path in
                        for index in slots.indices {
                            let point = position(index)
                            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                        path.closeSubpath()
                    }
                    .stroke(Theme.hint.opacity(0.86), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                    .shadow(color: Theme.hint.opacity(0.5), radius: 4)
                    .accessibilityHidden(true)
                    scoreBody.position(x: width / 2, y: height * 0.52)
                    ForEach(slots) { slot in
                        node(slot, compact: true).position(position(slot.number - 1))
                    }
                }
                .frame(height: height)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = min($0, 440) }
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityIdentifier("league-week-orbit")
    }

    private func position(_ index: Int) -> CGPoint {
        let angle = CGFloat(DailyOrbit.angle(index))
        return CGPoint(x: width / 2 + cos(angle) * width * 0.34,
                       y: height * 0.49 + sin(angle) * height * 0.29)
    }

    private var scoreBody: some View {
        VStack(spacing: 3) {
            Text("Weekly score").font(.caption2).foregroundStyle(.secondary)
            Text((Double(ledger.total) / Double(LeagueScoring.scale)).formatted(.number.precision(.fractionLength(2))))
                .font(.title2.bold().monospacedDigit()).minimumScaleFactor(0.7)
                .accessibilityIdentifier("league-week-points")
            Text("\(WeeklyLeaguePolicy.benchmark(in: ledger.league)) pts").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(width: usesList ? nil : width * 0.39, height: usesList ? nil : width * 0.34)
        .background {
            ZStack {
                LeagueBody(league: ledger.league, size: min(150, width * 0.42), glow: 0.8).opacity(0.54)
                Circle().fill(.black.opacity(0.75)).padding(4)
                Circle().strokeBorder(Theme.hint.opacity(0.72), lineWidth: 1.5)
            }.accessibilityHidden(true)
        }
    }

    private func node(_ slot: WeeklyLeaguePolicy.Slot, compact: Bool) -> some View {
        let released = today >= slot.releasedOn
        let solved = ledger.completedSlots.contains(slot.number)
        let active = ledger.openAttempt?.slot == slot
        let exhausted = ledger.remaining(for: slot, entry: entry) == 0
        let appearance = LeagueOrbitSlotAppearance(active: active, solved: solved, released: released, exhausted: exhausted)
        let date = slot.releaseInstant
        return Button { choose(slot.number) } label: {
            VStack(spacing: 3) {
                Text(date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.caption2.bold()).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.black.opacity(0.65), in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.hint.opacity(0.85)))
                ZStack(alignment: .bottomTrailing) {
                    PlanetBadge(kind: slot.family, size: compact ? min(44, width * 0.14) : 52)
                        .saturation(appearance.isLit ? 1 : 0).opacity(appearance.isLit ? 1 : 0.6)
                        .background {
                            if selected == slot.number {
                                Circle().strokeBorder(Theme.hint, lineWidth: 2).padding(-3)
                            }
                        }
                    if let badge = appearance.badgeSymbol {
                        Image(systemName: badge)
                            .font(.caption).foregroundStyle(appearance.isSuccess ? Theme.lineDone : Theme.hint)
                    }
                }
                Text(slot.family.displayName).font(.caption2.weight(.semibold))
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                    .padding(.horizontal, 2)
                    .background(.black.opacity(0.7), in: Capsule())
            }
            .frame(width: compact ? width * 0.30 : nil).frame(minHeight: 44)
        }.buttonStyle(.plain)
         .accessibilityLabel("\(slot.family.displayName), \(date.formatted(date: .abbreviated, time: .shortened)), \(appearance.label)")
         .accessibilityAddTraits(selected == slot.number ? .isSelected : [])
         .accessibilityIdentifier("league-slot-\(slot.number)")
    }
}

private struct WeeklySlotCard: View {
    @Environment(ProgressStore.self) private var store
    let ledger: WeeklyLeagueLedger
    let entry: WeeklyLeagueEntry
    let slot: WeeklyLeaguePolicy.Slot
    let today: DayKey
    let play: (LeagueAttempt) -> Void
    let abandon: (LeagueAttempt) -> Void
    @State private var reference: LeagueScoring.Reference?
    @State private var candidate: WeeklyLeagueAttempt?

    var body: some View {
        let remaining = ledger.remaining(for: slot, entry: entry)
        let maximum = WeeklyLeaguePolicy.maxAttempts(in: ledger.league, firstEntry: ledger.isRanked && entry.isFirst(ledger.week))
        let open = ledger.openAttempt.flatMap { $0.slot == slot ? $0 : nil }
        let released = today >= slot.releasedOn
        let solved = ledger.best[slot.number]
        Panel(tint: slot.family.color) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    PlanetBadge(kind: slot.family, size: 40)
                    VStack(alignment: .leading) {
                        Text(slot.family.displayName).font(.headline)
                        Text("\(slot.tier.title) · \(slot.tier.benchmark) pts").font(.caption)
                    }
                    Spacer()
                    if let solved {
                        Text((Double(solved.score) / Double(LeagueScoring.scale)).formatted(.number.precision(.fractionLength(2))) + " pts")
                            .font(.headline.monospacedDigit()).foregroundStyle(Theme.lineDone)
                    } else {
                        Text("#\(slot.number)").foregroundStyle(.secondary)
                    }
                }
                if let value = open?.reference ?? reference ?? solved?.reference {
                    HStack(spacing: 12) {
                        Label(value.seconds.clockString, systemImage: "stopwatch")
                            .font(.subheadline.monospacedDigit())
                            .accessibilityLabel("Reference time, \(value.seconds.clockString)")
                            .accessibilityIdentifier("league-reference-\(slot.number)")
                        AttemptPips(remaining: remaining, maximum: maximum, identifier: "league-slot-remaining-\(slot.number)")
                    }
                }
                if open?.reference == nil && reference == nil && solved?.reference == nil {
                    AttemptPips(remaining: remaining, maximum: maximum, identifier: "league-slot-remaining-\(slot.number)")
                }
                if let open {
                    let wrapped = LeagueAttempt(scored: .init(weekly: open))
                    RunningClock(attempt: wrapped, tries: "")
                    HStack {
                        Button("Resume") { play(wrapped) }.buttonStyle(.borderedProminent)
                        Spacer()
                        Button("Abandon", role: .destructive) { abandon(wrapped) }
                    }
                } else if !released {
                    Label("Opens \(slot.releaseInstant.formatted(date: .abbreviated, time: .shortened))", systemImage: "lock.fill")
                        .font(.caption).foregroundStyle(.secondary)
                } else if remaining > 0 {
                    HStack {
                        Button(solved == nil && ledger.attempts[slot.number] == nil ? "Open" : "Retry") {
                            if let candidate { play(.init(scored: .init(weekly: candidate))) }
                        }.buttonStyle(.borderedProminent)
                         .disabled(candidate == nil || ledger.openAttempt != nil)
                         .accessibilityIdentifier("league-score-open-\(slot.number)")
                        Spacer()
                    }
                    if ledger.openAttempt != nil {
                        Text("Another weekly puzzle has an open attempt.").font(.caption).foregroundStyle(.secondary)
                    } else if candidate == nil && reference == nil {
                        Text("Preparing a valid board…").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("No attempts left").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: "\(ledger.week.monday)|\(ledger.league.rawValue)|\(today)|\(remaining)|\(ledger.openAttempt?.identity ?? "")") {
            candidate = nil; reference = nil
            let now = store.now().timeIntervalSince1970
            let snapshot = ledger, admission = entry, descriptor = slot
            let values = await Task.detached(priority: .userInitiated) {
                let board = snapshot.preview(descriptor, at: now, entry: admission)
                return (board, board?.reference ?? snapshot.reference(for: descriptor, entry: admission))
            }.value
            guard !Task.isCancelled else { return }
            candidate = values.0; reference = values.1
        }
    }
}

/// The same exact schedule instant drives the graphical ring and its local
/// deadline. Legacy practice retains its existing civil-day schedule.
private struct LeagueDeadlineFallback: View {
    @Environment(\.shoulderHUD) private var shoulderHUD
    @Environment(ProgressStore.self) private var store
    let week: LeagueWeek

    var body: some View {
        if !shoulderHUD {
            LeagueCountdownPill(start: store.leagueBoundary(week.monday),
                                end: store.leagueBoundary(week.next.monday))
        }
    }
}

private extension View {
    @MainActor
    func leagueCountdown(week: LeagueWeek, store: ProgressStore) -> some View {
        let deadline = store.leagueBoundary(week.next.monday)
        return shoulderReadout(ShoulderReadout(text: "League", symbol: "calendar",
            label: "League week closes \(deadline.formatted(date: .abbreviated, time: .shortened))",
            leagueWindow: .init(start: store.leagueBoundary(week.monday), end: deadline)))
            .clipped()
    }
}

private struct AttemptPips: View {
    let remaining: Int
    let maximum: Int
    let identifier: String

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<maximum, id: \.self) { index in
                Circle()
                    .fill(index < remaining ? Theme.hint : .clear)
                    .overlay(Circle().strokeBorder(Theme.hint.opacity(0.8), lineWidth: 1))
                    .frame(width: 11, height: 11)
            }
        }
        .padding(7)
        .background(Theme.panel, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(remaining) of \(maximum) attempts remaining")
        .accessibilityIdentifier(identifier)
    }
}

/// Describes the selected league using the game's own emblem, colour, rule
/// tiles and movement bar. Inspecting a locked league never starts a try.
private struct LeagueRulesSheet: View {
    @Environment(ProgressStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let league: League
    let version: LeagueRulesVersion
    let canonical: Bool
    let practiceOnly: Bool
    let current: Bool
    let reached: Bool

    private var count: Double { Double(version.order.count) }
    private var rank: Double { Double(version.rank(league)) }
    private var bands: (up: Int, stay: Int, down: Int) { LeagueRules.bands(in: league, version: version) }

    private func percent(_ share: Double) -> String {
        (share / count).formatted(.percent.precision(.fractionLength(0...1)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    LeagueEmblem(league: league, size: 84)
                    Text(league.displayName).font(.title.bold())
                    Text(current ? "Your league" : reached ? "Unlocked" : league == .asteroid ? "Entry league" : "Not yet reached")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(league.color)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 10) {
                        ruleTile("Difficulty", value: version == .weeklyScored ? Set(WeeklyLeaguePolicy.tiers(in: league).map(\.title)).count == 1 ? WeeklyLeaguePolicy.tiers(in: league)[0].title : "Mixed" : version.difficulty(in: league).displayName, symbol: "chart.bar.xaxis", tint: league.color)
                        ruleTile(version == .weeklyScored ? "Attempts per puzzle" : version == .scored ? "Puzzles per day" : "Attempts per day", value: "\(version.tries(in: league))", symbol: "repeat", tint: league.color)
                        ruleTile("Undo penalty", value: "×\(LeagueRules.undoPenaltyMultiplier(in: league))", symbol: "arrow.uturn.backward", tint: .orange)
                        if !practiceOnly {
                            ruleTile("Core capacity", value: "+\(LeagueState.basePhotonReward(in: league))", symbol: "sun.max.fill", tint: Theme.hint)
                        }
                    }
                    Panel(tint: league.color) {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionTitle(text: practiceOnly ? "Practice movement" : "Weekly movement")
                            movementRow("Promote", value: canonical ? percent(count - rank) : "\(bands.up) of \(LeagueRules.groupSize)", symbol: "arrow.up", tint: Theme.lineDone)
                            movementRow("Stay", value: canonical ? percent(1) : "\(bands.stay) of \(LeagueRules.groupSize)", symbol: "minus", tint: .white)
                            movementRow("Drop", value: canonical ? percent(rank - 1) : "\(bands.down) of \(LeagueRules.groupSize)", symbol: "arrow.down", tint: Theme.conflict)
                            if !canonical { ZoneBar(bands: bands, rank: nil, color: league.color) }
                            if canonical {
                                Text("Actual places depend on the number of players; promotion and drop bands round down.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !practiceOnly {
                        Panel(tint: league.color) {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionTitle(text: "Weekly reward")
                                movementRow("If you finish in this league", value: "+\(LeagueState.basePhotonReward(in: league))", symbol: "sun.max.fill", tint: Theme.hint)
                                movementRow("First promotion here", value: "×2", symbol: "arrow.up.circle", tint: Theme.lineDone)
                                Text("Awarded to Vault after a week with a completed League puzzle, based on your next league.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text("Simulated results do not award Photons, Core capacity or competitive honors.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Panel(tint: league.color) {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(text: "How scoring works")
                            if version == .weeklyScored {
                                movementRow("Weekly slots", value: "\(store.league.weeklyLedger?.league == league && store.league.weeklyLedger?.crossedEventHorizon == true ? 6 : WeeklyLeaguePolicy.ordinarySlotCount)", symbol: "calendar", tint: league.color)
                                movementRow("Benchmark", value: "\(WeeklyLeaguePolicy.benchmark(in: league)) pts", symbol: "star.fill", tint: league.color)
                                movementRow("All-slot score", value: "Higher wins", symbol: "chart.bar.fill", tint: league.color)
                            } else if version == .scored {
                                movementRow("Best scores per day", value: "\(LeagueScoring.countedSlots(in: league))", symbol: "star.fill", tint: league.color)
                                movementRow("Weekly score", value: "Higher wins", symbol: "chart.bar.fill", tint: league.color)
                                movementRow("Unsolved", value: "0 points", symbol: "calendar.badge.exclamationmark", tint: .orange)
                            } else {
                                movementRow("Daily best time", value: "Lower wins", symbol: "timer", tint: league.color)
                                movementRow("Missed day", value: LeagueRules.dayCapSeconds.clockString, symbol: "calendar.badge.exclamationmark", tint: .orange)
                            }
                            movementRow("Puzzle entry", value: "Free", symbol: "checkmark.circle.fill", tint: Theme.lineDone)
                            movementRow("Hint and Check", value: "Unavailable", symbol: "lock.fill", tint: .white.opacity(0.65))
                            let week = store.league.weeklyLedger?.week ?? store.league.week ?? LeagueWeek(containing: store.currentLeagueDay)
                            Label("Closes \(store.leagueBoundary(week.next.monday).formatted(date: .abbreviated, time: .shortened))", systemImage: "calendar")
                                .font(.caption)
                            Text(version == .weeklyScored ? "Five slots open on the dates shown. Best solve per slot counts; unsolved scores zero. Equal totals share rank." : version == .scored ? "One ranked attempt per puzzle. Equal totals share rank." : "One new board per try. Real time continues until you finish.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background { StarfieldBackground(accent: league.color) }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("league-rules-done")
                }
            }
        }
        .accessibilityIdentifier("league-rules-sheet")
    }

    private func ruleTile(_ label: String, value: String, symbol: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3).foregroundStyle(tint)
            Text(value).font(.headline.monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 88)
        .padding(8)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("league-rule-\(label.lowercased().replacingOccurrences(of: " ", with: "-"))")
    }

    private func movementRow(_ title: String, value: String, symbol: String, tint: Color) -> some View {
        HStack {
            Label(title, systemImage: symbol).foregroundStyle(tint)
            Spacer(minLength: 8)
            Text(value).fontWeight(.semibold)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// A league's body, drawn a little larger than its frame so its glow reaches past the edge.
struct LeagueEmblem: View {
    let league: League
    var size: CGFloat = 44

    var body: some View {
        LeagueBody(league: league, size: size * 1.25)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private func ordinal(_ n: Int) -> String {
    let suffix: String
    switch (n % 10, n % 100) {
    case (_, 11...13): suffix = "th"
    case (1, _): suffix = "st"
    case (2, _): suffix = "nd"
    case (3, _): suffix = "rd"
    default: suffix = "th"
    }
    return "\(n)\(suffix)"
}
