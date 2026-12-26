import GameKit
import PuzzleCore
import SwiftUI

// Dev mode's screens (see `DevMode`). Plain system controls, no theming: this is a test bench.
// Dev controls play no haptic of their own; Solve plays the real completion haptics because it
// goes through the real game (see HAPTICS.md). The one exception is the Haptics page, which is
// there to feel them (`DevHapticsView`).

/// Launcher shown only while the extra internal test bench is closed.
private struct DevButton: View {
    @Environment(DevModeController.self) private var dev
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Text(dev.isActive ? "🧪 DEV SAVE" : "🧪 Dev Tools")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(dev.isActive ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dev tools")
        .accessibilityIdentifier("dev-mode-button")
    }
}

struct DevPanelView: View {
    @Environment(DevModeController.self) private var dev
    @Environment(ProgressStore.self) private var store
    @Environment(Purchases.self) private var purchases
    let expanded: Bool
    let minimize: () -> Void
    @State private var rawSave = ""
    @State private var showRaw = false
    // Only bench preferences persist; previews themselves never do.
    @AppStorage("logiverse.dev.tools.showAll") private var showAll = false
    @AppStorage("logiverse.dev.tools.category") private var savedCategory = DevCategory.context.rawValue
    @State private var panelSheet: PanelSheet?
    @State private var pendingPromotionReplay: League?
    @State private var preview: Preview?

    private var context: Set<DevScreen> { dev.context }
    private var sandboxActive: Bool { dev.isActive && store.saveKey == ProgressStore.devSaveKey }
    private var categories: [DevCategory] { DevCategory.available(in: context, showAll: showAll) }
    private var category: DevCategory {
        let chosen = DevCategory(rawValue: savedCategory) ?? .context
        if categories.contains(chosen) { return chosen }
        return sandboxActive ? DevCategory.preferred(in: context) : .previews
    }

    private func shows(_ section: DevSection) -> Bool {
        category.sections.contains(section) && section.isShown(in: context, showAll: showAll)
    }

    var body: some View {
        // Clipping a UIKit-backed SwiftUI Form does not reliably remove its
        // accessibility nodes (observed on iOS 26). Keep this view's state,
        // but mount its actual controls only while the bench is expanded.
        if expanded { panel }
    }

    private var panel: some View {
        VStack(spacing: 4) {
            Toggle("Use the dev save", isOn: Binding(get: { dev.isActive }, set: { dev.setActive($0) }))
                .font(.subheadline)
                .accessibilityIdentifier("dev-save-toggle")
                .padding(.horizontal, 12)
            HStack(spacing: 8) {
                Picker("Controls", selection: $showAll) {
                    Text("This screen").tag(false)
                    Text("Show all").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("dev-show-all")
                Menu {
                    Button("Current screen") { savedCategory = DevCategory.context.rawValue }
                        .accessibilityIdentifier("dev-category-option-context")
                    ForEach(categories) { item in
                        // Distinguish the menu's League choice from the actual
                        // League tab even if the native menu drops identifiers.
                        Button(item == .league ? "League controls" : item.title) { savedCategory = item.rawValue }
                            .accessibilityIdentifier("dev-category-option-\(item.rawValue)")
                    }
                } label: {
                    Label(category.title, systemImage: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .accessibilityLabel("Category: \(category.title)")
                .accessibilityIdentifier("dev-category")
            }
            .padding(.horizontal, 8)
            Form {
                if category == .previews { previewSection }
                else if category == .save {
                    saveSection
                    if sandboxActive { timeSection }
                } else if sandboxActive {
                    if shows(.openPuzzle) {
                        Section("Open puzzle") {
                            Button("Solve it") { if dev.solveOpenPuzzle() { minimize() } }
                                .disabled(!dev.canSolveOpenPuzzle)
                        }
                    }
                    if shows(.ladder) { dailySection }
                    if shows(.streak) { streakSection }
                    if shows(.flights) { flightSection }
                    if shows(.sky) { skySection }
                    if shows(.photons) { tokenSection }
                    if shows(.infinity) { plusSection }
                    if shows(.collections) { packSection }
                    if shows(.achievements) { achievementSection }
                    if shows(.friends) { friendsSection }
                    if shows(.league) { leagueSection }
                    if shows(.expedition) { expeditionSection }
                    if shows(.rawSave) { rawSection }
                } else {
                    Section { Text("Enable the isolated dev save to change game state.").foregroundStyle(.secondary) }
                    Section { Button("Open previews") { savedCategory = DevCategory.previews.rawValue } }
                }
                if sandboxActive, !dev.status.isEmpty {
                    Section { Text(dev.status).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .id(category)
            .scrollContentBackground(.hidden)
            .accessibilityIdentifier("dev-controls")
        }
        .sheet(item: $panelSheet, onDismiss: replaySelectedPromotion) { item in
            switch item {
            case .race:
                TurnRaceScreen(puzzle: SharedPuzzle(kind: .sudoku, difficulty: .beginner, seed: 1), purpose: .practice)
            case .hint:
                HelpAnswerScreen(match: Self.sampleHelp, item: nil)
            case .promotion:
                promotionReplaySheet
            }
        }
        .fullScreenCover(item: $preview) { item in
            switch item {
            case .haptics:
                NavigationStack {
                    DevHapticsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { preview = nil }
                                .accessibilityIdentifier("dev-haptics-close")
                        } }
                }
            case .visuals:
                DevVisualPreview(close: { preview = nil })
            }
        }
    }

    private enum Preview: String, Identifiable {
        case haptics, visuals
        var id: String { rawValue }
    }

    private var previewSection: some View {
        Section {
            Button("Feel every haptic") { preview = .haptics }
            Button("Preview flights & skies") { preview = .visuals }
                .accessibilityIdentifier("dev-visual-preview")
        } header: { Text("Read-only previews") } footer: {
            Text("Independent of the active save; nothing is earned or saved.")
        }
    }

    private var saveSection: some View {
        Section {
            if sandboxActive {
                Button("Start from a copy of my progress") { dev.copyPlayerSave() }
                Button("Empty the dev save", role: .destructive) { dev.resetDevSave() }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("dev-save-reset")
            } else {
                Text("Normal save").foregroundStyle(.secondary)
            }
        } footer: {
            Text(sandboxActive ? "Changes stay in the dev save." : "Dev Tools previews work on the normal save.")
        }
    }

    private var timeSection: some View {
        Section {
            LabeledContent("Game date", value: dev.today.date().formatted(date: .abbreviated, time: .omitted))
            if dev.dayOffset != 0 { LabeledContent("Ahead of real date", value: "\(dev.dayOffset) days") }
            HStack {
                Button("+1 day") { dev.skip(days: 1) }
                    .accessibilityIdentifier("dev-time-skip-day")
                Spacer()
                Button("+1 week") { dev.skip(days: 7) }
                Spacer()
                Button("Real date") { dev.backToRealDate() }.disabled(dev.dayOffset == 0)
            }
            .buttonStyle(.bordered)
        } header: { Text("Time") } footer: {
            Text("Skipping ahead starts a new daily day: streaks, freezes, repairs and the archive all follow.")
        }
    }

    private var dailySection: some View {
        let progress = dev.dailyProgress
        return Section("Today's ladder (\(progress.solved)/\(progress.total) solved)") {
            Button("Solve the next one") { Task { await dev.solveNextDaily() } }
            Button("Clear the next level") { Task { await dev.clearNextLevel() } }
            Button("Solve them all") { Task { await dev.solveAllDailies() } }
            Button("Unsolve today") { dev.clearToday() }
        }
    }

    private var streakSection: some View {
        let streak = store.streak(today: dev.today)
        return Section {
            LabeledContent("Streak", value: "\(streak.current) (best \(streak.best))")
            LabeledContent("Freezes", value: "\(streak.freezes) of \(streak.freezeSlots)")
            LabeledContent("Keys", value: "\(store.keysAvailable(today: dev.today)) to use")
            ForEach(purchases.rules.streak.milestones, id: \.self) { length in
                Button("One day short of \(length)") { dev.streakOneShort(of: length) }
            }
            Button("Miss yesterday") { dev.missYesterday() }
            Button("Clear the streak", role: .destructive) { dev.clearStreak() }
        } header: { Text("Streak") } footer: {
            Text("Then clear today's first level to cross the milestone for real.")
        }
    }

    private var flightSection: some View {
        Section {
            ForEach(DailyChallenge.tiers) { level in
                Button("Clear of \(level.displayName)") {
                    guard sandboxActive else { return }
                    minimize()
                    store.replayLevelClear(level, day: dev.today)
                    store.cueLevelClear()
                }
            }
            Toggle("Replays fly as a first time", isOn: Binding(get: { store.replaysAsJourney }, set: { if sandboxActive { store.replaysAsJourney = $0 } }))
            Button("Forget first-time flights") {
                guard sandboxActive else { return }
                store.forgetJourneys()
                dev.status = "Every daily level and league flies its first-time journey again."
            }
        } header: { Text("Space flights") } footer: {
            Text("Replays the flight to the next level on Today, without solving anything. Galactic arrives locked unless pretend Infinity is on. The first flight to each level or league carries the whole screen into space; later ones are the ordinary flight. Higher steps fly grander. The toggle also applies to the league replays below.")
        }
    }

    private var skySection: some View {
        let sky = store.publicSky(today: dev.today)
        return Section {
            LabeledContent("Stars", value: "\(sky.stars.count)")
            LabeledContent("Constellations", value: "\(sky.constellations.count)")
            LabeledContent(DailyRewards.tierRewardPlural, value: "\(sky.nebulae.count)")
            LabeledContent(DailyRewards.fullClearRewardPlural, value: "\(sky.supernovae.count)")
            LabeledContent(DailyRewards.tierRewardGroupPlural, value: "\(sky.galaxies.count)")
            LabeledContent(DailyRewards.fullClearGroupPlural, value: "\(sky.starbursts.count)")
            HStack {
                Button("A week") { dev.fillSky(days: 7) }
                Spacer()
                Button("A month") { dev.fillSky(days: 31) }
                Spacer()
                Button("A year") { dev.fillSky(days: 365) }
            }
            .buttonStyle(.bordered)
            Button("One day short of a \(DailyRewards.tierRewardGroup) and a \(DailyRewards.fullClearGroup)") { dev.oneDayShortOfGroups() }
        } header: { Text("Sky") } footer: {
            Text("Fills the sky and the Archive calendar with sample rewards up to yesterday, replacing the daily challenges solved so far. Clear the streak above for an empty sky.")
        }
    }

    private var tokenSection: some View {
        Section {
            LabeledContent("Core", value: "\(store.tokensNow.stored) of \(store.tokensNow.capacity)")
            LabeledContent("Streak attempts today", value: "\(store.freeAttemptsLeft(today: dev.today))")
            Button("Empty the Core") { dev.setTokens(0) }
            Button("One photon") { dev.setTokens(1) }
            Button("Fill the Core") { dev.setTokens(store.tokensNow.capacity) }
        } header: { Text("Photons") } footer: {
            Text("First hard attempts cost 2/3 for free players. Infinity refills in 20 minutes, standard in an hour. Hints and Check cost 1.")
        }
    }

    private var plusSection: some View {
        Section {
            Picker("Infinity", selection: Binding(get: { dev.plus }, set: { dev.setPlus($0) })) {
                Text("As bought").tag(Bool?.none)
                Text("On").tag(Bool?.some(true))
                Text("Off").tag(Bool?.some(false))
            }
            .pickerStyle(.segmented)
            LabeledContent("Infinity right now", value: purchases.hasPlus ? "On" : "Off")
        } header: { Text("Logiverse Infinity") } footer: {
            Text("Pretend only, on this device; nothing is bought.")
        }
    }

    private var packSection: some View {
        Section("World collections") {
            Button("Solve every current collection") { dev.completeAllPacks() }
            Button("Reset collections", role: .destructive) { dev.clearPacks() }
        }
    }

    private var achievementSection: some View {
        Section("Achievements (\(store.achievements.earnedCount)/\(Achievements.all.count) earned)") {
            Button("Earn every achievement") { dev.earnAllAchievements() }
            Button("Clear achievements", role: .destructive) { dev.clearAchievements() }
        }
    }

    /// Local friend previews only; an isolated Dev save must never write to Game Center.
    private var friendsSection: some View {
        Section {
            LabeledContent("Game Center", value: GameCenter.shared.isSignedIn ? GameCenter.shared.playerName : "Signed out")
            // Friend screens on one device, with nothing sent.
            Button("Try a friend race") { panelSheet = .race }
            Button("Try a group solve") {
                GroupPlay.shared.practice(SharedPuzzle(kind: .sudoku, difficulty: .beginner, seed: 1))
            }
            Button("Try giving a hint") { panelSheet = .hint }
        } header: {
            Text("Friends")
        } footer: {
            Text("These previews do not send anything to your Game Center account.")
        }
    }

    private enum PanelSheet: String, Identifiable {
        case race, hint, promotion
        var id: String { rawValue }
    }

    // A Menu inside the clipped dock Form can fail to present on iOS.
    // Use a real, scrollable native sheet with explicit visible choices.
    private var promotionReplaySheet: some View {
        NavigationStack {
            List {
                ForEach(League.allCases.filter { $0 < .singularity }, id: \.self) { league in
                    let next = league.up ?? league
                    Button("\(league.displayName) to \(next.displayName)") {
                        guard sandboxActive else { return }
                        pendingPromotionReplay = league
                        panelSheet = nil
                    }
                    .accessibilityIdentifier("dev-replay-promotion-\(league.rawValue)")
                    .disabled(!sandboxActive)
                }
            }
            .navigationTitle("Replay promotion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { panelSheet = nil }
                        .accessibilityIdentifier("dev-replay-cancel")
                }
            }
        }
    }

    private func replaySelectedPromotion() {
        guard let league = pendingPromotionReplay else { return }
        pendingPromotionReplay = nil
        guard sandboxActive else { return }
        // Dismiss the chooser before minimizing the dock or presenting a flight.
        minimize()
        store.replayLeaguePromotion(from: league)
        store.cueLeagueFlight()
        dev.status = "Promotion flight queued on League."
    }

    private static var sampleHelp: FriendMatch {
        let puzzle = SharedPuzzle(kind: .sudoku, difficulty: .beginner, seed: 1)
        return .help(puzzle, from: "sample", board: puzzle.puzzle()?.startEntries ?? [])
    }

    private var leagueSection: some View {
        let state = dev.league
        let best = state.day(dev.today).bestSeconds
        return Section {
            LabeledContent("League", value: state.hasJoined ? state.league.displayName : "Not joined yet")
            Button(state.rulesVersion.isScoreBased ? "Legacy league preview" : "Weekly league preview") { dev.toggleScorePreview() }
                .accessibilityIdentifier("dev-league-score-preview")
            Button("Replay a promotion flight") {
                guard sandboxActive else { return }
                pendingPromotionReplay = nil
                panelSheet = .promotion
            }
            .accessibilityIdentifier("dev-replay-promotion")
            if !state.rulesVersion.isScoreBased { LabeledContent("Today's best", value: best?.clockString ?? "None") }
            HStack {
                Button("Down a league") { dev.moveLeague(by: -1) }.disabled(state.league == .asteroid)
                Spacer()
                Button("Up a league") { dev.moveLeague(by: 1) }.disabled(state.league == .singularity)
            }
            .buttonStyle(.bordered)
            if !state.rulesVersion.isScoreBased { HStack {
                Button("Best 2:00") { dev.setLeagueBest(seconds: 120) }
                Spacer()
                Button("Best 10:00") { dev.setLeagueBest(seconds: 600) }
                Spacer()
                Button("Clear") { dev.setLeagueBest(seconds: nil) }.disabled(best == nil)
            }
            .buttonStyle(.bordered) }
            Button("Skip to next Monday (ends the week)") { dev.skipToNextLeagueWeek() }
            Button("Show last week's result again") { dev.showLastLeagueResult() }
            Button("Leave the league", role: .destructive) { dev.leaveLeague() }
        } header: { Text("League") } footer: {
            Text("A league try plays for real: open one from League and use Solve it. Tap Start first; its time is the real time since Start.")
        }
    }

    private var expeditionSection: some View {
        Section {
            Picker("Eternity", selection: Binding(get: { dev.odyssey }, set: { dev.setOdyssey($0) })) {
                Text("As bought").tag(Bool?.none)
                Text("Owned").tag(Bool?.some(true))
                Text("Not owned").tag(Bool?.some(false))
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("dev-odyssey")
            LabeledContent("Eternity right now",
                           value: purchases.ownsOdyssey ? "Owned" : purchases.hasPlus ? "Through Infinity" : "Not owned")
            Button("Chart the next system") { dev.chartNextSystem() }
            Button("Explore every site") { dev.exploreEverySite() }
            Menu("Preview chapter") {
                ForEach(JourneyChapter.allCases, id: \.rawValue) { chapter in
                    Button(chapter.title) { dev.previewJourney(chapter) }
                }
            }
            Button("Back to the start", role: .destructive) { dev.resetExpedition() }
        } header: {
            Text("\(store.journeyChapter.title) (\(store.expeditionOpenSystems)/\(store.expeditionCosmos.systems.count) systems charted)")
        } footer: {
            Text("Explore each map or preview an earned chapter in the dev save. Only a new Cosmos uses the cooldown; no preview credits the Vault or Game Center.")
        }
    }

    private var rawSection: some View {
        Section {
            DisclosureGroup("Raw save (last resort)", isExpanded: $showRaw) {
                TextEditor(text: $rawSave)
                    .font(.caption.monospaced())
                    .frame(minHeight: 220)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                HStack {
                    Button("Reload") { rawSave = dev.saveJSON }
                    Spacer()
                    Button("Apply") { dev.applySaveJSON(rawSave) }
                }
                .buttonStyle(.bordered)
            }
            .onChange(of: showRaw) { _, open in if open { rawSave = dev.saveJSON } }
        } footer: {
            Text("Edit the dev save's JSON only when no control above does what you need.")
        }
    }
}

extension View {
    /// Lets dev mode's Solve reach this game while it's on screen. Does nothing outside dev mode.
    func devTracksGame(_ model: GameModel) -> some View {
        modifier(DevTracksGame(model: model))
    }

    /// The floating 🧪 Dev button, in builds that have dev mode. `tab` is the tab in view, so the
    /// panel opens on that screen's controls.
    @ViewBuilder
    func devModeButton(tab: AppTab) -> some View {
        if DevMode.isAvailable {
            modifier(DevBenchPlacement(tab: tab))
        } else {
            self
        }
    }
}

/// The dock is part of the root layout, not a modal or an overlay on the board.
/// AnyLayout keeps both content and the panel alive when the window rotates.
private struct DevBenchPlacement: ViewModifier {
    enum Mode { case closed, minimized, expanded }
    let tab: AppTab
    @Environment(DevModeController.self) private var dev
    @Environment(ProgressStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var mode: Mode = .closed

    func body(content: Content) -> some View {
        GeometryReader { geometry in
            let expanded = mode == .expanded
            let wideViewport = geometry.size.width >= 580 && geometry.size.width > geometry.size.height * 1.2
            let wide = expanded && wideViewport
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            let panelHeight = max(140, min(320, geometry.size.height * (typeSize.isAccessibilitySize ? 0.55 : 0.46)))
            let expandedWidth = wideViewport ? min(330, geometry.size.width * 0.36) : geometry.size.width
            let panelWidth = wide ? expandedWidth : geometry.size.width
            let sideRail = AdaptiveDisplayLayout.usesSideBySide(width: Double(geometry.size.width), height: Double(geometry.size.height),
                                                               accessibility: typeSize.isAccessibilitySize)
            let nativeResume = NativeResumeAccessory.supported(navigation: sideRail ? .leading : .bottom, typeSize: typeSize)
                && store.gameToContinue != nil && !dev.gameOnScreen
            layout {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottomLeading) {
                        if mode == .closed {
                            DevButton { mode = .expanded }
                                .padding(.leading, 12)
                                .padding(.bottom, dev.gameOnScreen ? 2 : CosmicTabBar.height + 8 + (nativeResume ? 56 : 0))
                                .ignoresSafeArea(.container, edges: dev.gameOnScreen ? Edge.Set.bottom : Edge.Set())
                        }
                    }
                if mode != .closed {
                    VStack(spacing: 0) {
                        dockHeader(expanded: expanded)
                        // The state-owning view remains mounted. Its Form is
                        // absent when minimized; only the header takes space.
                        DevPanelView(expanded: expanded, minimize: { mode = .minimized })
                            .frame(width: expandedWidth, height: expanded
                                ? (wideViewport ? max(140, geometry.size.height - 48) : max(96, panelHeight - 44))
                                : 0)
                            .clipped()
                    }
                    .frame(width: panelWidth)
                    .background(.regularMaterial)
                    .overlay(alignment: wide ? .leading : .top) {
                        Rectangle().fill(Color.secondary.opacity(0.35))
                            .frame(width: wide ? 1 : nil, height: wide ? nil : 1)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .onChange(of: tab, initial: true) { dev.tab = tab }
    }

    private func dockHeader(expanded: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                mode = expanded ? .minimized : .expanded
            } label: {
                Label("Dev Tools", systemImage: expanded ? "chevron.down" : "chevron.up")
                    .font(.subheadline.weight(.semibold))
            }
            .accessibilityLabel(expanded ? "Minimize Dev Tools" : "Restore Dev Tools")
            .accessibilityIdentifier(expanded ? "dev-panel-minimize" : "dev-panel-restore")
            .frame(minHeight: 44)
            if dev.isActive {
                Text("DEV SAVE").font(.caption2.weight(.bold)).foregroundStyle(.orange)
                    .accessibilityLabel("Dev save active")
                    .accessibilityIdentifier("dev-save-active")
            } else {
                Text("NORMAL SAVE").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityLabel("Normal save active")
                    .accessibilityIdentifier("dev-save-normal")
            }
            Spacer(minLength: 0)
            if !expanded, dev.canSolveOpenPuzzle {
                Button("Solve it") { _ = dev.solveOpenPuzzle() }
                    .accessibilityIdentifier("dev-quick-solve")
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
            } else if !expanded, dev.isActive {
                Button("+1 day") { dev.skip(days: 1) }
                    .accessibilityIdentifier("dev-quick-day")
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
            }
            Button("Done") { mode = .closed }
                .frame(minHeight: 44)
                .accessibilityIdentifier("dev-panel-close")
        }
        .padding(.horizontal, 10)
    }
}

private struct DevTracksGame: ViewModifier {
    let model: GameModel
    @Environment(DevModeController.self) private var dev: DevModeController?

    func body(content: Content) -> some View {
        content
            .onAppear { if DevMode.isAvailable && !model.isCanonical { dev?.activeGame = model } }
            .onDisappear { if let dev, dev.activeGame === model { dev.activeGame = nil } }
    }
}
