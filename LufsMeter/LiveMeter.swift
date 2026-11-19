import Foundation
import SwiftUI

struct LoudnessReading {
    var momentary: Double?
    var shortTerm: Double?
    var integrated: Double?
    var range: Double?
    var momentaryMax: Double?
    var seconds = 0.0
    var history: [Double?] = []

    init() {}

    init(_ m: LoudnessMeter) {
        momentary = m.momentary
        shortTerm = m.shortTerm
        integrated = m.integrated
        range = m.range
        momentaryMax = m.momentaryMax
        seconds = m.seconds
        history = m.history
    }
}

/// The live microphone meter. The DSP runs on the mic's thread; readings reach the UI ten times
/// a second.
final class LiveMeter: ObservableObject {
    @Published private(set) var reading = LoudnessReading()
    @Published private(set) var running = false
    @Published var error: String?

    private let mic = MicInput()
    private let lock = NSLock()
    private var meter: LoudnessMeter?
    private var lastPublish: TimeInterval = 0

    init() {
        mic.onBuffer = { [weak self] samples, rate in self?.process(samples, rate) }
    }

    @MainActor
    func start() async {
        guard await MicInput.requestPermission() else {
            error = "Allow the microphone in Settings → Privacy & Security → Microphone to use the live meter."
            return
        }
        do {
            try mic.start()
            running = true
            UIApplication.shared.isIdleTimerDisabled = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    @MainActor
    func stop() {
        mic.stop()
        running = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    @MainActor
    func reset() {
        lock.lock()
        meter?.reset()
        let r = meter.map { LoudnessReading($0) } ?? LoudnessReading()
        lock.unlock()
        reading = r
    }

    private func process(_ samples: [Float], _ rate: Double) {
        lock.lock()
        if meter?.rate != rate { meter = LoudnessMeter(rate: rate, channels: 1) }
        let m = meter!
        m.feed([samples])
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPublish >= 0.1 else {
            lock.unlock()
            return
        }
        lastPublish = now
        let r = LoudnessReading(m)
        lock.unlock()
        DispatchQueue.main.async { self.reading = r }
    }
}
