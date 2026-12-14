import MapKit
import SwiftData
import SwiftUI

@main
struct GigBookApp: App {
    /// Push notifications (GigBook/Market/Push.swift).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = ProStore(productID: "com.loganscott.gigbook.pro")
    @StateObject private var session: Session
    @StateObject private var bookings = BookingsModel()
    @StateObject private var social = SocialModel()
    @StateObject private var connect = ConnectModel()
    @StateObject private var pay = PayModel()

    init() {
        Backend.configure()
        _session = StateObject(wrappedValue: Session())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(session)
                .environmentObject(bookings)
                .environmentObject(social)
                .environmentObject(connect)
                .environmentObject(pay)
                .tint(Color.brand)
                // Card checks (3D Secure) and bank redirects come back on artistsphere://.
                .onOpenURL { _ = Pay.handle($0) }
        }
        .modelContainer(for: Gig.self)
    }
}

/// Welcome (artist or venue, then sign in) until there's an account; then that side's tabs.
struct RootView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var bookings: BookingsModel
    @EnvironmentObject private var social: SocialModel
    @EnvironmentObject private var connect: ConnectModel
    @EnvironmentObject private var pay: PayModel

    var body: some View {
        Group {
            switch session.state {
            case .loading:
                ProgressView()
            case .signedOut:
                WelcomeView()
            case .ready(_, let role):
                switch role {
                case .artist: ArtistTabs()
                case .venue: VenueTabs()
                case .fan: FanTabs()
                }
            }
        }
        .onChange(of: session.state, initial: true) { _, state in
            if case .ready(let uid, let role) = state {
                // Fans have no bookings or payments to keep live (tickets load on their own), but
                // they do have messages.
                if role.hasProfile {
                    bookings.start(uid: uid, role: role)
                    pay.start(uid: uid)
                }
                connect.start(uid: uid)
                social.start(uid: uid, role: role)
                Push.start(uid: uid)
            } else {
                bookings.stop()
                social.stop()
                connect.stop()
                pay.stop()
            }
        }
        .alert("Artist Sphere", isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.notice ?? "")
        }
    }
}

struct ArtistTabs: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var bookings: BookingsModel
    @EnvironmentObject private var pay: PayModel
    @Environment(\.modelContext) private var context

    var body: some View {
        // Six tabs: the iPhone shows four and puts Pay and Profile under More. Booking requests are
        // at the top of Gigs (with Money and the map), and the waiting count is on the Gigs tab.
        TabView {
            FeedView()
                .tabItem { Label("Home", systemImage: "house") }
            DiscoverView()
                .tabItem { Label("Discover", systemImage: "magnifyingglass") }
            MessagesTab()
            GigsView()
                .tabItem { Label("Gigs", systemImage: "music.mic") }
                .badge(bookings.waitingCount(me: session.uid ?? "", blocked: session.blocked))
            PayView()
                .tabItem { Label("Pay", systemImage: "dollarsign.circle") }
            AccountView()
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
        }
        .onChange(of: bookings.all, initial: true) { _, list in syncGigs(list) }
        .onChange(of: pay.payments, initial: true) { _, list in markPaidGigs(list) }
    }

    /// A booked gig paid in full through Artist Sphere is marked paid in the tracker.
    private func markPaidGigs(_ list: [Payment]) {
        guard let me = session.uid else { return }
        let booked = Set(list.filter { $0.to == me && $0.status == .succeeded && !$0.bookingId.isEmpty }.map(\.bookingId))
        for id in booked {
            guard let g = (try? context.fetch(FetchDescriptor<Gig>(predicate: #Predicate { $0.bookingId == id })))?.first,
                  !g.paid else { continue }
            let received = PaymentList.paidCents(list, booking: id, to: me)
            if received >= PayMath.cents(g.pay) {
                g.paid = true
                if g.paymentMethod.trimmed.isEmpty { g.paymentMethod = "Artist Sphere" }
                Reminders.update(g)
            }
        }
    }

    /// Accepted bookings become gigs in the artist's gig tracker; cancelled ones are marked cancelled.
    private func syncGigs(_ list: [Booking]) {
        guard let me = session.uid else { return }
        for b in list where b.artistId == me && (b.status == .accepted || b.status == .cancelled) {
            // Asks the store, not @Query, so two quick updates can't import the same booking twice.
            let id = b.id
            let existing = (try? context.fetch(FetchDescriptor<Gig>(predicate: #Predicate { $0.bookingId == id })))?.first
            if b.status == .accepted, existing == nil {
                let g = Gig(importing: GigImport(b))
                context.insert(g)
                Reminders.update(g)
            } else if b.status == .cancelled, let g = existing, g.status != .cancelled {
                g.status = .cancelled
                Reminders.update(g)
            }
        }
    }
}

struct VenueTabs: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var bookings: BookingsModel

    var body: some View {
        TabView {
            FeedView()
                .tabItem { Label("Home", systemImage: "house") }
            FindArtistsView()
                .tabItem { Label("Discover", systemImage: "magnifyingglass") }
            MessagesTab()
            BookingsInbox()
                .tabItem { Label("Requests", systemImage: "tray") }
                .badge(bookings.waitingCount(me: session.uid ?? "", blocked: session.blocked))
            PayView()
                .tabItem { Label("Pay", systemImage: "dollarsign.circle") }
            AccountView()
                .tabItem { Label("Profile", systemImage: "building.2") }
        }
    }
}

/// Direct messages, as their own tab for everyone, with the unread count on it.
struct MessagesTab: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var connect: ConnectModel

    var body: some View {
        NavigationStack { InboxView().appRoutes() }
            .tabItem { Label("Messages", systemImage: "paperplane") }
            .badge(connect.unreadChats(blocked: session.blocked))
    }
}

/// Fans: the feed, artists and venues near them, messages, the tickets they've bought, and their account.
struct FanTabs: View {
    var body: some View {
        TabView {
            FeedView()
                .tabItem { Label("Home", systemImage: "house") }
            DiscoverView()
                .tabItem { Label("Discover", systemImage: "magnifyingglass") }
            MessagesTab()
            NavigationStack { MyTicketsView().appRoutes() }
                .tabItem { Label("Tickets", systemImage: "ticket") }
            NavigationStack { FanAccountView().appRoutes() }
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
        }
    }
}

enum Pro {
    /// Everything is free for now. Set to true to bring back the 10-gig limit and paid CSV export
    /// (the product is com.loganscott.gigbook.pro in App Store Connect).
    static let enabled = false
    static let appName = "Artist Sphere"
    static let freeGigs = 10
    static let features = [
        "Unlimited gigs (free keeps \(freeGigs))",
        "Spreadsheet export for taxes: pay, expenses, miles and the IRS mileage deduction",
        "Every gig on the map, every year's totals",
    ]

    /// True when a Pro-only feature should ask for the purchase.
    @MainActor static func locked(_ store: ProStore) -> Bool { enabled && !store.isPro }
}

struct GigMapView: View {
    @Query(sort: \Gig.date, order: .reverse) private var gigs: [Gig]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let placed = gigs.filter { $0.coordinate != nil }
        NavigationStack {
            Map {
                ForEach(placed) { g in
                    Marker(g.title, systemImage: "music.note", coordinate: g.coordinate!)
                        .tint(g.date > Date() ? Color.brand : .gray)
                }
            }
            .overlay(alignment: .bottom) {
                if placed.isEmpty {
                    Text("Pick a venue from Apple Maps on a gig and it shows up here.")
                        .font(.footnote)
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding()
                }
            }
            .navigationTitle("Your venues")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
