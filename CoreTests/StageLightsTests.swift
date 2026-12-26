import XCTest

/// The same numbers as the web (test/stage.test.ts) and Android (StageLightsTest.kt): the three
/// apps must draw the same stage lights for the same name.
final class StageLightsTests: XCTestCase {
    private func check(_ seed: String, _ expected: [(Double, Double, Double, UInt32, Double)]) {
        let got = StageLights.lights(seed)
        XCTAssertEqual(got.count, expected.count, seed)
        for (g, e) in zip(got, expected) {
            XCTAssertEqual(g.x, e.0, accuracy: 1e-6, seed)
            XCTAssertEqual(g.y, e.1, accuracy: 1e-6, seed)
            XCTAssertEqual(g.radius, e.2, accuracy: 1e-6, seed)
            XCTAssertEqual(g.color, e.3, seed)
            XCTAssertEqual(g.opacity, e.4, accuracy: 1e-9, seed)
        }
    }

    func testMatchesTheOtherApps() {
        check("Neon Avenue (Demo)", [(0.320911, 0.108648, 0.69759, 0xFF2E93, 0.9), (0.630345, 0.457776, 0.483926, 0xFF6FB5, 0.7),
                                     (0.57424, 0.943324, 0.426839, 0x00E5FF, 0.55)])
        check("Night Shift Records (Demo)", [(0.332643, 0.322522, 0.748853, 0xFF6FB5, 0.9), (0.587752, 0.509405, 0.558891, 0xFF6FB5, 0.7)])
        check("", [(0.23219, 0.158551, 0.716747, 0xFF1FD2, 0.9), (0.56014, 0.370864, 0.656286, 0xFF2E93, 0.7),
                   (0.312467, 0.922796, 0.508517, 0x00E5FF, 0.55)])
    }

    func testCaseAndSpacesDontMatter() {
        XCTAssertEqual(StageLights.lights("  NEON avenue (demo) "), StageLights.lights("Neon Avenue (Demo)"))
    }
}
