import Charts
import SwiftUI

@main
struct NoiseLogApp: App {
    @StateObject private var store = ProStore(productID: "com.loganscott.noiselog.pro")
    @StateObject private var sessions = SessionStore()
    @StateObject private var recorder = Recorder()

    var body: some Scene {
        WindowGroup {
            TabView {
                MeterView()
                    .tabItem { Label("Meter", systemImage: "waveform") }
                SessionsView()
                    .tabItem { Label("Sessions", systemImage: "list.bullet.rectangle") }
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }
            .environmentObject(store)
            .environmentObject(sessions)
            .environmentObject(recorder)
            .onAppear { recorder.attach(sessions) }
            .tint(.orange)
        }
    }
}

enum Pro {
    static let appName = "Noise Log"
    static let features = [
        "PDF reports for landlords, HOAs, property managers and the city",
        "A chart of the whole night, every time it went over your limit, and your notes",
        "Address, times and summary levels (average, highest, L10, L90)",
    ]
}

/// Green → orange → red as it gets louder.
func levelColor(_ db: Double?) -> Color {
    guard let db else { return .secondary }
    switch db {
    case ..<55: return .green
    case ..<70: return .yellow
    case ..<85: return .orange
    default: return .red
    }
}

/// A plain-words idea of how loud a level is.
func levelHint(_ db: Double) -> String {
    switch db {
    case ..<30: return "Very quiet"
    case ..<45: return "Quiet room"
    case ..<60: return "Conversation"
    case ..<75: return "Busy street, loud TV"
    case ..<90: return "Loud music, shouting"
    default: return "Very loud: protect your hearing"
    }
}

/// Levels over time, with the threshold.
struct LevelChart: View {
    let session: NoiseSession
    let threshold: Double
    var lastSeconds: Int?

    var body: some View {
        let start = lastSeconds.map { max(0, session.seconds - $0) } ?? 0
        var tail = session
        if start > 0 {
            tail.leq = Array(session.leq[start...])
            tail.lmax = Array(session.lmax[min(start, session.lmax.count)...])
        }
        let points = NoiseStats.downsample(tail, bucket: max(1, tail.seconds / 300))
        return Chart {
            ForEach(points) { p in
                LineMark(x: .value("Time", session.start.addingTimeInterval(Double(start + p.second))), y: .value("dB(A)", p.leq))
                    .foregroundStyle(.orange)
            }
            RuleMark(y: .value("Threshold", threshold))
                .foregroundStyle(.red.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .chartYAxisLabel("dB(A)")
    }
}
