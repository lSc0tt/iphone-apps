import Foundation

/// The numbers of one gig, separate from the SwiftData model so they're easy to test.
struct GigFigures: Equatable {
    var date: Date
    var venue: String
    var address: String
    var pay: Double
    var expenses: Double
    var miles: Double
    var paid: Bool
    var notes: String = ""
    var status: GigStatus = .confirmed
}

struct GigTotals: Equatable {
    var count = 0
    var income = 0.0
    var received = 0.0
    var owed = 0.0
    var expenses = 0.0
    var miles = 0.0
    var mileageDeduction = 0.0
    /// Income minus expenses minus the mileage deduction.
    var net: Double { income - expenses - mileageDeduction }
}

enum MileageRate {
    /// IRS business standard mileage rates, USD per mile, from the day each started.
    /// 2026 changed mid-year (72.5¢ to 76¢ on July 1). Add each new year's rate here.
    static let irsTable: [(start: Int, rate: Double)] = [
        (2023_01_01, 0.655),
        (2024_01_01, 0.67),
        (2025_01_01, 0.70),
        (2026_01_01, 0.725),
        (2026_07_01, 0.76),
    ]

    static func irs(on date: Date, calendar: Calendar = .current) -> Double {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let key = (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
        return irsTable.last { $0.start <= key }?.rate ?? irsTable[0].rate
    }

    /// The user's own rate when set, otherwise the IRS rate for that day.
    static func rate(on date: Date, override: Double?, calendar: Calendar = .current) -> Double {
        if let o = override, o > 0 { return o }
        return irs(on: date, calendar: calendar)
    }
}

enum GigMath {
    static func totals(_ gigs: [GigFigures], rateOverride: Double? = nil, calendar: Calendar = .current) -> GigTotals {
        var t = GigTotals()
        for g in gigs where g.status.counts {
            t.count += 1
            t.income += g.pay
            if g.paid { t.received += g.pay } else { t.owed += g.pay }
            t.expenses += g.expenses
            t.miles += g.miles
            t.mileageDeduction += g.miles * MileageRate.rate(on: g.date, override: rateOverride, calendar: calendar)
        }
        return t
    }

    /// A spreadsheet of the confirmed gigs, oldest first, with a totals row.
    static func csv(_ gigs: [GigFigures], rateOverride: Double? = nil, calendar: Calendar = .current) -> String {
        let gigs = gigs.filter(\.status.counts)
        let day = DateFormatter()
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let money = { (v: Double) in String(format: "%.2f", v) }

        var rows = [["Date", "Venue", "Address", "Pay", "Paid", "Expenses", "Miles", "Rate per mile", "Mileage deduction", "Notes"]]
        for g in gigs.sorted(by: { $0.date < $1.date }) {
            let rate = MileageRate.rate(on: g.date, override: rateOverride, calendar: calendar)
            rows.append([day.string(from: g.date), g.venue, g.address, money(g.pay), g.paid ? "Yes" : "No",
                         money(g.expenses), String(format: "%.1f", g.miles), String(format: "%.3f", rate),
                         money(g.miles * rate), g.notes])
        }
        let t = totals(gigs, rateOverride: rateOverride, calendar: calendar)
        rows.append(["Total", "\(t.count) gigs", "", money(t.income), "", money(t.expenses),
                     String(format: "%.1f", t.miles), "", money(t.mileageDeduction), "Net \(money(t.net))"])
        return rows.map { $0.map(csvField).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    static func csvField(_ s: String) -> String {
        // Quote fields with commas, quotes or line breaks; and neutralize spreadsheet formulas.
        var v = s
        if let f = v.first, "=+-@".contains(f), Double(v) == nil { v = "'" + v }
        guard v.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return v }
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
