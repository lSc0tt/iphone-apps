import SwiftData
import SwiftUI

struct GigsView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var store: ProStore
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var bookings: BookingsModel
    @Query(sort: \Gig.date, order: .reverse) private var gigs: [Gig]
    @State private var newGig: Gig?
    @State private var showPro = false
    @State private var showMoney = false
    @State private var showMap = false

    /// Inside the Pay tab (MoneyTab), which has the navigation stack and the app's routes.
    var embedded = false

    /// Just the sections, for the artists' Gigs & Pay page (MoneyTab), which puts them in its own
    /// list above the Pay sections and has the Map and + buttons.
    var sectionsOnly = false

    var body: some View {
        if sectionsOnly {
            gigSections
        } else if embedded {
            gigList
        } else {
            NavigationStack { gigList.appRoutes() }
        }
    }

    @ViewBuilder private var gigSections: some View {
        let today = Calendar.current.startOfDay(for: Date())
        let upcoming = gigs.filter { $0.date >= today }.reversed()
        let past = gigs.filter { $0.date < today }
        let owed = past.filter { !$0.paid && $0.status.counts }.reduce(0.0) { $0 + $1.pay }
        let waiting = bookings.waitingCount(me: session.uid ?? "", blocked: session.blocked)
                // Tonight's show, big and glanceable, above everything else.
                if let g = gigs.last(where: { GigPlan.isShowDay(start: $0.date, loadIn: $0.loadIn, setMinutes: $0.setMinutes,
                                                                 status: $0.status, now: Date()) }) {
                    ShowDayCard(gig: g)
                }
                // Booking requests live here for artists.
                Section {
                    NavigationLink(value: AppRoute.bookings) {
                        Label("Booking requests", systemImage: "tray")
                    }
                    .badge(waiting)
                } header: {
                    if sectionsOnly { Text("Gigs").font(.ui(.title2).bold()).foregroundStyle(.primary).textCase(nil) }
                }
                moneyCard
                    .sheet(isPresented: $showMoney) { TotalsView().environmentObject(store) }
                if gigs.isEmpty {
                    ContentUnavailableView("No gigs yet", systemImage: "music.mic",
                                           description: Text("Tap + to add your next show: the venue, the pay, the setlist and how far you drove."))
                }
                if !upcoming.isEmpty {
                    Section("Coming up") { ForEach(Array(upcoming)) { row($0) } }
                }
                if !past.isEmpty {
                    Section {
                        ForEach(past) { row($0) }
                    } header: {
                        Text("Past")
                    } footer: {
                        if owed > 0 { Text("\(money(owed)) still owed to you.") }
                    }
                }
                if Pro.locked(store) && !gigs.isEmpty {
                    Section {
                        Button("\(gigs.count) of \(Pro.freeGigs) free gigs used. Unlock unlimited") { showPro = true }
                            .font(.ui(.footnote))
                    }
                }
    }

    @ViewBuilder private var gigList: some View {
            List { Group { gigSections }
                .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
            }
            .tabRootTitle(embedded ? "Gigs" : "Artist Sphere", hidden: !embedded)
            .navigationDestination(for: PersistentIdentifier.self) { id in
                if let g = gigs.first(where: { $0.persistentModelID == id }) { GigEditor(gig: g, isNew: false) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showMap = true } label: { Label("Map", systemImage: "map") }
                }
                ToolbarItem(placement: .primaryAction) { addButton }
            }
            .sheet(item: $newGig) { g in
                NavigationStack { GigEditor(gig: g, isNew: true) }
            }
            .sheet(isPresented: $showPro) { ProSheet(store: store, appName: Pro.appName, features: Pro.features) }
            .sheet(isPresented: $showMap) { GigMapView() }
    }

    /// This year at a glance; tap for the full Money screen (totals, tax export, settings).
    private var moneyCard: some View {
        let year = Calendar.current.component(.year, from: Date())
        let t = GigMath.totals(gigs.filter { Calendar.current.component(.year, from: $0.date) == year }.map(\.figures))
        return Section {
            Button {
                showMoney = true
            } label: {
                HStack {
                    moneyStat("Earned", money(t.income))
                    moneyStat("Owed", money(t.owed), color: t.owed > 0 ? .orange : .primary)
                    moneyStat("Miles", String(format: "%.0f", t.miles))
                    Image(systemName: "chevron.right").font(.ui(.caption)).foregroundStyle(.tertiary)
                }
            }
        } header: {
            Text("Money · \(String(year))")
        }
    }

    private func moneyStat(_ label: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            Text(value).font(.ui(.headline)).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addButton: some View {
        Button {
            if Pro.locked(store) && gigs.count >= Pro.freeGigs {
                showPro = true
            } else {
                newGig = Gig(date: Self.nextShowTime())
            }
        } label: {
            Label("Add gig", systemImage: "plus")
        }
    }

    private func row(_ g: Gig) -> some View {
        NavigationLink(value: g.persistentModelID) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(g.title).font(.ui(.headline)).strikethrough(g.status == .cancelled)
                        if g.status != .confirmed {
                            Text(g.status.label)
                                .font(.ui(.caption2).bold())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(g.status == .hold ? Color.yellow.opacity(0.3) : Color.red.opacity(0.2), in: Capsule())
                        }
                    }
                    Text(g.date.formatted(date: .abbreviated, time: .shortened)).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                    if let l = g.loadIn, g.date >= Date() {
                        Text("Load-in \(l.formatted(date: .omitted, time: .shortened))").font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(money(g.pay)).monospacedDigit()
                    if g.pay > 0 && g.date < Date() && g.status.counts {
                        Text(g.paid ? "Paid" : "Owed").font(.ui(.caption2).bold()).foregroundStyle(g.paid ? .green : .orange)
                    }
                }
            }
            .opacity(g.status == .cancelled ? 0.5 : 1)
        }
        .swipeActions(edge: .leading) {
            Button(g.paid ? "Unpaid" : "Paid") {
                g.paid.toggle()
                Reminders.update(g)
            }
            .tint(.green)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", role: .destructive) {
                Reminders.cancel(g)
                context.delete(g)
            }
        }
    }

    /// Next Friday (or today if it's Friday) at 8 pm: a decent guess for a new gig.
    static func nextShowTime() -> Date {
        let cal = Calendar.current
        let now = Date()
        var day = cal.startOfDay(for: now)
        while cal.component(.weekday, from: day) != 6 { day = cal.date(byAdding: .day, value: 1, to: day)! }
        return cal.date(bySettingHour: 20, minute: 0, second: 0, of: day) ?? now
    }
}

/// Show day at a glance: where, when, who to call and whether it's paid, readable mid-load-in.
/// Shows from 6 hours before load-in until an hour after the set (GigPlan.isShowDay).
struct ShowDayCard: View {
    @Bindable var gig: Gig

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                TimelineView(.everyMinute) { tl in
                    Text(GigPlan.countdown(start: gig.date, loadIn: gig.loadIn, setMinutes: gig.setMinutes, now: tl.date))
                        .font(.ui(.title).bold())
                        .foregroundStyle(Color.brand)
                }
                Text(gig.title).font(.ui(.title3).bold())
                HStack(spacing: 20) {
                    if let l = gig.loadIn { stat("Load-in", l.formatted(date: .omitted, time: .shortened)) }
                    stat("Set", gig.date.formatted(date: .omitted, time: .shortened))
                    if gig.setMinutes > 0 { stat("Length", GigPlan.setLength(gig.setMinutes)) }
                    if gig.pay > 0 {
                        stat(gig.paid ? "Paid" : "Pay", money(gig.pay), color: gig.paid ? .green : .primary)
                    }
                }
                HStack(spacing: 10) {
                    if let url = GigPlan.directionsURL(address: gig.venueAddress, latitude: gig.latitude, longitude: gig.longitude) {
                        Link(destination: url) { Label("Directions", systemImage: "car.fill") }
                    }
                    if let tel = GigPlan.phoneURL(gig.contactPhone) {
                        Link(destination: tel) { Label("Call", systemImage: "phone.fill") }
                    }
                    if let sms = GigPlan.phoneURL(gig.contactPhone, scheme: "sms") {
                        Link(destination: sms) { Label("Text", systemImage: "message.fill") }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                if !gig.contactName.trimmed.isEmpty {
                    Text("Ask for \(gig.contactName.trimmed)").font(.ui(.subheadline)).foregroundStyle(Color.textSecondary)
                }
                if gig.pay > 0 && !gig.paid && gig.date < Date() {
                    Button("Mark as paid", systemImage: "checkmark.circle") {
                        gig.paid = true
                        Reminders.update(gig)
                    }
                    .buttonStyle(.brand)
                    .foregroundStyle(Color.onBrand)
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text("Show day")
        }
    }

    private func stat(_ label: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            Text(value).font(.ui(.headline)).monospacedDigit().foregroundStyle(color)
        }
    }
}

struct GigEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var gig: Gig
    let isNew: Bool
    @AppStorage(Home.nameKey) private var homeName = ""
    @State private var pickingVenue = false
    @State private var roundTrip = true
    @State private var working = false
    @State private var milesError: String?
    @State private var deleted = false

    private var currency: String { Locale.current.currency?.identifier ?? "USD" }

    private var hasLoadIn: Binding<Bool> {
        Binding(get: { gig.loadIn != nil },
                set: { gig.loadIn = $0 ? gig.date.addingTimeInterval(-3600) : nil })
    }

    private var loadInTime: Binding<Date> {
        Binding(get: { gig.loadIn ?? gig.date }, set: { gig.loadIn = $0 })
    }

    @ViewBuilder private var timesSection: some View {
        Section {
            Toggle("Load-in time", isOn: hasLoadIn)
            if gig.loadIn != nil {
                DatePicker("Load-in", selection: loadInTime)
            }
            Stepper(value: $gig.setMinutes, in: 0...600, step: 15) {
                LabeledContent("Set length", value: gig.setMinutes == 0 ? "Not set" : GigPlan.setLength(gig.setMinutes))
            }
        } header: {
            Text("Times")
        } footer: {
            if Reminders.enabled && gig.status == .confirmed {
                Text("You get a reminder 2 hours before \(gig.loadIn == nil ? "the set" : "load-in").")
            }
        }
    }

    @ViewBuilder private var contactSection: some View {
        Section("Booker or contact") {
            TextField("Name", text: $gig.contactName)
                .textContentType(.name)
            TextField("Phone", text: $gig.contactPhone)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
            TextField("Email", text: $gig.contactEmail)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            let tel = GigPlan.phoneURL(gig.contactPhone)
            let sms = GigPlan.phoneURL(gig.contactPhone, scheme: "sms")
            let mail = GigPlan.emailURL(gig.contactEmail)
            if tel != nil || mail != nil {
                HStack(spacing: 24) {
                    if let tel { Link(destination: tel) { Label("Call", systemImage: "phone") } }
                    if let sms { Link(destination: sms) { Label("Text", systemImage: "message") } }
                    if let mail { Link(destination: mail) { Label("Email", systemImage: "envelope") } }
                }
                // Without this, a tap anywhere in the row opens every link in it.
                .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder private var shareSection: some View {
        Section {
            ShareLink(item: GigPlan.daySheet(gig.details)) {
                Label("Share day sheet", systemImage: "square.and.arrow.up")
            }
        } footer: {
            Text("Where, when, the contact, setlist and notes, for your bandmates. Pay isn't included.")
        }
    }

    var body: some View {
        Form { Group {
            Section("When and where") {
                Picker("Status", selection: $gig.status) {
                    ForEach(GigStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                DatePicker("Set time", selection: $gig.date)
                Button {
                    pickingVenue = true
                } label: {
                    VStack(alignment: .leading) {
                        Text(gig.venueName.isEmpty ? "Choose venue" : gig.venueName)
                        if !gig.venueAddress.isEmpty {
                            Text(gig.venueAddress).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                        }
                    }
                }
                TextField("Or type a venue name", text: $gig.venueName)
            }
            timesSection
            contactSection
            Section("Money") {
                LabeledContent("Pay") {
                    TextField("0", value: $gig.pay, format: .currency(code: currency))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                Toggle("Paid", isOn: $gig.paid)
                TextField("Paid how? (cash, Venmo, check...)", text: $gig.paymentMethod)
                LabeledContent("Expenses") {
                    TextField("0", value: $gig.expenses, format: .currency(code: currency))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            }
            Section {
                LabeledContent("Miles") {
                    TextField("0", value: $gig.miles, format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                Toggle("Round trip", isOn: $roundTrip)
                Button {
                    Task { await workOutMiles() }
                } label: {
                    HStack {
                        Text("Work out the drive from home")
                        if working { Spacer(); ProgressView() }
                    }
                }
                .disabled(working || gig.coordinate == nil || Home.coordinate == nil)
            } header: {
                Text("Driving")
            } footer: {
                if Home.coordinate == nil {
                    Text("Set your home address in Gigs → Money → Settings to work out miles.")
                } else if gig.coordinate == nil {
                    Text("Choose the venue from Apple Maps to work out miles.")
                } else if let milesError {
                    Text(milesError).foregroundStyle(.orange)
                } else {
                    Text("Deduction at \(String(format: "$%.3f", MileageRate.rate(on: gig.date, override: nil)))/mile (IRS rate on this date): \(money(gig.miles * MileageRate.rate(on: gig.date, override: nil))).")
                }
            }
            Section("Setlist") {
                TextEditor(text: $gig.setlist).frame(minHeight: 100)
            }
            Section("Notes") {
                TextEditor(text: $gig.notes).frame(minHeight: 60)
            }
            if !isNew {
                shareSection
                Section {
                    Button("Delete gig", role: .destructive) {
                        deleted = true
                        Reminders.cancel(gig)
                        context.delete(gig)
                        dismiss()
                    }
                }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle(isNew ? "New gig" : gig.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: gig.date) { old, new in
            // Moving the gig moves its load-in with it.
            if let l = gig.loadIn { gig.loadIn = l.addingTimeInterval(new.timeIntervalSince(old)) }
        }
        .onDisappear {
            // New gigs schedule on Save; a cancelled new gig was never inserted.
            if !isNew && !deleted { Reminders.update(gig) }
        }
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        context.insert(gig)
                        Reminders.update(gig)
                        dismiss()
                    }
                }
            }
        }
        .sheet(isPresented: $pickingVenue) {
            PlacePicker(prompt: "Find the venue") { p in
                gig.venueName = p.name
                gig.venueAddress = p.address
                gig.latitude = p.latitude
                gig.longitude = p.longitude
                milesError = nil
                if Home.coordinate != nil && gig.miles == 0 { Task { await workOutMiles() } }
            }
        }
    }

    private func workOutMiles() async {
        guard let home = Home.coordinate, let venue = gig.coordinate else { return }
        working = true
        defer { working = false }
        do {
            let one = try await drivingMiles(from: home, to: venue)
            gig.miles = (one * (roundTrip ? 2 : 1) * 10).rounded() / 10
            milesError = nil
        } catch {
            milesError = "Couldn't get a driving route: \(error.localizedDescription)"
        }
    }
}
