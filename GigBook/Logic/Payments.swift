import Foundation

// Payments between artists and venues, through Stripe Connect. Plain Foundation so the tests can
// run it on macOS; the Firebase and Stripe code is in GigBook/Market/PayBackend.swift and the
// server side is firebase/functions/payments.js.
//
// Money moves like this: the payer pays from their bank account (the default; cheap, clears in up
// to 4 business days) or by card or Apple Pay (instant) in Stripe's payment sheet; Stripe sends
// `amount` to the recipient's Stripe account and pays it out to their bank. The payer also covers
// the fees, so someone owed $300 gets $300.
//
// Firestore layout (written only by the Cloud Functions; firebase/firestore.rules blocks app writes):
//   payouts/{uid}     PayoutAccount   the user's Stripe account and whether it can be paid
//   payments/{id}     Payment         one payment (the ID is Stripe's PaymentIntent ID)

/// Fees, in cents. firebase/functions/payments.js uses the same numbers: change both together.
enum PayMath {
    /// Stripe's US card rate: 2.9% + 30¢.
    static let cardPermille = 29
    static let cardFixedCents = 30
    /// Stripe's bank payment (ACH Direct Debit) rate: 0.8%, at most $5.
    static let bankPermille = 8
    static let bankCapCents = 500
    /// Artist Sphere's own cut, paid by the payer on top of Stripe's fee. firebase/functions/common.js
    /// has the same numbers: change both together.
    /// Pay: 2.9% of the amount (in tenths of a percent), at most $75 a payment; over $15,000 the cap
    /// becomes 0.5%, so the cut always stays above Stripe's payout fee (0.25% + 25¢).
    static let platformPermille = 29
    static let platformCapCents = 7500
    static let platformFloorPermille = 5
    /// Tickets: 5% of the ticket prices plus 99¢ a ticket.
    static let ticketPermille = 50
    static let ticketFixedCents = 99

    static let minCents = 100            // $1
    static let maxCents = 1_000_000      // $10,000 by card
    static let bankMaxCents = 5_000_000  // $50,000 from a bank account

    struct Quote: Equatable {
        /// What the recipient gets.
        var amount: Int
        /// Artist Sphere's cut (what's left of `fee` after Stripe's fee).
        var platform: Int
        /// Stripe's fee plus Artist Sphere's cut: the service fee the payer sees.
        var fee: Int
        /// What the payer is charged.
        var total: Int
    }

    /// Artist Sphere's cut of a Pay payment.
    static func platformCut(_ amount: Int) -> Int {
        let cap = Swift.max(platformCapCents, (amount * platformFloorPermille + 500) / 1000)
        return Swift.min(cap, (amount * platformPermille + 500) / 1000)
    }

    /// A payment through the Pay tab by card (or Apple Pay).
    static func quote(_ amount: Int) -> Quote {
        charge(amount, platform: platformCut(amount))
    }

    /// A payment through the Pay tab from a bank account: Stripe takes 0.8% of the total, at most $5.
    static func bankQuote(_ amount: Int) -> Quote {
        let platform = platformCut(amount)
        let net = amount + platform
        var total = (net * 1000 + (1000 - bankPermille) - 1) / (1000 - bankPermille)
        if total - net > bankCapCents { total = net + bankCapCents }
        return Quote(amount: amount, platform: platform, fee: total - amount, total: total)
    }

    static func quote(_ amount: Int, method: PayMethod) -> Quote {
        method == .bank ? bankQuote(amount) : quote(amount)
    }

    static func max(for method: PayMethod) -> Int { method == .bank ? bankMaxCents : maxCents }

    /// A ticket order: `subtotal` is the ticket prices added up, `count` the number of tickets.
    static func ticketQuote(_ subtotal: Int, count: Int) -> Quote {
        charge(subtotal, platform: (subtotal * ticketPermille + 500) / 1000 + ticketFixedCents * count)
    }

    /// The total is the smallest charge that still leaves `amount` (plus Artist Sphere's cut) after Stripe's fee.
    static func charge(_ amount: Int, platform: Int) -> Quote {
        let net = amount + platform + cardFixedCents
        // ceil(net / (1 - 0.029)) in whole cents.
        let total = (net * 1000 + (1000 - cardPermille) - 1) / (1000 - cardPermille)
        return Quote(amount: amount, platform: platform, fee: total - amount, total: total)
    }

    static func cents(_ dollars: Double) -> Int {
        guard dollars.isFinite else { return 0 }
        return Int((dollars * 100).rounded())
    }

    static func dollars(_ cents: Int) -> Double { Double(cents) / 100 }

    /// Why this amount can't be sent this way, or nil if it's fine.
    static func problem(_ cents: Int, method: PayMethod = .card) -> String? {
        if cents < minCents { return "The smallest payment is \(format(minCents))." }
        if method == .card && cents > maxCents && cents <= bankMaxCents {
            return "Card payments go up to \(format(maxCents)). Pay from a bank account for up to \(format(bankMaxCents))."
        }
        let most = max(for: method)
        if cents > most { return "The largest payment is \(format(most)). Split it into more than one." }
        return nil
    }

    /// The venue fee as one published rule, built from the constants above so it can't drift from them.
    static var feeRule: String {
        let pct = { (permille: Int) in permille % 10 == 0 ? "\(permille / 10)%" : "\(permille / 10).\(permille % 10)%" }
        return "Artists keep 100%. The venue pays a service fee on top: Artist Sphere's \(pct(platformPermille)) "
            + "(at most \(format(platformCapCents)) a gig) plus payment processing, which is \(pct(bankPermille)) "
            + "(at most \(format(bankCapCents))) from a bank account or \(pct(cardPermille)) + \(cardFixedCents)¢ by card."
    }

    /// Payments are in US dollars whatever the phone's region.
    static func format(_ cents: Int) -> String { dollars(cents).formatted(.currency(code: "USD")) }
}

/// How a payment is paid. The fees differ, so the payer picks before paying.
enum PayMethod: String, Codable, CaseIterable, Hashable {
    /// ACH Direct Debit from a US bank account: Stripe takes 0.8% (at most $5); clears in up to 4 business days.
    case bank
    /// Card or Apple Pay: Stripe takes 2.9% + 30¢; instant.
    case card

    var label: String { self == .bank ? "Bank account" : "Card or Apple Pay" }
}

enum PaymentStatus: String, Codable, CaseIterable {
    /// `processing`: a bank payment that's been sent and is clearing.
    case pending, processing, succeeded, failed, canceled, refunded, disputed

    var label: String {
        switch self {
        case .pending: return "Not finished"
        case .processing: return "On its way"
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
    /// Missing on payments made before bank payments existed (they were all card).
    var method: PayMethod?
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
            // Recipients saw a bank payment "on its way", so they see it fail too.
            case .failed: return p.from == me || p.method == .bank
            case .processing: return true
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

/// Who pays whom. Venues pay the artists they book; artists are the ones getting paid, and fans only
/// buy tickets. firebase/functions/payments.js (paymentsCreate) checks the same.
enum PayRules {
    static func canPay(_ role: Role?) -> Bool { role?.books ?? false }
    static func canBePaid(_ role: Role?) -> Bool { role == .artist }
    /// Sets up payouts (a Stripe account) to receive booking payments or ticket money.
    static func getsPaid(_ role: Role?) -> Bool { role == .artist || role == .venue }
}

enum PayPeople {
    /// Artists a venue has booked or messaged: most recent first, one entry each, nobody blocked,
    /// never me. Empty for anyone who isn't a venue (PayRules).
    static func from(bookings: [Booking], chats: [Chat], me: String, myRole: Role, blocked: Set<String>) -> [PayPerson] {
        guard PayRules.canPay(myRole) else { return [] }
        var out: [(PayPerson, Date)] = []
        func add(_ p: PayPerson, _ at: Date) {
            guard !p.uid.isEmpty, p.uid != me, !blocked.contains(p.uid), !p.name.trimmed.isEmpty,
                  PayRules.canBePaid(p.role) else { return }
            if let i = out.firstIndex(where: { $0.0.uid == p.uid }) {
                if out[i].1 < at { out[i].1 = at }
                if out[i].0.photoURL.isEmpty { out[i].0.photoURL = p.photoURL }
            } else {
                out.append((p, at))
            }
        }
        // Bookings are always between an artist and a venue, so a venue's other side is the artist.
        for b in bookings where b.venueId == me {
            add(PayPerson(uid: b.artistId, name: b.artistName, role: .artist), b.updatedAt)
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
