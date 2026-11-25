import Foundation

/// Whether a gig is happening. Only confirmed gigs count toward money totals and the tax export.
enum GigStatus: String, CaseIterable, Codable {
    case hold, confirmed, cancelled

    var label: String {
        switch self {
        case .hold: return "Hold"
        case .confirmed: return "Confirmed"
        case .cancelled: return "Cancelled"
        }
    }

    var counts: Bool { self == .confirmed }
}

/// The parts of a gig that go on the day sheet, separate from the SwiftData model for the tests.
struct GigDetails: Equatable {
    var venue: String
    var address: String = ""
    /// When the set starts.
    var start: Date
    var loadIn: Date? = nil
    var setMinutes: Int = 0
    var contactName: String = ""
    var contactPhone: String = ""
    var contactEmail: String = ""
    var setlist: String = ""
    var notes: String = ""
}

/// When to remind: before the gig, and the day after if it still isn't paid.
struct ReminderPlan: Equatable {
    var dayOf: Date?
    var payChase: Date?
}

enum GigPlan {
    /// How far ahead of load-in (or the set, when there's no load-in) the day-of reminder goes off.
    static let dayOfLead: TimeInterval = 2 * 3600

    static func reminders(start: Date, loadIn: Date?, status: GigStatus, pay: Double, paid: Bool,
                          now: Date, calendar: Calendar = .current) -> ReminderPlan {
        guard status == .confirmed else { return ReminderPlan() }
        var plan = ReminderPlan()
        let first = min(loadIn ?? start, start)
        let dayOf = first.addingTimeInterval(-dayOfLead)
        if dayOf > now { plan.dayOf = dayOf }
        if pay > 0, !paid,
           let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)),
           let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: next),
           noon > now {
            plan.payChase = noon
        }
        return plan
    }

    /// "45 min", "2 h", "1 h 30 min".
    static func setLength(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// Plain text for bandmates: where, when and who to ask for. Pay is left out on purpose.
    static func daySheet(_ g: GigDetails, calendar: Calendar = .current, locale: Locale = .current) -> String {
        func formatter(_ template: String) -> DateFormatter {
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.locale = locale
            f.setLocalizedDateFormatFromTemplate(template)
            return f
        }
        let day = formatter("EEEMMMdyyyy")
        let time = formatter("jmm")
        let t = { (d: Date) in time.string(from: d) }

        var lines = [g.venue.isEmpty ? "Gig" : g.venue, day.string(from: g.start)]
        if !g.address.isEmpty { lines.append(g.address) }
        if let l = g.loadIn { lines.append("Load-in \(t(l))") }
        if g.setMinutes > 0 {
            let end = g.start.addingTimeInterval(TimeInterval(g.setMinutes * 60))
            lines.append("Set \(t(g.start))-\(t(end)) (\(setLength(g.setMinutes)))")
        } else {
            lines.append("Set \(t(g.start))")
        }
        let contact = [g.contactName, g.contactPhone, g.contactEmail]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !contact.isEmpty { lines.append("Contact: " + contact.joined(separator: " · ")) }
        for (title, body) in [("Setlist", g.setlist), ("Notes", g.notes)] {
            let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if !b.isEmpty { lines += ["", title, b] }
        }
        // Newer ICU puts a narrow no-break space before AM/PM; plain spaces paste better everywhere.
        return lines.joined(separator: "\n").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// A tel: or sms: link from a typed phone number, or nil if it isn't one.
    static func phoneURL(_ s: String, scheme: String = "tel") -> URL? {
        let digits = s.filter { $0.isASCII && $0.isNumber }
        guard digits.count >= 3 else { return nil }
        let plus = s.trimmingCharacters(in: .whitespaces).hasPrefix("+") ? "+" : ""
        return URL(string: "\(scheme):\(plus)\(digits)")
    }

    /// A mailto: link, or nil if it doesn't look like an email address.
    static func emailURL(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("@"), !t.contains(where: \.isWhitespace) else { return nil }
        return URL(string: "mailto:\(t)")
    }
}
