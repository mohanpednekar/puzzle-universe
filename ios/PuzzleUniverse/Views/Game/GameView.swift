import PuzzleCore
import SwiftUI
import UIKit

struct GameView: View {
    @Environment(CanonicalSoloAuthority.self) private var authority: CanonicalSoloAuthority?
    @State private var showCanonicalAd = false
    @State private var canonicalAdID: UUID?
    @State private var model: GameModel
    @State private var reference: LeagueScoring.Reference?
    @State private var showRules = false
    @State private var confirmRestart = false
    @Environment(\.shoulderHUD) private var shoulderHUD
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var toast: String?
    @Environment(ProgressStore.self) private var store
    @Environment(Purchases.self) private var purchases
    @Environment(\.scenePhase) private var scenePhase
    @State private var showHintAd = false
    @State private var showCheckAd = false
    @State private var showRetryAd = false
    @State private var pendingPhotonAction: PhotonAction?
    @State private var showPhotonOptions = false
    @State private var photonOptionDestination: PhotonOptionDestination?
    @State private var showPhotonShop = false
    @State private var friendAction: ShareWithFriendSheet.Action?
    @State private var adGeneration: Int?
    @State private var adPuzzle: String?
    private let isRouteCurrent: () -> Bool
    private let onFinish: (GameRoute?) -> Void

    /// `clockStart` is `.solo` for every mode today; multiplayer modes pass `.multiplayer`.
    init(route: GameRoute, store: ProgressStore, clockStart: ClockStart = .solo, authorizeNewAttempt: ((GameSession) -> Bool)? = nil,
         authority: CanonicalSoloAuthority? = nil, canonicalPayment: AttemptPayment = .tokens, isRouteCurrent: @escaping () -> Bool = { true }, onFinish: @escaping (GameRoute?) -> Void) {
        _model = State(initialValue: GameModel(route: route, store: store, clockStart: clockStart, authorizeNewAttempt: authorizeNewAttempt, authority: authority, canonicalPayment: canonicalPayment))
        self.isRouteCurrent = isRouteCurrent
        self.onFinish = onFinish
    }

    private var accent: Color { model.puzzle?.kind.color ?? model.route.kind?.color ?? .purple }

    /// What the top of the screen says for this game: its clock, which is also its pause button.
    /// Nothing before there is a board to time, or once it's solved.
    private var shoulderClock: ShoulderReadout {
        let activePuzzle = model.session?.completed == false && !model.showCompletion && !model.leagueAwaitingStart
        guard model.session != nil, model.isTimed, !model.showCompletion, !model.leagueAwaitingStart else {
            return ShoulderReadout(text: "", symbol: "", label: "", priority: 10, isActivePuzzle: activePuzzle)
        }
        let clock = ShoulderClock(game: ObjectIdentifier(model), isPaused: model.isPaused, isRunning: model.clockRunning,
                                  toggle: { [model] in model.togglePause() }, hold: { [model] in model.holdClock() })
        return ShoulderReadout(text: model.shownElapsed.clockString, symbol: "", label: clockLabel,
                               priority: 10, clock: clock, isActivePuzzle: activePuzzle)
    }

    private var competitiveAppearance: Bool {
        if case .league = model.route { return true }
        return model.clockStart.isCompetitive || model.league != nil
    }

    private var equippedBoardSkin: JourneyHonor? {
        guard !competitiveAppearance, let id = store.settings.journeyBoardSkin else { return nil }
        return store.journeyHonors.first { $0.id == id && ($0.kind == .boardSkin || $0.kind == .exclusiveSet) }
    }

    var body: some View {
        ZStack {
            if competitiveAppearance {
                StarfieldBackground(accent: accent).environment(\.sky, .cosmos)
                    .overlay(alignment: .topTrailing) {
                        if model.league?.isSingular == true {
                            Ellipse().strokeBorder(Color.indigo.opacity(0.13), lineWidth: 1)
                                .frame(width: 160, height: 64).rotationEffect(.degrees(-18))
                                .offset(x: 42, y: -20).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            } else {
                StarfieldBackground(accent: accent)
            }
            if let session = model.session {
                content(session)
            } else if model.isCanonical && model.onlineFailure {
                VStack(spacing: 14) {
                    Text("Connection interrupted. Your last confirmed progress is safe.")
                        .font(.subheadline).multilineTextAlignment(.center)
                    Button("Reconnect") { model.retryCanonical() }.buttonStyle(.bordered)
                    Button("Back") { onFinish(nil) }.buttonStyle(.bordered)
                }.padding(24)
                .accessibilityIdentifier("canonical-reconnect")
            } else if model.attemptRejected {
                VStack(spacing: 14) {
                    Text("Unable to start this puzzle. No photons were spent.")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                    Button("Back") { onFinish(nil) }.buttonStyle(.bordered)
                }.padding(24)
            } else {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text("Charting a new puzzle…")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            if model.showCompletion, let session = model.session {
                CompletionView(session: session, isNewBest: model.isNewBest, isDaily: model.daily != nil,
                               pack: model.pack, finishedPack: model.finishedPack, earnedVoyage: model.earnedVoyage, journeyHonors: model.newJourneyHonors, grandeur: model.completionGrandeur, openedTier: model.openedTier,
                               earnedStar: model.earnedStar, earnedTierReward: model.earnedTierReward,
                               earnedFullClear: model.earnedFullClear, earnedGalaxy: model.earnedGalaxy,
                               earnedStarburst: model.earnedStarburst, earnedMeteorShower: model.earnedMeteorShower,
                               chartedSystem: model.chartedSystem,
                               chartedSystemNeedsOdyssey: model.chartedSystem.map { !model.canEnterSystem($0) } ?? false,
                               achievements: model.newAchievements,
                               hasNext: model.nextRoute != nil,
                               league: model.league, leagueCounted: model.leagueSolveCounted,
                               leaguePractice: !model.isCanonical, reference: reference) {
                    let next = model.nextRoute
                    model.dismissCompletion()
                    onFinish(next)
                } onHome: {
                    model.dismissCompletion()
                    onFinish(nil)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: model.showCompletion)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .shoulderReadout(shoulderClock)
        .alert("Restart puzzle?", isPresented: $confirmRestart) {
            Button("Cancel", role: .cancel) {}
            Button(restartCost == 0 ? "Restart" : "Restart · \(restartCost) Photon\(restartCost == 1 ? "" : "s")", role: .destructive) {
                restart()
            }
            // Native alert buttons already expose their labels. A custom identifier
            // wraps the UIAlertController action in a second accessible Button on iOS 26.
        } message: {
            Text("Current progress and time will be lost.")
        }
        .task {
            let shop = purchases, progress = store
            model.canEnterSystem = { shop.policy(for: progress).access(to: $0).isPlayable }
            await model.load()
        }
        .task(id: model.puzzle?.id) {
            reference = nil
            if let weekly = model.league?.scored?.weekly { reference = weekly.reference; return }
            guard let puzzle = model.puzzle, model.isTimed, !model.clockStart.isCompetitive || model.league?.scored != nil else { return }
            let value = await Task.detached(priority: .userInitiated) { LeagueScoring.reference(for: puzzle) }.value
            guard !Task.isCancelled else { return }
            reference = value
        }
        .modifier(CheckOfferAlert(model: model))
        .onDisappear { model.stop() }
        .devTracksGame(model)
        .background { KeyboardControls(model: model) }
        .tracksLiveToday(model)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                model.pause()
                model.suspend()
            }
        }
        .fullScreenCover(isPresented: $showCanonicalAd) {
            HintAdView(message: "Mock ad · \(TokenBank.perAd) Photons", waiting: "Collect in", reward: "Collect Photons") { earned in
                let id = canonicalAdID
                canonicalAdID = nil
                showCanonicalAd = false
                guard earned, let id, let authority else { return }
                Task {
                    if await authority.perform(.mockAdFinish(id: id), in: store) {
                        Haptics.shared.play(.reward)
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showHintAd) {
            HintAdView { earned in
                showHintAd = false
                // The clock waited while the ad showed, so an ad never costs time. The hint the
                // player asked for resumes play; without it the game stays paused until Resume.
                // The ad's tokens land first, then the hint is paid from them like any other.
                if earned && validAd && model.hintsAllowed, let generation = adGeneration {
                    Task {
                        let credited = await store.creditCompletedAd(generation: generation)
                        guard credited, isRouteCurrent(), validAd, model.hintsAllowed else { return }
                        adGeneration = nil
                        model.isPaused = false
                        if model.hintAvailable && store.spendTokens(TokenBank.perHint) {
                            model.hint()
                        } else { model.pause() }
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showCheckAd) {
            HintAdView(message: "\(TokenBank.perAd) photons are on their way, and your Check uses one. The clock is paused.",
                       waiting: "Check in", reward: "Check now", plusPitch: "More photons, no ads with Logiverse Infinity",
                       plusReason: "Logiverse Infinity includes a bank of 30 photons and one refill every 20 minutes. Checks and hints cost one photon.") { earned in
                showCheckAd = false
                // As for a hint: the Check the player asked for resumes play, otherwise Resume does.
                if earned && validAd && model.checkAllowed, let generation = adGeneration {
                    Task {
                        let credited = await store.creditCompletedAd(generation: generation)
                        guard credited, isRouteCurrent(), validAd, model.checkAllowed else { return }
                        adGeneration = nil
                        if store.spendTokens(TokenBank.perCheck) {
                            model.isPaused = false
                            runCheck()
                        }
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showRetryAd) {
            HintAdView(message: "\(TokenBank.perAd) photons are on their way for your retry.", waiting: "Retry in", reward: "Retry now") { earned in
                showRetryAd = false
                if earned && validAd, let generation = adGeneration {
                    Task {
                        let credited = await store.creditCompletedAd(generation: generation)
                        guard credited, isRouteCurrent(), validAd else { return }
                        adGeneration = nil
                        restart()
                    }
                }
            }
        }
        .sheet(isPresented: $showPhotonOptions, onDismiss: {
            let destination = photonOptionDestination
            photonOptionDestination = nil
            guard isRouteCurrent() else { return }
            switch destination {
            case .ad: watchAdForShortfall()
            case .shop: showPhotonShop = true
            case nil: break
            }
        }) {
            photonOptions
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showPhotonShop) { PhotonShopView() }
        .sheet(isPresented: Binding(get: { friendAction != nil }, set: { if !$0 { friendAction = nil } })) {
            if let action = friendAction, let session = model.session, let shared = SharedPuzzle(sharing: session.puzzle) {
                ShareWithFriendSheet(action: action, puzzle: shared, board: session.entries)
            }
        }
        .onChange(of: store.friendHintedPuzzle) { _, id in
            if let id { model.noteFriendHint(puzzleID: id) }
        }
        // Friends opening over the game holds its clock.
        .onChange(of: GameCenter.shared.friendsScreens) { old, count in
            if count > old { model.holdClock() }
        }
        // A group solve can open over the game from a call.
        .onChange(of: GroupPlay.shared.isShowing) { _, showing in
            if showing { model.holdClock() }
        }
        // A clock that How to play paused stays paused until the player taps Resume.
        .sheet(isPresented: $showRules) {
            if let kind = model.puzzle?.kind ?? model.route.kind {
                RulesSheet(kind: kind, timed: model.isTimed, onClose: { showRules = false })
                    .presentationDetents([.medium, .large])
            }
        }
        // The first time a player meets a puzzle type, its rules open by themselves.
        .onChange(of: model.rulesDue, initial: true) { _, due in
            guard due else { return }
            model.rulesDue = false
            openRules()
        }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut, value: toast)
    }

    @ViewBuilder
    private func content(_ session: GameSession) -> some View {
        let puzzle = session.puzzle
        VStack(spacing: 16) {
            header(session)
            if let total = puzzle.magicConstant {
                Text("Sum = \(total)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(puzzle.kind.color)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("magic-total")
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                let height = geometry.size.height
                let wide = AdaptiveDisplayLayout.usesSideBySide(width: Double(width), height: Double(height),
                                                                accessibility: typeSize.isAccessibilitySize)
                let columns = AdaptiveDisplayLayout.numberColumns(symbols: session.puzzle.symbols.count,
                                                                  wide: wide, height: Double(height))
                if typeSize.isAccessibilitySize || (!wide && (height < 300 || (session.puzzle.symbols.count > 9 && height < 360))) {
                    // Large text and exceptionally small windows must not make a
                    // board or a tool inaccessible. Ordinary play needs no scroll.
                    ScrollView {
                        VStack(spacing: 16) {
                            playableBoard(session)
                                .frame(maxWidth: 640)
                                .frame(height: min(width, 640))
                            bottomTools(session, columns: columns)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                } else {
                    PlayPanels(wide: wide, tablet: UIDevice.current.userInterfaceIdiom == .pad) {
                        playableBoard(session)
                        if wide {
                            ViewThatFits(in: .vertical) {
                                bottomTools(session, columns: columns).fixedSize(horizontal: false, vertical: true)
                                ScrollView {
                                    bottomTools(session, columns: columns)
                                }
                                .scrollBounceBehavior(.basedOnSize)
                            }
                        } else {
                            bottomTools(session, columns: columns)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .animation(.easeInOut(duration: 0.25), value: model.hintText)
        .onChange(of: model.hintText) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
    }

    /// The board and its lock/pause/competitive overlays keep one identity in
    /// the adaptive layout. All actions still go through the existing model.
    private func playableBoard(_ session: GameSession) -> some View {
        let puzzle = session.puzzle
        return ZStack {
            // A locked board (behind Start, paused or counting down) is hidden from VoiceOver
            // too, so it can't be read while no clock runs.
            board(session)
                .overlay {
                    if let skin = equippedBoardSkin {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color(hue: skin.cosmeticHue, saturation: 0.72, brightness: 0.94).opacity(0.85), lineWidth: 2)
                            .padding(-4)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .blur(radius: model.isLocked ? 18 : 0)
                .allowsHitTesting(!model.isLocked)
                .accessibilityHidden(model.isLocked)
            if model.weeklyAttemptExpired {
                VStack(spacing: 8) {
                    Label("League week ended", systemImage: "clock.badge.xmark").font(.headline)
                    Text("This attempt can no longer count.").font(.caption)
                    Button("Back to League") { onFinish(nil) }.buttonStyle(.borderedProminent)
                }.padding(16).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                 .accessibilityIdentifier("league-week-expired")
            } else if model.isCanonical && model.onlinePending {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Saving…").font(.caption.weight(.semibold))
                }
                .padding(12).background(.ultraThinMaterial, in: Capsule())
                .accessibilityIdentifier("canonical-pending")
            } else if model.isCanonical && (model.onlineFailure || model.onlineLocked) {
                Button("Reconnect") { model.retryCanonical() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("canonical-reconnect")
            } else if model.leagueAwaitingStart {
                leagueStartCard(color: puzzle.kind.color)
            } else if let left = model.countdown, !model.isPaused {
                countdownBadge(left, color: puzzle.kind.color)
            } else if model.isPaused {
                Button {
                    model.togglePause()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .font(.title3.bold())
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                        .background(puzzle.kind.color, in: Capsule())
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    private func bottomTools(_ session: GameSession, columns: Int) -> some View {
        VStack(spacing: 12) {
            if model.isCanonical && model.mazeStrokeTimedOut {
                Text("Stroke not saved. Draw in shorter strokes to keep your online clock synced.")
                    .font(.caption).multilineTextAlignment(.center)
                    .accessibilityIdentifier("maze-stroke-timeout")
            } else if model.isCanonical && model.onlineActionRejected {
                Text("Action not completed. Check your available Photons or try another move.")
                    .font(.caption).multilineTextAlignment(.center)
                    .accessibilityIdentifier("canonical-action-rejected")
            }
            if let text = model.hintText, !session.completed {
                hintBanner(text, color: session.puzzle.kind.color)
                    .transition(.opacity)
            }
            controls(session, columns: columns)
                .disabled(model.isLocked || session.completed)
        }
        .frame(maxWidth: 560)
    }

    /// Choosing a friend holds the clock, as How to play does.
    private func openFriends(_ action: ShareWithFriendSheet.Action) {
        model.holdClock()
        friendAction = action
    }

    private var hintNeedsAd: Bool { (!model.isCanonical || authority?.mayMockCommerce == true) && purchases.policy(for: store).hintNeedsAd }
    private var validAd: Bool {
        !model.isCanonical && purchases.hasLoaded && hintNeedsAd && adGeneration == store.saveGeneration && adPuzzle == model.puzzle?.id &&
            model.session?.completed == false
    }
    private func markAd() {
        adGeneration = store.saveGeneration
        adPuzzle = model.puzzle?.id
        model.pause()
    }
    private enum PhotonAction { case hint, check, retry }
    private enum PhotonOptionDestination { case ad, shop }

    private var shortfallCost: Int {
        switch pendingPhotonAction {
        case .hint: TokenBank.perHint
        case .check: TokenBank.perCheck
        case .retry:
            if let session = model.session {
                purchases.policy(for: store).attemptCost(session.puzzle.difficulty, retry: true)
            } else { 1 }
        case nil: 1
        }
    }

    private var photonOptions: some View {
        let bank = store.tokensNow
        let refill = min(bank.reserve, max(0, bank.capacity - bank.stored))
        return ScrollView {
            VStack(spacing: 16) {
                Text("More Photons needed").font(.headline)
                if bank.reserve > 0 && bank.total >= shortfallCost {
                    Text("Refill your Core from Vault instead of watching an ad. Resume when ready.")
                } else {
                    Text("Core: \(bank.stored). Vault: \(bank.reserve). One Photon returns every \(purchases.hasPlus ? "20 minutes" : "hour").")
                }
                if refill > 0 {
                    Button("Refill \(refill) from Vault") {
                        if let authority {
                            Task {
                                if await authority.perform(.refillVault, in: store) {
                                    Haptics.shared.play(.confirm)
                                    showPhotonOptions = false
                                }
                            }
                        } else {
                            if store.refillFromReserve() { Haptics.shared.play(.confirm) }
                            showPhotonOptions = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(authority.map { !$0.mayMutate } ?? false)
                    .accessibilityIdentifier("game-photon-refill")
                }
                if purchases.hasLoaded, store.walletReady, hintNeedsAd, bank.canOfferAd(for: shortfallCost, at: store.now()) {
                    Button("Watch ad for \(TokenBank.perAd) Photons") {
                        photonOptionDestination = .ad
                        showPhotonOptions = false
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("game-photon-watch")
                }
                if purchases.sellsPhotons {
                    Button("Get Photons") {
                        photonOptionDestination = .shop
                        showPhotonOptions = false
                    }
                    .buttonStyle(.bordered)
                    .disabled(authority.map { !$0.mayMutate } ?? false)
                    .accessibilityIdentifier("game-photon-shop")
                }
                Button("Wait", role: .cancel) { showPhotonOptions = false }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("game-photon-wait")
            }
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func shortOfTokens(_ action: PhotonAction) {
        photonOptionDestination = nil
        pendingPhotonAction = action
        if model.isCanonical, model.clockRunning, !model.isPaused {
            model.togglePause()
        } else { model.pause() }
        showPhotonOptions = true
    }

    private func watchAdForShortfall() {
        guard isRouteCurrent(), purchases.hasLoaded, store.walletReady, hintNeedsAd,
              store.tokensNow.canOfferAd(for: shortfallCost, at: store.now()) else { return }
        if let authority {
            let id = UUID()
            Task {
                guard await authority.perform(.mockAdStart(id: id, cost: shortfallCost), in: store) else { return }
                canonicalAdID = id
                showCanonicalAd = true
            }
            return
        }
        markAd()
        switch pendingPhotonAction {
        case .hint: showHintAd = true
        case .check: showCheckAd = true
        case .retry: showRetryAd = true
        case nil: break
        }
    }
    private var restartCost: Int {
        guard let difficulty = model.session?.puzzle.difficulty else { return 0 }
        return purchases.policy(for: store).attemptCost(difficulty, retry: true)
    }

    private func restart() {
        if model.isCanonical {
            if store.tokensNow.stored < restartCost { shortOfTokens(.retry) }
            else { model.restartCanonical() }
            return
        }
        guard purchases.hasLoaded, store.walletReady, model.canRestart, let session = model.session, !session.completed else { return }
        store.setTokenPlan(purchases.hasPlus ? .infinity : .standard)
        let cost = purchases.policy(for: store).attemptCost(session.puzzle.difficulty, retry: true)
        if store.spendTokens(cost) { model.restart(preservePaid: cost > 0); return }
        shortOfTokens(.retry)
    }

    /// Hints are unlimited for everyone. A free player's new hint costs a token from the hourly
    /// bank; with none left, a short ad brings five more first. Opening the same hint further
    /// (from where to look to the rule) needs no second token.
    private func requestHint() {
        if model.isCanonical {
            guard model.hintsAllowed, model.hintAvailable || model.hintCanOpenFurther else { return }
            if model.canonicalHintAlreadyPaid || model.hintCanOpenFurther { model.hint() }
            else if store.tokensNow.stored < TokenBank.perHint { shortOfTokens(.hint) }
            else { model.hint() }
            return
        }
        guard !model.hintCanOpenFurther else {
            model.hint()
            return
        }
        guard purchases.hasLoaded, store.walletReady, model.hintAvailable else { return }
        store.setTokenPlan(purchases.hasPlus ? .infinity : .standard)
        if store.spendTokens(TokenBank.perHint) {
            model.hint()
            return
        }
        shortOfTokens(.hint)
    }

    /// What the hint on show says. It points the way and never gives the answer.
    private func hintBanner(_ text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lightbulb.fill")
                .foregroundStyle(Theme.hint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("hint-text")
                if model.hintCanOpenFurther {
                    Text("Tap Hint again for the rule that applies.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
            Button {
                model.dismissHint()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(6)
            }
            .accessibilityLabel("Close hint")
            .accessibilityIdentifier("hint-close")
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hint.opacity(0.5)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hint-banner")
    }

    private func header(_ session: GameSession) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title(session))
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if model.league?.isSingular == true {
                    Text("Singular").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                } else { DifficultyBadge(difficulty: session.puzzle.difficulty, color: session.puzzle.kind.color) }
                if let attempt = model.league {
                    // Said on the board itself, so nobody wonders where Hint and Check went.
                    let prefix = model.isCanonical ? "League" : "League practice"
                    let text = attempt.scored == nil ? "\(prefix) try \(attempt.number) · no Hint or Check" : "\(prefix) puzzle \(attempt.number)"
                    Label(text, systemImage: "flag.checkered")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(text)
                        .accessibilityIdentifier("league-game-label")
                }
                if let reference, model.league?.scored != nil || (model.league == nil && !model.clockStart.isCompetitive) {
                    Text("Reference \(reference.seconds.clockString)" + (model.league?.scored?.weekly.map { " · \($0.slot.tier.benchmark) pts" } ?? ""))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("game-reference-time")
                }
            }
            Spacer(minLength: 8)
            if session.hintsUsed > 0 {
                Label("\(session.hintsUsed)", systemImage: "lightbulb.fill")
                    .font(.subheadline)
                    .foregroundStyle(.yellow.opacity(0.8))
                    .accessibilityLabel("\(session.hintsUsed) hints used")
            }
            if !shoulderHUD && model.league == nil && !model.clockStart.isCompetitive {
                Button {
                    model.holdClock()
                    showPhotonShop = true
                } label: {
                    TokenStatus(compact: true, showsRefill: true)
                        .hudCapsule()
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            }
            HeaderTool(symbol: "questionmark") { openRules() }
                .accessibilityLabel("How to play")
                .accessibilityIdentifier("game-rules")
            if model.canRestart {
                HeaderTool(symbol: "arrow.counterclockwise") { confirmRestart = true }
                    .accessibilityLabel("Restart puzzle")
                    .accessibilityIdentifier("game-tool-restart")
                    .disabled(session.completed || (!model.isCanonical && !purchases.hasLoaded) || !store.walletReady || model.onlinePending || model.onlineLocked || model.onlineFailure)
            }
        }
        .padding(.horizontal, 8)
    }

    /// A league try's board stays hidden until the player taps Start: the clock never starts by
    /// itself, and opening the board spends no try. Starting plays `countdownGo`, the starting gun.
    private func leagueStartCard(color: Color) -> some View {
        VStack(spacing: 12) {
            if model.leagueStartFailed {
                Text("This try is no longer available. Go back to see today's league puzzle.")
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("league-start-failed")
            } else {
                Text(leagueStartText)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    model.startLeagueTry()
                } label: {
                    Label("Start", systemImage: "flag.checkered")
                        .font(.title3.bold())
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                        .background(color, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("league-start")
                .disabled(model.league?.scored != nil && reference == nil)
            }
        }
        .padding(20)
        .frame(maxWidth: 320)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var leagueStartText: String {
        let base = "Start begins a continuous timer, even if you pause or leave."
        guard let attempt = model.league, let open = store.league.openAttempt(today: store.currentLeagueDay),
              open != attempt else { return base }
        return base + " Starting gives up try \(open.number)."
    }

    private var clockLabel: String {
        if model.isPaused { return "Resume, \(model.shownElapsed.clockString)" }
        if model.leagueAwaitingStart { return "The clock starts when you tap Start" }
        if model.countdown != nil { return "Pause, the clock starts after the countdown" }
        if !model.clockRunning { return "Pause, the clock starts with your first move" }
        return "Pause, \(model.shownElapsed.clockString)"
    }

    /// The pre-round countdown over the hidden board (multiplayer).
    private func countdownBadge(_ left: Int, color: Color) -> some View {
        VStack(spacing: 4) {
            Text("Get ready")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.8))
            Text("\(left)")
                .font(.system(size: 96, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: left)
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Starting in \(left)")
        .accessibilityIdentifier("countdown")
    }

    private func title(_ session: GameSession) -> String {
        if model.daily != nil { return "Daily \(session.puzzle.kind.displayName)" }
        if let pack = model.pack, let level = model.packLevel {
            return "\(pack.name) · \(level.index + 1)/\(pack.levels.count)"
        }
        return session.puzzle.kind.displayName
    }

    private func board(_ session: GameSession) -> some View {
        PuzzleBoard(session: session, selected: model.selected,
                    conflicts: store.settings.highlightConflicts ? model.conflicts : [], hintCells: model.hintCells,
                    highlightPeers: store.settings.highlightPeers, showRuleColors: store.settings.highlightConflicts,
                    onTap: { model.tap($0) }, onPaint: { model.paint($0, isFirst: $1) }, onPaintEnd: { model.endPaint() }, mazeGestureVersion: model.mazeGestureVersion,
                    mazeLocked: model.isLocked || !isRouteCurrent(),
                    onMazeBegin: { isRouteCurrent() ? model.beginMazeGesture() : nil },
                    onMazeCancel: { model.cancelMazeGesture($0) },
                    onMaze: { action, duration, token in
                        guard isRouteCurrent() else { model.cancelMazeGesture(token); return }
                        model.mazeAction(action, gestureElapsed: duration, gesture: token)
                    })
    }

    @ViewBuilder
    private func controls(_ session: GameSession, columns: Int) -> some View {
        let kind = session.puzzle.kind
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                ToolButton(title: "Undo", symbol: "arrow.uturn.backward", tint: kind.color,
                           costSeconds: session.nextUndoPenaltySeconds) { model.undo() }
                    .disabled(!session.canUndo)
                if kind.usesNumberPad {
                    ToolButton(title: "Erase", symbol: "eraser", tint: kind.color,
                               costSeconds: model.erasePenaltySeconds) { model.erase() }
                    ToolButton(title: "Notes", symbol: model.noteMode ? "pencil.circle.fill" : "pencil.circle",
                               tint: kind.color, isOn: model.noteMode) { model.toggleNoteMode() }
                }
            }
            switch kind {
            case .sudoku, .futoshiki, .latinSquare, .magicSquare, .knightsTour, .skyscrapers, .kropki, .jigsawSudoku, .sumCages, .cageMath:
                NumberPad(session: session, tint: kind.color, noteMode: model.noteMode, preferredColumns: columns) { model.enter($0) }
            case .takuzu:
                HStack(spacing: 18) {
                    Label("Sun", systemImage: "sun.max.fill").foregroundStyle(TakuzuBoard.sunColor)
                    Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.4))
                    Label("Moon", systemImage: "moon.fill").foregroundStyle(TakuzuBoard.moonColor)
                    Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.4))
                    Text("Empty").foregroundStyle(.white.opacity(0.6))
                }
                .font(.subheadline.weight(.medium))
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Tap a cell to cycle between sun, moon and empty")
            case .queens:
                HStack(spacing: 18) {
                    Label("Queen", systemImage: "crown.fill").foregroundStyle(QueensBoard.queenColor)
                    Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.4))
                    Label("Cross", systemImage: "xmark").foregroundStyle(.white.opacity(0.6))
                    Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.4))
                    Text("Empty").foregroundStyle(.white.opacity(0.6))
                }
                .font(.subheadline.weight(.medium))
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Tap a square to cycle between queen, cross and empty")
            case .lightUp:
                HStack(spacing: 18) {
                    Label("Bulb", systemImage: "lightbulb.fill").foregroundStyle(LightUpBoard.bulbColor)
                    Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.4))
                    Label("Cross", systemImage: "xmark").foregroundStyle(.white.opacity(0.6))
                    Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.4))
                    Text("Empty").foregroundStyle(.white.opacity(0.6))
                }
                .font(.subheadline.weight(.medium))
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Tap a white cell to cycle between bulb, cross and empty")
            case .loneNumbers:
                HStack(spacing: 18) {
                    Label("Shade", systemImage: "square.fill").foregroundStyle(.white.opacity(0.8))
                    Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.4))
                    Label("Keep", systemImage: "circle").foregroundStyle(kind.color)
                    Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.4))
                    Text("Empty").foregroundStyle(.white.opacity(0.6))
                }
                .font(.subheadline.weight(.medium))
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Tap a cell to cycle between shaded, kept and open")
            case .nonogram:
                Picker("Paint mode", selection: Binding(get: { model.paintMode }, set: { model.setPaintMode($0) })) {
                    Label("Fill", systemImage: "square.fill").tag(PaintMode.fill)
                    Label("Cross", systemImage: "xmark").tag(PaintMode.cross)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 24)
                Text("Drag across cells to paint several at once.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            case .maze:
                Text("Swipe to draw. Tap a drawn edge to remove it." + (session.nextMazeRemovalPenaltySeconds > 0 ? " +\(session.nextMazeRemovalPenaltySeconds)s per edge" : ""))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 12)
            case .mapColouring:
                ColourTray(colours: session.puzzle.symbols, selected: model.brush) { model.choosePiece($0) }
                Text("Choose a colour, then tap a region to paint it.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            case .shapeFit:
                PieceTray(pieces: session.puzzle.shapePieces, selected: model.brush,
                          placed: session.completedGroups) { model.choosePiece($0) }
            case .pegSolitaire, .sowing, .storehouseSowing, .towerOfHanoi, .waterJugs, .slidingTiles:
                moveStatus(session)
            }
        }
    }

    private func moveNoun(_ kind: PuzzleKind) -> String {
        switch kind {
        case .towerOfHanoi, .slidingTiles: "Moves"
        case .waterJugs: "Pours"
        default: "Sowings"
        }
    }

    /// What's left to do in a move puzzle, and a nudge when no move is possible.
    private func moveStatus(_ session: GameSession) -> some View {
        let stuck = session.isStuck
        let advice: String
        switch session.puzzle.kind {
        case .pegSolitaire:
            advice = stuck ? "No jumps left. Undo, or tap Check to step back."
                : "Tap a peg, then the hole to jump into. End with one peg in the ringed hole."
        case .slidingTiles:
            advice = stuck ? "No moves left. Undo, or tap Check to step back." : "Slide tiles into order, leaving the blank last."
        case .towerOfHanoi:
            advice = stuck ? "No moves left. Undo, or tap Check to step back."
                : "Tap a peg to pick up its top disc, then the peg to put it on."
        case .waterJugs:
            advice = stuck ? "No pours left. Undo, or tap Check to step back."
                : "Tap a jug, then the jug to pour it into."
        case .storehouseSowing:
            advice = stuck ? "No sowings left. Undo, or tap Check to step back."
                : "Tap a pit on your row to sow. Land in an empty pit of your row to capture across."
        default:
            advice = stuck ? "No sowings left. Undo, or tap Check to step back."
                : "Tap a pit to sow its seeds clockwise."
        }
        return VStack(spacing: 6) {
            if let limit = session.puzzle.moveLimit {
                Text("\(moveNoun(session.puzzle.kind)): \(session.movesMade) of \(limit)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(session.movesMade >= limit && !session.completed ? Theme.conflict : session.puzzle.kind.color)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("sowing-moves")
            }
            Text(advice)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(stuck ? Theme.conflict : .white.opacity(0.6))
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    /// Check costs a free player one token from the hourly bank, like a hint; with none left, a
    /// short ad brings five more first. Plus players check freely. On an unchanged board the
    /// last result shows again for free.
    private func check() {
        if model.isCanonical {
            guard model.checkAllowed else { return }
            if store.tokensNow.stored < TokenBank.perCheck { shortOfTokens(.check) }
            else { model.check() }
            return
        }
        guard purchases.hasLoaded, store.walletReady, model.checkAllowed, model.session?.completed == false, !model.isLocked else { return }
        if model.reshowCheck() {
            if model.checkOffer == nil { toastClean() }
            return
        }
        store.setTokenPlan(purchases.hasPlus ? .infinity : .standard)
        if store.spendTokens(TokenBank.perCheck) { return runCheck() }
        shortOfTokens(.check)
    }

    /// A Check that finds something asks before changing anything (`CheckOfferAlert`).
    private func runCheck() {
        if model.check() == nil { toastClean() }
    }

    private func toastClean() {
        toast = model.puzzle?.kind.isMoveBased == true ? "This can still be finished ✨" : "No mistakes so far ✨"
        Task {
            try? await Task.sleep(for: .seconds(2))
            toast = nil
        }
    }

    /// Opens How to play. Reading the rules isn't playing: a running clock (or countdown) pauses,
    /// and stays paused until the player taps Resume. A league try's real-time clock keeps
    /// running once started, and before Start there's no clock to stop. Opening them plays no
    /// haptic.
    private func openRules() {
        model.holdClock()
        showRules = true
    }

    /// The top bar holds the paid help, Check and Hint; How to play and Restart sit beside the
    /// title. The bottom keeps Undo, Erase and Notes, beside the board. The clock is its own
    /// pause button: beside the cutout where there is room (`ShoulderHUD`), else in this bar.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if !shoulderHUD && model.session != nil && model.isTimed {
            ToolbarItem(placement: .principal) {
                Button { model.togglePause() } label: {
                    ClockPill(time: model.shownElapsed.clockString, isPaused: model.isPaused,
                              isRunning: model.clockRunning)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .disabled(model.leagueAwaitingStart)
                .accessibilityLabel(clockLabel)
                .accessibilityIdentifier("game-clock")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            // Help from a friend sits with the other helps, at the top. Never in competition.
            if let session = model.session, model.hintsAllowed, !session.completed, !model.isCanonical,
               // A daily sent on could be practised before it is played for a leaderboard.
               model.daily == nil, GameCenter.shared.isSignedIn, SharedPuzzle.levels.contains(session.puzzle.difficulty) {
                Menu {
                    // A move puzzle's position doesn't travel, so there is nothing to ask about.
                    if !session.puzzle.kind.isMoveBased {
                        Button("Ask a friend for a hint") { openFriends(.ask) }
                    }
                    Button("Send this puzzle to a friend") { openFriends(.send) }
                    Button("Solve together with SharePlay") {
                        model.holdClock()
                        if let shared = SharedPuzzle(sharing: session.puzzle) { GroupPlay.shared.start(shared) }
                    }
                } label: {
                    Image(systemName: "person.2")
                }
                .accessibilityLabel("Friends")
                .accessibilityIdentifier("game-tool-friends")
            }
            if let session = model.session {
                let kind = session.puzzle.kind
                let idle = model.isLocked || session.completed || (!model.isCanonical && !purchases.hasLoaded)
                // Competitive rounds and league games offer neither Check nor Hint, so nobody gets
                // help the others don't.
                if model.checkAllowed && model.clockStart.allowsHints {
                    TopBarTool(title: "Check", symbol: "checkmark.circle", tint: kind.color,
                               badge: hintNeedsAd && store.tokensNow.canOfferAd(for: TokenBank.perCheck, at: store.now()) ? "Ad" : "1") { check() }
                        .disabled(idle)
                }
                if model.hintsAllowed {
                    TopBarTool(title: "Hint", symbol: model.shownHint == nil ? "lightbulb" : "lightbulb.fill",
                               tint: kind.color, isOn: model.shownHint != nil,
                               badge: (model.hintCanOpenFurther || model.hintFullyOpen) ? nil : (hintNeedsAd && store.tokensNow.canOfferAd(for: TokenBank.perHint, at: store.now()) ? "Ad" : "1")) { requestHint() }
                        .disabled(idle)
                }
            }

        }
    }
}

/// A round button beside the puzzle's title, drawn small with a full-size tap target.
struct HeaderTool: View {
    let symbol: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.4))
                .frame(width: 34, height: 34)
                .background(Theme.panel, in: Circle())
                .overlay(Circle().strokeBorder(Theme.panelStroke))
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

struct ToolButton: View {
    let title: String
    let symbol: String
    var tint: Color
    var isOn = false
    var costSeconds = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                Text(costSeconds > 0 ? "\(title) +\(costSeconds)s" : title)
                    .font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isOn ? tint.opacity(0.35) : Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isOn ? tint : Theme.panelStroke))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(costSeconds > 0 ? "\(title), adds \(costSeconds) \(costSeconds == 1 ? "second" : "seconds")" : title)
        .accessibilityIdentifier("game-tool-\(title.lowercased())")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What Check found, and the choice to take it out or leave the board as it is.
private struct CheckOfferAlert: ViewModifier {
    let model: GameModel

    private var moves: Bool { model.puzzle?.kind.isMoveBased == true }

    private var title: String {
        guard let found = model.checkOffer else { return "" }
        if moves { return "This can't be finished from here" }
        if model.puzzle?.kind == .maze { return "\(found.count) wrong edge\(found.count == 1 ? "" : "s")" }
        return "\(found.count) mistake\(found.count == 1 ? "" : "s")"
    }

    private func message(_ found: CheckFinding) -> String {
        let cost = found.seconds == 0 ? "adds no time" : "adds \(found.seconds) second\(found.seconds == 1 ? "" : "s")"
        if model.puzzle?.kind == .maze { return "Removing \(found.count == 1 ? "this edge" : "these edges") \(cost)." }
        if !model.isTimed { return moves ? "Stepping back \(found.count) move\(found.count == 1 ? "" : "s") is free here." : "Undoing \(found.count == 1 ? "it" : "them") is free here." }
        if moves { return "Stepping back \(found.count) move\(found.count == 1 ? "" : "s") \(cost)." }
        return "Undoing \(found.count == 1 ? "it" : "them") \(cost)."
    }

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(get: { model.checkOffer != nil }, set: { if !$0 { model.keepMistakes() } }),
                      presenting: model.checkOffer) { _ in
            Button(moves ? "Step back" : model.puzzle?.kind == .maze ? "Remove" : "Undo") { model.takeBackMistakes() }
            Button("Leave it", role: .cancel) { model.keepMistakes() }
        } message: { found in
            Text(message(found))
        }
    }
}

/// A tool in the game's top bar: an icon, tinted when on, with an optional small badge such as
/// "Ad". Uses the same identifiers as the bottom tools did, so tests and VoiceOver find it by name.
struct TopBarTool: View {
    let title: String
    let symbol: String
    var tint: Color
    var isOn = false
    var badge: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Text(badge)
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 3)
                            .background(Theme.hint.opacity(0.9), in: Capsule())
                            .foregroundStyle(.black)
                            .offset(x: 9, y: -6)
                            .accessibilityHidden(true)
                    }
                }
        }
        // Tinted with the puzzle's colour when on; otherwise the bar's own tint, which dims when disabled.
        .tint(isOn ? tint : nil)
        .accessibilityLabel(badge == "Ad" ? "\(title), after a short ad" : (badge == "1" ? "\(title), one photon" : title))
        .accessibilityIdentifier("game-tool-\(title.lowercased())")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct RulesSheet: View {
    let kind: PuzzleKind
    var timed = true
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        PlanetBadge(kind: kind, size: 40)
                        Text("How to play \(kind.displayName)").font(.title3.bold())
                    }
                    ForEach(Array(kind.rules.enumerated()), id: \.offset) { index, rule in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(index + 1)")
                                .font(.caption.bold())
                                .frame(width: 22, height: 22)
                                .background(kind.color.opacity(0.4), in: Circle())
                            Text(rule)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if timed {
                        Text(kind == .maze ? "The first removed edge is free. Every further edge removed, including grouped Undo, adds 1 second, then 2, and so on (more in higher leagues)." : "Undoing, erasing or overwriting your latest move is free. Going further back adds time: 1 second, then 2, and so on through the puzzle (more in higher leagues).")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let credit = kind.credit {
                        Text(credit)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Closing the rules is navigation: no haptic.
            Button(action: onClose) {
                Text("Got it")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(kind.color, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("rules-got-it")
        }
        .padding(24)
    }
}
