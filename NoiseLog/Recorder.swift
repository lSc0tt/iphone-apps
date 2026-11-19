import CoreLocation
import SwiftUI

/// The microphone, the level meter and the session being logged. DSP runs on the mic's thread;
/// the UI gets the level ten times a second and the session once a second.
final class Recorder: ObservableObject {
    @Published private(set) var level: Double?
    @Published private(set) var session: NoiseSession?
    @Published private(set) var listening = false
    @Published private(set) var interrupted = false
    @Published var error: String?

    var logging: Bool { session != nil }

    private let mic = MicInput()
    private let lock = NSLock()
    private var meter: SoundLevelMeter?
    private var calibration = LogSettings.calibration
    private var current: NoiseSession?
    private var lastLevel: TimeInterval = 0
    private var lastSession: TimeInterval = 0
    private var lastSave: TimeInterval = 0
    private let saveQueue = DispatchQueue(label: "noiselog.save", qos: .utility)
    private let locator = Locator()
    private weak var store: SessionStore?

    init() {
        mic.onBuffer = { [weak self] samples, rate in self?.process(samples, rate) }
        mic.onInterruption = { [weak self] began in self?.interrupted = began }
    }

    func attach(_ store: SessionStore) { self.store = store }

    // MARK: Listening (the live number)

    @MainActor
    func listen() async {
        guard !listening else { return }
        guard await MicInput.requestPermission() else {
            error = "Noise Log needs the microphone to measure sound. Allow it in Settings → Privacy & Security → Microphone."
            return
        }
        lock.lock()
        calibration = LogSettings.calibration
        meter?.calibration = calibration
        lock.unlock()
        do {
            try mic.start()
            listening = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Turns the mic off, unless a session is being logged.
    @MainActor
    func stopListening() {
        guard !logging else { return }
        mic.stop()
        listening = false
        level = nil
    }

    // MARK: Logging

    @MainActor
    func startLogging() async {
        await listen()
        guard listening else { return }
        let s = NoiseSession(start: Date(), calibration: calibration)
        lock.lock()
        current = s
        lock.unlock()
        session = s
        UIApplication.shared.isIdleTimerDisabled = LogSettings.keepScreenOn
        if LogSettings.includeLocation { locate(s.id) }
    }

    @MainActor
    func stopLogging() {
        lock.lock()
        let s = current
        current = nil
        lock.unlock()
        session = nil
        UIApplication.shared.isIdleTimerDisabled = false
        if let s, s.seconds > 0 { store?.save(s) }
    }

    @MainActor
    func mark(_ note: String) {
        lock.lock()
        if current != nil {
            let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
            current!.marks.append(.init(second: current!.leq.count, note: text.isEmpty ? "Marked" : text))
            session = current
        }
        lock.unlock()
    }

    @MainActor
    private func locate(_ id: UUID) {
        locator.locate { [weak self] loc in
            guard let self, let loc else { return }
            CLGeocoder().reverseGeocodeLocation(loc) { marks, _ in
                let place = marks?.first.map { p in
                    [p.subThoroughfare.map { $0 + " " + (p.thoroughfare ?? "") } ?? p.thoroughfare, p.locality, p.administrativeArea]
                        .compactMap { $0 }.joined(separator: ", ")
                }
                DispatchQueue.main.async {
                    self.lock.lock()
                    if self.current?.id == id {
                        self.current!.latitude = loc.coordinate.latitude
                        self.current!.longitude = loc.coordinate.longitude
                        if self.current!.place == nil, let place, !place.isEmpty { self.current!.place = place }
                        self.session = self.current
                    }
                    self.lock.unlock()
                }
            }
        }
    }

    // MARK: Audio thread

    private func process(_ samples: [Float], _ rate: Double) {
        lock.lock()
        if meter?.rate != rate { meter = SoundLevelMeter(rate: rate, calibration: calibration) }
        let seconds = meter!.feed(samples)
        let fast = meter!.fastLevel
        if current != nil {
            for s in seconds {
                current!.leq.append(Float(s.leq))
                current!.lmax.append(Float(s.max))
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        let publishLevel = now - lastLevel >= 0.1
        if publishLevel { lastLevel = now }
        var snapshot: NoiseSession?
        if current != nil, now - lastSession >= 1 {
            lastSession = now
            snapshot = current
        }
        var toSave: NoiseSession?
        if current != nil, now - lastSave >= 30 {
            lastSave = now
            toSave = current
        }
        lock.unlock()

        if let toSave, let dir = store?.directory {
            saveQueue.async { SessionStore.write(toSave, in: dir) }
        }
        guard publishLevel || snapshot != nil else { return }
        DispatchQueue.main.async {
            if publishLevel { self.level = fast }
            if let snapshot, self.session?.id == snapshot.id { self.session = snapshot }
        }
    }
}

/// One location fix, for the report's address.
final class Locator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var done: ((CLLocation?) -> Void)?

    func locate(_ completion: @escaping (CLLocation?) -> Void) {
        done = completion
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: finish(nil)
        default: manager.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        guard done != nil else { return }
        switch m.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: m.requestLocation()
        case .denied, .restricted: finish(nil)
        default: break
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) { finish(locations.last) }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) { finish(nil) }

    private func finish(_ loc: CLLocation?) {
        let d = done
        done = nil
        d?(loc)
    }
}

/// The user's settings (also bound with @AppStorage in the Settings screen, same keys).
enum LogSettings {
    static let calibrationKey = "calibration"
    static let thresholdKey = "threshold"
    static let minDurationKey = "minDuration"
    static let locationKey = "includeLocation"
    static let screenKey = "keepScreenOn"

    /// dB added to the microphone's full-scale level. A starting point for recent iPhones in
    /// measurement mode; calibrate against a real meter for anything that matters.
    static let defaultCalibration = 120.0
    static let defaultThreshold = 55.0
    static let defaultMinDuration = 30

    static var calibration: Double { UserDefaults.standard.object(forKey: calibrationKey) as? Double ?? defaultCalibration }
    static var includeLocation: Bool { UserDefaults.standard.object(forKey: locationKey) as? Bool ?? true }
    static var keepScreenOn: Bool { UserDefaults.standard.bool(forKey: screenKey) }
}
