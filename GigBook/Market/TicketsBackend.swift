import FirebaseFirestore
import FirebaseFunctions
import Foundation
import StripeCore
import StripePaymentSheet
import UIKit

/// Events and tickets. The logic and Firestore layout are in GigBook/Logic/Tickets.swift. Every
/// write goes through the Cloud Functions in firebase/functions/tickets.js (sign-in and App Check
/// required), which keep the ticket counts honest; the app only reads Firestore directly.
enum Tickets {
    private static var db: Firestore { Backend.db }
    private static var functions: Functions { Functions.functions(region: "us-central1") }

    private static func call(_ name: String, _ data: [String: Any]) async throws -> [String: Any] {
        guard Backend.isConfigured else { throw MarketError.notConfigured }
        do {
            return try await functions.httpsCallable(name).call(data).data as? [String: Any] ?? [:]
        } catch let e as NSError where e.domain == FunctionsErrorDomain {
            if e.code == FunctionsErrorCode.unavailable.rawValue || e.code == FunctionsErrorCode.internal.rawValue {
                throw MarketError(message: "Artist Sphere isn't reachable right now. Check your connection and try again.")
            }
            // The functions' messages are written for people ("Give the event a name.").
            throw MarketError(message: e.localizedDescription)
        }
    }

    private static func decode<T: Decodable>(_ doc: DocumentSnapshot, as type: T.Type) -> T? {
        try? doc.data(as: T.self, with: .estimate)
    }

    // MARK: Hosting

    /// Creates or updates an event; returns its ID.
    @discardableResult
    static func save(_ event: EventListing) async throws -> String {
        let problems = event.problems()
        if !problems.isEmpty { throw MarketError(message: problems.joined(separator: "\n")) }
        let d = try await call("eventsSave", event.payload)
        guard let id = d["id"] as? String else { throw MarketError(message: "Couldn't save the event. Try again.") }
        return id
    }

    static func setStatus(_ event: EventListing, _ status: EventStatus) async throws {
        var e = event
        e.status = status
        _ = try await call("eventsSave", e.payload)
    }

    /// Only for events nobody has bought tickets to.
    static func delete(_ id: String) async throws {
        _ = try await call("eventsDelete", ["id": id])
    }

    /// Deleting the account: unsold events go; events with sales are cancelled.
    static func deleteAll() async {
        _ = try? await call("eventsDeleteAll", [:])
    }

    /// Scans a ticket at the door. `undo` lets it be scanned again (a mistaken scan).
    static func checkIn(eventId: String, scanned text: String, undo: Bool = false) async throws -> ScanResult {
        guard let parsed = TicketCode.parse(text) else { return .unknown }
        guard parsed.eventId == eventId else { return .otherEvent }
        let d = try await call("ticketsCheckIn", ["eventId": eventId, "code": parsed.code, "undo": undo])
        return ScanResult(reply: d)
    }

    // MARK: Buying (in the app, never on a website)

    enum Purchase {
        /// Paid: the order, with its tickets.
        case bought(BoughtOrder)
        /// The buyer closed the sheet; the tickets went back on sale.
        case cancelled
    }

    /// Holds the tickets, shows Stripe's payment sheet (card or Apple Pay) over the app, and
    /// finishes the order. Nothing opens in Safari.
    @MainActor
    static func buy(eventId: String, cart: TicketCart, name: String) async throws -> Purchase {
        guard cart.count > 0 else { throw MarketError(message: "Pick your tickets.") }
        let d = try await call("ticketsBuy", [
            "eventId": eventId,
            "items": cart.items,
            "name": String(name.trimmed.prefix(80)),
        ])
        guard let orderId = d["orderId"] as? String, let secret = d["clientSecret"] as? String,
              let key = d["publishableKey"] as? String, !key.isEmpty else {
            throw MarketError(message: "Ticket sales aren't set up on the server yet.")
        }

        var config = PaymentSheet.Configuration()
        config.merchantDisplayName = "Artist Sphere"
        config.apiClient = STPAPIClient(publishableKey: key)
        config.returnURL = "artistsphere://stripe-redirect"
        // Tickets are paid or not: no bank payments that clear days later.
        config.allowsDelayedPaymentMethods = false
        if let merchant = Pay.applePayMerchantId {
            config.applePay = .init(merchantId: merchant, merchantCountryCode: "US")
        }
        let sheet = PaymentSheet(paymentIntentClientSecret: secret, configuration: config)
        guard let presenter = UIApplication.shared.topViewController else {
            _ = try? await call("ticketsConfirm", ["orderId": orderId, "cancel": true])
            throw MarketError(message: "Couldn't open the payment screen.")
        }
        let result: PaymentSheetResult = await withCheckedContinuation { done in
            sheet.present(from: presenter) { done.resume(returning: $0) }
        }

        switch result {
        case .completed:
            // Makes the tickets now rather than waiting for Stripe's webhook. If this call fails,
            // the webhook still makes them, and they show in Your tickets.
            if let o = try? await call("ticketsConfirm", ["orderId": orderId]), let order = BoughtOrder(o) {
                return .bought(order)
            }
            throw MarketError(message: "You've paid. Your tickets will show in Your tickets in a moment.")
        case .canceled:
            _ = try? await call("ticketsConfirm", ["orderId": orderId, "cancel": true])
            return .cancelled
        case .failed(let error):
            _ = try? await call("ticketsConfirm", ["orderId": orderId, "cancel": true])
            throw MarketError(message: error.localizedDescription)
        }
    }

    /// Tickets the signed-in user bought in the app.
    static func mine() async throws -> [BoughtOrder] {
        let d = try await call("ticketsMine", [:])
        return (d["orders"] as? [[String: Any]] ?? []).compactMap(BoughtOrder.init)
    }

    // MARK: Reading

    /// Live: this host's events, soonest first.
    static func listenMine(uid: String, onChange: @escaping @MainActor ([EventListing]) -> Void) -> ListenerRegistration {
        db.collection("events")
            .whereField("hostId", isEqualTo: uid)
            .order(by: "startsAt")
            .limit(to: 300)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: EventListing.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }

    /// One event, for a ticket link (TicketLink). Nil if it doesn't exist.
    static func event(_ id: String) async throws -> EventListing? {
        let snap = try await db.collection("events").document(id).getDocument()
        return snap.exists ? decode(snap, as: EventListing.self) : nil
    }

    /// Someone's events, for their profile.
    static func events(by uid: String) async throws -> [EventListing] {
        let snap = try await db.collection("events")
            .whereField("hostId", isEqualTo: uid)
            .order(by: "startsAt")
            .limit(to: 100)
            .getDocuments()
        return snap.documents.compactMap { decode($0, as: EventListing.self) }
    }

    static func listenEvent(_ id: String, onChange: @escaping @MainActor (EventListing?) -> Void) -> ListenerRegistration {
        db.collection("events").document(id).addSnapshotListener { snap, _ in
            let e = snap.flatMap { $0.exists ? decode($0, as: EventListing.self) : nil }
            Task { @MainActor in onChange(e) }
        }
    }

    /// The guest list. The rules only let the host read orders, so the query names them.
    static func listenOrders(eventId: String, hostId: String, onChange: @escaping @MainActor ([TicketOrder]) -> Void) -> ListenerRegistration {
        db.collection("ticketOrders")
            .whereField("eventId", isEqualTo: eventId)
            .whereField("hostId", isEqualTo: hostId)
            .limit(to: 2000)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: TicketOrder.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }

    static func listenTickets(eventId: String, onChange: @escaping @MainActor ([Ticket]) -> Void) -> ListenerRegistration {
        db.collection("events").document(eventId).collection("tickets")
            .limit(to: 5000)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: Ticket.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }
}

/// The signed-in host's events, kept live (the Events screen).
@MainActor
final class MyEventsModel: ObservableObject {
    @Published private(set) var events: [EventListing] = []
    @Published private(set) var loaded = false
    // Removed in deinit, which isn't on the main actor.
    nonisolated(unsafe) private var listener: ListenerRegistration?

    func start(uid: String) {
        guard listener == nil, !uid.isEmpty else { return }
        listener = Tickets.listenMine(uid: uid) { [weak self] list in
            guard let self else { return }
            if events != list { events = list }
            if !loaded { loaded = true }
        }
    }

    deinit { listener?.remove() }

    var upcoming: [EventListing] { events.filter { !$0.isCancelled && !$0.isPast() } }
    var finished: [EventListing] { events.filter { $0.isCancelled || $0.isPast() }.reversed() }
}

/// One event kept live while someone buys tickets to it (what's left changes as others buy).
@MainActor
final class EventWatch: ObservableObject {
    @Published private(set) var event: EventListing
    @Published private(set) var gone = false
    nonisolated(unsafe) private var listener: ListenerRegistration?

    init(_ event: EventListing) {
        self.event = event
        listener = Tickets.listenEvent(event.id) { [weak self] e in
            if let e { self?.event = e } else { self?.gone = true }
        }
    }

    deinit { listener?.remove() }
}

/// The signed-in user's tickets (Pay → Your tickets).
@MainActor
final class MyTicketsModel: ObservableObject {
    @Published private(set) var orders: [BoughtOrder] = []
    @Published private(set) var loaded = false
    @Published var error: String?

    func load() async {
        do {
            orders = try await Tickets.mine()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }
}

/// One event with its orders and tickets, kept live (the event's dashboard and door scanner).
@MainActor
final class EventLive: ObservableObject {
    @Published private(set) var event: EventListing?
    @Published private(set) var orders: [TicketOrder] = []
    @Published private(set) var tickets: [Ticket] = []
    @Published private(set) var gone = false
    nonisolated(unsafe) private var listeners: [ListenerRegistration] = []

    init(_ event: EventListing) {
        self.event = event
        let id = event.id, host = event.hostId
        listeners = [
            // Published only when something changed, so the dashboard isn't redrawn for nothing.
            // `self.` throughout: inside this init, plain `event` is the parameter, not the property.
            Tickets.listenEvent(id) { [weak self] e in
                guard let self else { return }
                if let e { if self.event != e { self.event = e } } else { self.gone = true }
            },
            Tickets.listenOrders(eventId: id, hostId: host) { [weak self] list in
                guard let self, self.orders != list else { return }
                self.orders = list
            },
            Tickets.listenTickets(eventId: id) { [weak self] list in
                guard let self, self.tickets != list else { return }
                self.tickets = list
            },
        ]
    }

    deinit { listeners.forEach { $0.remove() } }
}
