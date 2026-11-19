import SwiftUI

/// Live loudness from the microphone: for checking a room, a live set or a playback level.
struct LiveView: View {
    @StateObject private var live = LiveMeter()
    @AppStorage("target") private var targetName = LoudnessTarget.all[0].name
    @AppStorage("liveShortTerm") private var showShortTerm = false

    private var target: LoudnessTarget { LoudnessTarget.named(targetName) }

    var body: some View {
        let r = live.reading
        NavigationStack {
            VStack(spacing: 16) {
                VStack(spacing: 0) {
                    Text(formatLUFS(showShortTerm ? r.shortTerm : r.momentary))
                        .font(.system(size: 84, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Picker("Readout", selection: $showShortTerm) {
                        Text("Momentary").tag(false)
                        Text("Short-term").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 280)
                }

                Grid(alignment: .leading, verticalSpacing: 12) {
                    GridRow {
                        Stat(label: "Integrated", value: formatLUFS(r.integrated), unit: "LUFS")
                        Stat(label: "Range", value: formatLUFS(r.range), unit: "LU")
                    }
                    GridRow {
                        Stat(label: "Max momentary", value: formatLUFS(r.momentaryMax), unit: "LUFS")
                        Stat(label: "Time", value: formatDuration(r.seconds))
                    }
                }
                .padding(.horizontal)

                HistoryGraph(history: r.history, target: target.lufs, integrated: r.integrated)
                    .frame(maxWidth: .infinity, minHeight: 160)
                    .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)

                HStack(spacing: 12) {
                    Button {
                        if live.running { live.stop() } else { Task { await live.start() } }
                    } label: {
                        Label(live.running ? "Stop" : "Start", systemImage: live.running ? "stop.fill" : "mic.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        live.reset()
                    } label: {
                        Label("Reset", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal)

                Text("The microphone hears the room, so this compares levels (a set, a PA, a playback) rather than measuring a file exactly. Use Check a file for a mix. Orange dashes: \(target.name)'s target. Blue: integrated.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                Spacer(minLength: 0)
            }
            .padding(.top)
            .navigationTitle("Live")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear { live.stop() }
            .alert("Microphone", isPresented: Binding(get: { live.error != nil }, set: { if !$0 { live.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(live.error ?? "")
            }
        }
    }
}
