import PuzzleCore
import SwiftUI
import UIKit

struct RootView: View {
    @State private var tab: AppTab = .today
    @State private var today = DayKey(date: .now)
    @Environment(\.scenePhase) private var scenePhase
    @Environment(CanonicalSoloAuthority.self) private var authority: CanonicalSoloAuthority?
    @Environment(ProgressStore.self) private var store
    @Environment(Purchases.self) private var purchases
    /// Achievements earned outside a game, shown briefly at the top.
    @State private var toast: [AchievementID] = []
    /// The space flight on screen, if any (see `SpaceFlight`).
    @State private var deck = FlightDeck()
    @State private var shoulderLayout: ShoulderLayout?
    @State private var shoulderReadout: ShoulderReadout?
    @State private var showPhotons = false
    @State private var showFriends = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var showsShoulders: Bool {
        shoulderLayout != nil && sizeClass == .compact && !typeSize.isAccessibilitySize
    }

    /// The chosen sky while the player still has it: a Plus sky ends with Plus; a streak sky,
    /// once earned, stays.
    private var currentSky: Sky {
        let honors = store.settings.sky?.hasPrefix("honor.v1.") == true ? store.journeyHonors : []
        return Sky.shown(store.settings.sky, milestonesReached: store.streak(today: today).milestonesReached,
                  policy: purchases.policy(for: store), journeyHonors: honors)
    }

    private var dailyEntitlementKey: String {
        "\(store.saveGeneration)-\(today)-\(purchases.hasLoaded)-\(purchases.hasPlus)-\(purchases.ownsOdyssey)-\(store.dailyPreclearedTiers(today).count)"
    }

    var body: some View {
        AppTabs(tab: $tab, today: today)
        // A new save (dev mode switching) starts every tab afresh, so no game from the old save
        // stays open.
        .id(store.saveGeneration)
        // Widgets, and the way in from them.
        .modifier(WidgetSync(tab: $tab))
        .onAppear { today = store.currentGameDay; deck.setActive(scenePhase == .active) }
        .modifier(CanonicalDevGate(tab: tab, canonical: authority != nil))
        // A journey carries the whole screen into space and back (`SpaceFlight.journey`).
        .modifier(FlightScreen(deck: deck))
        .environment(\.shoulderHUD, showsShoulders)
        .onGeometryChange(for: ShoulderLayout?.self) { geometry in
            ShoulderLayout(width: geometry.size.width, height: geometry.size.height,
                           top: geometry.safeAreaInsets.top, leading: geometry.safeAreaInsets.leading,
                           trailing: geometry.safeAreaInsets.trailing)
        } action: { shoulderLayout = $0 }
        .onPreferenceChange(ShoulderPreference.self) { shoulderReadout = $0 }
        .overlay {
            if showsShoulders, deck.flight == nil, let layout = shoulderLayout {
                GeometryReader { geometry in
                    // The clock on the left and Photons on the right, as the system places its own
                    // clock and battery: each midway between its screen edge and the cutout.
                    // Tapping the counter opens Photons: Core, Vault, the next refill. A game's
                    // clock is held while it's open, as for How to play.
                    Button {
                        shoulderReadout?.clock?.hold()
                        showPhotons = true
                    } label: {
                        TokenStatus(compact: true, showsRefillProgress: true,
                                    puzzleActive: shoulderReadout?.isActivePuzzle == true,
                                    shoulderWidth: layout.pillWidth)
                            .frame(width: layout.itemWidth, height: layout.targetHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .position(x: geometry.size.width - layout.width / 2, y: layout.centerY)
                    if let shoulderReadout, !shoulderReadout.text.isEmpty {
                        if let clock = shoulderReadout.clock {
                            Button(action: clock.toggle) {
                                // The whole shoulder takes the tap, not only the capsule.
                                ClockPill(time: shoulderReadout.text, isPaused: clock.isPaused, isRunning: clock.isRunning,
                                          shoulderWidth: layout.pillWidth)
                                    .frame(width: layout.itemWidth, height: layout.targetHeight)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                            .accessibilityLabel(shoulderReadout.label)
                            .accessibilityIdentifier("game-clock")
                            .position(x: layout.width / 2, y: layout.centerY)
                        } else if let week = shoulderReadout.leagueWindow {
                            LeagueCountdownPill(start: week.start, end: week.end, shoulderWidth: layout.pillWidth,
                                                targetWidth: layout.itemWidth, targetHeight: layout.targetHeight)
                                .position(x: layout.width / 2, y: layout.centerY)
                        } else {
                            Label(shoulderReadout.text, systemImage: shoulderReadout.symbol)
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(width: layout.itemWidth)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(shoulderReadout.label)
                                .accessibilityIdentifier(shoulderReadout.identifier)
                                .position(x: layout.width / 2, y: layout.centerY)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .overlay {
            if let flight = deck.flight { SpaceFlightView(flight: flight).id(flight.id) }
        }
        .sheet(isPresented: $showPhotons) { PhotonShopView() }
        // An invitation or a friend's turn opens Friends over whatever is on screen.
        .fullScreenCover(isPresented: $showFriends) {
            NavigationStack {
                FriendsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { showFriends = false } }
                    }
            }
        }
        .environment(deck)
        .environment(\.sky, currentSky)
        .overlay(alignment: .top) {
            if !toast.isEmpty {
                AchievementToast(ids: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation { toast = [] } }
            }
        }
        .task { opened() }
        .task(id: today) {
            guard authority == nil else { return }
            let next = today.offset(by: 1).date()
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSince(store.now()) + 1)))
            if !Task.isCancelled { today = store.currentGameDay }
        }
        .onChange(of: scenePhase) { _, phase in
            deck.setActive(phase == .active)
            if phase == .active {
                today = store.currentGameDay
                if authority == nil { opened() }
            }
        }
        .onChange(of: store.saveGeneration) { _, _ in deck.cancel() }
        // Dev mode's time skips move the store's clock.
        .onChange(of: store.clockRevision) {
            today = store.currentGameDay
            if authority == nil { opened() }
        }
        .onChange(of: dailyEntitlementKey, initial: true) { _, _ in
            if authority == nil, purchases.hasLoaded {
                store.applyDailyHeadStart(purchases.policy(for: store), on: store.currentGameDay)
            }
        }
        .onChange(of: GameCenter.shared.destination, initial: true) { _, destination in
            // Asked for from Apple's Games app or an invite. A game that is open stays open.
            guard let destination else { return }
            switch destination {
            case .today: tab = .today
            case .league: tab = .league
            case .friends: if GameCenter.shared.friendsScreens == 0 { showFriends = true }
            }
            GameCenter.shared.destination = nil
        }
        .onChange(of: store.unannouncedAchievements) { _, earned in
            if !earned.isEmpty { showToast() }
        }
        // Full screen, as a game: no status bar, and the home indicator fades until it's needed.
        // Pages still keep to the safe area, clear of the notch, the island and the indicator.
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }

    /// Counts the visit (for Spaced Out) and shows anything it earned.
    private func opened() {
        if let authority {
            Task { _ = await authority.perform(.visit, in: store) }
            return
        }
        store.recordAchievement(.opened(day: store.currentGameDay))
        showToast()
    }

    private func showToast() {
        let earned = store.takeUnannouncedAchievements()
        guard !earned.isEmpty else { return }
        withAnimation { toast = earned }
        Task {
            try? await Task.sleep(for: .seconds(4))
            withAnimation { if toast == earned { toast = [] } }
        }
    }
}

private struct CanonicalDevGate: ViewModifier {
    let tab: AppTab
    let canonical: Bool
    func body(content: Content) -> some View {
        if canonical { content } else { content.devModeButton(tab: tab) }
    }
}

/// The system preserves the five tab stacks. Wide layouts retain the existing side rail;
/// compact layouts use the native tab bar and, where supported, its real resume accessory.
private struct AppTabs: View {
    @Binding var tab: AppTab
    let today: DayKey
    @Environment(CanonicalSoloAuthority.self) private var authority: CanonicalSoloAuthority?
    @Environment(ProgressStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    /// The game open in each tab, if any. The bar hides while the tab on show has one.
    @State private var games: [AppTab: [GameRoute]] = [:]
    /// Bumped when the current tab is tapped again, which takes it back to its first page.
    @State private var visits: [AppTab: Int] = [:]
    @State private var accessoryResume: AccessoryResumeRequest?
    @Environment(\.dynamicTypeSize) private var typeSize

    private func navigation(in viewport: CGSize) -> AdaptiveNavigation {
        guard AdaptiveDisplayLayout.usesSideBySide(width: Double(viewport.width), height: Double(viewport.height),
                                                    accessibility: typeSize.isAccessibilitySize) else { return .bottom }
        // This is a deliberate placement preference, not a device-width test:
        // iPad puts its rail on the left; the inner iPhone display on the right.
        return UIDevice.current.userInterfaceIdiom == .pad ? .leading : .trailing
    }

    var body: some View {
        GeometryReader { geometry in
            tabContent(navigation: navigation(in: geometry.size))
        }
    }

    private func tabContent(navigation: AdaptiveNavigation) -> some View {
        let isPlaying = !games[tab, default: []].isEmpty
        let musicRoute = games[tab]?.last
        let hasNativeAccessory = NativeResumeAccessory.supported(navigation: navigation, typeSize: typeSize)
        return withNativeAccessory(tabs(navigation: navigation, isPlaying: isPlaying),
                                   enabled: hasNativeAccessory && !isPlaying && store.gameToContinue != nil && (authority?.mayMutate ?? true))
        .environment(\.adaptiveNavigation, navigation)
        .environment(\.usesNativeResumeAccessory, hasNativeAccessory)
        .safeAreaInset(edge: navigation.edge, spacing: 0) {
            if navigation.isSide && !isPlaying {
                CosmicTabBar(selection: tab, level: store.currentDailyTier(today),
                             leagueNews: store.league.unseenResult != nil, vertical: true, journeyChapter: store.journeyChapter) { choose($0) }
            }
        }
        .overlay(alignment: .top) {
            if let authority, !isPlaying {
                if authority.phase == .saving || authority.phase == .synchronizing {
                    ProgressView("Saving…").padding(12)
                        .background(.ultraThinMaterial, in: Capsule())
                        .accessibilityIdentifier("canonical-root-pending")
                } else if !authority.mayMutate {
                    Button(authority.phase == .occupied ? "Continue here" : "Reconnect") {
                        Task { await authority.reconnect(in: store, takingOver: authority.phase == .occupied) }
                    }
                    .buttonStyle(.borderedProminent).padding(10)
                    .accessibilityIdentifier("canonical-root-reconnect")
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !isPlaying, let authority {
                Task { await authority.reconnect(in: store) }
            }
        }
        .task(id: isPlaying) {
            guard let authority, !isPlaying else { return }
            if !authority.mayMutate { await authority.reconnect(in: store) }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                if scenePhase == .active, authority.mayMutate { _ = await authority.perform(.refresh, in: store) }
            }
        }
        // A resumed puzzle's saved session is removed after solving; keep its palette until
        // the presented route changes, rather than re-resolving its now-missing save.
        .onChange(of: musicRoute, initial: true) { _, route in
            GameMusic.shared.setRoute(route, in: store)
        }
        // Settle a finished league week as the app opens, so League can say its result is in.
        // Only for a player who has joined by completing a League puzzle.
        .task(id: today) {
            guard authority == nil else { return }
            if store.league.hasJoined { await store.settleLeague(today: store.currentGameDay) }
        }
    }

    private var selection: Binding<AppTab> {
        Binding(get: { tab }, set: { place in
            // Ignore repeated/programmatic writes of the selected value. The
            // native tab owns reselection; only explicit rail taps reset visits.
            guard place != tab, games[tab, default: []].isEmpty else { return }
            choose(place)
        })
    }
    private func title(for place: AppTab) -> String { place == .expedition ? store.journeyChapter.title : place.title }
    private func news(for place: AppTab) -> Int { place == .league && store.league.unseenResult != nil ? 1 : 0 }

    private func request(in place: AppTab) -> Binding<AccessoryResumeRequest?> {
        Binding(get: { accessoryResume?.tab == place ? accessoryResume : nil }, set: { value in
            if accessoryResume?.tab == place { accessoryResume = value }
        })
    }

    private func tabPage(_ place: AppTab, hidesBar: Bool) -> some View {
        GameStack(path: path(in: place), accessoryResume: request(in: place)) { screen(place) }
            .id(visits[place, default: 0])
            .toolbar(hidesBar ? .hidden : .visible, for: .tabBar)
            .environment(\.shoulderTabActive, place == tab)
    }

    @ViewBuilder private func tabs(navigation: AdaptiveNavigation, isPlaying: Bool) -> some View {
        let hidesBar = navigation.isSide || isPlaying
        if #available(iOS 18.0, *) {
            TabView(selection: selection) {
                ForEach(AppTab.nativeOrder, id: \.self) { place in
                    Tab(value: place) { tabPage(place, hidesBar: hidesBar) } label: {
                        Label(title(for: place), systemImage: place.largeViewerSymbol)
                    }
                    .badge(news(for: place))
                    .accessibilityIdentifier("tab-\(place.rawValue)")
                }
            }
            .tabViewStyle(.tabBarOnly)
        } else {
            TabView(selection: selection) {
                ForEach(AppTab.nativeOrder, id: \.self) { place in
                    tabPage(place, hidesBar: hidesBar)
                        .tabItem { Label(title(for: place), systemImage: place.largeViewerSymbol).accessibilityIdentifier("tab-\(place.rawValue)") }
                        .badge(news(for: place))
                        .tag(place)
                }
            }
        }
    }

    @ViewBuilder private func withNativeAccessory<T: View>(_ tabs: T, enabled: Bool) -> some View {
        if #available(iOS 26.1, *) {
            tabs.tabBarMinimizeBehavior(.never)
                .tabViewBottomAccessory(isEnabled: enabled) {
                    if let session = store.gameToContinue {
                        let generation = store.saveGeneration
                        ContinueBar(session: session, native: true, resume: {
                            guard generation == store.saveGeneration,
                                  store.gameToContinue?.puzzle.id == session.puzzle.id,
                                  games[tab, default: []].isEmpty else { return }
                            accessoryResume = AccessoryResumeRequest(tab: tab, puzzleID: session.puzzle.id, generation: generation)
                        }, hide: {
                            guard generation == store.saveGeneration,
                                  store.gameToContinue?.puzzle.id == session.puzzle.id else { return }
                            if let authority {
                                Task {
                                    guard generation == store.saveGeneration,
                                          store.gameToContinue?.puzzle.id == session.puzzle.id else { return }
                                    _ = await authority.perform(.hideContinue(id: session.puzzle.id), in: store)
                                }
                            } else { store.hideFromContinue(id: session.puzzle.id) }
                        })
                        .id(session.puzzle.id)
                    }
                }
        } else if #available(iOS 26.0, *) {
            tabs.tabBarMinimizeBehavior(.never)
        } else { tabs }
    }

    @ViewBuilder
    private func screen(_ place: AppTab) -> some View {
        switch place {
        case .worlds: WorldsView()
        case .expedition: ExpeditionView()
        case .today: TodayView(today: today)
        case .league: LeagueView(today: today)
        case .profile: ProfileView(today: today)
        }
    }

    private func path(in place: AppTab) -> Binding<[GameRoute]> {
        Binding { games[place, default: []] } set: { games[place] = $0 }
    }

    /// Switching tabs, and going back to a tab's first page, is navigation: no haptic.
    private func choose(_ place: AppTab) {
        accessoryResume = nil
        if place == tab {
            visits[place, default: 0] += 1
        } else {
            tab = place
        }
    }
}

/// Starts a game from anywhere inside a tab: `@Environment(\.playGame) var play; play(route)`.
struct PlayGameAction {
    let run: (GameRoute) -> Void
    /// Opens a Galactic or Cosmic game that an ad has just unlocked, past the Plus lock.
    var adUnlocked: (GameRoute) -> Void = { _ in }
    func callAsFunction(_ route: GameRoute) { run(route) }
}

private struct PlayGameKey: EnvironmentKey {
    static let defaultValue = PlayGameAction { _ in }
}

extension EnvironmentValues {
    var playGame: PlayGameAction {
        get { self[PlayGameKey.self] }
        set { self[PlayGameKey.self] = newValue }
    }
}

/// A one-shot accessory request is fenced to the selected tab and current save.
struct AccessoryResumeRequest: Equatable {
    let tab: AppTab
    let puzzleID: String
    let generation: Int
    let id = UUID()
}

/// A tab's navigation stack. Games push full screen over it, and the tab bar hides so the
/// board has the whole screen.
struct GameStack<Content: View>: View {
    @Environment(CanonicalSoloAuthority.self) private var authority: CanonicalSoloAuthority?
    @Environment(ProgressStore.self) private var store
    @Environment(Purchases.self) private var purchases
    /// The game open over the tab's pages, if any.
    @Binding var path: [GameRoute]
    @Binding private var accessoryResume: AccessoryResumeRequest?
    @Environment(\.shoulderTabActive) private var activeTab
    /// A route the player can't open yet, and what would open it.
    @State private var locked: LockedRoute?
    @State private var paymentRoute: LockedRoute?
    @State private var pendingAttempts: [GameRoute: PendingAttempt] = [:]
    @State private var routeOwners: [GameRoute: UUID] = [:]
    private let content: Content

    init(path: Binding<[GameRoute]>, accessoryResume: Binding<AccessoryResumeRequest?> = .constant(nil), @ViewBuilder content: () -> Content) {
        _path = path
        _accessoryResume = accessoryResume
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationDestination(for: GameRoute.self) { route in
                    let ticket = pendingAttempts[route]
                    let owner = routeOwners[route]
                    GameView(route: route, store: store, authorizeNewAttempt: { session in
                        guard let ticket else { return false }
                        return authorize(route, ticket: ticket, session: session)
                    }, authority: authority, canonicalPayment: ticket?.payment ?? .tokens, isRouteCurrent: { owner != nil && routeOwners[route] == owner && path.last == route }) { next in
                        // "Next puzzle" from the completion screen replaces the current game.
                        if !path.isEmpty { path.removeLast() }
                        if let next {
                            if let authority {
                                Task {
                                    await Task.yield()
                                    await authority.reconnect(in: store)
                                    if authority.mayMutate, path.isEmpty { _ = open(next) }
                                }
                            } else if open(next) { Haptics.shared.play(.confirm, soundTheme: next.soundTheme(in: store)) }
                        }
                    }
                }
        }
        .environment(\.playGame, PlayGameAction(run: { route in
            // Every way into a puzzle feels the same; a locked one opens what unlocks it instead.
            if open(route), authority == nil { Haptics.shared.play(.confirm, soundTheme: route.soundTheme(in: store)) }
        }, adUnlocked: { route in
            guard authority == nil else { return }
            if open(route) { Haptics.shared.play(.confirm, soundTheme: route.soundTheme(in: store)) }
        }))
        .onChange(of: accessoryResume, initial: true) { _, request in
            guard let request else { return }
            accessoryResume = nil
            guard activeTab, request.generation == store.saveGeneration, path.isEmpty,
                  store.gameToContinue?.puzzle.id == request.puzzleID else { return }
            let route = GameRoute.resume(request.puzzleID)
            if open(route), authority == nil { Haptics.shared.play(.confirm, soundTheme: route.soundTheme(in: store)) }
        }
        .onChange(of: path) { _, routes in
            pendingAttempts = pendingAttempts.filter { routes.contains($0.key) }
            routeOwners = routeOwners.filter { routes.contains($0.key) }
        }
        .sheet(item: $locked) { item in
            UnlockSheet(lock: item.lock)
                .presentationDragIndicator(.visible)
                .presentationBackground(.ultraThinMaterial)
        }
        .sheet(item: $paymentRoute) { item in
            let generation = store.saveGeneration
            AdUnlockView(difficulty: item.route.attemptDifficulty, tokenCost: cost(item.route), allowVoucher: canVoucher(item.route), allowKey: canKey(item.route)) { payment in
                guard generation == store.saveGeneration, paymentRoute?.id == item.id,
                      access(item.route).isPlayable, purchases.hasLoaded, store.walletReady, path.last != item.route else { return }
                let affordable: Bool
                switch payment {
                case .tokens: affordable = store.tokensNow.stored >= cost(item.route)
                case .streakAttempt: affordable = canVoucher(item.route)
                case .streakKey: affordable = canKey(item.route)
                }
                guard affordable else { return }
                paymentRoute = nil
                if let authority {
                    guard authority.mayMutate else { return }
                    enqueue(item.route, payment: payment)
                } else {
                    enqueue(item.route, payment: payment)
                    Haptics.shared.play(.confirm, soundTheme: item.route.soundTheme(in: store))
                }
            }
            .presentationDragIndicator(.visible)
            .presentationBackground(.ultraThinMaterial)
        }
    }

    private func attempt(_ route: GameRoute) -> (difficulty: Difficulty, retry: Bool, key: String?)? {
        GameAdmission.attempt(route, store: store)
    }

    private func cost(_ route: GameRoute) -> Int {
        guard let attempt = attempt(route) else { return 0 }
        return purchases.policy(for: store).attemptCost(attempt.difficulty, retry: attempt.retry)
    }

    private func canVoucher(_ route: GameRoute) -> Bool {
        guard let attempt = attempt(route),
              attempt.difficulty == .hard || attempt.difficulty == .expert else { return false }
        return store.freeAttemptsLeft(today: store.currentGameDay) > 0
    }

    /// Existing earned keys now waive one World entry charge rather than buying content.
    private func canKey(_ route: GameRoute) -> Bool {
        guard case .pack(let ref) = route, cost(route) > 0, !store.keyedLevels.contains(ref) else { return false }
        return store.keysAvailable(today: store.currentGameDay) > 0
    }

    /// A route unlock and its payment are separate. Never spend while viewing a locked route.
    private func open(_ route: GameRoute) -> Bool {
        if let authority {
            guard authority.mayMutate, path.last != route else { return false }
            if case .locked(let lock) = GameAdmission.access(route, store: store, policy: purchases.policy(for: store)) {
                locked = LockedRoute(lock: lock, route: route)
                return false
            }
            if attempt(route) != nil, (canVoucher(route) || canKey(route) || store.tokensNow.stored < cost(route)) {
                paymentRoute = LockedRoute(lock: .difficulty, route: route)
                return false
            }
            // Canonical admission performs the debit and generates the board. No legacy
            // ticket, paid ad or speculative navigation haptic.
            routeOwners[route] = UUID()
            path.append(route)
            return true
        }
        if purchases.hasLoaded {
            store.applyDailyHeadStart(purchases.policy(for: store), on: store.currentGameDay)
        }
        if case .locked(let lock) = access(route) {
            locked = LockedRoute(lock: lock, route: route)
            return false
        }
        guard (purchases.hasLoaded && store.walletReady) || attempt(route) == nil else { return false }
        guard path.last != route else { return false }
        // Reconcile the observed entitlement immediately, before any charge.
        if purchases.hasLoaded { store.setTokenPlan(purchases.hasPlus ? .infinity : .standard) }
        let tokenCost = cost(route)
        if canVoucher(route) || canKey(route) || store.tokensNow.stored < tokenCost {
            paymentRoute = LockedRoute(lock: .difficulty, route: route)
            return false
        }
        enqueue(route, payment: .tokens)
        return true
    }

    /// Debit only once a valid board is actually generated. The ticket is unique even when
    /// a fixed route is closed and then reopened while its first generation is still running.
    private func enqueue(_ route: GameRoute, payment: AttemptPayment) {
        if attempt(route) != nil {
            pendingAttempts[route] = PendingAttempt(payment: payment, generation: store.saveGeneration)
        }
        routeOwners[route] = UUID()
        path.append(route)
    }

    private func authorize(_ route: GameRoute, ticket: PendingAttempt, session: GameSession) -> Bool {
        guard pendingAttempts[route]?.id == ticket.id, path.last == route,
              ticket.generation == store.saveGeneration, purchases.hasLoaded, store.walletReady, access(route).isPlayable,
              let entry = attempt(route) else { return false }
        store.setTokenPlan(purchases.hasPlus ? .infinity : .standard)
        let tokenCost = purchases.policy(for: store).attemptCost(entry.difficulty, retry: entry.retry)
        let paid: Bool
        switch ticket.payment {
        case .tokens: paid = store.spendTokens(tokenCost)
        case .streakAttempt: paid = canVoucher(route) && store.spendFreeAttempt(today: store.currentGameDay)
        case .streakKey:
            if case .pack(let ref) = route, canKey(route) {
                paid = store.useKey(on: ref, today: store.currentGameDay)
            } else { paid = false }
        }
        guard paid else { return false }
        pendingAttempts.removeValue(forKey: route)
        store.recordAttempt(entry.key)
        // These mutations and the flush run synchronously together, before exposing the board.
        if tokenCost > 0 {
            store.preservePaidAttempt(session)
        } else {
            store.save(session)
            store.flush()
        }
        return true
    }

    private func access(_ route: GameRoute) -> Access {
        GameAdmission.access(route, store: store, policy: purchases.policy(for: store))
    }
}

private extension GameRoute {
    /// The level a locked route would be played at; packs and leagues never lock by level.
    var attemptDifficulty: Difficulty {
        switch self {
        case .new(_, let difficulty, _): difficulty
        case .daily(_, _, let tier): tier
        case .expedition(let ref): Expedition.level(ref)?.difficulty ?? .hard
        case .pack(let ref): PackCatalog.bundled.level(ref)?.difficulty ?? .hard
        case .resume, .league: .hard
        }
    }
}

private struct PendingAttempt {
    let payment: AttemptPayment
    let generation: Int
    let id = UUID()
}

private struct LockedRoute: Identifiable {
    let lock: Lock
    let route: GameRoute
    let id = UUID()
}

/// A tab's root screen: a compact header and its content. It scrolls when the content is longer
/// than the screen (the puzzle lists grow with every type), and doesn't bounce when it fits.
/// With a `title` it is a page opened from a tab: the navigation bar shows it and the way back.
///
/// A `bar` stays put just above the tab bar while the content scrolls behind it.
struct TabScreen<Bar: View, Content: View>: View {
    @Environment(\.shoulderHUD) private var shoulderHUD
    @Environment(\.adaptiveNavigation) private var navigation
    private let title: String?
    private let bar: Bar?
    private let content: Content

    init(title: String? = nil, bar: Bar?, @ViewBuilder content: () -> Content) {
        self.title = title
        self.bar = bar
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .padding(.horizontal, 20)
            // The native bar owns its safe area; the wide rail is reserved at the root.
            .padding(.bottom, bar == nil ? 12 : 8)
            .frame(maxWidth: navigation.isSide && title == nil ? .infinity : 720)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .background { StarfieldBackground() }
        .safeAreaInset(edge: .top, spacing: 0) {
            if title == nil && !shoulderHUD {
                HStack {
                    Spacer(minLength: 0)
                    TokenStatus()
                }
                .padding(.horizontal, 20)
                // With no status bar, a phone with a square screen has nothing above this.
                .padding(.top, 8)
                .padding(.bottom, 2)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let bar { DockedBar(bar: bar).transition(.opacity) }
        }
        .clearsTabBar()
        .measuresPageRoom()
        .shoulderReadout(title == nil ? nil : ShoulderReadout(text: "", symbol: "", label: "", priority: 5))
        .toolbar(title == nil ? .hidden : .automatic, for: .navigationBar)
        .navigationTitle(title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if title != nil && !shoulderHUD { ToolbarItem(placement: .topBarTrailing) { TokenStatus(compact: true) } }
        }
    }
}

extension TabScreen where Bar == Never {
    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, bar: nil, content: content)
    }
}

/// Places a page's bar above the tab bar, clear of Today, over a fade that quiets whatever
/// scrolls behind it.
private struct DockedBar<Bar: View>: View {
    let bar: Bar
    @Environment(\.adaptiveNavigation) private var navigation

    var body: some View {
        bar
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .frame(maxWidth: navigation.isSide ? 520 : 720)
            .frame(maxWidth: .infinity, alignment: navigation.isSide ? .trailing : .center)
            .background {
                LinearGradient(stops: [.init(color: Theme.space.opacity(0), location: 0),
                                       .init(color: Theme.space.opacity(0.85), location: 0.35)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .horizontal)
                    .allowsHitTesting(false)
            }
    }
}

private struct PageRoomKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// The height a page has between the top of the screen and the tab bar, whatever is docked
    /// there; 0 until it's measured, or where nothing measures it.
    var pageRoom: CGFloat {
        get { self[PageRoomKey.self] }
        set { self[PageRoomKey.self] = newValue }
    }
}

private struct PageRoomReader: ViewModifier {
    @State private var room: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .environment(\.pageRoom, room)
            .onGeometryChange(for: CGFloat.self) { max($0.size.height, 0) } action: { room = $0 }
    }
}

extension View {
    /// Tells a page's content how tall the page is (`pageRoom`). Goes after `clearsTabBar`.
    func measuresPageRoom() -> some View { modifier(PageRoomReader()) }
}

/// A shoulder HUD is only attempted on a tall compact display with a genuine top
/// safe area and enough space beside the camera cutout. In uncertain geometries
/// (including SE, the short Duo cover, landscape, iPad and accessibility text), use the old HUD.
struct ShoulderLayout: Equatable, Sendable {
    /// The free space between a screen edge and the cutout.
    let width: CGFloat
    /// Where the cutout's middle sits, from the top of the screen.
    let centerY: CGFloat
    /// The height a tappable item may take around `centerY` without leaving the top safe area.
    let targetHeight: CGFloat
    /// The most an item may take of its shoulder, clear of the edge and the cutout.
    var itemWidth: CGFloat { width - 10 }
    /// The same visible capsule on both shoulders, within the existing hit targets.
    var pillWidth: CGFloat { min(76, itemWidth) }

    init?(width: CGFloat, height: CGFloat, top: CGFloat, leading: CGFloat, trailing: CGFloat) {
        guard top >= 44, top <= 70, width >= 350, width <= 460, height > width * 1.55,
              leading < 1, trailing < 1 else { return nil }
        // Only the safe area tells the cutouts apart: an island's is 51pt or more and it
        // hangs below the top, a notch's is less. Narrow phones have the widest notches.
        let island = top >= 51
        let cutout: CGFloat = island ? 126 : (width < 380 ? 210 : 170)
        let shoulder = (width - cutout) / 2
        guard shoulder >= 60 else { return nil }
        self.width = shoulder
        let centerY = min(max(island ? top - 30 : top / 2, 22), top - 22)
        self.centerY = centerY
        self.targetHeight = 2 * min(centerY, top - centerY)
    }
}

struct ShoulderReadout: Equatable, Sendable {
    let text: String
    let symbol: String
    let label: String
    var priority = 1
    var identifier = "shoulder-context"
    /// Set for a game's clock, which is also its pause button.
    var clock: ShoulderClock?
    /// Independent of the clock: untimed and paused boards are still active puzzles.
    var isActivePuzzle = false
    var leagueWindow: LeagueCountdownWindow?
}

struct LeagueCountdownWindow: Equatable, Sendable {
    let start: Date
    let end: Date
}

/// A quiet graphical remaining-week indicator. The exact date and time
/// are available on tap, with the same target size as the Photon control.
struct LeagueCountdownPill: View {
    @Environment(ProgressStore.self) private var store
    @Environment(\.timeZone) private var timeZone
    @Environment(\.locale) private var locale
    @State private var showDeadline = false
    let start: Date
    let end: Date
    var shoulderWidth: CGFloat? = nil
    var targetWidth: CGFloat? = nil
    var targetHeight: CGFloat = 44

    private var localDeadline: String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .full
        formatter.timeStyle = .short
        return formatter.string(from: end)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            let _ = store.clockRevision
            let fraction = max(0, min(1, end.timeIntervalSince(store.now()) / max(1, end.timeIntervalSince(start))))
            Button { showDeadline = true } label: {
                HStack(spacing: 6) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.22), lineWidth: 3)
                        Circle().trim(from: 0, to: CGFloat(fraction))
                            .stroke(Theme.hint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "trophy.fill").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.hint)
                    }.frame(width: 21, height: 21)
                }
                .hudCapsule(shoulderWidth: shoulderWidth)
                .frame(width: targetWidth, height: targetHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("League deadline")
            .accessibilityValue(localDeadline)
            .accessibilityIdentifier("league-deadline")
        }
        .popover(isPresented: $showDeadline) {
            VStack(spacing: 12) {
                Image(systemName: "trophy.fill").font(.title2).foregroundStyle(Theme.hint)
                Text("League week closes").font(.headline)
                Text(localDeadline)
                    .multilineTextAlignment(.center).font(.subheadline.monospacedDigit())
                Button("Done") { showDeadline = false }.frame(minHeight: 44)
            }
            .padding(20)
            .presentationCompactAdaptation(.popover)
        }
    }
}

struct ShoulderClock: Equatable, Sendable {
    /// Which game `toggle` pauses, so a new one replaces it.
    let game: ObjectIdentifier
    let isPaused: Bool
    let isRunning: Bool
    let toggle: @MainActor @Sendable () -> Void
    /// Pauses a running clock without resuming a paused one, for a panel opened over the game.
    let hold: @MainActor @Sendable () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.game == rhs.game && lhs.isPaused == rhs.isPaused && lhs.isRunning == rhs.isRunning
    }
}

/// A game's time with its pause button built in: a capsule with a pause glyph, or a play glyph
/// while paused.
struct ClockPill: View {
    let time: String
    let isPaused: Bool
    let isRunning: Bool
    var shoulderWidth: CGFloat? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isPaused ? "play.fill" : "pause.fill")
                .font(.footnote.weight(.bold))
            Text(time)
                .font(.callout.monospacedDigit().weight(.semibold))
                .contentTransition(.numericText())
                .opacity(isRunning ? 1 : 0.6)
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .hudCapsule(shoulderWidth: shoulderWidth)
    }
}

extension View {
    /// Use the original timer's outlined glass for both puzzle shoulders.
    /// The bare, non-gameplay Photon readout reserves identical geometry.
    func hudCapsule(shoulderWidth: CGFloat? = nil, visible: Bool = true) -> some View {
        Group {
            if let shoulderWidth {
                padding(.horizontal, 6)
                    .frame(width: shoulderWidth, height: 32)
            } else {
                padding(.horizontal, 11)
                    .padding(.vertical, 6)
            }
        }
        .background(.white.opacity(visible ? 0.16 : 0), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(visible ? 0.4 : 0)))
    }
}

struct ShoulderPreference: PreferenceKey {
    static let defaultValue: ShoulderReadout? = nil
    static func reduce(value: inout ShoulderReadout?, nextValue: () -> ShoulderReadout?) {
        guard let next = nextValue(), next.priority >= (value?.priority ?? 0) else { return }
        value = next
    }
}

private struct ShoulderHUDKey: EnvironmentKey { static let defaultValue = false }
private struct ShoulderTabKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var shoulderHUD: Bool {
        get { self[ShoulderHUDKey.self] }
        set { self[ShoulderHUDKey.self] = newValue }
    }
    var shoulderTabActive: Bool {
        get { self[ShoulderTabKey.self] }
        set { self[ShoulderTabKey.self] = newValue }
    }
}

private struct ShoulderReadoutModifier: ViewModifier {
    @Environment(\.shoulderHUD) private var enabled
    @Environment(\.shoulderTabActive) private var active
    let readout: ShoulderReadout?
    func body(content: Content) -> some View {
        content.preference(key: ShoulderPreference.self, value: enabled && active ? readout : nil)
    }
}

extension View {
    func shoulderReadout(_ readout: ShoulderReadout?) -> some View {
        modifier(ShoulderReadoutModifier(readout: readout))
    }
}

/// Small resource HUD at the top of the safe content area, not drawn over the status bar.
struct TokenStatus: View {
    var compact = false
    /// Adds the minutes to the next Photon to a compact counter.
    var showsRefill = false
    /// The cutout shoulder shows an unobtrusive, text-free refill countdown.
    var showsRefillProgress = false
    var puzzleActive = false
    var shoulderWidth: CGFloat = 76

    var body: some View {
        TimelineView(.periodic(from: .now, by: showsRefillProgress ? 15 : 30)) { timeline in
            TokenStatusContent(compact: compact, showsRefill: showsRefill, showsRefillProgress: showsRefillProgress, puzzleActive: puzzleActive, shoulderWidth: shoulderWidth, tick: timeline.date)
        }
    }
}

/// Keep observable wallet and purchase dependencies in a View body. The timeline is
/// only the refill tick, not the observation boundary for spend, credit or store readiness.
private struct TokenStatusContent: View {
    let compact: Bool
    let showsRefill: Bool
    let showsRefillProgress: Bool
    let puzzleActive: Bool
    let shoulderWidth: CGFloat
    let tick: Date
    @ScaledMetric(relativeTo: .caption) private var photonSunSize: CGFloat = 16
    @Environment(ProgressStore.self) private var store
    @Environment(Purchases.self) private var purchases

    var body: some View {
        let _ = tick
        let _ = store.clockRevision
        let bank = store.tokensNow
        let ready = purchases.hasLoaded && store.walletReady
        let next = ready ? PhotonRefillReadout(bank: bank, now: store.now()) : nil
        // The cutout shoulder shows just the spendable balance. Refill details
        // remain in the wallet and its accessibility hint, not a second HUD line.
        let readout = HStack(spacing: 4) {
            balance(bank, ready: ready)
            if !compact, ready, bank.reserve > 0 {
                Text("+\(bank.reserve.formatted()) Vault")
                    .foregroundStyle(.white.opacity(0.86))
                    .monospacedDigit()
            }
            if !compact || showsRefill, let next {
                Text(compact ? "\(next.minutes)m" : next.compact)
                    .foregroundStyle(.white.opacity(0.86))
                    .monospacedDigit()
            }
        }
        Group {
            if showsRefillProgress {
                // Reserve the same geometry in both states. During gameplay use
                // the timer's existing glass and outline, never a second style.
                readout
                    .padding(.bottom, 5)
                    .overlay(alignment: .bottom) {
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.27))
                                if let next, next.fraction > 0 {
                                    Capsule().fill(Theme.hint)
                                        .frame(width: geometry.size.width * CGFloat(next.fraction))
                                }
                                if let next {
                                    PhotonRefillTip()
                                        .position(x: max(2, min(geometry.size.width - 2,
                                                                geometry.size.width * CGFloat(next.fraction))),
                                                  y: geometry.size.height / 2)
                                }
                            }
                            .opacity(next == nil ? 0 : 1)
                        }
                        .frame(height: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .hudCapsule(shoulderWidth: shoulderWidth, visible: puzzleActive)
            } else {
                readout
            }
        }
        .font(.caption2)
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ready ? "\(bank.stored) of \(bank.capacity) photons" + (bank.reserve > 0 ? ", \(bank.reserve) in Vault" : "") : "Loading photons")
        .accessibilityHint(ready ? (next?.spoken ?? (bank.stored > bank.capacity ? "Extra Photons retained" : "Photon bank full")) : "")
        .accessibilityIdentifier("token-bank")
    }

    private func balance(_ bank: TokenBank, ready: Bool) -> some View {
        HStack(alignment: .center, spacing: 3) {
            Group {
                if showsRefillProgress {
                    Image(systemName: "sun.max.fill")
                        .resizable()
                        .scaledToFit()
                        .frame(width: photonSunSize, height: photonSunSize)
                } else {
                    Image(systemName: "sun.max.fill")
                        .font(.caption2)
                }
            }
            .foregroundStyle(Theme.hint)
            .accessibilityHidden(true)
            ZStack {
                // Reserve the width of a full balance so 10/10 → 9/10 does
                // not move the sun or resize the active puzzle capsule.
                if showsRefillProgress {
                    Text("\(bank.capacity)/\(bank.capacity)")
                        .hidden()
                        .accessibilityHidden(true)
                }
                Text(ready ? "\(bank.stored)/\(bank.capacity)" : "…")
            }
            .font(showsRefillProgress ? .callout.weight(.semibold) : (compact ? .caption.weight(.bold) : .caption2.weight(.semibold)))
            .monospacedDigit()
        }
    }
}

/// A small purely decorative glint at the acknowledged refill frontier.
private struct PhotonRefillTip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let pulse = reduceMotion ? 0.5 : (sin(context.date.timeIntervalSinceReferenceDate * .pi) + 1) / 2
            Circle()
                .fill(Theme.hint)
                .frame(width: 3.5, height: 3.5)
                .scaleEffect(1 + CGFloat(pulse) * 0.18)
                .shadow(color: Theme.hint.opacity(0.35 + pulse * 0.35), radius: CGFloat(1 + pulse * 1.6))
        }
        .frame(width: 6, height: 6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct TabHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    private let trailing: Trailing

    init(title: String, subtitle: String = "", @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                    .foregroundStyle(
                        LinearGradient(colors: [.white, Color(red: 0.78, green: 0.70, blue: 1.0)], startPoint: .leading, endPoint: .trailing)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.top, 2)
    }
}

extension TabHeader where Trailing == EmptyView {
    init(title: String, subtitle: String = "") {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A small planet without its ring, for dense grids where the full badge won't fit.
struct PlanetDot: View {
    let kind: PuzzleKind
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(colors: [kind.secondaryColor, kind.color, kind.color.opacity(0.6)],
                                   center: UnitPoint(x: 0.3, y: 0.25), startRadius: 1, endRadius: size * 0.75)
                )
                .shadow(color: kind.color.opacity(0.5), radius: size * 0.15)
            Image(systemName: kind.symbol)
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.title3.bold())
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// The tinted glass card used for tiles across the app.
    func cosmicCard(_ color: Color, radius: CGFloat = 18, emphasis: Double = 1) -> some View {
        background(
            LinearGradient(colors: [color.opacity(0.22 * emphasis), color.opacity(0.05 * emphasis)], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: radius, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(color.opacity(0.35 * emphasis)))
    }
}

/// Grid columns that adapt to the width and to accessibility text sizes.
func tileColumns(compact: Int, regular: Int, sizeClass: UserInterfaceSizeClass?, typeSize: DynamicTypeSize,
                 spacing: CGFloat = 10) -> [GridItem] {
    let count = typeSize.isAccessibilitySize ? 1 : (sizeClass == .regular ? regular : compact)
    return Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// The close button on sheets: a clear way out that doesn't rely on the swipe-down gesture.
struct SheetCloseButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Closing a sheet is navigation: no haptic.
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 32, height: 32)
                .background(Theme.panel, in: Circle())
                .overlay(Circle().strokeBorder(Theme.panelStroke))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("sheet-close")
        .padding(.top, 8)
        .padding(.trailing, 12)
    }
}
