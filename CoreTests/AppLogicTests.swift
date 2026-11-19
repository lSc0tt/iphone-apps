import XCTest

final class NoiseStatsTests: XCTestCase {
    func testExceedancesJoinShortGapsAndDropShortRuns() {
        //            0   1   2   3   4   5   6   7   8   9  10  11  12  13  14
        let leq: [Float] = [40, 60, 61, 40, 62, 40, 40, 40, 40, 40, 40, 63, 40, 40, 40]
        let lmax = leq.map { $0 + 5 }
        let e = NoiseStats.exceedances(leq: leq, lmax: lmax, threshold: 55, minDuration: 2, mergeGap: 2)
        // 1-2 and 4 join (gap of 1 second); 11 alone is too short.
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0].start, 1)
        XCTAssertEqual(e[0].duration, 4)
        XCTAssertEqual(e[0].peak, 67)
    }

    func testExceedanceAtTheEnd() {
        let leq: [Float] = [40, 40, 70, 70, 70]
        let e = NoiseStats.exceedances(leq: leq, lmax: leq, threshold: 65, minDuration: 3)
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0].start, 2)
        XCTAssertEqual(e[0].duration, 3)
        XCTAssertEqual(e[0].peak, 70)
        XCTAssertEqual(e[0].leq, 70, accuracy: 1e-9)
    }

    func testSummary() {
        var s = NoiseSession(start: Date(timeIntervalSince1970: 0), calibration: 100)
        s.leq = (0..<100).map { Float($0) }
        s.lmax = s.leq
        let sum = NoiseStats.summary(s, threshold: 90)!
        XCTAssertEqual(sum.lmax, 99)
        XCTAssertEqual(sum.secondsAbove, 10)
        XCTAssertEqual(sum.l10, 89.1, accuracy: 0.01)
        XCTAssertEqual(sum.l90, 9.9, accuracy: 0.01)
    }

    func testDownsample() {
        var s = NoiseSession(start: Date(), calibration: 0)
        s.leq = [50, 50, 70, 70, 60]
        s.lmax = [55, 55, 75, 75, 65]
        let d = NoiseStats.downsample(s, bucket: 2)
        XCTAssertEqual(d.count, 3)
        XCTAssertEqual(d[1].leq, 70, accuracy: 1e-6)
        XCTAssertEqual(d[2].max, 65)
    }

    func testClock() {
        XCTAssertEqual(clock(65), "1:05")
        XCTAssertEqual(clock(3723), "1:02:03")
    }
}

final class GigMathTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 21))!
    }

    func testIRSRatesByDate() {
        XCTAssertEqual(MileageRate.irs(on: day(2025, 12, 31), calendar: cal), 0.70)
        XCTAssertEqual(MileageRate.irs(on: day(2026, 6, 30), calendar: cal), 0.725)
        XCTAssertEqual(MileageRate.irs(on: day(2026, 7, 1), calendar: cal), 0.76)
        XCTAssertEqual(MileageRate.irs(on: day(2020, 1, 1), calendar: cal), 0.655)
        XCTAssertEqual(MileageRate.rate(on: day(2026, 7, 1), override: 0.5, calendar: cal), 0.5)
        XCTAssertEqual(MileageRate.rate(on: day(2026, 7, 1), override: 0, calendar: cal), 0.76)
    }

    func testTotals() {
        let gigs = [
            GigFigures(date: day(2026, 3, 1), venue: "A", address: "", pay: 200, expenses: 20, miles: 100, paid: true),
            GigFigures(date: day(2026, 8, 1), venue: "B", address: "", pay: 300, expenses: 0, miles: 100, paid: false),
        ]
        let t = GigMath.totals(gigs, calendar: cal)
        XCTAssertEqual(t.count, 2)
        XCTAssertEqual(t.income, 500)
        XCTAssertEqual(t.received, 200)
        XCTAssertEqual(t.owed, 300)
        XCTAssertEqual(t.mileageDeduction, 72.5 + 76, accuracy: 1e-9)
        XCTAssertEqual(t.net, 500 - 20 - 148.5, accuracy: 1e-9)
    }

    func testCSV() {
        let gigs = [
            GigFigures(date: day(2026, 8, 1), venue: "Joe's, Bar", address: "1 Main St", pay: 150, expenses: 0, miles: 12.34, paid: true, notes: "said \"great\""),
            GigFigures(date: day(2026, 1, 5), venue: "=HYPERLINK(1)", address: "", pay: 50, expenses: 5, miles: 0, paid: false),
        ]
        let lines = GigMath.csv(gigs, calendar: cal).components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], "Date,Venue,Address,Pay,Paid,Expenses,Miles,Rate per mile,Mileage deduction,Notes")
        XCTAssertEqual(lines[1], "2026-01-05,'=HYPERLINK(1),,50.00,No,5.00,0.0,0.725,0.00,")
        XCTAssertEqual(lines[2], "2026-08-01,\"Joe's, Bar\",1 Main St,150.00,Yes,0.00,12.3,0.760,9.38,\"said \"\"great\"\"\"")
        XCTAssertEqual(lines[3], "Total,2 gigs,,200.00,,5.00,12.3,,9.38,Net 185.62")
    }
}
