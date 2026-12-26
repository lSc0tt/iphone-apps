import SwiftUI

/// Screens opened by value (`NavigationLink(value: AppRoute...)`) rather than with a destination
/// closure. A closure link inside a List or lazy stack can push a blank screen if the list is
/// redrawn while the screen is opening (a listener firing, a reload), and you'd have to tap Back
/// to reach the real one. A value link is part of the stack's own state, so a redraw can't lose it.
///
/// Every tab's NavigationStack registers these with `.appRoutes()` at its root.
enum AppRoute: Hashable {
    /// A payment, looked up live by ID so its status stays current.
    case payment(String)
    case myTickets
    case events
    case eventDashboard(EventListing)
    case boughtOrder(BoughtOrder)
    /// Booking requests, from the top of Gigs (artists).
    case bookings
    /// Someone's profile, loaded by ID.
    case profile(uid: String, role: Role)
    /// A conversation from the Messages tab, looked up live by ID.
    case chat(String)
    /// Opens (or starts) the chat with someone: the Messages tab's + button.
    case message(Identity)
    /// Find artists and venues, from Home's search button.
    case discover
}

extension View {
    /// Put on the root view inside each tab's NavigationStack (not inside a List or lazy stack).
    func appRoutes() -> some View {
        navigationDestination(for: AppRoute.self) { AppRouteScreen(route: $0) }
    }
}

private struct AppRouteScreen: View {
    let route: AppRoute
    @EnvironmentObject private var pay: PayModel
    @EnvironmentObject private var connect: ConnectModel
    @EnvironmentObject private var session: Session

    var body: some View {
        switch route {
        case .payment(let id):
            if let p = pay.payments.first(where: { $0.id == id }) {
                PaymentDetail(payment: p)
            } else {
                ContentUnavailableView("Payment not found", systemImage: "dollarsign.circle",
                                       description: Text("It may still be loading. Go back and try again."))
            }
        case .myTickets:
            MyTicketsView()
        case .events:
            EventsView()
        case .eventDashboard(let e):
            EventDashboard(event: e)
        case .boughtOrder(let o):
            BoughtOrderView(order: o)
        case .bookings:
            BookingsList()
        case .profile(let uid, let role):
            ProfileScreen(uid: uid, role: role)
        case .chat(let id):
            if let c = connect.chats.first(where: { $0.id == id }) {
                ChatView(chat: c)
            } else {
                ContentUnavailableView("Conversation not found", systemImage: "paperplane",
                                       description: Text("It may have been deleted."))
            }
        case .message(let target):
            ChatOpener(target: target)
        case .discover:
            // Venues search artists (genre, type, budget); everyone else browses venues, artists and labels.
            if session.role == .venue { FindArtistsView(embedded: true) } else { DiscoverView(embedded: true) }
        }
    }
}
