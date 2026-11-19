import Foundation

/// One second-order IIR section (transposed direct form II), with a0 normalized to 1.
struct Biquad {
    var b0, b1, b2, a1, a2: Double
    private var z1 = 0.0, z2 = 0.0

    init(_ b0: Double, _ b1: Double, _ b2: Double, _ a1: Double, _ a2: Double) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }

    @inline(__always)
    mutating func step(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    mutating func reset() {
        z1 = 0
        z2 = 0
    }

    /// Bilinear transform of the analog section (b.0 s² + b.1 s + b.2) / (a.0 s² + a.1 s + a.2).
    static func bilinear(b: (Double, Double, Double), a: (Double, Double, Double), rate: Double) -> Biquad {
        let c = 2 * rate, c2 = c * c
        let n0 = b.0 * c2 + b.1 * c + b.2, n1 = 2 * (b.2 - b.0 * c2), n2 = b.0 * c2 - b.1 * c + b.2
        let d0 = a.0 * c2 + a.1 * c + a.2, d1 = 2 * (a.2 - a.0 * c2), d2 = a.0 * c2 - a.1 * c + a.2
        return Biquad(n0 / d0, n1 / d0, n2 / d0, d1 / d0, d2 / d0)
    }

    /// Gain, as a linear factor, at a frequency.
    func gain(at frequency: Double, rate: Double) -> Double {
        let w = 2 * Double.pi * frequency / rate
        let (c1, s1, c2, s2) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        return (nr * nr + ni * ni).squareRoot() / (dr * dr + di * di).squareRoot()
    }
}

/// Power (mean square) to dB, with a floor so silence doesn't become -infinity.
@inline(__always)
func powerToDB(_ p: Double) -> Double { 10 * log10(max(p, 1e-20)) }

/// Linear amplitude to dB.
@inline(__always)
func ampToDB(_ a: Double) -> Double { 20 * log10(max(a, 1e-10)) }
