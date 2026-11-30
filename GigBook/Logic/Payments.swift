import Foundation

// Payments between artists and venues, through Stripe Connect. Plain Foundation so the tests can
// run it on macOS; the Firebase and Stripe code is in GigBook/Market/PayBackend.swift and the
// server side is firebase/functions/payments.js.
//
// Money moves like this: the payer pays by card or Apple Pay in Stripe's payment sheet; Stripe
// sends `amount` to the recipient's Stripe account and pays it out to their bank. The payer also
// covers the card processing fee, so someone owed $300 gets $300.
//
// Firestore layout (written only by the Cloud Functions; firebase/firestore.rules blocks app writes):
//   payouts/{uid}     PayoutAccount   the user's Stripe account and whether it can be paid
//   payments/{id}     Payment         one payment (the ID is Stripe's PaymentIntent ID)

/// Fees, in cents. firebase/functions/payments.js uses the same numbers: change both together.
enum PayMath {
    /// Stripe's US card rate: 2.9% + 30¢.
    static let cardPermille = 29
    static let cardFixedCents = 30
    /// Artist Sphere's own cut, in percent. 0 for now.
    static let platformPercent = 0

    static let minCents = 100            // $1
    static let maxCents = 1_000_000      // $10,000

    struct Quote: Equatable {
        /// What the recipient gets.
        var amount: Int
        /// Card processing plus Artist Sphere's cut.
        var fee: Int
        /// What the payer is charged.
        var total: Int
    }

    /// The total is the smallest charge that still leaves `amount` (plus Artist Sphere's cut) after Stripe's fee.
    static func quote(_ amount: Int) -> Quote {
        let platform = (amount * platformPercent + 50) / 100
        let net = amount + platform + cardFixedCents
        // ceil(net / (1 - 0.029)) in whole cents.
        let total = (net * 1000 + (1000 - cardPermille) - 1) / (1000 - cardPermille)
        return Quote(amount: amount, fee: total - amount, total: total)
    }

    static func cents(_ dollars: Double) -> Int {
        guard dollars.isFinite else { return 0 }
        return Int((dollars * 100).rounded())
    }

    static func dollars(_ cents: Int) -> Double { Double(cents) / 100 }

    /// Why this amount can't be sent, or nil if it's fine.
    static func problem(_ cents: Int) -> String? {
        if cents < minCents { return "The smallest payment is \(format(minCents))." }
        if cents > maxCents { return "The largest payment is \(format(maxCents)). Split it into more than one." }
        return nil
    }

    /// Payments are in US dollars whatever the phone's region.
    static func format(_ cents: Int) -> String { dollars(cents).formatted(.currency(code: "USD")) }
}

enum PaymentStatus: String, Codable, CaseIterable {
    case pending, succeeded, failed, canceled, refunded, disputed

    var label: String {
        switch self {
        case .pending: return "Not finished"
        case .succeeded: return "Paid"
        case .failed: return "Failed"
        case .canceled: return "Canceled"
        case .refunded: return "Refunded"
        case .disputed: return "Disputed"
        }
    }
}

struct Payment: Codable, Equatable, Identifiable {
    var id: String = ""
    var from: String
    var to: String
    var fromName: String = ""
    var toName: String = ""
    var fromRole: Role
    var toRole: Role
    /// Both user IDs, for the "my payments" query.
    var participants: [String] = []
    /// Cents. `amount` is what the recipient gets; `total` is what the payer was charged.
    var amount: Int
    var fee: Int = 0
    var total: Int = 0
    var currency: String = "usd"
    var note: String = ""
    /// The booking this pays for, or "".
    var bookingId: String = ""
    var status: PaymentStatus = .pending
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    static let noteLength = 200

    func sent(by me: String) -> Bool { from == me }
    func otherName(of me: String) -> String { me == from ? toName : fromName }
    func other(of me: String) -> String { me == from ? to : from }
}

enum PaymentList {
    /// An unfinished payment (the payer closed the sheet) shows to the payer for an hour, then goes.
    static let pendingShown: TimeInterval = 3600

    /// What to list, newest first. Recipients only see money that actually moved.
    static func visible(_ list: [Payment], me: String, blocked: Set<String>, now: Date = Date()) -> [Payment] {
        list.filter { p in
            guard p.from == me || p.to == me, !blocked.contains(p.other(of: me)) else { return false }
            switch p.status {
            case .canceled: return false
            case .pending: return p.from == me && now.timeIntervalSince(p.createdAt) < pendingShown
            case .failed: return p.from == me
            case .succeeded, .refunded, .disputed: return true
            }
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    /// Cents received through Artist Sphere for one booking.
    static func paidCents(_ list: [Payment], booking: String, to me: String) -> Int {
        guard !booking.isEmpty else { return 0 }
        return list.filter { $0.bookingId == booking && $0.to == me && $0.status == .succeeded }.reduce(0) { $0 + $1.amount }
    }

    /// Received and sent in a year, in cents (what changed hands, not the fees).
    static func totals(_ list: [Payment], me: String, year: Int, calendar: Calendar = .current) -> (received: Int, sent: Int) {
        var r = 0, s = 0
        for p in list where p.status == .succeeded && calendar.component(.year, from: p.createdAt) == year {
            if p.to == me { r += p.amount }
            if p.from == me { s += p.amount }
        }
        return (r, s)
    }
}

/// Someone you can pay: the other side of your bookings and chats.
struct PayPerson: Equatable, Hashable, Identifiable {
    var uid: String
    var name: String
    var role: Role
    var photoURL: String = ""

    var id: String { uid }
}

enum PayPeople {
    /// Most recent first, one entry each, nobody blocked, never me.
    static func from(bookings: [Booking], chats: [Chat], me: String, myRole: Role, blocked: Set<String>) -> [PayPerson] {
        var out: [(PayPerson, Date)] = []
        func add(_ p: PayPerson, _ at: Date) {
            guard !p.uid.isEmpty, p.uid != me, !blocked.contains(p.uid), !p.name.trimmed.isEmpty else { return }
            if let i = out.firstIndex(where: { $0.0.uid == p.uid }) {
                if out[i].1 < at { out[i].1 = at }
                if out[i].0.photoURL.isEmpty { out[i].0.photoURL = p.photoURL }
            } else {
                out.append((p, at))
            }
        }
        // Bookings are always between an artist and a venue, so the other side is the other role.
        let otherRole: Role = myRole == .artist ? .venue : .artist
        for b in bookings where b.venueId == me || b.artistId == me {
            add(PayPerson(uid: b.otherParty(of: me), name: b.otherName(of: me), role: otherRole), b.updatedAt)
        }
        for c in chats where c.members.contains(me) && !c.isEmpty {
            add(PayPerson(uid: c.other(of: me), name: c.otherName(of: me), role: c.otherRole(of: me), photoURL: c.otherPhoto(of: me)), c.lastAt)
        }
        return out.sorted { $0.1 > $1.1 }.map(\.0)
    }
}

/// Where the user's own Stripe account stands.
struct PayoutAccount: Codable, Equatable {
    var accountId: String = ""
    /// Stripe can send them money.
    var ready: Bool = false
    /// They've filled in Stripe's form (it may still be under review).
    var detailsSubmitted: Bool = false

    enum Stage: Equatable { case none, unfinished, ready }

    var stage: Stage {
        if ready { return .ready }
        return accountId.isEmpty ? .none : .unfinished
    }
}
