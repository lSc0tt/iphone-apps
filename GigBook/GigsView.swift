import SwiftData
import SwiftUI

struct GigsView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var store: ProStore
    @Query(sort: \Gig.date, order: .reverse) private var gigs: [Gig]
    @State private var newGig: Gig?
    @State private var showPro = false

    var body: some View {
        let today = Calendar.current.startOfDay(for: Date())
        let upcoming = gigs.filter { $0.date >= today }.reversed()
        let past = gigs.filter { $0.date < today }
        let owed = past.filter { !$0.paid }.reduce(0.0) { $0 + $1.pay }
        NavigationStack {
            List {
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
                if !store.isPro && !gigs.isEmpty {
                    Section {
                        Button("\(gigs.count) of \(Pro.freeGigs) free gigs used. Unlock unlimited") { showPro = true }
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("Gig Book")
            .navigationDestination(for: PersistentIdentifier.self) { id in
                if let g = gigs.first(where: { $0.persistentModelID == id }) { GigEditor(gig: g, isNew: false) }
            }
            .toolbar {
                Button {
                    if !store.isPro && gigs.count >= Pro.freeGigs {
                        showPro = true
                    } else {
                        newGig = Gig(date: Self.nextShowTime())
                    }
                } label: {
                    Label("Add gig", systemImage: "plus")
                }
            }
            .sheet(item: $newGig) { g in
                NavigationStack { GigEditor(gig: g, isNew: true) }
            }
            .sheet(isPresented: $showPro) { ProSheet(store: store, appName: Pro.appName, features: Pro.features) }
        }
    }

    private func row(_ g: Gig) -> some View {
        NavigationLink(value: g.persistentModelID) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(g.title).font(.headline)
                    Text(g.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(money(g.pay)).monospacedDigit()
                    if g.pay > 0 && g.date < Date() {
                        Text(g.paid ? "Paid" : "Owed").font(.caption2.bold()).foregroundStyle(g.paid ? .green : .orange)
                    }
                }
            }
        }
        .swipeActions(edge: .leading) {
            Button(g.paid ? "Unpaid" : "Paid") { g.paid.toggle() }.tint(.green)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", role: .destructive) { context.delete(g) }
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

    private var currency: String { Locale.current.currency?.identifier ?? "USD" }

    var body: some View {
        Form {
            Section("When and where") {
                DatePicker("Date", selection: $gig.date)
                Button {
                    pickingVenue = true
                } label: {
                    VStack(alignment: .leading) {
                        Text(gig.venueName.isEmpty ? "Choose venue" : gig.venueName)
                        if !gig.venueAddress.isEmpty {
                            Text(gig.venueAddress).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                TextField("Or type a venue name", text: $gig.venueName)
            }
            Section("Money") {
                LabeledContent("Pay") {
                    TextField("0", value: $gig.pay, format: .currency(code: currency))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                Toggle("Paid", isOn: $gig.paid)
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
                    Text("Set your home address in Money → Settings to work out miles.")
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
                Section {
                    Button("Delete gig", role: .destructive) {
                        context.delete(gig)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "New gig" : gig.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        context.insert(gig)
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
