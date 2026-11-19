import SwiftUI
import UIKit

struct SessionsView: View {
    @EnvironmentObject private var sessions: SessionStore

    var body: some View {
        NavigationStack {
            List {
                if sessions.sessions.isEmpty {
                    Text("Sessions you log show up here.").foregroundStyle(.secondary)
                }
                ForEach(sessions.sessions) { s in
                    let average: String? = energyAverage(s.leq).map { String(format: "avg %.0f dB(A)", $0) }
                    let parts: [String?] = [s.place, clock(s.seconds), average]
                    NavigationLink(value: s.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.start.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                            Text(parts.compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { idx in idx.map { sessions.sessions[$0] }.forEach(sessions.delete) }
            }
            .navigationTitle("Sessions")
            .navigationDestination(for: UUID.self) { id in
                if let s = sessions.sessions.first(where: { $0.id == id }) { SessionDetail(session: s) }
            }
        }
    }
}

struct SessionDetail: View {
    @EnvironmentObject private var sessions: SessionStore
    @EnvironmentObject private var store: ProStore
    @AppStorage(LogSettings.thresholdKey) private var threshold = LogSettings.defaultThreshold
    @AppStorage(LogSettings.minDurationKey) private var minDuration = LogSettings.defaultMinDuration
    @State var session: NoiseSession
    @State private var showPro = false
    @State private var shareURL: URL?
    @State private var error: String?

    var body: some View {
        let sum = NoiseStats.summary(session, threshold: Float(threshold))
        let events = NoiseStats.exceedances(leq: session.leq, lmax: session.lmax, threshold: Float(threshold), minDuration: minDuration)
        List {
            Section {
                TextField("Where (e.g. Bedroom, Apt 3B)", text: Binding(get: { session.place ?? "" }, set: { session.place = $0.isEmpty ? nil : $0 }))
                    .onSubmit { sessions.save(session) }
                LabeledContent("Started", value: session.start.formatted(date: .abbreviated, time: .standard))
                LabeledContent("Ended", value: session.end.formatted(date: .omitted, time: .standard))
                LabeledContent("Logged", value: clock(session.seconds))
            }
            if let sum {
                Section("Levels, dB(A)") {
                    LabeledContent("Average (Leq)", value: String(format: "%.1f", sum.leq))
                    LabeledContent("Highest (Lmax)", value: String(format: "%.1f", sum.lmax))
                    LabeledContent("Loud parts (L10)", value: String(format: "%.1f", sum.l10))
                    LabeledContent("Background (L90)", value: String(format: "%.1f", sum.l90))
                    LabeledContent("Time over \(Int(threshold))", value: clock(sum.secondsAbove))
                }
            }
            Section {
                LevelChart(session: session, threshold: threshold).frame(height: 200)
            }
            Section("Over \(Int(threshold)) dB(A) for \(minDuration) s or more") {
                if events.isEmpty { Text("None").foregroundStyle(.secondary) }
                ForEach(events, id: \.start) { e in
                    HStack {
                        Text(session.start.addingTimeInterval(Double(e.start)).formatted(date: .omitted, time: .standard))
                        Spacer()
                        Text("\(clock(e.duration)) · peak \(String(format: "%.0f", e.peak))").foregroundStyle(.secondary)
                    }
                }
            }
            if !session.marks.isEmpty {
                Section("Notes") {
                    ForEach(session.marks, id: \.self) { m in
                        HStack(alignment: .top) {
                            Text(session.start.addingTimeInterval(Double(m.second)).formatted(date: .omitted, time: .shortened))
                                .foregroundStyle(.secondary)
                            Text(m.note)
                        }
                    }
                }
            }
            Section {
                Button {
                    exportPDF()
                } label: {
                    Label(store.isPro ? "Make PDF report" : "Make PDF report (Pro)", systemImage: "doc.richtext")
                }
            } footer: {
                Text("A report with the details above, a chart and every time it went over your threshold. Change the threshold in Settings.")
            }
        }
        .navigationTitle(session.start.formatted(date: .abbreviated, time: .omitted))
        .onDisappear { sessions.save(session) }
        .sheet(isPresented: $showPro) { ProSheet(store: store, appName: Pro.appName, features: Pro.features) }
        .sheet(item: Binding(get: { shareURL.map(ShareItem.init) }, set: { shareURL = $0?.url })) { item in
            ShareSheet(items: [item.url])
        }
        .alert("Couldn't make the report", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func exportPDF() {
        guard store.isPro else {
            showPro = true
            return
        }
        sessions.save(session)
        do {
            shareURL = try Report.pdf(session, threshold: threshold, minDuration: minDuration)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

