import Accelerate
import Foundation

/// BS.1770 power to LUFS.
@inline(__always)
func lufs(_ power: Double) -> Double { -0.691 + 10 * log10(max(power, 1e-20)) }

/// EBU R128 / ITU-R BS.1770-4 loudness: momentary (400 ms), short-term (3 s), gated integrated
/// loudness, loudness range and true peak. A port of the MiniMeters helper's `Loudness` (dsp.cpp),
/// made to work at any sample rate and channel count (every channel weighted 1, as for L/R).
final class LoudnessMeter {
    let rate: Double
    let channels: Int
    /// Short-term readings kept for the graph, one per 0.5 s (10 minutes' worth).
    static let historyLength = 1200

    /// When false, integrated loudness and range are only worked out by `finish()` (much faster
    /// for long files than re-gating every half second).
    var liveUpdates = true

    private(set) var integrated: Double?
    private(set) var range: Double?
    /// True peak of the last buffer and since reset, as linear amplitude.
    private(set) var truePeakNow = 0.0
    private(set) var truePeakMax = 0.0
    /// Sample peak since reset, linear.
    private(set) var samplePeakMax = 0.0
    private(set) var history: [Double?] = []
    /// The loudest momentary / short-term readings since reset.
    private(set) var momentaryMax: Double?
    private(set) var shortTermMax: Double?
    /// Seconds of audio measured since reset.
    var seconds: Double { Double(segmentsSinceReset) / 10 }

    private let segmentLength: Int
    private var k: [KWeighting]
    private var truePeak: TruePeak
    private var acc = 0.0
    private var accN = 0
    private var segments: [Double] = []   // last 30 segment powers (100 ms each)
    private var blocks: [Double] = []     // 400 ms block powers above -70 LUFS
    private var shorts: [Double] = []     // 3 s window powers above -70 LUFS
    private var segmentCount = 0
    private var segmentsSinceReset = 0

    init(rate: Double, channels: Int) {
        self.rate = rate
        self.channels = max(1, channels)
        segmentLength = max(1, Int((rate / 10).rounded()))
        k = Array(repeating: KWeighting(rate: rate), count: self.channels)
        truePeak = TruePeak(channels: self.channels)
    }

    func reset() {
        blocks.removeAll()
        shorts.removeAll()
        history.removeAll()
        integrated = nil
        range = nil
        momentaryMax = nil
        shortTermMax = nil
        truePeakMax = 0
        samplePeakMax = 0
        segmentsSinceReset = 0
    }

    var momentary: Double? {
        guard segments.count >= 4 else { return nil }
        let v = lufs(segments.suffix(4).reduce(0, +) / 4)
        return v > -70 ? v : nil
    }

    var shortTerm: Double? {
        guard !segments.isEmpty else { return nil }
        let v = lufs(segments.reduce(0, +) / Double(segments.count))
        return v > -70 ? v : nil
    }

    /// Feeds one buffer: `samples[c]` is channel c, all the same length.
    func feed(_ samples: [[Float]]) {
        guard let n = samples.first?.count, n > 0 else { return }
        let chs = min(channels, samples.count)
        var peakNow = 0.0
        for c in 0..<chs {
            peakNow = max(peakNow, truePeak.feed(channel: c, samples[c]))
            for x in samples[c] { samplePeakMax = max(samplePeakMax, Double(abs(x))) }
        }
        truePeakNow = peakNow
        truePeakMax = max(truePeakMax, peakNow)

        for i in 0..<n {
            for c in 0..<chs {
                let y = k[c].step(Double(samples[c][i]))
                acc += y * y
            }
            accN += 1
            if accN < segmentLength { continue }
            endSegment(acc / Double(segmentLength))
            acc = 0
            accN = 0
        }
    }

    /// Works out integrated loudness and range from everything fed so far.
    func finish() { update() }

    private func endSegment(_ power: Double) {
        segments.append(power)
        if segments.count > 30 { segments.removeFirst() }
        segmentCount += 1
        segmentsSinceReset += 1
        if segments.count >= 4 {
            let block = segments.suffix(4).reduce(0, +) / 4
            let v = lufs(block)
            if v > -70 {
                blocks.append(block)
                momentaryMax = max(momentaryMax ?? v, v)
            }
        }
        if segments.count == 30 {
            let st = segments.reduce(0, +) / 30
            let v = lufs(st)
            if v > -70 {
                shorts.append(st)
                shortTermMax = max(shortTermMax ?? v, v)
            }
        }
        if segmentCount % 5 == 0 {
            if liveUpdates {
                history.append(shortTerm)
                if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
                update()
            }
        }
    }

    private func update() {
        if !blocks.isEmpty {
            let gate = lufs(blocks.reduce(0, +) / Double(blocks.count)) - 10
            var sum = 0.0, kept = 0
            for b in blocks where lufs(b) > gate {
                sum += b
                kept += 1
            }
            integrated = kept > 0 ? lufs(sum / Double(kept)) : nil
        }
        if shorts.count >= 2 {
            let gate = lufs(shorts.reduce(0, +) / Double(shorts.count)) - 20
            let vals = shorts.map(lufs).filter { $0 > gate }.sorted()
            if vals.count >= 2 {
                range = percentile(vals, 95) - percentile(vals, 10)
            } else {
                range = nil
            }
        }
    }
}

/// Linear-interpolated percentile of sorted values (like numpy's default).
func percentile(_ sorted: [Double], _ q: Double) -> Double {
    guard !sorted.isEmpty else { return .nan }
    let pos = q / 100 * Double(sorted.count - 1)
    let i = Int(pos)
    if i + 1 >= sorted.count { return sorted[sorted.count - 1] }
    return sorted[i] + (sorted[i + 1] - sorted[i]) * (pos - Double(i))
}

/// 4× oversampled peak (polyphase windowed sinc, Kaiser β 6), per channel. Same filter as the
/// helper's `TruePeak`.
struct TruePeak {
    static let up = 4, taps = 48, phase = 12, keep = 11

    static let phases: [[Float]] = {
        var h = [Double](repeating: 0, count: taps)
        var sum = 0.0
        for i in 0..<taps {
            let n = Double(i) - Double(taps - 1) / 2
            let x = n / Double(up)
            let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
            let t = 2 * Double(i) / Double(taps - 1) - 1
            h[i] = sinc * besselI0(6 * max(0, 1 - t * t).squareRoot()) / besselI0(6)
            sum += h[i]
        }
        var p = [[Float]](repeating: [Float](repeating: 0, count: phase), count: up)
        for i in 0..<taps { p[i % up][i / up] = Float(h[i] * Double(up) / sum) }
        return p
    }()

    private var state: [[Float]]
    private var out: [Float] = []

    init(channels: Int) {
        state = Array(repeating: [Float](repeating: 0, count: Self.keep), count: channels)
    }

    /// The highest oversampled |sample| in this buffer for one channel.
    mutating func feed(channel c: Int, _ samples: [Float]) -> Double {
        let n = samples.count
        guard n > 0 else { return 0 }
        let x = state[c] + samples
        var peak: Float = 0
        samples.withUnsafeBufferPointer { vDSP_maxmgv($0.baseAddress!, 1, &peak, vDSP_Length(n)) }
        if out.count < n { out = [Float](repeating: 0, count: n) }
        for ph in Self.phases {
            // out[j] = sum_m x[j + PHASE-1 - m] * ph[m]: a convolution (the filter read backwards).
            var m: Float = 0
            x.withUnsafeBufferPointer { xp in
                ph.withUnsafeBufferPointer { hp in
                    out.withUnsafeMutableBufferPointer { op in
                        vDSP_conv(xp.baseAddress!, 1, hp.baseAddress! + (Self.phase - 1), -1,
                                  op.baseAddress!, 1, vDSP_Length(n), vDSP_Length(Self.phase))
                        vDSP_maxmgv(op.baseAddress!, 1, &m, vDSP_Length(n))
                    }
                }
            }
            peak = max(peak, m)
        }
        state[c] = Array(x.suffix(Self.keep))
        return Double(peak)
    }
}

/// Modified Bessel function of the first kind, order 0 (power series).
func besselI0(_ x: Double) -> Double {
    var sum = 1.0, term = 1.0
    let q = x * x / 4
    for k in 1..<50 {
        term *= q / Double(k * k)
        sum += term
        if term < sum * 1e-16 { break }
    }
    return sum
}
