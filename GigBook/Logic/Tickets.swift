import Foundation

// Tickets: artists and venues sell tickets to their own events. Fans buy on the website
// (artistsphere.app/e/<event>), with no app or account; the host scans the QR codes at the door
// in the app. Plain Foundation so the tests can run it on macOS; the Firebase code is in
// GigBook/Market/TicketsBackend.swift and the server is firebase/functions/tickets.js.
//
// Money moves the same way as Pay: the buyer pays the ticket prices plus a service fee (Stripe's card
// fee + Artist Sphere's 5% + 99¢ a ticket, PayMath.ticketQuote on the order), and the host gets the full ticket price.
//
// Firestore layout (written only by the Cloud Functions; firebase/firestore.rules blocks app writes):
//   events/{id}                  EventListing  anyone signed in reads (shown on profiles)
//   events/{id}/tickets/{code}   Ticket        the host reads (the ID is the QR code's secret)
//   ticketOrders/{id}            TicketOrder   the host reads (their guest list)

/// Limits. firebase/functions/tickets.js checks the same ones: change both together.
enum TicketRules {
    static let titleLength = 100
    static let detailsLength = 2000
    static let tierNameLength = 60
    static let tierDetailsLength = 200
    static let maxTiers = 8
    static let minPrice = 100            // $1
    static let maxPrice = 100_000        // $1,000
    static let maxCapacity = 100_000
    static let maxPerOrder = 10
    static let maxDaysAhead = 730

    static let site = "https://artistsphere.app"
}

enum EventStatus: String, Codable, CaseIterable, Hashable {
    case onSale, paused, cancelled

    var label: String {
        switch self {
        case .onSale: return "On sale"
        case .paused: return "Sales paused"
        case .cancelled: return "Cancelled"
        }
    }
}

/// One kind of ticket: General admission, VIP, Early bird...
struct TicketTier: Codable, Equatable, Hashable, Identifiable {
    var id: String = TicketTier.newId()
    var name: String = ""
    /// Cents.
    var price: Int = 0
    /// How many are for sale.
    var capacity: Int = 100
    var details: String = ""

    /// Letters and digits only (the server's rule), unique enough to never clash within an event.
    static func newId() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }
}

struct EventListing: Codable, Equatable, Hashable, Identifiable {
    var id: String = ""
    var hostId: String = ""
    var hostRole: Role = .artist
    var hostName: String = ""
    var hostPhotoURL: String = ""
    var title: String = ""
    var details: String = ""
    var startsAt: Date = EventListing.nextSaturdayNight()
    /// The host's time zone when they saved it, so the website shows the local time.
    var timeZone: String = TimeZone.current.identifier
    var place: PostPlace = PostPlace()
    var tiers: [TicketTier] = [TicketTier(name: "General admission", price: 2000)]
    /// Per tier ID: tickets paid for, and tickets held by people checking out right now.
    var sold: [String: Int] = [:]
    var held: [String: Int] = [:]
    var status: EventStatus = .onSale
    var createdAt: Date?
    var updatedAt: Date?

    static func nextSaturdayNight(after now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: 20, minute: 0, weekday: 7), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(7 * 86400)
    }

    func sold(_ tier: TicketTier) -> Int { sold[tier.id] ?? 0 }
    func held(_ tier: TicketTier) -> Int { held[tier.id] ?? 0 }
    func left(_ tier: TicketTier) -> Int { max(0, tier.capacity - sold(tier) - held(tier)) }
    /// A tier's capacity can't go below what's sold or being bought.
    func minimumCapacity(_ tier: TicketTier) -> Int { sold(tier) + held(tier) }

    var ticketsSold: Int { tiers.reduce(0) { $0 + sold($1) } }
    var capacity: Int { tiers.reduce(0) { $0 + $1.capacity } }
    var ticketsLeft: Int { tiers.reduce(0) { $0 + left($1) } }
    var lowestPrice: Int? { tiers.map(\.price).min() }

    func isPast(now: Date = Date()) -> Bool { startsAt < now }
    var isCancelled: Bool { status == .cancelled }
    func canBuy(now: Date = Date()) -> Bool { status == .onSale && !isPast(now: now) && ticketsLeft > 0 }

    /// The page fans buy on.
    var webURL: URL? { id.isEmpty ? nil : URL(string: "\(TicketRules.site)/e/\(id)") }

    /// What one ticket of this tier costs the buyer with every fee. Ticket prices are shown this
    /// way (the FTC's fee rule for live-event tickets).
    static func allIn(_ price: Int) -> Int { PayMath.ticketQuote(price, count: 1).total }

    /// "From $22.96 incl. fees", or "$22.96 incl. fees" when every ticket costs the same.
    var priceLabel: String {
        let prices = Set(tiers.map(\.price))
        guard let low = prices.min() else { return "" }
        let shown = "\(PayMath.format(EventListing.allIn(low))) incl. fees"
        return prices.count == 1 ? shown : "From \(shown)"
    }

    /// What's wrong before saving, in the words the server would use. Empty means it can be saved.
    func problems(now: Date = Date()) -> [String] {
        var out: [String] = []
        if title.trimmed.isEmpty { out.append("Give the event a name.") }
        // Saved events can keep a date that has passed; new ones can't start in the past.
        if id.isEmpty && startsAt <= now { out.append("The event has to be in the future.") }
        if startsAt > now.addingTimeInterval(Double(TicketRules.maxDaysAhead) * 86400) {
            out.append("Events can be up to two years ahead.")
        }
        if !place.isValid { out.append("Pick where it is on Apple Maps.") }
        if tiers.isEmpty { out.append("Add at least one kind of ticket.") }
        if tiers.count > TicketRules.maxTiers { out.append("Up to \(TicketRules.maxTiers) kinds of ticket.") }
        for t in tiers {
            let name = t.name.trimmed.isEmpty ? "A ticket" : t.name.trimmed
            if t.name.trimmed.isEmpty { out.append("Every kind of ticket needs a name, like General admission.") }
            if t.price < TicketRules.minPrice || t.price > TicketRules.maxPrice {
                out.append("\(name): tickets are \(PayMath.format(TicketRules.minPrice)) to \(PayMath.format(TicketRules.maxPrice)).")
            }
            if t.capacity < 1 || t.capacity > TicketRules.maxCapacity {
                out.append("\(name): how many are for sale? (1 to \(TicketRules.maxCapacity.formatted()))")
            } else if t.capacity < minimumCapacity(t) {
                out.append("\(name): \(minimumCapacity(t)) have already gone, so there must be at least that many.")
            }
        }
        return out
    }

    /// A tier can be removed only if nobody has bought (or is buying) it.
    func canRemove(_ tier: TicketTier) -> Bool { minimumCapacity(tier) == 0 }

    /// What eventsSave expects.
    var payload: [String: Any] {
        var d: [String: Any] = [
            "title": title.clipped(TicketRules.titleLength),
            "details": details.clipped(TicketRules.detailsLength),
            "startsAt": Int((startsAt.timeIntervalSince1970 * 1000).rounded()),
            "timeZone": timeZone,
            "place": [
                "name": place.name.clipped(120),
                "address": place.address.clipped(300),
                "city": place.city.clipped(80),
                "latitude": place.latitude,
                "longitude": place.longitude,
            ],
            "tiers": tiers.map { t -> [String: Any] in
                ["id": t.id, "name": t.name.clipped(TicketRules.tierNameLength), "price": t.price,
                 "capacity": t.capacity, "details": t.details.clipped(TicketRules.tierDetailsLength)]
            },
            "status": status.rawValue,
        ]
        if !id.isEmpty { d["id"] = id }
        return d
    }
}

enum OrderStatus: String, Codable, Hashable {
    case pending, paid, expired, failed, refunded, disputed

    var label: String {
        switch self {
        case .pending: return "Checking out"
        case .paid: return "Paid"
        case .expired, .failed: return "Not finished"
        case .refunded: return "Refunded"
        case .disputed: return "Disputed"
        }
    }
}

struct OrderLine: Codable, Equatable, Hashable {
    var tierId: String
    var name: String
    var price: Int
    var qty: Int
}

/// One purchase on the website. The host sees these as the guest list.
struct TicketOrder: Codable, Equatable, Hashable, Identifiable {
    var id: String = ""
    var eventId: String = ""
    var hostId: String = ""
    var name: String = ""
    var email: String = ""
    var lines: [OrderLine] = []
    var count: Int = 0
    /// Cents: what the host gets, the service fee (paid by the buyer), and what the buyer paid.
    var subtotal: Int = 0
    var fee: Int = 0
    var total: Int = 0
    var status: OrderStatus = .pending
    var createdAt: Date?
    var paidAt: Date?

    /// "2 × General admission, 1 × VIP"
    var summary: String { lines.map { "\($0.qty) × \($0.name)" }.joined(separator: ", ") }
}

enum TicketStatus: String, Codable, Hashable {
    case valid, used, void
}

struct Ticket: Codable, Equatable, Hashable, Identifiable {
    /// The secret in the QR code.
    var id: String = ""
    var eventId: String = ""
    var orderId: String = ""
    var tierId: String = ""
    var tierName: String = ""
    var holderName: String = ""
    /// Ticket `n` of `of` in its order.
    var n: Int = 1
    var of: Int = 1
    var status: TicketStatus = .valid
    var usedAt: Date?
}

/// What a ticket's QR code says: "ASTIX1:<event id>:<secret>". functions/tickets.js writes it.
enum TicketCode {
    static let prefix = "ASTIX1"

    static func parse(_ text: String) -> (eventId: String, code: String)? {
        let parts = text.trimmed.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0] == prefix else { return nil }
        let event = parts[1], code = parts[2]
        guard (1...40).contains(event.count), event.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }),
              code.count == 32, code.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        return (event, code)
    }

    static func make(eventId: String, code: String) -> String { "\(prefix):\(eventId):\(code)" }
}

/// What happened when a ticket was scanned at the door.
enum ScanResult: Equatable {
    /// Let them in.
    case admit(tier: String, name: String, n: Int, of: Int)
    case alreadyUsed(at: Date?, tier: String, name: String)
    /// Refunded or disputed.
    case void(tier: String, name: String)
    case undone
    /// A ticket for another event.
    case otherEvent
    /// Not an Artist Sphere ticket, or a made-up one.
    case unknown

    /// From ticketsCheckIn's reply.
    init(reply d: [String: Any]) {
        let tier = d["tierName"] as? String ?? ""
        let name = d["holderName"] as? String ?? ""
        switch d["result"] as? String {
        case "ok": self = .admit(tier: tier, name: name, n: d["n"] as? Int ?? 1, of: d["of"] as? Int ?? 1)
        case "used":
            let ms = (d["usedAt"] as? NSNumber)?.doubleValue ?? 0
            self = .alreadyUsed(at: ms > 0 ? Date(timeIntervalSince1970: ms / 1000) : nil, tier: tier, name: name)
        case "void": self = .void(tier: tier, name: name)
        case "undone": self = .undone
        default: self = .unknown
        }
    }

    var isGood: Bool { if case .admit = self { return true } else { return false } }

    var title: String {
        switch self {
        case .admit: return "Admit"
        case .alreadyUsed: return "Already scanned"
        case .void: return "Refunded ticket"
        case .undone: return "Scan undone"
        case .otherEvent: return "Wrong event"
        case .unknown: return "Not a valid ticket"
        }
    }

    var detail: String {
        switch self {
        case .admit(let tier, let name, let n, let of):
            let who = [tier, name.isEmpty ? nil : name].compactMap { $0 }.joined(separator: " · ")
            return of > 1 ? "\(who) (\(n) of \(of))" : who
        case .alreadyUsed(let at, let tier, let name):
            let when = at.map { " at \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
            return "\(tier)\(name.isEmpty ? "" : " · \(name)") was scanned\(when)."
        case .void(let tier, let name):
            return "\(tier)\(name.isEmpty ? "" : " · \(name)"): this order was refunded or disputed."
        case .undone: return "That ticket can be scanned again."
        case .otherEvent: return "This ticket is for a different event."
        case .unknown: return "This QR code isn't an Artist Sphere ticket for this event."
        }
    }
}

enum TicketMath {
    /// Paid tickets and what the host gets for them (the service fees went to Stripe and Artist Sphere).
    static func sales(_ orders: [TicketOrder]) -> (tickets: Int, cents: Int) {
        var tickets = 0, cents = 0
        for o in orders where o.status == .paid {
            tickets += o.count
            cents += o.subtotal
        }
        return (tickets, cents)
    }

    static func checkedIn(_ tickets: [Ticket]) -> Int { tickets.filter { $0.status == .used }.count }

    /// The guest list: paid orders, A to Z by name.
    static func guests(_ orders: [TicketOrder]) -> [TicketOrder] {
        orders.filter { $0.status == .paid }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// How many of an order's tickets have been scanned.
    static func scanned(_ order: TicketOrder, tickets: [Ticket]) -> Int {
        tickets.filter { $0.orderId == order.id && $0.status == .used }.count
    }

    /// For a profile: what's coming up (not cancelled, not over), soonest first.
    static func upcoming(_ events: [EventListing], now: Date = Date()) -> [EventListing] {
        events.filter { !$0.isCancelled && !$0.isPast(now: now) }.sorted { $0.startsAt < $1.startsAt }
    }
}
