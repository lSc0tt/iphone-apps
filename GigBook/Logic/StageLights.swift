import Foundation

/// Stage-light artwork: what shows wherever a profile has no photo (avatars, covers, list
/// thumbnails), from the redesign (branding/redesign/board.png). Two or three soft coloured lights
/// on near-black, placed by a hash of the name, so each profile always gets the same art and no two
/// look quite alike. The web (src/logic/stage.ts) and Android (logic/StageLights.kt) use the same
/// recipe and must give identical lights for the same name (CoreTests/StageLightsTests.swift).
struct StageLight: Equatable {
    /// Centre, 0 to 1 across and down.
    var x: Double
    var y: Double
    /// Radius as a share of the artwork's longer side.
    var radius: Double
    /// 0xRRGGBB
    var color: UInt32
    var opacity: Double
}

enum StageLights {
    /// The near-black the lights glow on.
    static let background: UInt32 = 0x070306
    private static let pinks: [UInt32] = [0xFF2E93, 0xFF6FB5, 0xFF1FD2]
    private static let cyan: UInt32 = 0x00E5FF

    static func lights(_ seed: String) -> [StageLight] {
        // FNV-1a over the name's UTF-8 bytes, then xorshift32 for the numbers.
        var h: UInt32 = 2_166_136_261
        for b in seed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8 {
            h ^= UInt32(b)
            h = h &* 16_777_619
        }
        if h == 0 { h = 1 }
        func next() -> Double {
            h ^= h << 13
            h ^= h >> 17
            h ^= h << 5
            return Double(h) / 4_294_967_296
        }
        func pink() -> UInt32 { pinks[Int(next() * 3) % 3] }
        var out: [StageLight] = []
        do {
            let x = 0.15 + 0.3 * next(), y = 0.05 + 0.35 * next(), r = 0.55 + 0.25 * next(), c = pink()
            out.append(StageLight(x: x, y: y, radius: r, color: c, opacity: 0.9))
        }
        do {
            let x = 0.55 + 0.3 * next(), y = 0.15 + 0.4 * next(), r = 0.45 + 0.25 * next(), c = pink()
            out.append(StageLight(x: x, y: y, radius: r, color: c, opacity: 0.7))
        }
        if next() < 0.5 {
            let x = 0.3 + 0.4 * next(), y = 0.75 + 0.2 * next(), r = 0.35 + 0.2 * next()
            out.append(StageLight(x: x, y: y, radius: r, color: cyan, opacity: 0.55))
        }
        return out
    }
}
