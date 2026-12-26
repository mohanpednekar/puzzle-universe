import PuzzleCore
import SwiftUI

/// The body in the sky that stands for a league, from a tumbling asteroid up to a black hole:
/// Asteroid, Comet, Moon, Planet, Protostar, Hypergiant, Supernova, Pulsar, Quasar and Singularity. Each has its own
/// outline as well as its own colours. Moon is the daily Lunar moon (`LevelBody`), so the two
/// read as the same body. The promotion flight travels from one to the next.
///
/// It fills a square `size` wide and is decorative: whatever shows it names the league in words.
struct LeagueBody: View {
    let league: League
    let size: CGFloat
    /// How strongly it shines, 0...1.
    var glow: Double = 0.5

    var body: some View {
        if league == .moon {
            LevelBody(level: .beginner, size: size, glow: glow)
        } else {
            Canvas { context, canvas in
                var ctx = context
                // Every body is drawn in a circle of radius 1.
                let unit: CGFloat = min(canvas.width, canvas.height) / 2
                ctx.translateBy(x: canvas.width / 2, y: canvas.height / 2)
                ctx.scaleBy(x: unit, y: unit)
                let brush = LeagueBrush(ctx: ctx, halo: 0.55 + 0.75 * min(max(glow, 0), 1))
                switch league {
                case .asteroid: brush.asteroid()
                case .comet: brush.comet()
                case .moon: break
                case .planet: brush.planet()
                case .magnetar: brush.pulsar()
                case .pulsar: brush.supernova()
                case .quasar: brush.quasar()
                case .singularity: brush.singularity()
                case .protostar: brush.protostar()
                case .hypergiant: brush.hypergiant()
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
}

private struct LeagueBrush {
    let ctx: GraphicsContext
    /// Multiplies the soft light around the body.
    let halo: Double

    // MARK: Asteroid

    /// A lumpy, cratered rock: the only body that isn't round.
    func asteroid() {
        let dust = tone(0.62, 0.56, 0.50)
        disc(0, 0, 1, [(dust.opacity(0.22 * halo), 0), (dust.opacity(0.12 * halo), 0.7), (dust.opacity(0), 1)])
        let bumps: [Double] = [0.80, 0.70, 0.78, 0.62, 0.74, 0.82, 0.66, 0.76, 0.58, 0.72, 0.80, 0.68]
        var rock = Path()
        for (i, r) in bumps.enumerated() {
            let point = polar(Double(i) * 2 * Double.pi / Double(bumps.count) + 0.2, r)
            if i == 0 { rock.move(to: point) } else { rock.addLine(to: point) }
        }
        rock.closeSubpath()
        ctx.fill(rock, with: .radialGradient(Gradient(colors: [tone(0.78, 0.72, 0.64), tone(0.48, 0.42, 0.37), tone(0.30, 0.26, 0.23)]),
                                             center: CGPoint(x: -0.30, y: -0.30), startRadius: 0, endRadius: 1.1))
        var face = ctx
        face.clip(to: rock)
        let craters: [(Double, Double, Double)] = [(-0.25, -0.15, 0.16), (0.28, 0.22, 0.12), (0.05, 0.45, 0.08), (0.35, -0.30, 0.09), (-0.40, 0.30, 0.07)]
        for (x, y, r) in craters {
            face.fill(circle(x, y, r), with: .color(tone(0.28, 0.24, 0.21).opacity(0.75)))
            face.fill(circle(x - r * 0.25, y - r * 0.25, r * 0.7), with: .color(tone(0.55, 0.49, 0.43).opacity(0.6)))
        }
    }

    // MARK: Comet

    /// A bright icy head with a long tail swept up and away.
    func comet() {
        let ice = tone(0.45, 0.80, 1.0)
        var tail = Path()
        tail.move(to: CGPoint(x: 0.25, y: 0.35))
        tail.addQuadCurve(to: CGPoint(x: -0.95, y: -0.75), control: CGPoint(x: -0.10, y: -0.05))
        tail.addQuadCurve(to: CGPoint(x: -0.35, y: 0.55), control: CGPoint(x: -0.55, y: 0.05))
        tail.closeSubpath()
        ctx.fill(tail, with: .linearGradient(Gradient(colors: [ice.opacity(0.85), ice.opacity(0.35), ice.opacity(0)]),
                                             startPoint: CGPoint(x: 0.2, y: 0.3), endPoint: CGPoint(x: -0.9, y: -0.7)))
        var wisp = Path()
        wisp.move(to: CGPoint(x: 0.30, y: 0.30))
        wisp.addQuadCurve(to: CGPoint(x: -0.80, y: -0.95), control: CGPoint(x: 0.05, y: -0.25))
        ctx.stroke(wisp, with: .color(tone(0.85, 0.95, 1.0).opacity(0.55)), lineWidth: 0.05)
        disc(0.30, 0.38, 0.55, [(ice.opacity(0.6 * halo), 0), (ice.opacity(0.25 * halo), 0.5), (ice.opacity(0), 1)])
        disc(0.30, 0.38, 0.24, [(.white, 0), (tone(0.80, 0.93, 1.0), 0.55), (tone(0.40, 0.70, 0.95), 1)],
             from: CGPoint(x: 0.24, y: 0.32), reach: 0.3)
    }

    // MARK: Planet

    /// A green-blue world with a tilted ring, the ring passing in front of its lower half.
    func planet() {
        let sea = tone(0.40, 0.85, 0.62)
        disc(0, 0, 1, [(sea.opacity(0.3 * halo), 0), (sea.opacity(0.18 * halo), 0.7), (sea.opacity(0), 1)])
        let ringColor = Gradient(colors: [tone(0.95, 0.90, 0.70), tone(0.75, 0.95, 0.85), tone(0.95, 0.90, 0.70)])
        var back = ctx
        back.rotate(by: .radians(-0.35))
        back.scaleBy(x: 1, y: 0.28)
        back.stroke(circle(0, 0, 0.88), with: .linearGradient(ringColor, startPoint: CGPoint(x: -1, y: 0), endPoint: CGPoint(x: 1, y: 0)),
                    lineWidth: 0.13)
        disc(0, 0, 0.56, [(tone(0.70, 1.0, 0.85), 0), (tone(0.30, 0.75, 0.70), 0.55), (tone(0.10, 0.35, 0.45), 1)],
             from: CGPoint(x: -0.20, y: -0.22), reach: 0.8)
        var bands = ctx
        bands.clip(to: circle(0, 0, 0.56))
        for (y, h) in [(-0.22, 0.07), (0.05, 0.10), (0.30, 0.06)] {
            bands.fill(Path(CGRect(x: -0.6, y: y, width: 1.2, height: h)), with: .color(tone(0.15, 0.50, 0.45).opacity(0.35)))
        }
        // The front half of the ring, over the planet.
        var front = back
        front.clip(to: Path(CGRect(x: -1.2, y: 0, width: 2.4, height: 1.2)))
        front.stroke(circle(0, 0, 0.88), with: .linearGradient(ringColor, startPoint: CGPoint(x: -1, y: 0), endPoint: CGPoint(x: 1, y: 0)),
                     lineWidth: 0.13)
    }

    // MARK: Protostar

    /// A young star gathering matter through a tilted, dusty disc.
    func protostar() {
        let amber = tone(1.0, 0.56, 0.28)
        disc(0, 0, 1, [(amber.opacity(0.35 * halo), 0), (amber.opacity(0), 1)])
        var tilted = ctx
        tilted.rotate(by: .radians(-0.45))
        tilted.scaleBy(x: 1, y: 0.35)
        for (r, width) in [(0.82, 0.10), (0.58, 0.15), (0.37, 0.08)] {
            tilted.stroke(circle(0, 0, r), with: .color(amber.opacity(0.65)), lineWidth: width)
        }
        disc(0, 0, 0.22, [(.white, 0), (tone(1, 0.90, 0.60), 0.35), (amber, 1)])
    }

    // MARK: Hypergiant

    /// A vast blue-white star, with a broad halo and irregular surface arcs.
    func hypergiant() {
        let blue = tone(0.48, 0.74, 1)
        disc(0, 0, 1, [(blue.opacity(0.65 * halo), 0), (blue.opacity(0.25 * halo), 0.65), (blue.opacity(0), 1)])
        disc(0, 0, 0.64, [(.white, 0), (tone(0.82, 0.91, 1), 0.55), (blue, 1)],
             from: CGPoint(x: -0.18, y: -0.18), reach: 0.85)
        for index in 0..<5 {
            let angle = Double(index) * 2 * Double.pi / 5
            var arc = Path()
            arc.addArc(center: .zero, radius: 0.71, startAngle: .radians(angle),
                       endAngle: .radians(angle + 0.55), clockwise: false)
            ctx.stroke(arc, with: .color(blue.opacity(0.7)), lineWidth: 0.045)
        }
    }

    // MARK: Supernova (stable saved identity .pulsar)

    /// A luminous expanding shell with irregular radial ejecta.
    func supernova() {
        let amber = tone(1, 0.63, 0.30)
        disc(0, 0, 1, [(amber.opacity(0.7 * halo), 0), (amber.opacity(0.25 * halo), 0.62), (amber.opacity(0), 1)])
        for index in 0..<16 {
            let angle = Double(index) * 2 * Double.pi / 16
            let reach = 0.58 + Double((index * 7) % 5) * 0.09
            var ray = Path()
            ray.move(to: polar(angle, 0.18))
            ray.addQuadCurve(to: polar(angle + 0.12, reach), control: polar(angle - 0.10, reach * 0.52))
            ctx.stroke(ray, with: .color(amber.opacity(0.65)), lineWidth: 0.045)
        }
        ctx.stroke(circle(0, 0, 0.55), with: .color(amber.opacity(0.52)), lineWidth: 0.08)
        disc(0, 0, 0.25, [(.white, 0), (tone(1, 0.90, 0.62), 0.5), (amber.opacity(0), 1)])
    }

    // MARK: Pulsar

    /// A spinning star throwing two beams, with pulses rippling out.
    func pulsar() {
        let pink = tone(1.0, 0.50, 0.70)
        disc(0, 0, 1, [(pink.opacity(0.35 * halo), 0), (pink.opacity(0.15 * halo), 0.6), (pink.opacity(0), 1)])
        for r in [0.45, 0.65, 0.85] {
            ctx.stroke(circle(0, 0, r), with: .color(pink.opacity(0.55 - r * 0.45)), lineWidth: 0.035)
        }
        for angle in [-Double.pi / 3, 2 * Double.pi / 3] {
            var beam = Path()
            beam.move(to: polar(angle + 0.5 * Double.pi, 0.05))
            beam.addLine(to: polar(angle + 0.12, 1.0))
            beam.addLine(to: polar(angle - 0.12, 1.0))
            beam.addLine(to: polar(angle - 0.5 * Double.pi, 0.05))
            beam.closeSubpath()
            ctx.fill(beam, with: .linearGradient(Gradient(colors: [tone(1.0, 0.90, 0.95), pink.opacity(0)]),
                                                 startPoint: .zero, endPoint: polar(angle, 1.0)))
        }
        disc(0, 0, 0.2, [(.white, 0), (tone(1.0, 0.85, 0.92), 0.5), (tone(0.95, 0.40, 0.65), 1)])
    }

    // MARK: Quasar

    /// A blazing disc of gas seen at a slant, with jets shooting out of both poles.
    func quasar() {
        let violet = tone(0.70, 0.55, 1.0)
        disc(0, 0, 1, [(violet.opacity(0.4 * halo), 0), (violet.opacity(0.18 * halo), 0.6), (violet.opacity(0), 1)])
        for side in [-1.0, 1.0] {
            var jet = Path()
            jet.move(to: CGPoint(x: -0.05, y: 0))
            jet.addLine(to: CGPoint(x: -0.11, y: side))
            jet.addLine(to: CGPoint(x: 0.11, y: side))
            jet.addLine(to: CGPoint(x: 0.05, y: 0))
            jet.closeSubpath()
            ctx.fill(jet, with: .linearGradient(Gradient(colors: [tone(0.90, 0.95, 1.0), tone(0.55, 0.70, 1.0).opacity(0)]),
                                                startPoint: .zero, endPoint: CGPoint(x: 0, y: side)))
        }
        var flat = ctx
        flat.scaleBy(x: 1, y: 0.3)
        flat.fill(circle(0, 0, 0.85), with: .radialGradient(
            Gradient(stops: [.init(color: .white, location: 0), .init(color: tone(1.0, 0.80, 0.95), location: 0.25),
                             .init(color: violet, location: 0.6), .init(color: violet.opacity(0), location: 1)]),
            center: .zero, startRadius: 0, endRadius: 0.85))
        disc(0, 0, 0.14, [(.white, 0), (tone(0.95, 0.90, 1.0), 1)])
    }

    // MARK: Singularity

    /// A black hole: pure black inside a ring of bent light, its glowing disc wrapped over the top.
    func singularity() {
        let light = tone(0.95, 0.95, 1.0)
        disc(0, 0, 1, [(light.opacity(0.3 * halo), 0.4), (tone(0.60, 0.70, 1.0).opacity(0.25 * halo), 0.7), (light.opacity(0), 1)])
        var flat = ctx
        flat.scaleBy(x: 1, y: 0.28)
        flat.stroke(circle(0, 0, 0.78), with: .linearGradient(
            Gradient(colors: [tone(1.0, 0.85, 0.65), .white, tone(0.70, 0.80, 1.0)]),
            startPoint: CGPoint(x: -0.8, y: 0), endPoint: CGPoint(x: 0.8, y: 0)), lineWidth: 0.35)
        // The far side of the disc, bent up over the hole.
        var arc = Path()
        arc.addArc(center: .zero, radius: 0.5, startAngle: .radians(Double.pi * 1.08), endAngle: .radians(-Double.pi * 0.08), clockwise: false)
        ctx.stroke(arc, with: .color(tone(1.0, 0.92, 0.80).opacity(0.9)), lineWidth: 0.09)
        ctx.stroke(circle(0, 0, 0.42), with: .color(.white.opacity(0.95)), lineWidth: 0.04)
        dot(0, 0, 0.40, .black)
        // The near side of the disc passes in front of the hole.
        var near = flat
        near.clip(to: Path(CGRect(x: -1.2, y: 0, width: 2.4, height: 4)))
        near.stroke(circle(0, 0, 0.78), with: .linearGradient(
            Gradient(colors: [tone(1.0, 0.85, 0.65), .white, tone(0.70, 0.80, 1.0)]),
            startPoint: CGPoint(x: -0.8, y: 0), endPoint: CGPoint(x: 0.8, y: 0)), lineWidth: 0.35)
    }

    // MARK: Strokes

    private func tone(_ red: Double, _ green: Double, _ blue: Double) -> Color { Color(red: red, green: green, blue: blue) }

    private func polar(_ angle: Double, _ r: Double) -> CGPoint { CGPoint(x: cos(angle) * r, y: sin(angle) * r) }

    private func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    private func dot(_ x: Double, _ y: Double, _ r: Double, _ color: Color) {
        ctx.fill(circle(x, y, r), with: .color(color))
    }

    /// A disc shaded from its middle, or from `light` out to `reach`.
    private func disc(_ x: Double, _ y: Double, _ r: Double, _ stops: [(Color, Double)], from light: CGPoint? = nil, reach: Double? = nil) {
        ctx.fill(circle(x, y, r), with: .radialGradient(
            Gradient(stops: stops.map { Gradient.Stop(color: $0.0, location: $0.1) }),
            center: light ?? CGPoint(x: x, y: y), startRadius: 0, endRadius: reach ?? r))
    }
}
