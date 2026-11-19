import Foundation

/// One logging session: a level for every second, plus the user's notes.
struct NoiseSession: Codable, Identifiable, Hashable {
    struct Mark: Codable, Hashable {
        var second: Int
        var note: String
    }

    var id = UUID()
    var start: Date
    /// dB(A), calibrated, one per second.
    var leq: [Float] = []
    /// The highest Fast level in each second, dB(A).
    var lmax: [Float] = []
    var marks: [Mark] = []
    /// The calibration (dB added to full scale) these levels were measured with.
    var calibration: Double
    var place: String?
    var latitude: Double?
    var longitude: Double?

    var seconds: Int { leq.count }
    var end: Date { start.addingTimeInterval(Double(leq.count)) }
}

/// A stretch of time the level stayed at or above the threshold.
struct Exceedance: Equatable, Hashable {
    var start: Int
    var duration: Int
    var peak: Float
    var leq: Double
}

struct NoiseSummary: Equatable {
    var leq: Double
    var lmax: Float
    /// Level exceeded 10% / 90% of the time (the usual L10 / L90).
    var l10: Double
    var l90: Double
    var secondsAbove: Int
}

enum NoiseStats {
    /// Runs of seconds at or above `threshold`, joined across gaps of up to `mergeGap` seconds,
    /// kept when at least `minDuration` seconds long.
    static func exceedances(leq: [Float], lmax: [Float], threshold: Float, minDuration: Int, mergeGap: Int = 5) -> [Exceedance] {
        var runs: [(start: Int, end: Int)] = []   // end exclusive
        var i = 0
        while i < leq.count {
            guard leq[i] >= threshold else { i += 1; continue }
            let s = i
            while i < leq.count && leq[i] >= threshold { i += 1 }
            if let last = runs.last, s - last.end <= mergeGap {
                runs[runs.count - 1].end = i
            } else {
                runs.append((s, i))
            }
        }
        return runs.compactMap { r in
            let d = r.end - r.start
            guard d >= max(1, minDuration) else { return nil }
            let peaks = r.start..<min(r.end, lmax.count)
            let peak = peaks.isEmpty ? leq[r.start..<r.end].max()! : lmax[peaks].max()!
            return Exceedance(start: r.start, duration: d, peak: peak, leq: energyAverage(leq[r.start..<r.end]) ?? 0)
        }
    }

    static func summary(_ s: NoiseSession, threshold: Float) -> NoiseSummary? {
        guard let leq = energyAverage(s.leq) else { return nil }
        let sorted = s.leq.map { Double($0) }.sorted()
        return NoiseSummary(
            leq: leq,
            lmax: s.lmax.max() ?? s.leq.max()!,
            l10: percentile(sorted, 90),
            l90: percentile(sorted, 10),
            secondsAbove: s.leq.filter { $0 >= threshold }.count)
    }

    /// Averages per-second levels into `bucket`-second points for charts (energy average, and the
    /// highest max).
    static func downsample(_ s: NoiseSession, bucket: Int) -> [LevelPoint] {
        let b = max(1, bucket)
        return stride(from: 0, to: s.leq.count, by: b).map { i in
            let r = i..<min(i + b, s.leq.count)
            let mr = i..<min(i + b, s.lmax.count)
            return LevelPoint(second: i, leq: energyAverage(s.leq[r]) ?? 0, max: mr.isEmpty ? s.leq[r].max()! : s.lmax[mr].max()!)
        }
    }
}

struct LevelPoint: Identifiable, Equatable {
    var id: Int { second }
    var second: Int
    var leq: Double
    var max: Float
}

/// "1:02:03" or "2:03".
func clock(_ seconds: Int) -> String {
    let h = seconds / 3600, m = seconds / 60 % 60, s = seconds % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}
