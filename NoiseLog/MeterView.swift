import SwiftUI

struct MeterView: View {
    @EnvironmentObject private var recorder: Recorder
    @AppStorage(LogSettings.thresholdKey) private var threshold = LogSettings.defaultThreshold
    @State private var marking = false
    @State private var note = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 4) {
                        Text(recorder.level.map { String(format: "%.0f", $0) } ?? "–")
                            .font(.system(size: 110, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(levelColor(recorder.level))
                            .contentTransition(.numericText())
                        Text("dB(A)").font(.title3).foregroundStyle(.secondary)
                        if let l = recorder.level {
                            Text(levelHint(l)).font(.subheadline)
                        }
                        if recorder.interrupted {
                            Label("Paused by iOS (a call or Siri). It carries on when that ends.", systemImage: "pause.circle")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.top, 24)

                    if let s = recorder.session {
                        logging(s)
                    } else {
                        Button {
                            Task { await recorder.startLogging() }
                        } label: {
                            Label("Start logging", systemImage: "record.circle")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        Text("Logging saves the level every second until you stop, even with the screen locked. For a night, plug the phone in and set it near where you hear the noise, microphone (bottom edge) facing the room.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("Noise Log")
            .navigationBarTitleDisplayMode(.inline)
            .task { await recorder.listen() }
            .onDisappear { recorder.stopListening() }
            .alert("Add a note", isPresented: $marking) {
                TextField("Bass through the wall", text: $note)
                Button("Save") {
                    recorder.mark(note)
                    note = ""
                }
                Button("Cancel", role: .cancel) { note = "" }
            } message: {
                Text("It goes in the report at this time.")
            }
            .alert("Microphone", isPresented: Binding(get: { recorder.error != nil }, set: { if !$0 { recorder.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(recorder.error ?? "")
            }
        }
    }

    @ViewBuilder
    private func logging(_ s: NoiseSession) -> some View {
        let sum = NoiseStats.summary(s, threshold: Float(threshold))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Logging \(clock(s.seconds))", systemImage: "record.circle.fill")
                    .foregroundStyle(.red)
                    .font(.headline)
                Spacer()
                if let place = s.place { Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Grid(alignment: .leading, verticalSpacing: 8) {
                GridRow {
                    stat("Average", sum.map { String(format: "%.1f", $0.leq) })
                    stat("Highest", sum.map { String(format: "%.1f", $0.lmax) })
                    stat("Over \(Int(threshold))", sum.map { clock($0.secondsAbove) })
                }
            }
            if s.seconds > 5 {
                LevelChart(session: s, threshold: threshold, lastSeconds: 600)
                    .frame(height: 160)
                Text("Last 10 minutes").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Button {
                    marking = true
                } label: {
                    Label("Add note", systemImage: "text.bubble").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    recorder.stopLogging()
                } label: {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func stat(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "–").font(.title3.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
