import AVFoundation
import SwiftUI
import UIKit

// Selling tickets: a host's events, the event editor, its sales dashboard and guest list, the
// door scanner, and the Events tab on profiles. Fans buy on the website, not in the app
// (artistsphere.app/e/<event>); the logic is GigBook/Logic/Tickets.swift.

// MARK: Your events

/// Every event you're selling tickets to, and New event. From Pay → Events, or your profile's Events tab.
struct EventsView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var pay: PayModel
    @StateObject private var model = MyEventsModel()
    @State private var creating: EventListing?
    @State private var preparing = false

    var body: some View {
        List {
            if pay.stage != .ready {
                Section {
                    Label("Set up payouts in the Pay tab before you sell tickets, so the money has somewhere to go. You can make events now and put them on sale after.",
                          systemImage: "building.columns")
                        .font(.footnote)
                }
            }
            Section {
                Button {
                    Task { await newEvent() }
                } label: {
                    Label("New event", systemImage: "plus.circle.fill").font(.headline)
                }
                .disabled(preparing)
            } footer: {
                Text("Fans buy tickets on artistsphere.app with a card, Apple Pay or Google Pay. They don't need the app. They pay a service fee on top, so you get the full ticket price. You scan their tickets at the door.")
            }
            if !model.upcoming.isEmpty {
                Section("Coming up") {
                    ForEach(model.upcoming) { e in
                        NavigationLink { EventDashboard(event: e) } label: { EventRow(event: e) }
                    }
                }
            }
            if !model.finished.isEmpty {
                Section("Past and cancelled") {
                    ForEach(model.finished) { e in
                        NavigationLink { EventDashboard(event: e) } label: { EventRow(event: e) }
                    }
                }
            }
            if model.loaded && model.events.isEmpty {
                ContentUnavailableView("No events yet", systemImage: "ticket",
                                       description: Text("Make one for your next show and share its ticket link."))
            }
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
                Text(event.title).font(.headline).lineLimit(2)
                Text(event.place.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(statusLine).font(.caption.bold()).foregroundStyle(statusColor)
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
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
                .background(Color.purple)
            Text(date.formatted(.dateTime.day()))
                .font(.title3.bold())
                .monospacedDigit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 48, height: 52)
        .background(Color.purple.opacity(0.1))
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
        Form {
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
                            Text(event.place.address).font(.caption).foregroundStyle(.secondary)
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
                                    .font(.caption).foregroundStyle(.secondary)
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
        Form {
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
                    Text(e.title).font(.title3.bold())
                    Text(e.startsAt.formatted(date: .complete, time: .shortened)).font(.subheadline)
                    Text(e.place.label).font(.subheadline).foregroundStyle(.secondary)
                    Text(e.isPast() && !e.isCancelled ? "Over" : e.status.label)
                        .font(.caption.bold())
                        .foregroundStyle(e.isCancelled ? Color.red : e.status == .paused ? Color.orange : Color.green)
                }
                .padding(.vertical, 4)
            }

            if !e.isCancelled {
                Section {
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan tickets at the door", systemImage: "qrcode.viewfinder").font(.headline)
                    }
                    if let url = e.webURL {
                        ShareLink(item: url, subject: Text(e.title), message: Text("Tickets for \(e.title)")) {
                            Label("Share the ticket link", systemImage: "square.and.arrow.up")
                        }
                        Link(destination: url) { Label("Open the ticket page", systemImage: "safari") }
                    }
                } footer: {
                    Text("Fans buy on the ticket page; they don't need the app. Post the link, put it in your bio, or turn it into a QR code for posters.")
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
                NavigationLink {
                    GuestListView(live: live)
                } label: {
                    LabeledContent("Guest list", value: "\(TicketMath.guests(live.orders).count) orders")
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
        List {
            if all.isEmpty {
                ContentUnavailableView("No tickets sold yet", systemImage: "person.3",
                                       description: Text("Buyers show up here as soon as they've paid."))
            }
            ForEach(shown) { o in
                let scanned = TicketMath.scanned(o, tickets: live.tickets)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(o.name.isEmpty ? "No name" : o.name).font(.headline)
                        Spacer()
                        Text("\(scanned)/\(o.count) in")
                            .font(.caption.bold())
                            .foregroundStyle(scanned == o.count ? Color.green : Color.secondary)
                    }
                    Text(o.summary).font(.subheadline)
                    if !o.email.isEmpty {
                        Text(o.email).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            if !refunded.isEmpty {
                Section("Refunded or disputed") {
                    ForEach(refunded) { o in
                        VStack(alignment: .leading) {
                            Text(o.name.isEmpty ? "No name" : o.name)
                            Text("\(o.summary) · \(o.status.label)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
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
                    Text("Artist Sphere needs the camera to scan tickets.").font(.headline).multilineTextAlignment(.center)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.borderedProminent)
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
                Text(live.event?.title ?? "").font(.headline).lineLimit(1)
                Text("Checked in \(TicketMath.checkedIn(live.tickets)) of \(live.tickets.filter { $0.status != .void }.count)")
                    .font(.subheadline).monospacedDigit()
            }
            Spacer()
            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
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
                .font(.subheadline)
                .foregroundStyle(.white)
                .padding(12)
                .background(.black.opacity(0.55), in: Capsule())
        }
    }

    private func card(color: Color, icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 40))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.bold())
                Text(detail).font(.subheadline)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isMine {
                NavigationLink {
                    EventsView()
                } label: {
                    Label("Sell tickets to your events", systemImage: "ticket").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            if events.isEmpty {
                if loaded {
                    ContentUnavailableView("No upcoming events", systemImage: "ticket",
                                           description: Text(isMine ? "Make an event and share its ticket link. Fans buy on the web; they don't need the app."
                                                                    : "When \(name) sells tickets to a show, it shows up here."))
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 20)
                }
            }
            ForEach(events) { e in
                if isMine {
                    NavigationLink { EventDashboard(event: e) } label: { EventCard(event: e, mine: true) }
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
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            EventDateBadge(date: event.startsAt)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title).font(.headline).foregroundStyle(.primary)
                Text(event.startsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(event.place.label).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                HStack {
                    Text(event.priceLabel).font(.subheadline.bold())
                    Spacer()
                    action
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var action: some View {
        if mine {
            Text("\(event.ticketsSold) of \(event.capacity) sold").font(.caption.bold()).foregroundStyle(.secondary)
        } else if event.canBuy(), let url = event.webURL {
            // Tickets are bought on the website (Stripe Checkout), as for any real-world event.
            Button("Tickets") { openURL(url) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        } else {
            Text(event.status == .paused ? "Not on sale yet" : "Sold out")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
        }
    }
}
