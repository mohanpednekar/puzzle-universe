import PuzzleCore
import SwiftUI

/// The Expedition tab: the puzzle planets as one cosmos to cross. Five star systems sit on a map that
/// pans and pinches; the ship travels to any planet in a charted system, and each planet has a
/// short run of landing sites (seeded puzzles that open in order). Landing on enough sites in
/// a system charts the jump to the next. The route rules live in `Expedition` (PuzzleCore).
/// The first system is free and the rest are in Logiverse Eternity (`AccessPolicy.access(to:)`):
/// they stay on the map, and choosing one of their planets offers the Eternity page.
///
/// Haptics: panning, zooming, choosing a planet, travelling to it and opening the Eternity page
/// are navigation and play nothing. Buying Eternity is a `reward` (in `Purchases.buy`). Landing on a
/// site starts a game (`confirm`, through `playGame`), and a solve that charts a system the player
/// can enter is an `unlock` (in `GameModel.commit`).
struct ExpeditionView: View {
    @Environment(CanonicalSoloAuthority.self) private var authority: CanonicalSoloAuthority?
    @Environment(ProgressStore.self) private var store
    @Environment(FlightDeck.self) private var deck
    @Environment(\.shoulderHUD) private var shoulderHUD
    @Environment(\.adaptiveNavigation) private var navigation
    @State private var viewportWidth: CGFloat = 0
    @State private var focusRequest = 0
    @Environment(Purchases.self) private var purchases
    @Environment(\.playGame) private var play
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: PuzzleKind?
    @State private var chosenCosmos: ExpeditionCosmos.ID?
    @State private var showOdyssey = false
    @State private var showJourneyAtlas = false
    @State private var zoom: CGFloat = 0.85
    @GestureState private var pinch: CGFloat = 1

    private static let zoomRange: ClosedRange<CGFloat> = 0.5...1.6

    private var cosmos: ExpeditionCosmos {
        if let chosenCosmos, store.expeditionCosmosIDs.contains(chosenCosmos) {
            return .init(id: chosenCosmos)
        }
        return store.expeditionCosmos
    }

    private var scale: CGFloat { Self.clamp(zoom * pinch) }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, zoomRange.lowerBound), zoomRange.upperBound)
    }

    var body: some View {
        let policy = purchases.policy(for: store)
        let location = store.expeditionLocation(policy: policy, in: cosmos)
        let next = cosmos.suggestedPlanet(solved: { store.solvedLevels(in: $0) }, canEnter: { policy.access(to: $0).isPlayable })
        let suggested: PuzzleKind? = store.solvedLevels(in: cosmos.packID(for: next)).count < cosmos.siteDifficulties(for: next).count ? next : nil
        GeometryReader { geometry in
            // Create the scroll container with its real two-axis starting offset.
            // A ScrollViewReader request after layout can be silently ignored for
            // a positioned marker in a ZStack. The camera uses its map coordinates
            // directly instead of asking accessibility to scroll a hidden button.
            if geometry.size.width > 0, geometry.size.height > 0 {
                let destination = cosmos.position(of: selected ?? suggested ?? location)
                let anchor = UnitPoint(
                    x: CGFloat(ExpeditionMapCamera.anchor(point: destination.x, extent: Expedition.mapWidth,
                                                        viewport: Double(geometry.size.width), scale: Double(scale), padding: 24)),
                    y: CGFloat(ExpeditionMapCamera.anchor(point: destination.y, extent: Expedition.mapHeight,
                                                        viewport: Double(geometry.size.height), scale: Double(scale), padding: 24)))
                ScrollView([.horizontal, .vertical]) {
                    CosmosMap(cosmos: cosmos, scale: scale, ship: location, selected: selected, suggested: suggested,
                              chartedSystems: store.expeditionOpenSystems(in: cosmos),
                              gates: cosmos.systems.map { gate($0, policy: policy) },
                              progress: { store.solvedLevels(in: cosmos.packID(for: $0)).count }) { kind in
                        choose(kind)
                    }
                    .padding(24)
                }
                .scrollIndicators(.hidden)
                .mapInitialAnchor(anchor)
                .id(focusRequest)
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in zoom = Self.clamp(zoom * value.magnification) }
                )
            }
        }
        .onChange(of: cosmos.id) { _, _ in
            selected = nil
            zoom = 0.85
            focusRequest += 1
        }
        .onAppear {
            selected = nil
            focusRequest += 1
        }
        .background { CosmosBackdropColor() }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .trailing, spacing: 0) {
            if navigation.isSide, let selected {
                let panes = AdaptiveDisplayLayout.paneWidths(width: Double(viewportWidth > 0 ? viewportWidth : 700),
                                                             rail: Double(navigation.railWidth),
                                                             railOnLeading: navigation == .leading)
                // Keep the map interactive. Long planet details scroll in
                // their own area rather than hiding the map or other controls.
                ScrollView {
                    panel(for: selected)
                        .padding(.vertical, 16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: max(240, CGFloat(panes.trailing)))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !navigation.isSide, let selected {
                panel(for: selected)
                    // The native bar already reserves the safe area below.
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .clearsTabBar()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
        .shoulderReadout(ShoulderReadout(text: "\(store.expeditionSitesSolved(in: cosmos))/\(cosmos.totalSites)", symbol: "location",
                                         label: "\(store.expeditionSitesSolved(in: cosmos)) of \(cosmos.totalSites) sites explored",
                                         identifier: "expedition-progress"))
        .animation(reduceMotion ? nil : .snappy, value: selected)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showJourneyAtlas) {
            JourneyAtlasView(history: store.expeditionHistory, selected: cosmos.id,
                             solved: { store.solvedLevels(in: $0) }) { id in
                chosenCosmos = id == store.expeditionCosmos.id ? nil : id
                selected = nil
                showJourneyAtlas = false
            }
        }
        .sheet(isPresented: $showOdyssey) {
            OdysseyView()
                .presentationDragIndicator(.visible)
                .presentationBackground(.ultraThinMaterial)
        }
    }

    /// What stands between the player and a system. Odyssey comes first: without it, charting the
    /// route isn't enough.
    private func gate(_ system: Expedition.StarSystem, policy: AccessPolicy) -> SystemGate {
        guard policy.access(to: system).isPlayable else { return .needsOdyssey }
        guard let first = system.kinds.first, store.isExpeditionOpen(first, in: cosmos) else { return .uncharted }
        return .open
    }

    private func gate(_ kind: PuzzleKind, policy: AccessPolicy) -> SystemGate {
        cosmos.system(of: kind).map { gate($0, policy: policy) } ?? .uncharted
    }

    // MARK: Pieces

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(store.journeyChapter.title)
                        .font(.system(.title, design: .rounded, weight: .heavy))
                        .accessibilityAddTraits(.isHeader)
                    if !shoulderHUD {
                        Text("\(store.expeditionSitesSolved(in: cosmos)) of \(cosmos.totalSites) sites explored")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .accessibilityIdentifier("expedition-progress")
                    }
                }
                Spacer(minLength: 0)
                if store.expeditionCosmosIDs.count > 1 {
                    Button { showJourneyAtlas = true } label: {
                        Image(systemName: "sparkles")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Journey atlas")
                    .accessibilityIdentifier("expedition-cosmos-history")
                }
                // Zooming is navigation: no haptic.
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 0) {
                        zoomButton("minus.magnifyingglass", label: "Zoom out", by: 1 / 1.25)
                        zoomButton("plus.magnifyingglass", label: "Zoom in", by: 1.25)
                    }
                    .background(Theme.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.panelStroke))
                    if !shoulderHUD { TokenStatus() }
                }
            }
            if cosmos.id != .curated {
                Text(cosmosName(cosmos.id))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.hint)
                    .accessibilityIdentifier("expedition-cosmos-name")
            }
            if cosmos.isComplete(solved: { store.solvedLevels(in: $0) }),
               let anomaly = JourneyAnomaly.pack(for: cosmos.id)?.levels.first {
                Button { play(.expedition(anomaly.ref)) } label: {
                    HStack {
                        Label("Anomaly", systemImage: "sparkle.magnifyingglass")
                        Spacer()
                        if store.solvedLevels(in: anomaly.ref.packID).contains(anomaly.ref.index) {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(.mint)
                        } else {
                            Text(anomaly.difficulty.displayName).font(.caption)
                            Image(systemName: "chevron.right")
                        }
                    }
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(Theme.panel, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("journey-anomaly")
                .disabled(authority.map { !$0.mayMutate } ?? false)
            }
            if cosmos.id == store.expeditionCosmos.id, store.expeditionSitesSolved(in: cosmos) == cosmos.totalSites {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    let _ = store.clockRevision
                    if store.expeditionCanAdvance(now: store.now()) {
                        Button(action: beginVoyage) {
                            Label(store.expeditionNextVoyageAt == nil && cosmos.id.startedAt != nil ? "Explore next galaxy" : "Begin next Cosmos", systemImage: "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .frame(maxWidth: .infinity)
                                .background(Theme.panel, in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("expedition-next-cosmos")
                        .disabled(authority.map { !$0.mayMutate } ?? false)
                    } else {
                        Label("Complete · \(store.expeditionNextVoyageAt.map { remainingTime(until: $0) } ?? "Next destination locked")", systemImage: "checkmark.seal")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.hint)
                            .accessibilityIdentifier("expedition-cosmos-complete")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial.opacity(0.85))
    }

    private func beginVoyage() {
        let old = cosmos
        let before = old.kinds.last ?? .sudoku
        if let authority {
            Task {
                guard await authority.perform(.beginVoyage(expected: old.id), in: store) else { return }
                flyVoyage(from: before)
            }
            return
        }
        guard store.advanceExpedition() else { return }
        flyVoyage(from: before)
    }

    private func flyVoyage(from before: PuzzleKind) {
        chosenCosmos = nil
        let next = store.expeditionCosmos
        let destination = next.kinds.first ?? .sudoku
        let grandeur = FlightGrandeur.nextVoyage(completed: store.expeditionHistory.completed.count)
        deck.fly(SpaceFlight(route: .travel(from: FlightBody { PlanetDot(kind: before, size: $0) },
                                            to: FlightBody { PlanetDot(kind: destination, size: $0) }),
                             title: store.journeyChapter.title, subtitle: cosmosName(next.id),
                             grandeur: grandeur, journey: true, departure: .voyage,
                             arrival: grandeur.isGrand ? .arriveGrand : .arrive))
    }

    private func remainingTime(until date: Date) -> String {
        let hours = max(1, Int(ceil(date.timeIntervalSince(store.now()) / 3600)))
        return hours >= 24 ? "Next in \(hours / 24)d \(hours % 24)h" : "Next in \(hours)h"
    }

    private func cosmosName(_ id: ExpeditionCosmos.ID) -> String {
        if case .journeyV3(let started, let galaxy) = id,
           let region = JourneyTopology(started: started).galaxy(galaxy) {
            return region.name
        }
        if let start = id.startedAt {
            return "Voyage · \(start.formatted(date: .abbreviated, time: .omitted))"
        }
        if let monday = id.monday {
            return "Cosmos · \(monday.description)"
        }
        return "Original Cosmos"
    }

    private func zoomButton(_ symbol: String, label: String, by factor: CGFloat) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { zoom = Self.clamp(zoom * factor) }
        } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(width: 40, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }

    private func panel(for kind: PuzzleKind) -> some View {
        let packID = cosmos.packID(for: kind)
        let policy = purchases.policy(for: store)
        return PlanetPanel(
            kind: kind,
            cosmos: cosmos,
            gate: gate(kind, policy: policy),
            solved: store.solvedLevels(in: packID),
            sitesNeeded: sitesNeeded(to: kind),
            siteOpen: { index in
                guard let site = Expedition.level(PackLevelRef(packID: packID, index: index)),
                      store.isExpeditionSiteOpen(site.ref) else { return false }
                // A site behind its difficulty can still be pressed (it shows what opens it); one
                // in a system the player can't enter only if they have started it.
                return policy.access(toSite: site, started: store.hasStartedExpeditionSite(site.ref)) != .locked(.odyssey)
            },
            prerequisite: { index in
                let ref = PackLevelRef(packID: packID, index: index)
                return store.hasStartedExpeditionSite(ref) ? nil : store.prerequisite(for: kind, difficulty: cosmos.siteDifficulties(for: kind)[index])
            },
            onOdyssey: { showOdyssey = true },
            onLand: { index in play(.expedition(PackLevelRef(packID: packID, index: index))) },
            onClose: { selected = nil }
        )
    }

    /// For a planet in an uncharted system: how many more sites the system before it needs.
    private func sitesNeeded(to kind: PuzzleKind) -> (count: Int, system: Expedition.StarSystem)? {
        guard let index = cosmos.systemIndex(of: kind), index > 0, !store.isExpeditionOpen(kind, in: cosmos) else { return nil }
        let previous = index - 1
        let solved = cosmos.sitesSolved(inSystem: previous) { store.solvedLevels(in: $0) }
        return (max(1, cosmos.requiredSites(inSystem: previous) - solved), cosmos.systems[previous])
    }

    /// Choosing a planet shows its sites; an open one is also where the ship travels.
    /// Ordinary browsing is silent. The first genuine jump to a charted, newly reached
    /// system is a remembered journey, progressively grander along a Cosmos's route.
    private func choose(_ kind: PuzzleKind) {
        if let authority, !authority.mayMutate { return }
        let map = cosmos
        let policy = purchases.policy(for: store)
        let origin = store.expeditionLocation(policy: policy, in: map)
        selected = kind
        if gate(kind, policy: policy) == .open {
            if let authority {
                let journey: Bool = {
                    guard map.isVoyage, map.id == store.expeditionCosmos.id,
                          let index = map.systemIndex(of: kind), index > 0,
                          index != map.systemIndex(of: origin), let system = map.system(of: kind) else { return false }
                    return store.isFirstJourney(to: "voyage.\(map.packID(for: .sudoku)).\(system.id)")
                }()
                Task {
                    guard await authority.perform(.travel(kind: kind, cosmos: map.id), in: store) else { return }
                    if journey, let index = map.systemIndex(of: kind), let system = map.system(of: kind) {
                        let grandeur = FlightGrandeur.traverse(system: index, of: map.systems.count)
                        deck.fly(SpaceFlight(route: .travel(from: FlightBody { PlanetDot(kind: origin, size: $0) },
                                                            to: FlightBody { PlanetDot(kind: kind, size: $0) }),
                                             title: system.name, subtitle: "Traverse", grandeur: grandeur,
                                             journey: true, departure: .voyage,
                                             arrival: grandeur.isGrand ? .arriveGrand : .arrive))
                    }
                }
            } else {
                store.travel(to: kind, in: map)
                if map.isVoyage, map.id == store.expeditionCosmos.id, let index = map.systemIndex(of: kind), index > 0,
                   index != map.systemIndex(of: origin), let system = map.system(of: kind) {
                    let key = "voyage.\(map.packID(for: .sudoku)).\(system.id)"
                    if store.isFirstJourney(to: key) {
                        store.markJourneyFlown(key)
                        let grandeur = FlightGrandeur.traverse(system: index, of: map.systems.count)
                        deck.fly(SpaceFlight(route: .travel(from: FlightBody { PlanetDot(kind: origin, size: $0) },
                                                            to: FlightBody { PlanetDot(kind: kind, size: $0) }),
                                             title: system.name, subtitle: "Traverse",
                                             grandeur: grandeur, journey: true, departure: .voyage,
                                             arrival: grandeur.isGrand ? .arriveGrand : .arrive))
                    }
                }
            }
        }
        // An explicit selection recenters the map in the remaining viewport.
        // Panning and zooming never change the scroll identity.
        focusRequest += 1
    }
}

/// The deep space behind the map, filling the screen beyond the map's edges.
private struct CosmosBackdropColor: View {
    var body: some View {
        LinearGradient(colors: [Theme.spaceTop.opacity(0.7), Theme.space], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

/// Whether the player can travel in a star system, and if not, why.
private enum SystemGate {
    case open
    /// The route hasn't reached it yet.
    case uncharted
    /// It's in Logiverse Eternity, which the player doesn't have (nor Infinity).
    case needsOdyssey
}

// MARK: - The map

extension Expedition.StarSystem {
    /// A system takes the colour of its first planet.
    var color: Color { kinds.first?.color ?? .purple }
}

private struct CosmosMap: View {
    let cosmos: ExpeditionCosmos
    let scale: CGFloat
    let ship: PuzzleKind
    let selected: PuzzleKind?
    let suggested: PuzzleKind?
    /// How many systems the route has reached.
    let chartedSystems: Int
    /// One per system, in route order.
    let gates: [SystemGate]
    let progress: (PuzzleKind) -> Int
    let onTap: (PuzzleKind) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func point(_ p: Expedition.MapPoint) -> CGPoint {
        CGPoint(x: p.x * scale, y: p.y * scale)
    }

    private func gate(_ kind: PuzzleKind) -> SystemGate {
        cosmos.systemIndex(of: kind).map { gates[$0] } ?? .uncharted
    }

    private var planetSize: CGFloat { min(max(48 * scale, 30), 72) }

    var body: some View {
        ZStack {
            CosmosCanvas(systems: cosmos.systems, scale: scale, chartedSystems: chartedSystems, isOpen: gates.map { $0 == .open })
                .accessibilityHidden(true)
            ForEach(Array(cosmos.systems.enumerated()), id: \.element.id) { index, system in
                StarLabel(system: system, gate: gates[index])
                    .position(x: system.center.x * scale, y: system.center.y * scale + 34 * max(scale, 0.7))
            }
            ForEach(cosmos.kinds) { kind in
                PlanetMarker(kind: kind, solved: progress(kind), total: cosmos.siteDifficulties(for: kind).count, gate: gate(kind),
                             isSelected: selected == kind, isSuggested: suggested == kind, size: planetSize) { onTap(kind) }
                    .id(kind)
                    .position(point(cosmos.position(of: kind)))
            }
            ShipMarker(size: planetSize * 0.5)
                .position(shipPoint)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.9), value: ship)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(width: Expedition.mapWidth * scale, height: Expedition.mapHeight * scale)
    }

    /// The ship hovers just above and to the side of the planet it's at.
    private var shipPoint: CGPoint {
        let p = point(cosmos.position(of: ship))
        return CGPoint(x: p.x + planetSize * 0.62, y: p.y - planetSize * 0.62)
    }
}

/// The painted layer of the map: nebulae, stars, the route and the orbits. Drawn once per
/// zoom level, with no animation, so it stays cheap on any iPhone.
private struct CosmosCanvas: View {
    let systems: [Expedition.StarSystem]
    let scale: CGFloat
    /// How many systems the route has reached.
    let chartedSystems: Int
    /// Whether the player can travel in each system.
    let isOpen: [Bool]

    private struct Star {
        let x: Double, y: Double, r: Double, alpha: Double
    }

    private static let stars: [Star] = {
        var rng = SeededRandom(seed: 0x45_58_50_44)  // "EXPD"
        return (0..<420).map { _ in
            Star(x: rng.unit(), y: rng.unit(), r: 0.4 + rng.unit() * 1.3, alpha: 0.25 + rng.unit() * 0.65)
        }
    }()

    var body: some View {
        Canvas { ctx, size in
            func at(_ p: Expedition.MapPoint) -> CGPoint { CGPoint(x: p.x * scale, y: p.y * scale) }

            // Nebulae: a soft glow of each system's colour, dimmer until it is open.
            for (index, system) in systems.enumerated() {
                let c = at(system.center)
                let radius = 340 * scale
                let strength = isOpen[index] ? 0.30 : 0.12
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)),
                         with: .radialGradient(Gradient(colors: [system.color.opacity(strength), .clear]),
                                               center: c, startRadius: 0, endRadius: radius))
            }

            // Background stars.
            for star in Self.stars {
                let rect = CGRect(x: star.x * size.width, y: star.y * size.height, width: star.r * 2, height: star.r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(.white.opacity(star.alpha)))
            }

            // The route between systems: lit once charted, a faint dashed line ahead.
            for index in systems.indices.dropLast() {
                var path = Path()
                let a = at(systems[index].center), b = at(systems[index + 1].center)
                let mid = CGPoint(x: (a.x + b.x) / 2 + (index.isMultiple(of: 2) ? -60 : 60) * scale, y: (a.y + b.y) / 2)
                path.move(to: a)
                path.addQuadCurve(to: b, control: mid)
                if index + 1 < chartedSystems {
                    ctx.stroke(path, with: .color(Theme.hint.opacity(0.25)), style: StrokeStyle(lineWidth: 8 * scale, lineCap: .round))
                    ctx.stroke(path, with: .color(Theme.hint.opacity(0.85)), style: StrokeStyle(lineWidth: 2.2 * scale, lineCap: .round))
                } else {
                    ctx.stroke(path, with: .color(.white.opacity(0.22)),
                               style: StrokeStyle(lineWidth: 1.6 * scale, lineCap: .round, dash: [6 * scale, 8 * scale]))
                }
            }

            // Orbits and suns.
            for (index, system) in systems.enumerated() {
                let c = at(system.center)
                let open = isOpen[index]
                for ring in [Expedition.orbitRadius, Expedition.orbitRadius + 28] {
                    let r = ring * scale
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                               with: .color(.white.opacity(open ? 0.10 : 0.05)), lineWidth: 1)
                }
                let glow = 46 * scale
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - glow, y: c.y - glow, width: glow * 2, height: glow * 2)),
                         with: .radialGradient(Gradient(colors: [Color.white.opacity(open ? 0.9 : 0.35),
                                                                 system.color.opacity(open ? 0.55 : 0.2), .clear]),
                                               center: c, startRadius: 0, endRadius: glow))
                if system.starCount > 1 {
                    let companion = 7 * scale
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x + 18 * scale, y: c.y - 12 * scale,
                         width: companion * 2, height: companion * 2)),
                         with: .color(system.color.opacity(open ? 0.95 : 0.4)))
                }
                let core = 9 * scale
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - core, y: c.y - core, width: core * 2, height: core * 2)),
                         with: .color(.white.opacity(open ? 1 : 0.5)))
            }
        }
    }
}

private struct StarLabel: View {
    let system: Expedition.StarSystem
    let gate: SystemGate

    private var isOpen: Bool { gate == .open }

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 4) {
                if !isOpen { Image(systemName: "lock.fill").font(.caption2) }
                Text(system.name.uppercased())
                    .font(.caption2.weight(.heavy))
                    .tracking(1.5)
            }
            if gate == .needsOdyssey {
                Text("Eternity")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(odysseyTint)
            }
        }
        .foregroundStyle(.white.opacity(isOpen ? 0.85 : 0.45))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(system.name) system\(status)")
    }

    private var status: String {
        switch gate {
        case .open: ""
        case .uncharted: ", not charted yet"
        case .needsOdyssey: ", in Eternity"
        }
    }
}

private struct PlanetMarker: View {
    let kind: PuzzleKind
    let solved: Int
    let total: Int
    let gate: SystemGate
    let isSelected: Bool
    let isSuggested: Bool
    let size: CGFloat
    let action: () -> Void

    private var isOpen: Bool { gate == .open }

    private var status: String {
        switch gate {
        case .open: "\(solved) of \(total) sites explored"
        case .uncharted: "Not charted yet"
        case .needsOdyssey: solved > 0 ? "In Eternity, \(solved) of \(total) sites explored" : "In Eternity"
        }
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                // Progress around the planet: one arc per site landed on.
                Circle()
                    .stroke(.white.opacity(0.12), lineWidth: 3)
                    .frame(width: size + 12, height: size + 12)
                Circle()
                    .trim(from: 0, to: CGFloat(solved) / CGFloat(max(total, 1)))
                    .stroke(kind.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: size + 12, height: size + 12)
                if isSelected {
                    Circle()
                        .strokeBorder(.white.opacity(0.9), lineWidth: 2)
                        .frame(width: size + 22, height: size + 22)
                } else if isSuggested {
                    Circle()
                        .strokeBorder(Theme.hint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4]))
                        .frame(width: size + 22, height: size + 22)
                        .shadow(color: Theme.hint.opacity(0.5), radius: 5)
                }
                PlanetDot(kind: kind, size: size)
                    .saturation(isOpen ? 1 : 0.25)
                    .opacity(isOpen ? 1 : 0.55)
                if !isOpen {
                    Image(systemName: "lock.fill")
                        .font(.system(size: size * 0.28, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .offset(x: size * 0.36, y: size * 0.36)
                }
            }
            .frame(width: size + 24, height: size + 24)
            .overlay(alignment: .top) {
                Text(kind.planetName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isOpen ? kind.color : .white.opacity(0.5))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(width: 120)
                    .shadow(color: .black.opacity(0.8), radius: 2)
                    .offset(y: size + 22)
                    .allowsHitTesting(false)
            }
            .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(kind.planetName), \(kind.displayName)")
        .accessibilityValue(isSuggested ? "\(status), suggested destination" : status)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("expedition-planet-\(kind.rawValue)")
    }
}

private struct ShipMarker: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "location.north.fill")
            .font(.system(size: size, weight: .black))
            .foregroundStyle(.white)
            .rotationEffect(.degrees(35))
            .shadow(color: Theme.hint.opacity(0.9), radius: size * 0.4)
    }
}

// MARK: - A planet's sites

private struct PlanetPanel: View {
    let kind: PuzzleKind
    let cosmos: ExpeditionCosmos
    let gate: SystemGate
    let solved: Set<Int>
    let sitesNeeded: (count: Int, system: Expedition.StarSystem)?
    let siteOpen: (Int) -> Bool
    /// Unmastered prior difficulty. A tap still opens the explanation from the route gate.
    let prerequisite: (Int) -> Difficulty?
    let onOdyssey: () -> Void
    let onLand: (Int) -> Void
    let onClose: () -> Void

    private var sites: Range<Int> { cosmos.siteDifficulties(for: kind).indices }

    /// Whether the player has any site here to open though the system is locked.
    private var hasOwnSites: Bool { sites.contains(where: siteOpen) }

    /// The first open site not landed on yet: the one the big button lands on.
    private var nextSite: Int? { sites.first { !solved.contains($0) && siteOpen($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                PlanetDot(kind: kind, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.planetName)
                        .font(.headline)
                        .foregroundStyle(kind.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("\(kind.displayName) · \(cosmos.system(of: kind)?.name ?? "") system")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                // Closing the panel is navigation: no haptic.
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 30, height: 30)
                        .background(Theme.panel, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Close")
                .accessibilityIdentifier("expedition-panel-close")
            }

            switch gate {
            case .open:
                Text(cosmos.isVoyage ? "Expedition · \(solved.count)/\(sites.count) Probes" : kind.tagline)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                siteRow
                if let next = nextSite {
                    Button { onLand(next) } label: {
                        Label(prerequisite(next).map { "Clear \($0.displayName) first" } ?? (cosmos.isVoyage ? "Probe \(next + 1)" : "Land on site \(next + 1)"),
                              systemImage: prerequisite(next) == nil ? "arrow.down.circle.fill" : "lock.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(kind.color.opacity(0.9), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("expedition-land")
                } else if solved.count >= sites.count {
                    Label("Every site explored", systemImage: "rosette")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(kind.color)
                }
            case .uncharted:
                if let sitesToGo {
                    note("Land on \(sitesToGo) to chart a route here.", symbol: "location.north.line")
                }
            case .needsOdyssey:
                if hasOwnSites { siteRow }
                note(odysseyNote, symbol: "lock.fill")
                // Opening the Eternity page is navigation: no haptic.
                Button(action: onOdyssey) {
                    Label("See Logiverse Eternity", systemImage: "location.north.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(odysseyTint.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("expedition-odyssey")
            }

            if let credit = kind.credit {
                Text(credit)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: 560)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background(kind.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.panelStroke))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        // Contained, so the panel's identifier doesn't replace its buttons' own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("expedition-panel")
    }

    /// "2 more sites in the Lumen system", while the route here isn't charted.
    private var sitesToGo: String? {
        sitesNeeded.map { "\($0.count) more \($0.count == 1 ? "site" : "sites") in the \($0.system.name) system" }
    }

    /// Says what Odyssey opens here and what the route still needs, so nobody buys it expecting to
    /// skip the way.
    private var odysseyNote: String {
        let name = cosmos.system(of: kind)?.name ?? "This"
        let kept = hasOwnSites ? " The sites you've started stay yours." : ""
        if let sitesToGo {
            return "The \(name) system is in Eternity. To chart a route here you'll also need \(sitesToGo).\(kept)"
        }
        return "You've charted the route here. The \(name) system is in Eternity.\(kept)"
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.75))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var siteRow: some View {
        Group {
            if sites.count <= 5 {
                HStack(spacing: 8) {
                    ForEach(sites, id: \.self) { index in site(index) }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(sites, id: \.self) { index in
                                site(index).frame(width: 48).id(index)
                            }
                        }
                    }
                    .scrollIndicators(.visible)
                    .onAppear {
                        if let nextSite { proxy.scrollTo(nextSite, anchor: .center) }
                    }
                    .onChange(of: nextSite) { _, next in
                        if let next { proxy.scrollTo(next, anchor: .center) }
                    }
                }
            }
        }
    }

    private func site(_ index: Int) -> some View {
        let difficulty = cosmos.siteDifficulties(for: kind)[index]
        let done = solved.contains(index)
        let open = siteOpen(index)
        let prior = open && !done ? prerequisite(index) : nil
        return Button { onLand(index) } label: {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(done ? kind.color : Theme.panel)
                        .overlay(Circle().strokeBorder(open ? kind.color.opacity(0.8) : Theme.panelStroke))
                    if done {
                        Image(systemName: "checkmark").font(.caption.weight(.heavy))
                    } else if !open {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.white.opacity(0.5))
                    } else if prior != nil {
                        Image(systemName: "lock.fill").font(.caption.weight(.bold))
                    } else {
                        Text("\(index + 1)").font(.subheadline.weight(.bold))
                    }
                }
                .frame(width: 36, height: 36)
                Text(difficulty.displayName)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(open ? 0.8 : 0.45))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressableStyle())
        // A site later on the route can't be pressed yet; a prerequisite opens its explanation.
        .disabled(!open)
        .accessibilityLabel("Site \(index + 1), \(difficulty.displayName)")
        .accessibilityValue(done ? "Explored" : !open ? "Locked" : (prior.map { "Clear \($0.displayName) first" } ?? "Open"))
        .accessibilityIdentifier("expedition-site-\(index + 1)")
    }
}


private extension View {
    @ViewBuilder
    func mapInitialAnchor(_ anchor: UnitPoint) -> some View {
        if #available(iOS 18.0, *) {
            // Preserve normal native scrolling and center-based resize/zoom behavior.
            self.defaultScrollAnchor(.center)
                .defaultScrollAnchor(anchor, for: .initialOffset)
        } else {
            self.defaultScrollAnchor(anchor)
        }
    }
}
