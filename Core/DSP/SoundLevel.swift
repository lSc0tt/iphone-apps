import Foundation

/// A-weighted sound level, like a sound level meter: the Fast (125 ms) level for the display, and
/// for every whole second the Leq (energy average) and the highest Fast level. All values are dB
/// re full scale plus `calibration`, so with the right calibration they're dB(A) SPL.
struct SoundLevelMeter {
    struct Second: Equatable {
        var leq: Double
        var max: Double
    }

    let rate: Double
    var calibration: Double

    private var weighting: AWeighting
    private let alpha: Double
    private let perSecond: Int
    private var fast = 0.0
    private var sum = 0.0
    private var count = 0
    private var maxFast = 0.0

    init(rate: Double, calibration: Double) {
        self.rate = rate
        self.calibration = calibration
        weighting = AWeighting(rate: rate)
        alpha = 1 - exp(-1 / (rate * 0.125))
        perSecond = max(1, Int(rate.rounded()))
    }

    /// The Fast level right now.
    var fastLevel: Double { powerToDB(fast) + calibration }

    /// Feeds mono samples; returns any seconds that were completed.
    mutating func feed(_ samples: [Float]) -> [Second] {
        var done: [Second] = []
        for s in samples {
            let y = weighting.step(Double(s))
            let p = y * y
            fast += alpha * (p - fast)
            sum += p
            maxFast = max(maxFast, fast)
            count += 1
            if count == perSecond {
                done.append(Second(leq: powerToDB(sum / Double(count)) + calibration, max: powerToDB(maxFast) + calibration))
                sum = 0
                count = 0
                maxFast = 0
            }
        }
        return done
    }
}

/// Energy average of levels in dB.
func energyAverage<S: Sequence>(_ levels: S) -> Double? where S.Element: BinaryFloatingPoint {
    var sum = 0.0, n = 0
    for l in levels {
        sum += pow(10, Double(l) / 10)
        n += 1
    }
    return n > 0 ? 10 * log10(sum / Double(n)) : nil
}
