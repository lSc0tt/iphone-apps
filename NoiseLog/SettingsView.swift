import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ProStore
    @EnvironmentObject private var recorder: Recorder
    @AppStorage(LogSettings.calibrationKey) private var calibration = LogSettings.defaultCalibration
    @AppStorage(LogSettings.thresholdKey) private var threshold = LogSettings.defaultThreshold
    @AppStorage(LogSettings.minDurationKey) private var minDuration = LogSettings.defaultMinDuration
    @AppStorage(LogSettings.locationKey) private var includeLocation = true
    @AppStorage(LogSettings.screenKey) private var keepScreenOn = false
    @State private var showPro = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $threshold, in: 30...100, step: 1) {
                        LabeledContent("Threshold", value: "\(Int(threshold)) dB(A)")
                    }
                    Stepper(value: $minDuration, in: 1...600, step: minDuration < 60 ? 5 : 30) {
                        LabeledContent("Lasting at least", value: minDuration < 60 ? "\(minDuration) s" : clock(minDuration))
                    }
                } header: {
                    Text("What counts as too loud")
                } footer: {
                    Text("Many cities set night limits around 45–55 dB(A) inside a home. Check your local noise ordinance or lease. Reports list every time the level stayed over the threshold this long.")
                }

                Section {
                    Stepper(value: $calibration, in: 60...160, step: 0.5) {
                        LabeledContent("Calibration", value: String(format: "+%.1f dB", calibration))
                    }
                    .disabled(recorder.logging)
                    LabeledContent("Reading now", value: recorder.level.map { String(format: "%.1f dB(A)", $0) } ?? "–")
                    Button("Back to the default") { calibration = LogSettings.defaultCalibration }
                        .disabled(recorder.logging)
                } header: {
                    Text("Calibration")
                } footer: {
                    Text("Put the phone next to a real sound level meter (A-weighted, Fast) and change this until both read the same. Without one: a silent bedroom at night reads about 25–35, a normal conversation 1 m away about 60. Can't be changed while logging.")
                }
                .onChange(of: calibration) { _, _ in
                    // Restart the mic so the new calibration is used.
                    guard !recorder.logging, recorder.listening else { return }
                    recorder.stopListening()
                    Task { await recorder.listen() }
                }

                Section {
                    Toggle("Save the address", isOn: $includeLocation)
                    Toggle("Keep the screen on while logging", isOn: $keepScreenOn)
                } footer: {
                    Text("The address is looked up once when logging starts, for the report. Nothing leaves your phone unless you share a report.")
                }

                Section("Pro") {
                    if store.isPro {
                        Label("Pro unlocked", systemImage: "star.fill")
                    } else {
                        Button("Unlock PDF reports") { showPro = true }
                    }
                    Button("Restore purchase") { Task { await store.restore() } }
                }
            }
            .navigationTitle("Settings")
            .task { await recorder.listen() }
            .onDisappear { recorder.stopListening() }
            .sheet(isPresented: $showPro) { ProSheet(store: store, appName: Pro.appName, features: Pro.features) }
        }
    }
}
