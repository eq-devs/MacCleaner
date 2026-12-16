import SwiftUI

// The ring is the one thing that stays on screen. It fills while scanning, shrinks into
// a category's header, drains while cleaning, and closes in white when the Mac is clean.
struct Ring: View {
    let shares: [Area: Double]   // any scale
    let extent: Double           // how much of the circle the shares cover, 0...1
    let closed: Bool
    let sweeping: Bool
    let side: CGFloat

    var body: some View {
        let width = side * 0.07
        ZStack {
            Circle().stroke(.white.opacity(0.09), lineWidth: width)
            ForEach(Area.allCases) { area in
                let part = segment(area)
                Circle().trim(from: part.from, to: part.to)
                    .stroke(area.color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .opacity(part.visible ? 1 : 0)
            }
            if sweeping { Sweep(width: width).transition(.opacity) }
            Circle().trim(from: 0, to: closed ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .opacity(closed ? 1 : 0)
        }
        .rotationEffect(.degrees(-90))
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private func segment(_ area: Area) -> (from: Double, to: Double, visible: Bool) {
        // Even a small category stays visible.
        let least = shares.values.reduce(0, +) * 0.045
        let shares = shares.filter { $0.value > 0 }.mapValues { max($0, least) }
        let all = max(shares.values.reduce(0, +), 1)
        var start = 0.0
        for a in Area.allCases {
            let length = (shares[a] ?? 0) / all * extent
            if a == area {
                guard length > 0.0005 else { return (start, start, false) }
                if length > 0.999 { return (0, 1, true) }
                let inset = 0.0155   // room for the round ends and a gap
                return (start + inset, max(start + length - inset, start + inset + 0.0005), true)
            }
            start += length
        }
        return (0, 0, false)
    }
}

// Shows that the scan is alive between results.
private struct Sweep: View {
    let width: CGFloat
    @State private var turning = false
    var body: some View {
        Circle().trim(from: 0, to: 0.25)
            .stroke(AngularGradient(colors: [.white.opacity(0), .white.opacity(0.4)], center: .center,
                                    startAngle: .zero, endAngle: .degrees(90)),
                    style: StrokeStyle(lineWidth: width, lineCap: .butt))
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 1.3).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}

// Dust leaving the ring: a steady stream while cleaning, one burst at the end.
// It only exists during those moments, so the app uses no power when idle.
struct Dust: View {
    let colors: [Color]
    let burst: Bool
    let side: CGFloat
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { time in
            Canvas { context, size in
                let t = time.date.timeIntervalSince(start)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for i in 0..<(burst ? 90 : 44) {
                    let r1 = noise(i, 1), r2 = noise(i, 2), r3 = noise(i, 3)
                    let life = burst ? t / (0.8 + r2 * 0.7) : (t * (0.6 + r2 * 0.5) + r3).truncatingRemainder(dividingBy: 1)
                    guard life < 1, burst || t * 1.2 > r3 else { continue }
                    let out = 1 - pow(1 - life, 3)
                    let angle = r1 * 2 * .pi + life * 0.35
                    let distance = side / 2 + out * (burst ? 60 + r3 * 110 : 24 + r3 * 60)
                    let dot = (burst ? 3 + r2 * 5 : 2 + r2 * 3) * (1 - life * 0.6)
                    context.opacity = 1 - life
                    context.fill(Path(ellipseIn: CGRect(x: center.x + cos(angle) * distance - dot / 2,
                                                        y: center.y + sin(angle) * distance - dot / 2,
                                                        width: dot, height: dot)),
                                 with: .color(colors[i % colors.count]))
                }
            }
        }
        .frame(width: side + 360, height: side + 360)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func noise(_ i: Int, _ salt: Int) -> Double {
        let x = sin(Double(i * 37 + salt * 113)) * 43758.5453
        return x - x.rounded(.down)
    }
}
