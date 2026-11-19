import Foundation

/// BS.1770 K-weighting (high shelf + RLB high-pass) for any sample rate. The formulas are
/// libebur128's; at 48 kHz they give exactly BS.1770's published coefficients.
struct KWeighting {
    private var shelf: Biquad
    private var highPass: Biquad

    init(rate: Double) {
        var f0 = 1681.974450955533
        let g = 3.999843853973347
        var q = 0.7071752369554196
        var k = tan(Double.pi * f0 / rate)
        let vh = pow(10, g / 20), vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        shelf = Biquad((vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0,
                       2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
        f0 = 38.13547087602444
        q = 0.5003270373238773
        k = tan(Double.pi * f0 / rate)
        let d = 1 + k / q + k * k
        highPass = Biquad(1, -2, 1, 2 * (k * k - 1) / d, (1 - k / q + k * k) / d)
    }

    @inline(__always)
    mutating func step(_ x: Double) -> Double { highPass.step(shelf.step(x)) }

    func gain(at f: Double, rate: Double) -> Double { shelf.gain(at: f, rate: rate) * highPass.gain(at: f, rate: rate) }
}

/// IEC 61672 A-weighting as three biquads (bilinear transform, poles pre-warped), 0 dB at 1 kHz.
/// Within about 0.6 dB of the standard up to 10 kHz at 44.1/48 kHz: fine for an estimate.
struct AWeighting {
    private var sections: [Biquad]
    private let scale: Double

    init(rate: Double) {
        let w = { (f: Double) in 2 * rate * tan(Double.pi * f / rate) }
        let w1 = w(20.598997), w2 = w(107.65265), w3 = w(737.86223), w4 = w(12194.217)
        let s: [Biquad] = [
            .bilinear(b: (1, 0, 0), a: (1, 2 * w1, w1 * w1), rate: rate),
            .bilinear(b: (1, 0, 0), a: (1, w2 + w3, w2 * w3), rate: rate),
            .bilinear(b: (0, 0, 1), a: (1, 2 * w4, w4 * w4), rate: rate),
        ]
        sections = s
        scale = 1 / s.reduce(1.0) { $0 * $1.gain(at: 1000, rate: rate) }
    }

    @inline(__always)
    mutating func step(_ x: Double) -> Double {
        var y = x * scale
        for i in sections.indices { y = sections[i].step(y) }
        return y
    }

    func gain(at f: Double, rate: Double) -> Double { scale * sections.reduce(1.0) { $0 * $1.gain(at: f, rate: rate) } }
}
