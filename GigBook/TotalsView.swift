import SwiftData
import SwiftUI

/// The year's money, the tax export, and settings.
struct TotalsView: View {
    @EnvironmentObject private var store: ProStore
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Gig.date) private var gigs: [Gig]
    @AppStorage(Home.nameKey) private var homeName = ""
    @AppStorage(Home.latKey) private var homeLat = 0.0
    @AppStorage(Home.lonKey) private var homeLon = 0.0
    @AppStorage("rateOverride") private var rateOverride = 0.0
    @AppStorage(Reminders.enabledKey) private var remindersOn = true
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var pickingHome = false
    @State private var showPro = false
    @State private var shareURL: URL?
    @State private var error: String?

    private var years: [Int] {
        let cal = Calendar.current
        let ys = Set(gigs.map { cal.component(.year, from: $0.date) } + [cal.component(.year, from: Date())])
        return ys.sorted(by: >)
    }

    private var yearGigs: [GigFigures] {
        gigs.filter { Calendar.current.component(.year, from: $0.date) == year }.map(\.figures)
    }

    var body: some View {
        let t = GigMath.totals(yearGigs, rateOverride: rateOverride > 0 ? rateOverride : nil)
        NavigationStack {
            Form { Group {
                Section {
                    Picker("Year", selection: $year) {
                        ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                    }
                    LabeledContent("Gigs", value: "\(t.count)")
                    LabeledContent("Income", value: money(t.income))
                    LabeledContent("Received", value: money(t.received))
                    LabeledContent("Still owed", value: money(t.owed))
                    LabeledContent("Expenses", value: money(t.expenses))
                    LabeledContent("Miles driven", value: String(format: "%.1f", t.miles))
                    LabeledContent("Mileage deduction", value: money(t.mileageDeduction))
                    LabeledContent("Net after deductions") { Text(money(t.net)).bold() }
                } footer: {
                    Text("Mileage uses the IRS business rate for each gig's date (\(String(format: "%.1f", MileageRate.irs(on: Date()) * 100))¢ a mile now) unless you set your own below. Not tax advice: check with your tax preparer.")
                }

                Section {
                    Button {
                        exportCSV()
                    } label: {
                        Label(!Pro.locked(store) ? "Export \(String(year)) as a spreadsheet" : "Export \(String(year)) as a spreadsheet (Pro)",
                              systemImage: "tablecells")
                    }
                    .disabled(yearGigs.isEmpty)
                } footer: {
                    Text("A CSV file that opens in Numbers, Excel or Google Sheets, ready for Schedule C.")
                }

                Section("Settings") {
                    Button {
                        pickingHome = true
                    } label: {
                        LabeledContent("Home", value: homeName.isEmpty ? "Not set" : homeName)
                    }
                    Toggle("Gig and payment reminders", isOn: $remindersOn)
                        .onChange(of: remindersOn) { _, on in
                            if on { gigs.forEach { Reminders.update($0) } } else { Reminders.cancelAll() }
                        }
                    LabeledContent("Own mileage rate") {
                        TextField("IRS", value: $rateOverride, format: .number.precision(.fractionLength(0...3)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    if Pro.enabled {
                        if !store.isPro {
                            Button("Unlock Pro") { showPro = true }
                        }
                        Button("Restore purchase") { Task { await store.restore() } }
                    }
                }
                }
                .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
            }
            .navigationTitle("Money")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $pickingHome) {
                PlacePicker(prompt: "Your home address") { p in
                    homeName = p.address.isEmpty ? p.name : p.address
                    homeLat = p.latitude
                    homeLon = p.longitude
                }
            }
            .sheet(isPresented: $showPro) { ProSheet(store: store, appName: Pro.appName, features: Pro.features) }
            .sheet(item: Binding(get: { shareURL.map(ShareItem.init) }, set: { shareURL = $0?.url })) { item in
                ShareSheet(items: [item.url])
            }
            .alert("Couldn't export", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    private func exportCSV() {
        guard !Pro.locked(store) else {
            showPro = true
            return
        }
        let text = GigMath.csv(yearGigs, rateOverride: rateOverride > 0 ? rateOverride : nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Gigs \(year).csv")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            shareURL = url
        } catch {
            self.error = error.localizedDescription
        }
    }
}
