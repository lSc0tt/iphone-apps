import Foundation

/// Where the audio is going, and the loudness that place plays everything at.
struct LoudnessTarget: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let lufs: Double
    /// The highest true peak the platform recommends, dBTP.
    let truePeak: Double
    /// Streaming services turn loud tracks down; broadcast and podcast targets are a spec to meet.
    let normalizes: Bool

    static let all: [LoudnessTarget] = [
        .init(name: "Spotify", lufs: -14, truePeak: -1, normalizes: true),
        .init(name: "YouTube", lufs: -14, truePeak: -1, normalizes: true),
        .init(name: "Tidal", lufs: -14, truePeak: -1, normalizes: true),
        .init(name: "Amazon Music", lufs: -14, truePeak: -2, normalizes: true),
        .init(name: "Deezer", lufs: -15, truePeak: -1, normalizes: true),
        .init(name: "Apple Music", lufs: -16, truePeak: -1, normalizes: true),
        .init(name: "Podcasts (Apple, Spotify)", lufs: -16, truePeak: -1, normalizes: false),
        .init(name: "Broadcast EU (EBU R128)", lufs: -23, truePeak: -1, normalizes: false),
        .init(name: "Broadcast US (ATSC A/85)", lufs: -24, truePeak: -2, normalizes: false),
    ]

    static func named(_ name: String) -> LoudnessTarget { all.first { $0.name == name } ?? all[0] }

    /// What happens to audio this loud on this platform, in a sentence.
    func verdict(integrated i: Double) -> String {
        let d = i - lufs
        let amount = String(format: "%.1f dB", abs(d))
        if abs(d) < 0.5 { return "Right on \(name)'s target." }
        if normalizes {
            return d > 0
                ? "\(name) turns this down by \(amount). Any extra loudness from limiting is lost."
                : "\(amount) under \(name)'s level: it will sound quieter than other tracks."
        }
        let goal = String(format: "%.0f LUFS", lufs)
        if abs(d) <= 1 { return "Within \(name)'s \(goal) ±1 target." }
        return "\(amount) too \(d > 0 ? "loud" : "quiet") for \(name) (target \(goal))."
    }
}

func formatLUFS(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "–" }

func formatDuration(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
