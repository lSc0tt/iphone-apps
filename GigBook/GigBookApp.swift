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
    @StateObject private var saved = SavedModel()
    @StateObject private var connect = ConnectModel()
    @StateObject private var pay = PayModel()

    init() {
        Backend.configure()
        // Room to keep pictures (venue photos on the map's cards, profile photos, posts) between
        // screens and visits; the default 10 MB fits only a handful, so they kept downloading again.
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 200 * 1024 * 1024)
        // The tab bar on the raised surface (v2 design boards): white icons when idle, pink when
        // active (the app's tint), labels in Space Grotesk, and badges (unread messages, waiting
        // requests) in magenta with black numbers.
        let tabs = UITabBarAppearance()
        tabs.configureWithOpaqueBackground()
        tabs.backgroundColor = UIColor(Color.raised)
        tabs.shadowColor = UIColor(Color.border)
        for item in [tabs.stackedLayoutAppearance, tabs.inlineLayoutAppearance, tabs.compactInlineLayoutAppearance] {
            item.normal.iconColor = UIColor.white.withAlphaComponent(0.85)
            item.normal.titleTextAttributes = [.font: UIFont.ui(10, relativeTo: .caption2), .foregroundColor: UIColor.white.withAlphaComponent(0.85)]
            item.selected.iconColor = UIColor(Color.brand)
            item.selected.titleTextAttributes = [.font: UIFont.ui(10, bold: true, relativeTo: .caption2), .foregroundColor: UIColor(Color.brand)]
            item.normal.badgeBackgroundColor = UIColor(Color.neonMagenta)
            item.normal.badgeTextAttributes = [.foregroundColor: UIColor.black]
            item.selected.badgeBackgroundColor = UIColor(Color.neonMagenta)
            item.selected.badgeTextAttributes = [.foregroundColor: UIColor.black]
        }
        UITabBar.appearance().standardAppearance = tabs
        UITabBar.appearance().scrollEdgeAppearance = tabs
        // Segmented pickers: the chosen one in hot pink with black text.
        UISegmentedControl.appearance().selectedSegmentTintColor = UIColor(Color.brand)
        UISegmentedControl.appearance().setTitleTextAttributes([.foregroundColor: UIColor.black, .font: UIFont.ui(13, bold: true)], for: .selected)
        UISegmentedControl.appearance().setTitleTextAttributes([.foregroundColor: UIColor.white, .font: UIFont.ui(13)], for: .normal)
        // Screen titles in Unbounded (Font.display in Brand.swift), on Afterhours black.
        let large = UIFont.display(30, .heavy, relativeTo: .largeTitle)
        let inline = UIFont.display(16, .bold, relativeTo: .headline)
        let solid = UINavigationBarAppearance()
        solid.configureWithOpaqueBackground()
        solid.backgroundColor = UIColor(Color.afterhours)
        solid.shadowColor = .clear
        let clear = UINavigationBarAppearance()
        clear.configureWithTransparentBackground()
        for bar in [solid, clear] {
            bar.largeTitleTextAttributes = [.font: large, .foregroundColor: UIColor.white]
            bar.titleTextAttributes = [.font: inline, .foregroundColor: UIColor.white]
        }
        UINavigationBar.appearance().standardAppearance = solid
        UINavigationBar.appearance().compactAppearance = solid
        UINavigationBar.appearance().scrollEdgeAppearance = clear
        _session = StateObject(wrappedValue: Session())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(session)
                .environmentObject(bookings)
                .environmentObject(social)
                .environmentObject(saved)
                .environmentObject(connect)
                .environmentObject(pay)
                .tint(Color.brand)
                // Space Grotesk wherever a view doesn't pick its own font (v2 design boards).
                .font(.ui(.body))
                // Always the black-and-pink dark look, whatever the phone's light/dark setting
                // (UIUserInterfaceStyle in project.yml does the same for sheets, alerts and Stripe).
                .preferredColorScheme(.dark)
                // Card checks (3D Secure) and bank redirects come back on artistsphere://.
                // Event links (artistsphere.app/e/<event>) open the ticket sheet in the app.
                .onOpenURL { url in
                    if let id = TicketLink.eventId(from: url) { OpenedTicketLink.shared.eventId = id } else { _ = Pay.handle(url) }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL, let id = TicketLink.eventId(from: url) { OpenedTicketLink.shared.eventId = id }
                }
        }
        .modelContainer(for: Gig.self)
    }
}

/// An event link someone opened, waiting until they're signed in to show its ticket sheet.
@MainActor
final class OpenedTicketLink: ObservableObject {
    static let shared = OpenedTicketLink()
    @Published var eventId: String?
}

/// Shows the ticket sheet for an opened event link (TicketLink), once there's an account.
private struct TicketLinkPresenter: ViewModifier {
    @ObservedObject private var link = OpenedTicketLink.shared
    let role: Role?
    @State private var event: EventListing?
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .task(id: role == nil ? nil : link.eventId) {
                guard let id = link.eventId, let role else { return }
                link.eventId = nil
                do {
                    guard let e = try await Tickets.event(id) else { message = "That event isn't on Artist Sphere anymore."; return }
                    if !TicketRules.canBuy(role) {
                        message = "Artists sell tickets rather than buy them. Share the link with fans instead."
                    } else if !e.canBuy() {
                        message = e.isCancelled ? "This event was cancelled." : e.status == .paused ? "Tickets for \(e.title) aren't on sale yet." : "\(e.title) is sold out or over."
                    } else {
                        event = e
                    }
                } catch {
                    message = error.localizedDescription
                }
            }
            .sheet(item: $event) { BuyTicketsView(event: $0) }
            .alert("Tickets", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
    }
}

/// Welcome (artist or venue, then sign in) until there's an account; then that side's tabs.
struct RootView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var bookings: BookingsModel
    @EnvironmentObject private var social: SocialModel
    @EnvironmentObject private var saved: SavedModel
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
                case .label: LabelTabs()
                case .fan: FanTabs()
                }
            }
        }
        .modifier(TicketLinkPresenter(role: session.role))
        // Tap anywhere outside a text box to close the keyboard (KeyboardDismiss.swift).
        .background(KeyboardDismissOnTap().frame(width: 0, height: 0))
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
                saved.start(uid: uid)
                Push.start(uid: uid)
            } else {
                bookings.stop()
                social.stop()
                saved.stop()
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
        // Home, Discover (venues and artists, list or map), Messages, Pay (the gig tracker with
        // booking requests, then payments, on one page) and Profile (where you post).
        TabView {
            FeedView()
                .tabItem { Label("Home", systemImage: "house") }
            DiscoverView()
                .tabItem { Label("Discover", systemImage: "magnifyingglass") }
            MessagesTab()
            MoneyTab()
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
        // The same tabs as artists: Home, Discover (venues, artists and labels, the same page
        // everyone sees), Messages, Pay (booking requests at the top, with the waiting count on the
        // tab) and Profile.
        TabView {
            FeedView()
                .tabItem { Label("Home", systemImage: "house") }
            DiscoverView()
                .tabItem { Label("Discover", systemImage: "magnifyingglass") }
            MessagesTab()
            PayView(showsRequests: true)
                .tabItem { Label("Pay", systemImage: "dollarsign.circle") }
                .badge(bookings.waitingCount(me: session.uid ?? "", blocked: session.blocked))
            AccountView()
                .tabItem { Label("Profile", systemImage: "building.2") }
        }
    }
}

/// Labels: the feed, Discover (artists, venues and labels), messages, their booking requests (with
/// the payments they've sent a tap away) and their page.
struct LabelTabs: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var bookings: BookingsModel

    var body: some View {
        TabView {
            FeedView()
                .tabItem { Label("Home", systemImage: "house") }
            DiscoverView()
                .tabItem { Label("Discover", systemImage: "magnifyingglass") }
            MessagesTab()
            NavigationStack {
                BookingsList(isTab: true)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            NavigationLink {
                                PayView(embedded: true)
                            } label: {
                                Label("Payments", systemImage: "dollarsign.circle")
                            }
                        }
                    }
                    .appRoutes()
            }
            .tabItem { Label("Bookings", systemImage: "tray") }
            .badge(bookings.waitingCount(me: session.uid ?? "", blocked: session.blocked))
            AccountView()
                .tabItem { Label("Profile", systemImage: "opticaldisc") }
        }
    }
}

/// Direct messages, as their own tab for everyone, with the unread count on it. Holds the path so
/// New message can open the chat it starts.
struct MessagesTab: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var connect: ConnectModel
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            InboxView { person in path.append(AppRoute.message(person)) }
                .appRoutes()
        }
        .tabItem { Label("Messages", systemImage: "paperplane") }
        .badge(connect.unreadChats(blocked: session.blocked))
    }
}

/// Artists' Pay tab: one page you scroll, the gig tracker (with booking requests) first and
/// payments under it. The waiting booking requests count is on the tab.
struct MoneyTab: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var bookings: BookingsModel
    @EnvironmentObject private var store: ProStore
    @Query private var gigs: [Gig]
    @State private var newGig: Gig?
    @State private var showMap = false
    @State private var showPro = false

    var body: some View {
        NavigationStack {
            List { Group {
                GigsView(sectionsOnly: true)
                PayView(sectionsOnly: true)
                }
                .listRowBackground(Color.raised.opacity(0.85)).listRowSeparatorTint(Color.border)
            }
            // The v2 design boards' look (board 5): the afterglow behind, cards and ticket stubs on it.
            .scrollContentBackground(.hidden)
            .background(Afterglow())
            .tabRootTitle("Gigs & Pay")
            .refreshable { _ = try? await Pay.refreshPayouts() }
            .navigationDestination(for: PersistentIdentifier.self) { id in
                if let g = gigs.first(where: { $0.persistentModelID == id }) { GigEditor(gig: g, isNew: false) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showMap = true } label: { Label("Map", systemImage: "map") }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if Pro.locked(store) && gigs.count >= Pro.freeGigs { showPro = true } else { newGig = Gig(date: GigsView.nextShowTime()) }
                    } label: {
                        Label("Add gig", systemImage: "plus")
                    }
                }
            }
            .sheet(item: $newGig) { g in NavigationStack { GigEditor(gig: g, isNew: true) } }
            .sheet(isPresented: $showMap) { GigMapView() }
            .sheet(isPresented: $showPro) { ProSheet(store: store, appName: Pro.appName, features: Pro.features) }
            .appRoutes()
        }
        .tabItem { Label("Pay", systemImage: "dollarsign.circle") }
        .badge(waiting)
    }

    private var waiting: Int { bookings.waitingCount(me: session.uid ?? "", blocked: session.blocked) }
}

/// Fans: the feed, Discover (artists and venues near them), messages, the tickets they've
/// bought, and their account.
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
                        .font(.ui(.footnote))
                        .padding()
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.border))
                        .padding()
                }
            }
            .navigationTitle("Your venues")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
