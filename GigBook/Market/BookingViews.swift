import FirebaseFirestore
import SwiftUI

/// The signed-in user's bookings, kept live.
@MainActor
final class BookingsModel: ObservableObject {
    @Published private(set) var all: [Booking] = []
    @Published private(set) var loaded = false
    private var listener: ListenerRegistration?
    private var key = ""

    func start(uid: String, role: Role) {
        guard key != uid + role.rawValue else { return }
        key = uid + role.rawValue
        listener?.remove()
        // Published only when something changed (each publish redraws the whole tab bar).
        listener = Market.listenBookings(uid: uid, role: role) { [weak self] list in
            guard let self else { return }
            if all != list { all = list }
            if !loaded { loaded = true }
        }
    }

    func stop() {
        listener?.remove()
        listener = nil
        key = ""
        all = []
        loaded = false
    }

    func visible(me: String, blocked: Set<String>) -> [Booking] {
        all.filter { !blocked.contains($0.otherParty(of: me)) }
    }

    func waitingCount(me: String, blocked: Set<String>) -> Int {
        visible(me: me, blocked: blocked).filter { $0.waitingOn(me) }.count
    }
}

// MARK: Venue search

struct FindArtistsView: View {
    @EnvironmentObject private var session: Session
    @State private var results: [ArtistProfile] = []
    @State private var genre: String?
    /// The genre `results` were loaded for (.some(nil) is "any genre"); nil until the first load.
    @State private var loadedGenre: String??
    @State private var kind: ArtistKind?
    @State private var text = ""
    @State private var maxPrice = 0.0
    @State private var city = ""
    @State private var loading = false
    @State private var error: String?

    /// Pushed from Home's search button, inside Home's navigation stack.
    var embedded = false

    var body: some View {
        if embedded {
            artistList
        } else {
            NavigationStack { artistList.appRoutes() }
        }
    }

    @ViewBuilder private var artistList: some View {
        let shown = ArtistSearch.filter(results, text: text, city: city, maxPrice: maxPrice, kind: kind, blocked: session.blocked)
            List { Group {
                Section {
                    Picker("Genre", selection: $genre) {
                        Text("Any genre").tag(String?.none)
                        ForEach(Genres.families, id: \.name) { f in
                            Section(f.name) {
                                ForEach(f.genres, id: \.self) { g in
                                    Text(g == f.genres.first && f.genres.count > 1 ? "\(g) (all)" : g).tag(String?.some(g))
                                }
                            }
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Picker("Type", selection: $kind) {
                        Text("Any type").tag(ArtistKind?.none)
                        Section("Performers") {
                            ForEach(ArtistKind.performers, id: \.self) { Text($0.label).tag(ArtistKind?.some($0)) }
                        }
                        Section("Crew and staff") {
                            ForEach(ArtistKind.crew, id: \.self) { Text($0.label).tag(ArtistKind?.some($0)) }
                        }
                        Text(ArtistKind.other.label).tag(ArtistKind?.some(.other))
                    }
                    Picker("Budget", selection: $maxPrice) {
                        Text("Any budget").tag(0.0)
                        ForEach([100.0, 200, 300, 500, 750, 1000, 2000], id: \.self) { Text("Up to \(money($0))").tag($0) }
                    }
                }
                if shown.isEmpty && !loading {
                    ContentUnavailableView("No artists found", systemImage: "music.mic",
                                           description: Text(error ?? "Try another genre or a wider budget. New artists join every week."))
                }
                ForEach(shown) { a in
                    NavigationLink {
                        ArtistProfileView(artist: a)
                    } label: {
                        ArtistRow(artist: a)
                    }
                }
                }
                .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
            }
            .overlay { if loading && results.isEmpty { ProgressView() } }
            .searchable(text: $text, prompt: "Name, genre or style")
            .navigationTitle("Find artists")
            .refreshable { await load() }
            // Once per genre, not again every time you come back from a profile. Pull to refresh.
            .task(id: genre) { if loadedGenre != .some(genre) { await load() } }
            .task {
                // Artists from the venue's own city come first.
                if let uid = session.uid, let v = try? await Market.venue(uid) { city = v.city }
            }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            results = try await Market.artists(genre: genre)
            loadedGenre = .some(genre)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ArtistRow: View {
    let artist: ArtistProfile

    var body: some View {
        HStack(spacing: 12) {
            Thumb(url: artist.photoURL, name: artist.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(artist.name).font(.ui(.headline))
                Text([artist.rolesLabel, artist.city].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                Text(artist.genres.prefix(3).joined(separator: ", ")).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            }
            Spacer()
            if artist.minPrice > 0 {
                VStack(alignment: .trailing) {
                    Text("from").font(.ui(.caption2)).foregroundStyle(Color.textSecondary)
                    Text(money(artist.minPrice)).font(.ui(.subheadline).bold()).monospacedDigit()
                }
            }
        }
    }
}

// MARK: Requesting

struct BookingRequestForm: View {
    let artist: ArtistProfile
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    /// Where a label's show is (a venue has its own address).
    @State private var place: Place?
    @State private var pickingPlace = false
    @State private var serviceID: String
    @State private var date: Date
    @State private var loadIn: Date?
    @State private var setMinutes: Int
    @State private var offer: Double
    @State private var message = ""
    @State private var sending = false
    @State private var error: String?

    private var currency: String { Locale.current.currency?.identifier ?? "USD" }

    /// `date`: the day from an artist's open-date post, if booking from one.
    init(artist: ArtistProfile, service: Service?, date: Date? = nil) {
        self.artist = artist
        _date = State(initialValue: date ?? GigsView.nextShowTime())
        _serviceID = State(initialValue: service?.id ?? "")
        _setMinutes = State(initialValue: service?.minutes ?? 60)
        _offer = State(initialValue: service?.price ?? 0)
    }

    private var isLabel: Bool { session.role == .label }

    var body: some View {
        Form { Group {
            if isLabel {
                Section {
                    Button {
                        pickingPlace = true
                    } label: {
                        VStack(alignment: .leading) {
                            Text(place?.name ?? "Find the venue on Apple Maps")
                            if let a = place?.address, !a.isEmpty { Text(a).font(.ui(.caption)).foregroundStyle(Color.textSecondary) }
                        }
                    }
                } header: {
                    Text("Where's the show?")
                } footer: {
                    Text("Goes in \(artist.name)'s gig tracker with your contact details.")
                }
            }
            Section {
                if !artist.services.isEmpty {
                    Picker("Service", selection: $serviceID) {
                        ForEach(artist.services) { Text("\($0.name) · \(priceText($0.price))").tag($0.id) }
                    }
                    .onChange(of: serviceID) { _, id in
                        if let s = artist.services.first(where: { $0.id == id }) {
                            setMinutes = s.minutes
                            if s.price > 0 { offer = s.price }
                        }
                    }
                }
                DatePicker("Set starts", selection: $date, in: Date()...)
                Toggle("Load-in time", isOn: Binding(get: { loadIn != nil }, set: { loadIn = $0 ? date.addingTimeInterval(-3600) : nil }))
                if loadIn != nil {
                    DatePicker("Load-in", selection: Binding(get: { loadIn ?? date }, set: { loadIn = $0 }))
                }
                Stepper(value: $setMinutes, in: 0...720, step: 15) {
                    LabeledContent("Set length", value: setMinutes == 0 ? "Not set" : GigPlan.setLength(setMinutes))
                }
                LabeledContent("Your offer") {
                    TextField("0", value: $offer, format: .currency(code: currency))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("Book \(artist.name)")
            } footer: {
                let cents = PayMath.cents(offer)
                if cents >= PayMath.minCents && cents <= PayMath.maxCents {
                    Text("\(artist.name) keeps all \(PayMath.format(cents)). You'd pay \(PayMath.format(PayMath.bankQuote(cents).total)) from a bank account or \(PayMath.format(PayMath.quote(cents).total)) by card, once the gig is booked.")
                }
            }
            Section {
                TextEditor(text: $message).frame(minHeight: 100)
            } header: {
                Text("Message")
            } footer: {
                Text("The night, the crowd, what you need. \(artist.name) can accept, decline or send a counter offer.")
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Booking request")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if sending { ProgressView() } else { Button("Send") { Task { await send() } }.disabled(offer < 0) }
            }
        }
        .sheet(isPresented: $pickingPlace) {
            PlacePicker(prompt: "Find the venue") { place = $0 }
        }
        .alert("Couldn't send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func send() async {
        guard let uid = session.uid else { return }
        sending = true
        defer { sending = false }
        if isLabel {
            await sendAsLabel(uid)
            return
        }
        do {
            guard let v = try await Market.venue(uid), v.problems.isEmpty else {
                error = "Set up your venue profile first (Profile tab), so \(artist.name) knows who's asking."
                return
            }
            let service = artist.services.first { $0.id == serviceID }
            let b = Booking(venueId: uid, artistId: artist.id, venueName: v.name, artistName: artist.name,
                            venueAddress: v.address, venueLatitude: v.latitude, venueLongitude: v.longitude,
                            venueContactName: v.contactName, venuePhone: v.phone, venueEmail: v.email,
                            serviceName: service?.name ?? "", date: date, loadIn: loadIn, setMinutes: setMinutes,
                            offer: offer, status: .pending, lastBy: uid)
            try await Market.request(b, message: message)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// A label books for a show somewhere else: its own name and contact, the show's place.
    private func sendAsLabel(_ uid: String) async {
        guard let place else {
            error = "Pick where the show is, so \(artist.name) knows where to go."
            return
        }
        do {
            guard let l = try await Market.label(uid), l.problems.isEmpty else {
                error = "Set up your label's page first (Profile tab), so \(artist.name) knows who's asking."
                return
            }
            let service = artist.services.first { $0.id == serviceID }
            let b = Booking(venueId: uid, artistId: artist.id, venueName: l.name, artistName: artist.name,
                            venueAddress: String(place.address.prefix(300)), venueLatitude: place.latitude, venueLongitude: place.longitude,
                            venueContactName: l.contactName, venuePhone: l.phone, venueEmail: l.email,
                            serviceName: service?.name ?? "", date: date, loadIn: loadIn, setMinutes: setMinutes,
                            offer: offer, status: .pending, lastBy: uid,
                            bookerRole: .label, placeName: String(place.name.trimmed.prefix(120)))
            try await Market.request(b, message: message)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Inbox

/// The venues' Requests tab.
struct BookingsInbox: View {
    var body: some View {
        NavigationStack { BookingsList(isTab: true).appRoutes() }
    }
}

/// Every booking, grouped by who has to answer. Its own tab for venues; at the top of Gigs for
/// artists (pushed inside the Gigs tab's navigation stack).
struct BookingsList: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var model: BookingsModel
    /// Its own tab (no title across the top), rather than pushed inside another tab.
    var isTab = false

    var body: some View {
        let me = session.uid ?? ""
        let list = model.visible(me: me, blocked: session.blocked)
        let waiting = list.filter { $0.waitingOn(me) }
        let open = list.filter { $0.status.isOpen && !$0.waitingOn(me) }
        let booked = list.filter { $0.status == .accepted && $0.date >= Calendar.current.startOfDay(for: Date()) }
        let rest = list.filter { !$0.status.isOpen && !booked.contains($0) }
        List { Group {
            if model.loaded && list.isEmpty {
                ContentUnavailableView("No booking requests yet", systemImage: "tray",
                                       description: Text(session.role == .artist
                                           ? "Pitch a venue from Discover, answer a gig opening in your feed, or post your open dates. Venues and labels can also find you."
                                           : session.role == .label
                                           ? "Find an artist in Discover and tap Request a booking, or book one from an open date in your feed."
                                           : "Find an artist and tap Request a booking, or post a gig opening and let artists come to you."))
            }
            section("Waiting on you", waiting)
            section("Waiting on them", open)
            section("Booked", booked)
            section("Past and closed", rest)
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .tabRootTitle("Requests", hidden: isTab)
        .navigationDestination(for: BookingLink.self) { link in
            if let b = model.all.first(where: { $0.id == link.id }) { BookingDetail(booking: b) }
        }
    }

    @ViewBuilder private func section(_ title: String, _ items: [Booking]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { b in
                    NavigationLink(value: BookingLink(id: b.id)) { BookingRow(booking: b, me: session.uid ?? "") }
                }
            }
        }
    }
}

/// Its own type, so it can't clash with other String links in the stack it's pushed into.
struct BookingLink: Hashable {
    var id: String
}

struct BookingRow: View {
    let booking: Booking
    let me: String

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(booking.otherName(of: me)).font(.ui(.headline))
                Text(booking.date.formatted(date: .abbreviated, time: .shortened)).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                if !booking.serviceName.isEmpty { Text(booking.serviceName).font(.ui(.caption)).foregroundStyle(Color.textSecondary) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(money(booking.offer)).monospacedDigit()
                Text(booking.status.label)
                    .font(.ui(.caption2).bold())
                    .foregroundStyle(booking.status == .accepted ? Color.green : booking.waitingOn(me) ? Color.orange : Color.textSecondary)
            }
        }
    }
}

// MARK: One booking

struct BookingDetail: View {
    let booking: Booking
    @EnvironmentObject private var session: Session
    @State private var messages: [Message] = []
    @State private var listener: ListenerRegistration?
    @State private var draft = ""
    @State private var countering = false
    @State private var confirm: BookingAction?
    @State private var working = false
    @State private var error: String?
    @State private var artist: ArtistProfile?
    @State private var venue: VenueProfile?
    @State private var label: LabelProfile?
    @State private var myReview: Review?
    @State private var reviewChecked = false
    @State private var reviewing = false
    @State private var paying = false
    @EnvironmentObject private var pay: PayModel

    private var me: String { session.uid ?? "" }

    var body: some View {
        let actions = BookingRules.actions(for: booking, me: me)
        List { Group {
            Section {
                BookingStub(booking: booking, me: me)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            // The rest of the details (the stub above has the offer, time, length, place and status).
            if booking.loadIn != nil || !booking.serviceName.isEmpty || (booking.status.isOpen && !booking.waitingOn(me)) {
                Section {
                    if let l = booking.loadIn { LabeledContent("Load-in", value: l.formatted(date: .omitted, time: .shortened)) }
                    if !booking.serviceName.isEmpty { LabeledContent("Service", value: booking.serviceName) }
                    if booking.status.isOpen && !booking.waitingOn(me) {
                        Text("Waiting for \(booking.otherName(of: me)) to answer.")
                            .font(.ui(.footnote)).foregroundStyle(Color.textSecondary)
                    }
                }
            }

            if !actions.isEmpty {
                Section {
                    ForEach(actions, id: \.self) { a in
                        Button(BookingRules.label(a, for: booking, me: me, price: money(booking.offer)),
                               role: a == .decline || a == .cancel ? .destructive : nil) {
                            if a == .counter { countering = true } else { confirm = a }
                        }
                        .disabled(working)
                    }
                } footer: {
                    if session.role == .artist && actions.contains(.accept) {
                        Text("Accepting adds the gig to your Gigs tab with the venue, pay, contact and times filled in.")
                    }
                }
            }

            if booking.status == .accepted || booking.status.isOpen {
                agreementSection
            }

            if booking.status == .accepted {
                let paid = pay.forBooking(booking.id)
                Section {
                    ForEach(paid) { p in
                        NavigationLink(value: AppRoute.payment(p.id)) { PaymentRow(payment: p, me: me) }
                    }
                    // The venue pays the artist; the artist just sees the payment arrive.
                    if PayRules.canPay(session.role) {
                        Button("Pay \(booking.otherName(of: me))", systemImage: "dollarsign.circle") { paying = true }
                    } else if paid.isEmpty {
                        Text("No payment yet.").foregroundStyle(Color.textSecondary)
                    }
                } header: {
                    Text("Payment")
                } footer: {
                    Text(PayRules.canPay(session.role)
                         ? "Pay the artist through Artist Sphere from your bank account or by card. They get the full amount, and the gig is marked paid in their tracker."
                         : "When \(booking.venueName) pays you through Artist Sphere, it shows here and the gig is marked paid in your tracker. Set up payouts in the Pay tab so the money has somewhere to go.")
                }
            }

            if ReviewRules.canReview(booking, me: me) && reviewChecked {
                Section {
                    if let r = myReview {
                        LabeledContent("Your review") { Stars(value: r.stars) }
                    } else {
                        Button("Rate \(booking.otherName(of: me))", systemImage: "star") { reviewing = true }
                    }
                } footer: {
                    if myReview == nil {
                        Text("Reviews show on profiles and help artists and venues pick who to work with.")
                    }
                }
            }

            Section {
                if session.role?.books ?? false, let artist {
                    NavigationLink("View \(artist.name)'s profile") { ArtistProfileView(artist: artist) }
                }
                if session.role == .artist, let venue {
                    NavigationLink("View \(venue.name)") { VenueProfileView(venue: venue) }
                }
                if session.role == .artist, let label {
                    NavigationLink("View \(label.name)") { LabelProfileView(label: label) }
                }
            }

            Section("Messages") {
                if messages.isEmpty { Text("No messages yet.").foregroundStyle(Color.textSecondary) }
                ForEach(messages) { m in
                    MessageBubble(message: m, mine: m.from == me)
                        .listRowSeparator(.hidden)
                }
                HStack(alignment: .bottom) {
                    TextField("Message", text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                    Button {
                        let text = draft
                        draft = ""
                        Task {
                            do { try await Market.send(text, booking: booking.id, from: me) } catch { self.error = error.localizedDescription }
                        }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.ui(.title2))
                    }
                    .disabled(draft.trimmed.isEmpty)
                }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle(booking.status.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ReportBlockMenu(target: booking.otherParty(of: me), kind: "booking:\(booking.id)", name: booking.otherName(of: me))
        }
        .onAppear {
            listener = Market.listenMessages(booking: booking.id) { messages = $0 }
        }
        .onDisappear {
            listener?.remove()
            listener = nil
        }
        .task {
            // Both sides need the venue, for the agreement's stage and sound.
            if session.role?.books ?? false { artist = try? await Market.artist(booking.artistId) }
            if booking.byLabel {
                label = try? await Market.label(booking.venueId)
            } else {
                venue = try? await Market.venue(booking.venueId)
            }
            if ReviewRules.canReview(booking, me: me) {
                myReview = await Social.review(booking: booking.id, by: me)
                reviewChecked = true
            }
        }
        .sheet(isPresented: $countering) {
            NavigationStack { CounterForm(booking: booking) }
        }
        .sheet(isPresented: $reviewing) {
            NavigationStack { ReviewForm(booking: booking) { myReview = $0 } }
        }
        .sheet(isPresented: $paying) {
            let other = PayPerson(uid: booking.otherParty(of: me), name: booking.otherName(of: me),
                                  role: me == booking.venueId ? .artist : booking.booker)
            // A venue paying is offered the agreed fee less what it has already sent; an artist starts blank.
            let sent = pay.forBooking(booking.id).filter { $0.from == me && $0.status == .succeeded }.reduce(0) { $0 + $1.amount }
            let left = max(0, PayMath.cents(booking.offer) - sent)
            NavigationStack {
                PayForm(person: other, amount: me == booking.venueId ? PayMath.dollars(left) : 0, bookingId: booking.id,
                        note: booking.serviceName.isEmpty ? "Gig on \(booking.date.formatted(date: .abbreviated, time: .omitted))"
                                                          : "\(booking.serviceName), \(booking.date.formatted(date: .abbreviated, time: .omitted))")
            }
        }
        .confirmationDialog(confirm.map { BookingRules.label($0, for: booking, me: me, price: money(booking.offer)) } ?? "",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible) {
            if let a = confirm {
                Button(BookingRules.label(a, for: booking, me: me, price: money(booking.offer)),
                       role: a == .accept ? nil : .destructive) { Task { await run(a) } }
            }
        } message: {
            if confirm == .accept {
                let when = booking.date.formatted(date: .abbreviated, time: .shortened)
                Text(me == booking.venueId
                     ? "Book \(booking.artistName) for \(money(booking.offer)) on \(when)? It goes in their gig tracker."
                     : "Book this gig for \(money(booking.offer)) on \(when)?")
            } else if confirm == .decline {
                Text("Turn down this request?")
            } else {
                Text(booking.status == .accepted ? "Cancel a confirmed gig? Let them know why in a message." : "Withdraw your offer?")
            }
        }
        .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    /// What the venue provides, and the whole agreement to save or share. Before the booking is
    /// accepted it's a draft: accepting is both sides agreeing to it.
    @ViewBuilder private var agreementSection: some View {
        let room = venue.map(GigAgreement.Room.init)
        Section {
            if let room, !room.lines.isEmpty {
                ForEach(room.lines, id: \.0) { line in
                    LabeledContent(line.0) { Text(line.1).multilineTextAlignment(.trailing) }
                }
            } else if venue != nil {
                Text("\(booking.venueName) hasn't listed its stage or sound yet. Ask in a message.")
                    .font(.ui(.footnote)).foregroundStyle(Color.textSecondary)
            }
            ShareLink(item: GigAgreement.text(booking, room: room, money: money),
                      subject: Text("Gig agreement: \(booking.artistName) \(booking.byLabel ? "for" : "at") \(booking.venueName)")) {
                Label(booking.status == .accepted ? "Share agreement" : "Share draft agreement",
                      systemImage: "doc.text")
            }
        } header: {
            Text(booking.status == .accepted ? "Gig agreement" : "Draft agreement")
        } footer: {
            Text(booking.status == .accepted
                 ? "Pay, times, where, what's provided and how changes and cancelling work, all in one place. Save it to Files or send it to your band."
                 : "When this is accepted, these terms are what both sides agreed to. Anything else you need, ask for it in a message or a counter offer.")
        }
    }

    private func run(_ a: BookingAction) async {
        working = true
        defer { working = false }
        do { try await Market.answer(booking, a, by: me) } catch { self.error = error.localizedDescription }
    }
}

struct MessageBubble: View {
    let message: Message
    let mine: Bool

    var body: some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                Text(message.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(mine ? Color.brand : Color.textSecondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(mine ? Color.white : Color.primary)
                Text(message.at.formatted(date: .abbreviated, time: .shortened)).font(.ui(.caption2)).foregroundStyle(Color.textSecondary)
            }
            if !mine { Spacer(minLength: 40) }
        }
    }
}

struct CounterForm: View {
    let booking: Booking
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var loadIn: Date?
    @State private var setMinutes: Int
    @State private var offer: Double
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?

    private var currency: String { Locale.current.currency?.identifier ?? "USD" }

    init(booking: Booking) {
        self.booking = booking
        _date = State(initialValue: booking.date)
        _loadIn = State(initialValue: booking.loadIn)
        _setMinutes = State(initialValue: booking.setMinutes)
        _offer = State(initialValue: booking.offer)
    }

    var body: some View {
        Form { Group {
            Section {
                LabeledContent("Offer") {
                    TextField("0", value: $offer, format: .currency(code: currency))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                DatePicker("Set starts", selection: $date, in: Date()...)
                Toggle("Load-in time", isOn: Binding(get: { loadIn != nil }, set: { loadIn = $0 ? date.addingTimeInterval(-3600) : nil }))
                if loadIn != nil {
                    DatePicker("Load-in", selection: Binding(get: { loadIn ?? date }, set: { loadIn = $0 }))
                }
                Stepper(value: $setMinutes, in: 0...720, step: 15) {
                    LabeledContent("Set length", value: setMinutes == 0 ? "Not set" : GigPlan.setLength(setMinutes))
                }
            } header: {
                Text("Change what you need")
            }
            Section("Why (optional)") {
                TextEditor(text: $note).frame(minHeight: 70)
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Counter offer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if sending { ProgressView() } else { Button("Send") { Task { await send() } }.disabled(offer < 0) }
            }
        }
        .alert("Couldn't send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func send() async {
        guard let uid = session.uid else { return }
        sending = true
        defer { sending = false }
        do {
            try await Market.counter(booking, date: date, loadIn: loadIn, setMinutes: setMinutes, offer: offer, by: uid)
            let summary = "Counter offer: \(money(offer)), \(date.formatted(date: .abbreviated, time: .shortened))."
            try await Market.send(note.trimmed.isEmpty ? summary : summary + "\n" + note, booking: booking.id, from: uid)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The top of a booking, shaped like a ticket stub (branding/redesign/board.png): who it's with
/// above the tear line, and the deal below it with the offer as the biggest thing on screen.
struct BookingStub: View {
    let booking: Booking
    let me: String

    private var statusColor: Color {
        switch booking.status {
        case .accepted: return .green
        case .declined, .cancelled: return Color.textSecondary
        default: return booking.waitingOn(me) ? .orange : Color.textSecondary
        }
    }

    private var statusText: String {
        booking.status.isOpen && booking.waitingOn(me) ? "Needs your answer" : booking.status.label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Avatar(url: "", name: booking.otherName(of: me), size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(booking.otherName(of: me)).font(.ui(.headline))
                    Text(me == booking.venueId ? "You asked to book them" : (booking.byLabel ? "A label wants to book you" : "Wants to book you"))
                        .font(.ui(.subheadline)).foregroundStyle(Color.textSecondary)
                }
            }
            .padding(18)

            // The tear line, with a notch cut into each side.
            ZStack {
                Line().stroke(style: StrokeStyle(lineWidth: 1.5, dash: [5, 5])).foregroundStyle(Color.border)
                    .frame(height: 1).padding(.horizontal, 20)
                HStack {
                    Circle().fill(Color.black).frame(width: 22, height: 22).offset(x: -11)
                    Spacer()
                    Circle().fill(Color.black).frame(width: 22, height: 22).offset(x: 11)
                }
            }
            .frame(height: 22)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(booking.status == .countered ? "Counter offer" : "Offer").font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                    Text(money(booking.offer)).font(.display(38, .black, relativeTo: .largeTitle)).foregroundStyle(Color.brand)
                        .minimumScaleFactor(0.6).lineLimit(1)
                }
                HStack(alignment: .top, spacing: 24) {
                    fact("Set starts", booking.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                    if booking.setMinutes > 0 { fact("Length", GigPlan.setLength(booking.setMinutes)) }
                }
                if booking.byLabel || !booking.whereName.isEmpty {
                    fact("Where", [booking.whereName, booking.venueAddress].filter { !$0.isEmpty }.joined(separator: ", "))
                }
                Label(statusText, systemImage: "circle.fill")
                    .labelStyle(StatusLabelStyle())
                    .foregroundStyle(statusColor)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
        .background(Color.raised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            Text(value).font(.ui(.subheadline).weight(.semibold))
        }
    }

    private struct Line: Shape {
        func path(in r: CGRect) -> Path { Path { p in p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } }
    }

    /// A small dot and the words, in an outlined capsule.
    private struct StatusLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) {
                configuration.icon.font(.system(size: 7))
                configuration.title.font(.ui(.caption).weight(.bold))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .overlay(Capsule().strokeBorder(.foreground.opacity(0.5), lineWidth: 1.5))
        }
    }
}
