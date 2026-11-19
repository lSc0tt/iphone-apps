import XCTest

/// Loudness checks from EBU Tech 3341 / 3342 (the R128 compliance tests), plus the A-weighting
/// curve and the sound level meter.
final class DSPTests: XCTestCase {
    /// Stereo 1 kHz sine pieces: (seconds, dBFS peak amplitude).
    private func sine(_ pieces: [(Double, Double)], rate: Double, freq: Double = 1000, phase: Double = 0) -> [Float] {
        var out: [Float] = []
        var n = 0
        for (secs, db) in pieces {
            let a = pow(10, db / 20)
            for _ in 0..<Int(secs * rate) {
                out.append(Float(a * sin(2 * Double.pi * freq * Double(n) / rate + phase)))
                n += 1
            }
        }
        return out
    }

    private func measure(_ x: [Float], rate: Double, live: Bool = true) -> LoudnessMeter {
        let m = LoudnessMeter(rate: rate, channels: 2)
        m.liveUpdates = live
        var i = 0
        while i < x.count {
            let chunk = Array(x[i..<min(i + 4096, x.count)])
            m.feed([chunk, chunk])
            i += 4096
        }
        m.finish()
        return m
    }

    func testKWeightingMatchesBS1770At48k() {
        // The published 48 kHz coefficients give these gains.
        let k = KWeighting(rate: 48000)
        XCTAssertEqual(ampToDB(k.gain(at: 1000, rate: 48000)), 0.70, accuracy: 0.02)
        XCTAssertEqual(ampToDB(k.gain(at: 4000, rate: 48000)), 3.97, accuracy: 0.02)
        XCTAssertEqual(ampToDB(k.gain(at: 100, rate: 48000)), -1.13, accuracy: 0.02)
    }

    func testTech3341Case1And2() {
        for rate in [44100.0, 48000.0] {
            let a = measure(sine([(20, -23)], rate: rate), rate: rate)
            XCTAssertEqual(a.momentary!, -23, accuracy: 0.1, "M @ \(rate)")
            XCTAssertEqual(a.shortTerm!, -23, accuracy: 0.1, "S @ \(rate)")
            XCTAssertEqual(a.integrated!, -23, accuracy: 0.1, "I @ \(rate)")
            let b = measure(sine([(20, -33)], rate: rate), rate: rate)
            XCTAssertEqual(b.integrated!, -33, accuracy: 0.1, "I -33 @ \(rate)")
        }
    }

    func testTech3341Case3Gating() {
        let x = sine([(10, -36), (60, -23), (10, -36)], rate: 48000)
        XCTAssertEqual(measure(x, rate: 48000).integrated!, -23, accuracy: 0.1)
        // Same answer when only worked out at the end (the file analyzer's way).
        XCTAssertEqual(measure(x, rate: 48000, live: false).integrated!, -23, accuracy: 0.1)
    }

    func testTech3342Case1Range() {
        let m = measure(sine([(20, -20), (20, -30)], rate: 48000), rate: 48000)
        XCTAssertEqual(m.range!, 10, accuracy: 1)
    }

    func testSilenceHasNoReading() {
        let m = measure([Float](repeating: 0, count: 48000 * 5), rate: 48000)
        XCTAssertNil(m.momentary)
        XCTAssertNil(m.integrated)
    }

    func testTruePeakFindsInterSamplePeak() {
        // A 0 dBFS sine at a quarter of the rate, sampled at 45°: every sample is ±0.707, but the
        // wave peaks at 1.0 between them.
        let x = sine([(1, 0)], rate: 48000, freq: 12000, phase: Double.pi / 4)
        let m = measure(x, rate: 48000)
        XCTAssertEqual(ampToDB(m.samplePeakMax), -3.01, accuracy: 0.05)
        XCTAssertEqual(ampToDB(m.truePeakMax), 0, accuracy: 0.5)
    }

    func testAWeightingCurve() {
        for rate in [44100.0, 48000.0] {
            let a = AWeighting(rate: rate)
            let db = { (f: Double) in ampToDB(a.gain(at: f, rate: rate)) }
            XCTAssertEqual(db(1000), 0, accuracy: 0.01)
            XCTAssertEqual(db(31.5), -39.4, accuracy: 0.5)
            XCTAssertEqual(db(100), -19.1, accuracy: 0.5)
            XCTAssertEqual(db(4000), 1.0, accuracy: 0.5)
            XCTAssertEqual(db(10000), -2.5, accuracy: 1.0)
        }
    }

    func testSoundLevelOfFullScaleSine() {
        var m = SoundLevelMeter(rate: 48000, calibration: 100)
        let x = sine([(3, 0)], rate: 48000)
        let seconds = m.feed(x)
        XCTAssertEqual(seconds.count, 3)
        // A full-scale 1 kHz sine has a mean square of 1/2: -3.01 dB, plus the calibration.
        XCTAssertEqual(seconds[2].leq, 96.99, accuracy: 0.1)
        XCTAssertEqual(seconds[2].max, 96.99, accuracy: 0.2)
        XCTAssertEqual(m.fastLevel, 96.99, accuracy: 0.2)
    }

    func testEnergyAverage() {
        XCTAssertEqual(energyAverage([60.0, 60.0])!, 60, accuracy: 1e-9)
        // 50 and 70 average to about 67 dB, not 60.
        XCTAssertEqual(energyAverage([50.0, 70.0])!, 67.03, accuracy: 0.01)
        XCTAssertNil(energyAverage([Double]()))
    }
}
