import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

// Tickets: a host's events, the event editor, its sales dashboard and guest list, the door
// scanner, and the Events tab on profiles. Buying is in the app too: the checkout sheet (Stripe's
// payment sheet, card or Apple Pay) and Your tickets with their QR codes. Nothing in the app sends
// anyone to the website; the ticket page (artistsphere.app/e/<event>) is for people without the
// app. The logic is GigBook/Logic/Tickets.swift.

// MARK: Buying

/// Pick tickets and pay, without leaving the app.
struct BuyTicketsView: View {
    @StateObject private var watch: EventWatch
    @Environment(\.dismiss) private var dismiss
    @State private var cart = TicketCart()
    @State private var name = ""
    @State private var paying = false
    @State private var error: String?
    @State private var bought: BoughtOrder?

    init(event: EventListing) {
        _watch = StateObject(wrappedValue: EventWatch(event))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let bought {
                    BoughtOrderView(order: bought, justBought: true)
                } else {
                    form(watch.event)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(bought == nil ? "Cancel" : "Done") { dismiss() }
                        .disabled(paying)
                }
            }
        }
        .interactiveDismissDisabled(paying)
        .onChange(of: watch.event) { _, e in cart.fit(e) }
        .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func form(_ e: EventListing) -> some View {
        let quote = cart.quote(e)
        return Form {
            // A poster across the top (branding/redesign/board.png): the event's stage-light art with
            // the title over it, then the facts in two columns.
            Section {
                FeatureCard(title: e.title, subtitle: e.hostName.isEmpty ? "" : "Hosted by \(e.hostName)",
                            tag: e.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()).uppercased(),
                            tagColor: .brand, height: 300, titleSize: 30)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                HStack(alignment: .top, spacing: 16) {
                    PosterFact(title: "When", value: e.startsAt.formatted(date: .abbreviated, time: .shortened))
                    PosterFact(title: "Where", value: e.place.label)
                }
                .padding(.vertical, 4)
                if !e.details.trimmed.isEmpty {
                    Text(e.details).font(.ui(.subheadline))
                }
            }

            if !e.canBuy() {
                Section {
                    Label(e.isCancelled ? "This event was cancelled." : e.isPast() ? "This event has already happened."
                          : e.status == .paused ? "Tickets aren't on sale right now." : "Sold out.",
                          systemImage: "ticket")
                }
            }

            Section {
                ForEach(e.tiers) { t in
                    tierRow(t, in: e)
                }
            } header: {
                Text("Tickets")
            } footer: {
                Text("Prices include the service fee. Up to \(TicketRules.maxPerOrder) tickets an order.")
            }

            Section {
                TextField("Your name", text: $name)
                    .textContentType(.name)
                    .onChange(of: name) { _, v in if v.count > 80 { name = String(v.prefix(80)) } }
            } header: {
                Text("Name for the guest list")
            } footer: {
                Text("Leave it blank to use your profile name.")
            }

            if let quote {
                Section {
                    LabeledContent("Tickets (\(cart.count))", value: PayMath.format(quote.amount))
                    LabeledContent("Service fee", value: PayMath.format(quote.fee))
                    LabeledContent("Total", value: PayMath.format(quote.total)).bold()
                } footer: {
                    Text("Pay with a card or Apple Pay, right here through Stripe. The host gets the full ticket price; the service fee covers card processing and Artist Sphere. Your tickets show up in the app straight away.")
                }
            }
        }
        // The pay button stays pinned to the bottom while they scroll the tiers.
        .safeAreaInset(edge: .bottom) {
            if let quote {
                Button {
                    Task { await pay(e) }
                } label: {
                    HStack {
                        if paying { ProgressView().tint(Color.onBrand) } else {
                            Text("Pay \(PayMath.format(quote.total))")
                            Spacer()
                            Text("\(cart.count) ticket\(cart.count == 1 ? "" : "s")").opacity(0.7)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.brand)
                .disabled(paying || !e.canBuy())
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
        }
        .navigationTitle("Tickets")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tierRow(_ t: TicketTier, in e: EventListing) -> some View {
        let left = e.left(t)
        let n = cart.count(t)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name).font(.ui(.headline))
                if !t.details.isEmpty { Text(t.details).font(.ui(.caption)).foregroundStyle(Color.textSecondary) }
                Text(PayMath.format(EventListing.allIn(t.price)) + " incl. fees").font(.ui(.subheadline)).monospacedDigit()
                if left == 0 {
                    Text("Sold out").font(.ui(.caption).bold()).foregroundStyle(.red)
                } else if left <= 10 {
                    Text("Only \(left) left").font(.ui(.caption).bold()).foregroundStyle(.orange)
                }
            }
            Spacer()
            if left > 0 && e.canBuy() {
                Stepper(value: Binding(get: { n }, set: { cart.set(t, $0, in: e) }),
                        in: 0...max(n, cart.maximum(t, in: e))) {
                    Text("\(n)").monospacedDigit().font(.ui(.headline))
                }
                .fixedSize()
                .accessibilityLabel("\(t.name) tickets")
                .accessibilityValue("\(n)")
            }
        }
    }

    private func pay(_ e: EventListing) async {
        paying = true
        defer { paying = false }
        do {
            switch try await Tickets.buy(eventId: e.id, cart: cart, name: name) {
            case .bought(let order):
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                bought = order
            case .cancelled:
                break
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Every ticket you've bought in the app (Pay → Your tickets).
struct MyTicketsView: View {
    @StateObject private var model = MyTicketsModel()

    var body: some View {
        let split = BoughtOrder.sorted(model.orders)
        List { Group {
            if !split.upcoming.isEmpty {
                Section("Coming up") {
                    ForEach(split.upcoming) { o in
                        NavigationLink(value: AppRoute.boughtOrder(o)) { BoughtOrderRow(order: o) }
                    }
                }
            }
            if !split.past.isEmpty {
                Section("Past, cancelled and refunded") {
                    ForEach(split.past) { o in
                        NavigationLink(value: AppRoute.boughtOrder(o)) { BoughtOrderRow(order: o) }
                    }
                }
            }
            if model.loaded && model.orders.isEmpty {
                ContentUnavailableView("No tickets yet", systemImage: "ticket",
                                       description: Text(model.error ?? "Tickets you buy from an artist's or venue's Events tab show up here, ready to scan at the door."))
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .overlay { if !model.loaded { ProgressView() } }
        .tabRootTitle("Your tickets")
        // Once, not again each time you come back from a ticket (pull down to refresh).
        .task { if !model.loaded { await model.load() } }
        .refreshable { await model.load() }
    }
}

struct BoughtOrderRow: View {
    let order: BoughtOrder

    var body: some View {
        HStack(spacing: 12) {
            if let e = order.event { EventDateBadge(date: e.startsAt) }
            VStack(alignment: .leading, spacing: 2) {
                Text(order.event?.title ?? "Event").font(.ui(.headline)).lineLimit(2)
                Text(order.summary).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                if let note = BoughtOrderView.note(order) {
                    Text(note).font(.ui(.caption).bold()).foregroundStyle(.red)
                }
            }
        }
    }
}

/// One order: the event, and each ticket's QR code to show at the door.
struct BoughtOrderView: View {
    let order: BoughtOrder
    var justBought = false

    /// Why these tickets won't get anyone in, if they won't.
    static func note(_ o: BoughtOrder) -> String? {
        if o.status == .refunded { return "Refunded" }
        if o.status == .disputed { return "Disputed" }
        if o.event?.status == "cancelled" { return "Event cancelled" }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if justBought {
                    Label("You're going! Find these anytime in Your tickets.", systemImage: "checkmark.seal.fill")
                        .font(.ui(.subheadline).bold())
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let e = order.event {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(e.title).font(.ui(.title2).bold())
                        Text(e.startsAt.formatted(date: .complete, time: .shortened))
                        Text([e.placeName, e.placeAddress].filter { !$0.isEmpty }.joined(separator: ", "))
                            .foregroundStyle(Color.textSecondary)
                        if !e.hostName.isEmpty {
                            Text("Hosted by \(e.hostName)").font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let note = Self.note(order) {
                    Label(order.status == .paid ? "\(note). Contact the host about a refund." : "\(note): these tickets won't scan at the door.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(order.tickets) { t in
                    TicketCardView(ticket: t, voided: order.status != .paid)
                }
                VStack(spacing: 6) {
                    LabeledContent(order.summary, value: PayMath.format(order.subtotal))
                    LabeledContent("Service fee", value: PayMath.format(order.fee))
                    LabeledContent("Paid", value: PayMath.format(order.total)).bold()
                }
                .font(.ui(.subheadline))
                .padding()
                .background(Color.textSecondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding()
        }
        .navigationTitle("Tickets")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One ticket: a big QR code for the door scanner.
struct TicketCardView: View {
    let ticket: BoughtTicket
    let voided: Bool

    private var usable: Bool { !voided && ticket.status == .valid }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(ticket.tierName).font(.ui(.headline))
                Spacer()
                if ticket.of > 1 { Text("\(ticket.n) of \(ticket.of)").font(.ui(.subheadline)).foregroundStyle(Color.textSecondary) }
            }
            QRCodeImage(text: ticket.qr)
                .frame(width: 220, height: 220)
                .opacity(usable ? 1 : 0.25)
                .accessibilityLabel("Ticket QR code")
            Text(ticket.short).font(.ui(.caption).monospaced()).foregroundStyle(Color.textSecondary)
            if !ticket.holderName.isEmpty { Text(ticket.holderName).font(.ui(.subheadline)) }
            if ticket.status == .used {
                Text("Scanned in").font(.ui(.caption).bold()).foregroundStyle(Color.textSecondary)
            } else if !usable {
                Text("Not valid").font(.ui(.caption).bold()).foregroundStyle(.red)
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.glowRing))
        .environment(\.colorScheme, .light)
    }
}

/// A QR code drawn on the phone (no network), crisp at any size.
struct QRCodeImage: View {
    let text: String

    var body: some View {
        if let image = Self.make(text) {
            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
        } else {
            Image(systemName: "qrcode").resizable().scaledToFit().foregroundStyle(Color.textSecondary)
        }
    }

    static func make(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let out = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: Your events

/// Every event you're selling tickets to, and New event. From Pay → Events, or your profile's Events tab.
struct EventsView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var pay: PayModel
    @StateObject private var model = MyEventsModel()
    @State private var creating: EventListing?
    @State private var preparing = false

    var body: some View {
        List { Group {
            if pay.stage != .ready {
                Section {
                    Label("Set up payouts in the Pay tab before you sell tickets, so the money has somewhere to go. You can make events now and put them on sale after.",
                          systemImage: "building.columns")
                        .font(.ui(.footnote))
                }
            }
            Section {
                Button {
                    Task { await newEvent() }
                } label: {
                    Label("New event", systemImage: "plus.circle.fill").font(.ui(.headline))
                }
                .disabled(preparing)
            } footer: {
                Text("People on Artist Sphere buy right in the app from your profile's Events tab, with a card or Apple Pay. Fans without the app can use your ticket link. Buyers pay a service fee on top, so you get the full ticket price. You scan their tickets at the door.")
            }
            if !model.upcoming.isEmpty {
                Section("Coming up") {
                    ForEach(model.upcoming) { e in
                        NavigationLink(value: AppRoute.eventDashboard(e)) { EventRow(event: e) }
                    }
                }
            }
            if !model.finished.isEmpty {
                Section("Past and cancelled") {
                    ForEach(model.finished) { e in
                        NavigationLink(value: AppRoute.eventDashboard(e)) { EventRow(event: e) }
                    }
                }
            }
            if model.loaded && model.events.isEmpty {
                ContentUnavailableView("No events yet", systemImage: "ticket",
                                       description: Text("Make one for your next show and share its ticket link."))
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Events")
        .task(id: session.uid) { model.start(uid: session.uid ?? "") }
        .sheet(item: $creating) { e in
            NavigationStack { EventEditor(event: e) }
        }
    }

    /// A venue's own address is filled in to start with.
    private func newEvent() async {
        var draft = EventListing()
        if pay.stage != .ready { draft.status = .paused }
        if session.role == .venue, let uid = session.uid {
            preparing = true
            if let v = try? await Market.venue(uid), let place = PostPlace(venue: v) { draft.place = place }
            preparing = false
        }
        creating = draft
    }
}

struct EventRow: View {
    let event: EventListing

    var body: some View {
        HStack(spacing: 12) {
            EventDateBadge(date: event.startsAt)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(.ui(.headline)).lineLimit(2)
                Text(event.place.name).font(.ui(.caption)).foregroundStyle(Color.textSecondary).lineLimit(1)
                Text(statusLine).font(.ui(.caption).bold()).foregroundStyle(statusColor)
            }
        }
    }

    private var statusLine: String {
        if event.isCancelled { return "Cancelled" }
        let sold = "\(event.ticketsSold) of \(event.capacity) sold"
        if event.isPast() { return sold }
        return event.status == .paused ? "Paused · \(sold)" : sold
    }

    private var statusColor: Color {
        if event.isCancelled { return .red }
        return event.status == .paused ? .orange : .secondary
    }
}

/// "MAR / 14", like a ticket stub.
struct EventDateBadge: View {
    let date: Date

    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(.ui(.caption2).bold())
                .foregroundStyle(Color.onBrand)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
                .background(Color.brand)
            Text(date.formatted(.dateTime.day()))
                .font(.ui(.title3).bold())
                .monospacedDigit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 48, height: 52)
        .background(Color.brand.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}

// MARK: Editing

struct EventEditor: View {
    @State var event: EventListing
    @EnvironmentObject private var pay: PayModel
    @Environment(\.dismiss) private var dismiss
    @State private var pickingPlace = false
    @State private var saving = false
    @State private var error: String?

    private var isNew: Bool { event.id.isEmpty }

    var body: some View {
        Form { Group {
            Section {
                TextField("Event name", text: $event.title)
                    .onChange(of: event.title) { _, v in
                        if v.count > TicketRules.titleLength { event.title = String(v.prefix(TicketRules.titleLength)) }
                    }
                DatePicker("Starts", selection: $event.startsAt, in: (isNew ? Date() : Date.distantPast)...,
                           displayedComponents: [.date, .hourAndMinute])
                Button {
                    pickingPlace = true
                } label: {
                    VStack(alignment: .leading) {
                        Text(event.place.isValid ? event.place.name : "Where? Find it on Apple Maps")
                        if event.place.isValid && !event.place.address.isEmpty {
                            Text(event.place.address).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                        }
                    }
                }
            }
            Section {
                TextEditor(text: $event.details).frame(minHeight: 100)
            } header: {
                Text("About the event")
            } footer: {
                Text("The lineup, door time, age limit: anything buyers should know.")
            }
            Section {
                ForEach($event.tiers) { $t in
                    NavigationLink {
                        TierEditor(tier: $t, minimum: event.minimumCapacity(t))
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(t.name.isEmpty ? "New ticket" : t.name)
                                Text("\(t.capacity) for sale" + (event.sold(t) > 0 ? " · \(event.sold(t)) sold" : ""))
                                    .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                            }
                            Spacer()
                            Text(t.price > 0 ? PayMath.format(t.price) : "Set a price").monospacedDigit()
                        }
                    }
                }
                .onDelete(perform: removeTiers)
                if event.tiers.count < TicketRules.maxTiers {
                    Button("Add a kind of ticket", systemImage: "plus") {
                        event.tiers.append(TicketTier(name: "", price: event.tiers.last?.price ?? 2000))
                    }
                }
            } header: {
                Text("Tickets")
            } footer: {
                Text("For example General admission, VIP or Early bird, each with its own price and number. Buyers pay a service fee on top, so you get the full price.")
            }
            Section {
                Picker("Sales", selection: $event.status) {
                    Text("On sale").tag(EventStatus.onSale)
                    Text("Paused").tag(EventStatus.paused)
                }
            } footer: {
                if pay.stage != .ready {
                    Text("Set up payouts in the Pay tab before putting tickets on sale. Until then, save it as Paused.")
                } else {
                    Text("Paused keeps the ticket page up but stops sales.")
                }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle(isNew ? "New event" : "Edit event")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView() } else { Button("Save") { Task { await save() } } }
            }
        }
        .sheet(isPresented: $pickingPlace) {
            PlacePicker(prompt: "Where is it?") { p in
                event.place = PostPlace(name: p.name, address: p.address, city: p.city, latitude: p.latitude, longitude: p.longitude)
            }
        }
        .alert("Almost there", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func removeTiers(_ offsets: IndexSet) {
        let removable = offsets.filter { event.canRemove(event.tiers[$0]) }
        if removable.count < offsets.count {
            error = "Tickets that have sold can't be removed. Lower how many are for sale instead."
        }
        event.tiers.remove(atOffsets: IndexSet(removable))
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await Tickets.save(event)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct TierEditor: View {
    @Binding var tier: TicketTier
    /// Sold or being bought: the number for sale can't go lower.
    let minimum: Int
    @State private var dollars: Double = 0

    var body: some View {
        Form { Group {
            Section {
                TextField("Name, like General admission or VIP", text: $tier.name)
                    .onChange(of: tier.name) { _, v in
                        if v.count > TicketRules.tierNameLength { tier.name = String(v.prefix(TicketRules.tierNameLength)) }
                    }
                LabeledContent("Price") {
                    TextField("0", value: $dollars, format: .currency(code: "USD"))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("How many for sale") {
                    TextField("0", value: $tier.capacity, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                if minimum > 0 { Text("\(minimum) already sold or being bought, so it can't go below that.") }
            }
            Section("Details (optional)") {
                TextField("What's included, like balcony seats or a drink", text: $tier.details, axis: .vertical)
                    .onChange(of: tier.details) { _, v in
                        if v.count > TicketRules.tierDetailsLength { tier.details = String(v.prefix(TicketRules.tierDetailsLength)) }
                    }
            }
            if tier.price >= TicketRules.minPrice {
                Section {
                    LabeledContent("You get", value: PayMath.format(tier.price))
                    LabeledContent("Service fee", value: PayMath.format(PayMath.ticketQuote(tier.price, count: 1).fee))
                    LabeledContent("Buyer pays", value: PayMath.format(PayMath.ticketQuote(tier.price, count: 1).total)).bold()
                } header: {
                    Text("For one ticket")
                } footer: {
                    Text("The service fee covers card processing and Artist Sphere (5% + 99¢ a ticket). The ticket page shows buyers the price with fees included.")
                }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle(tier.name.isEmpty ? "Ticket" : tier.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { dollars = PayMath.dollars(tier.price) }
        .onChange(of: dollars) { _, v in tier.price = PayMath.cents(v) }
    }
}

// MARK: An event's dashboard

struct EventDashboard: View {
    @StateObject private var live: EventLive
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var scanning = false
    @State private var showingGuests = false
    @State private var confirmCancel = false
    @State private var confirmDelete = false
    @State private var working = false
    @State private var error: String?

    init(event: EventListing) {
        _live = StateObject(wrappedValue: EventLive(event))
    }

    var body: some View {
        Group {
            if let e = live.event { content(e) } else { ProgressView() }
        }
        .navigationTitle("Event")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showingGuests) { GuestListView(live: live) }
        .onChange(of: live.gone) { _, gone in if gone { dismiss() } }
        .fullScreenCover(isPresented: $scanning) { ScannerScreen(live: live) }
        .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func content(_ e: EventListing) -> some View {
        let sales = TicketMath.sales(live.orders)
        let admitted = TicketMath.checkedIn(live.tickets)
        let valid = live.tickets.filter { $0.status != .void }.count
        return List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(e.title).font(.ui(.title3).bold())
                    Text(e.startsAt.formatted(date: .complete, time: .shortened)).font(.ui(.subheadline))
                    Text(e.place.label).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary)
                    Text(e.isPast() && !e.isCancelled ? "Over" : e.status.label)
                        .font(.ui(.caption).bold())
                        .foregroundStyle(e.isCancelled ? Color.red : e.status == .paused ? Color.orange : Color.green)
                }
                .padding(.vertical, 4)
            }

            if !e.isCancelled {
                Section {
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan tickets at the door", systemImage: "qrcode.viewfinder").font(.ui(.headline))
                    }
                    if let url = e.webURL {
                        ShareLink(item: url, subject: Text(e.title), message: Text("Tickets for \(e.title)")) {
                            Label("Share the ticket link", systemImage: "square.and.arrow.up")
                        }
                    }
                } footer: {
                    Text("People with the app buy from your profile's Events tab. For everyone else, post the link, put it in your bio, or turn it into a QR code for posters.")
                }
            }

            Section {
                ForEach(e.tiers) { t in
                    LabeledContent(t.name) {
                        Text("\(e.sold(t)) of \(t.capacity) · \(PayMath.format(t.price))").monospacedDigit()
                    }
                }
                LabeledContent("Tickets sold", value: "\(sales.tickets)")
                LabeledContent("You've made", value: PayMath.format(sales.cents))
                LabeledContent("Checked in", value: "\(admitted) of \(valid)")
            } header: {
                Text("Sales")
            } footer: {
                Text("Ticket money lands in your Stripe balance, then your bank, like other payments (Pay → Balance, payouts and bank).")
            }

            Section {
                // Opened by state (below), not a link in this live list: sales arriving while it
                // opens could otherwise leave a blank screen.
                Button {
                    showingGuests = true
                } label: {
                    HStack {
                        LabeledContent("Guest list", value: "\(TicketMath.guests(live.orders).count) orders")
                        Image(systemName: "chevron.right").font(.ui(.footnote).bold()).foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(Color.primary)
                }
            }

            if !e.isCancelled {
                Section {
                    if !e.isPast() {
                        Button(e.status == .onSale ? "Pause sales" : "Put tickets on sale") {
                            Task { await setStatus(e, e.status == .onSale ? .paused : .onSale) }
                        }
                        .disabled(working)
                    }
                    Button("Cancel event", role: .destructive) { confirmCancel = true }
                        .disabled(working)
                }
            }
            if live.orders.isEmpty && e.ticketsSold == 0 {
                Section {
                    Button("Delete event", role: .destructive) { confirmDelete = true }
                        .disabled(working)
                }
            }
        }
        .toolbar {
            if !e.isCancelled {
                Button("Edit") { editing = true }
            }
        }
        .sheet(isPresented: $editing) {
            NavigationStack { EventEditor(event: e) }
        }
        .confirmationDialog("Cancel \(e.title)?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Cancel event", role: .destructive) { Task { await setStatus(e, .cancelled) } }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text(e.ticketsSold > 0
                 ? "Sales stop and the ticket page says it's cancelled. \(e.ticketsSold) tickets have been sold, and buyers aren't refunded automatically: contact Artist Sphere (Profile → gear → Help and contact) to refund them. This can't be undone."
                 : "Sales stop and the ticket page says it's cancelled. This can't be undone.")
        }
        .confirmationDialog("Delete \(e.title)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete event", role: .destructive) { Task { await delete(e) } }
        } message: {
            Text("Its ticket page stops working.")
        }
    }

    private func setStatus(_ e: EventListing, _ status: EventStatus) async {
        working = true
        defer { working = false }
        do { try await Tickets.setStatus(e, status) } catch { self.error = error.localizedDescription }
    }

    private func delete(_ e: EventListing) async {
        working = true
        defer { working = false }
        do {
            try await Tickets.delete(e.id)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Who bought tickets, A to Z, and how many of each order have come in.
struct GuestListView: View {
    @ObservedObject var live: EventLive
    @State private var search = ""

    var body: some View {
        let all = TicketMath.guests(live.orders)
        let key = search.searchKey
        let shown = key.isEmpty ? all : all.filter { ($0.name + " " + $0.email).searchKey.contains(key) }
        let refunded = live.orders.filter { $0.status == .refunded || $0.status == .disputed }
        List { Group {
            if all.isEmpty {
                ContentUnavailableView("No tickets sold yet", systemImage: "person.3",
                                       description: Text("Buyers show up here as soon as they've paid."))
            }
            ForEach(shown) { o in
                let scanned = TicketMath.scanned(o, tickets: live.tickets)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(o.name.isEmpty ? "No name" : o.name).font(.ui(.headline))
                        Spacer()
                        Text("\(scanned)/\(o.count) in")
                            .font(.ui(.caption).bold())
                            .foregroundStyle(scanned == o.count ? Color.green : Color.textSecondary)
                    }
                    Text(o.summary).font(.ui(.subheadline))
                    if !o.email.isEmpty {
                        Text(o.email).font(.ui(.caption)).foregroundStyle(Color.textSecondary).textSelection(.enabled)
                    }
                }
            }
            if !refunded.isEmpty {
                Section("Refunded or disputed") {
                    ForEach(refunded) { o in
                        VStack(alignment: .leading) {
                            Text(o.name.isEmpty ? "No name" : o.name)
                            Text("\(o.summary) · \(o.status.label)").font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                        }
                    }
                }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .searchable(text: $search, prompt: "Name or email")
        .navigationTitle("Guest list")
    }
}

// MARK: The door

/// Full-screen camera that checks each ticket's QR code with the server, so a copy of a ticket
/// can't get in twice, even with two people scanning on two phones.
struct ScannerScreen: View {
    @ObservedObject var live: EventLive
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var result: ScanResult?
    @State private var problem: String?
    @State private var lastText = ""
    @State private var lastAt = Date.distantPast
    @State private var busy = false
    /// The last ticket let in, so a mistaken scan can be undone.
    @State private var undoText: String?

    private var eventId: String { live.event?.id ?? "" }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if access == .authorized {
                QRScannerView { handle($0) }.ignoresSafeArea()
                RoundedRectangle(cornerRadius: 24)
                    .stroke(.white.opacity(0.8), lineWidth: 3)
                    .frame(width: 240, height: 240)
                    .accessibilityHidden(true)
            } else if access == .denied || access == .restricted {
                VStack(spacing: 16) {
                    Text("Artist Sphere needs the camera to scan tickets.").font(.ui(.headline)).multilineTextAlignment(.center)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.brand)
                    .foregroundStyle(Color.onBrand)
                }
                .foregroundStyle(.white)
                .padding()
            }
            VStack {
                topBar
                Spacer()
                banner
            }
            .padding()
        }
        .task {
            if access == .notDetermined {
                let ok = await AVCaptureDevice.requestAccess(for: .video)
                access = ok ? .authorized : .denied
            }
        }
    }

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(live.event?.title ?? "").font(.ui(.headline)).lineLimit(1)
                Text("Checked in \(TicketMath.checkedIn(live.tickets)) of \(live.tickets.filter { $0.status != .void }.count)")
                    .font(.ui(.subheadline)).monospacedDigit()
            }
            Spacer()
            Button("Done") { dismiss() }
                .buttonStyle(.brand)
                .foregroundStyle(Color.onBrand)
        }
        .foregroundStyle(.white)
        .padding(12)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private var banner: some View {
        if busy {
            ProgressView().tint(.white).padding()
        } else if let problem {
            card(color: .gray, icon: "wifi.exclamationmark", title: "Couldn't check", detail: problem)
        } else if let r = result {
            VStack(spacing: 10) {
                card(color: r.isGood ? .green : (r == .undone ? .gray : .red),
                     icon: r.isGood ? "checkmark.circle.fill" : (r == .undone ? "arrow.uturn.backward.circle.fill" : "xmark.octagon.fill"),
                     title: r.title, detail: r.detail)
                if r.isGood, undoText != nil {
                    Button("Undo this scan") { Task { await undo() } }
                        .buttonStyle(.bordered)
                        .tint(.white)
                }
            }
        } else {
            Text("Point the camera at a ticket's QR code.")
                .font(.ui(.subheadline))
                .foregroundStyle(.white)
                .padding(12)
                .background(.black.opacity(0.55), in: Capsule())
        }
    }

    private func card(color: Color, icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 40))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(.title2).bold())
                Text(detail).font(.ui(.subheadline))
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding()
        .frame(maxWidth: .infinity)
        .background(color, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }

    private func handle(_ text: String) {
        guard !busy else { return }
        // The camera sees the same code many times a second.
        if text == lastText && Date().timeIntervalSince(lastAt) < 4 { return }
        lastText = text
        lastAt = Date()
        busy = true
        problem = nil
        Task {
            do {
                let r = try await Tickets.checkIn(eventId: eventId, scanned: text)
                result = r
                undoText = r.isGood ? text : nil
                UINotificationFeedbackGenerator().notificationOccurred(r.isGood ? .success : .error)
            } catch {
                problem = error.localizedDescription
                // Let the same ticket be tried again straight away.
                lastText = ""
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
            busy = false
        }
    }

    private func undo() async {
        guard let text = undoText else { return }
        busy = true
        defer { busy = false }
        do {
            result = try await Tickets.checkIn(eventId: eventId, scanned: text, undo: true)
            undoText = nil
            lastText = ""
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// The camera, reporting each QR code it reads.
struct QRScannerView: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerController {
        let c = QRScannerController()
        c.onCode = onCode
        return c
    }

    func updateUIViewController(_ c: QRScannerController, context: Context) {
        c.onCode = onCode
    }
}

final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        preview = layer
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let s = session
        // startRunning blocks, so it's kept off the main thread.
        DispatchQueue.global(qos: .userInitiated).async { if !s.isRunning { s.startRunning() } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { if s.isRunning { s.stopRunning() } }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        guard let value = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        // The delegate queue is the main queue (set above).
        MainActor.assumeIsolated { self.onCode?(value) }
    }
}

// MARK: On profiles

/// A profile's Events tab: upcoming events with ticket links. On your own, a way in to sell tickets.
struct ProfileEventsTab: View {
    let events: [EventListing]
    let loaded: Bool
    let isMine: Bool
    let name: String
    /// Shares the tab with services and prices: no events is one quiet line, not a big empty screen.
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isMine {
                NavigationLink(value: AppRoute.events) {
                    Label("Sell tickets to your events", systemImage: "ticket").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            if events.isEmpty {
                if loaded && compact {
                    Text(isMine ? "No upcoming events. Make one and people buy tickets right here." : "No upcoming shows with tickets right now.")
                        .font(.ui(.subheadline))
                        .foregroundStyle(Color.textSecondary)
                } else if loaded {
                    ContentUnavailableView("No upcoming events", systemImage: "ticket",
                                           description: Text(isMine ? "Make an event. People buy tickets right here on your profile, or from its ticket link."
                                                                    : "When \(name) sells tickets to a show, it shows up here."))
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 20)
                }
            }
            ForEach(events) { e in
                if isMine {
                    NavigationLink(value: AppRoute.eventDashboard(e)) { EventCard(event: e, mine: true) }
                        .buttonStyle(.plain)
                } else {
                    EventCard(event: e, mine: false)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}

struct EventCard: View {
    let event: EventListing
    let mine: Bool
    @EnvironmentObject private var session: Session
    @State private var buying = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            EventDateBadge(date: event.startsAt)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title).font(.ui(.headline)).foregroundStyle(.primary)
                Text(event.startsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                    .font(.ui(.subheadline)).foregroundStyle(Color.textSecondary)
                Text(event.place.label).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary).lineLimit(1)
                HStack {
                    Text(event.priceLabel).font(.ui(.subheadline).bold())
                    Spacer()
                    action
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(Color.textSecondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .sheet(isPresented: $buying) { BuyTicketsView(event: event) }
    }

    @ViewBuilder private var action: some View {
        if mine {
            Text("\(event.ticketsSold) of \(event.capacity) sold").font(.ui(.caption).bold()).foregroundStyle(Color.textSecondary)
        } else if event.canBuy() && !TicketRules.canBuy(session.role) {
            // Artists sell tickets rather than buy them; they can still pass a show's link along.
            if let url = event.webURL {
                ShareLink(item: url, subject: Text(event.title)) { Label("Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        } else if event.canBuy() {
            // Bought right here, in Stripe's payment sheet (a real-world event, so not Apple's
            // in-app purchase: App Review guideline 3.1.3(e)).
            Button("Tickets") { buying = true }
                .buttonStyle(.brand)
                .foregroundStyle(Color.onBrand)
                .controlSize(.small)
        } else {
            Text(event.status == .paused ? "Not on sale yet" : "Sold out")
                .font(.ui(.caption).bold())
                .foregroundStyle(Color.textSecondary)
        }
    }
}

/// One fact under an event's poster: a small grey title over the value.
private struct PosterFact: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            Text(value).font(.ui(.subheadline).weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
