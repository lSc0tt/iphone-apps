import SwiftUI

@main
struct LufsMeterApp: App {
    @StateObject private var store = ProStore(productID: "com.loganscott.lufsmeter.pro")

    var body: some Scene {
        WindowGroup {
            TabView {
                FileCheckView()
                    .tabItem { Label("Check a file", systemImage: "waveform.badge.magnifyingglass") }
                LiveView()
                    .tabItem { Label("Live", systemImage: "mic") }
            }
            .environmentObject(store)
            .tint(.green)
            .preferredColorScheme(.dark)
        }
    }
}

enum Pro {
    static let appName = "LUFS Meter"
    static let freeFileChecks = 3
    static let features = [
        "Check as many files as you like",
        "Loudness, true peak and range against Spotify, YouTube, Apple Music, podcasts and broadcast",
        "Share a loudness report with each file",
    ]
}

/// The short-term loudness history, newest on the right, with the target and integrated lines.
struct HistoryGraph: View {
    let history: [Double?]
    let target: Double
    let integrated: Double?
    var top = 0.0
    var bottom = -60.0

    var body: some View {
        Canvas { ctx, size in
            let y = { (v: Double) in CGFloat((top - min(top, max(bottom, v))) / (top - bottom)) * size.height }
            for v in stride(from: top - 10, to: bottom, by: -10) {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y(v)))
                p.addLine(to: CGPoint(x: size.width, y: y(v)))
                ctx.stroke(p, with: .color(.white.opacity(0.08)))
                ctx.draw(Text("\(Int(v))").font(.caption2).foregroundColor(.gray),
                         at: CGPoint(x: size.width - 4, y: y(v) - 8), anchor: .trailing)
            }
            var t = Path()
            t.move(to: CGPoint(x: 0, y: y(target)))
            t.addLine(to: CGPoint(x: size.width, y: y(target)))
            ctx.stroke(t, with: .color(.orange.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            if let i = integrated {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y(i)))
                p.addLine(to: CGPoint(x: size.width, y: y(i)))
                ctx.stroke(p, with: .color(.cyan.opacity(0.7)))
            }
            // Two pixels per reading (one per 0.5 s), newest at the right edge.
            let step: CGFloat = 2
            let shown = min(history.count, Int(size.width / step))
            var line = Path()
            var drawing = false
            for (k, v) in history.suffix(shown).enumerated() {
                let x = size.width - CGFloat(shown - 1 - k) * step
                guard let v, v > bottom else { drawing = false; continue }
                let pt = CGPoint(x: x, y: y(v))
                if drawing { line.addLine(to: pt) } else { line.move(to: pt) }
                drawing = true
            }
            ctx.stroke(line, with: .color(.green), lineWidth: 2)
        }
    }
}

/// A labelled number in a grid.
struct Stat: View {
    let label: String
    let value: String
    var unit = ""
    var warn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.title3.monospacedDigit().bold()).foregroundStyle(warn ? .orange : .primary)
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
