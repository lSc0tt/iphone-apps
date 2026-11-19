import AVFoundation

/// The iPhone microphone in measurement mode (no automatic gain or voice processing), as mono
/// float buffers. `onBuffer` runs on an audio thread, not the main thread.
final class MicInput {
    private let engine = AVAudioEngine()
    private var observers: [NSObjectProtocol] = []
    private(set) var running = false

    /// (mono samples, sample rate)
    var onBuffer: (([Float], Double) -> Void)?
    /// Called on the main thread when iOS stopped the mic (a call, Siri) and when it's back.
    var onInterruption: ((Bool) -> Void)?

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    static var permissionDenied: Bool { AVAudioApplication.shared.recordPermission == .denied }

    func start() throws {
        guard !running else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [])
        try session.setActive(true)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "MicInput", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone is available."])
        }
        let rate = format.sampleRate
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength), chs = Int(buffer.format.channelCount)
            var mono = [Float](repeating: 0, count: n)
            for c in 0..<chs {
                let p = data[c]
                for i in 0..<n { mono[i] += p[i] }
            }
            if chs > 1 {
                let k = 1 / Float(chs)
                for i in 0..<n { mono[i] *= k }
            }
            self.onBuffer?(mono, rate)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        running = true
        watchInterruptions()
    }

    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func watchInterruptions() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, self.running,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                self.onInterruption?(true)
            } else {
                try? AVAudioSession.sharedInstance().setActive(true)
                try? self.engine.start()
                self.onInterruption?(false)
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.running else { return }
            self.running = false
            self.engine.inputNode.removeTap(onBus: 0)
            try? self.start()
        })
    }
}
