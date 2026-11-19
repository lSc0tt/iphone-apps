import AVFoundation

struct FileResult: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let duration: Double
    let rate: Double
    let channels: Int
    let integrated: Double?
    let range: Double?
    let shortTermMax: Double?
    let momentaryMax: Double?
    /// dBTP / dBFS.
    let truePeak: Double
    let samplePeak: Double

    func report(for target: LoudnessTarget) -> String {
        var lines = [
            name,
            "Integrated: \(formatLUFS(integrated)) LUFS",
            "True peak: \(String(format: "%.1f", truePeak)) dBTP",
            "Loudness range: \(formatLUFS(range)) LU",
            "Max short-term: \(formatLUFS(shortTermMax)) LUFS",
            "Max momentary: \(formatLUFS(momentaryMax)) LUFS",
            "Length: \(formatDuration(duration)), \(Int(rate)) Hz, \(channels == 1 ? "mono" : channels == 2 ? "stereo" : "\(channels) channels")",
        ]
        if let i = integrated { lines.append(target.verdict(integrated: i)) }
        lines.append("Measured with LUFS Meter (EBU R128 / ITU-R BS.1770-4)")
        return lines.joined(separator: "\n")
    }
}

enum FileAnalyzer {
    /// Measures a whole audio file (WAV, AIFF, MP3, M4A/AAC, ALAC, FLAC, CAF). Runs on the
    /// calling thread; `progress` gets 0...1.
    static func analyze(url: URL, progress: (Double) -> Void) throws -> FileResult {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        let total = file.length
        guard total > 0, channels > 0 else { throw message("This file has no audio in it.") }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1 << 16) else {
            throw message("Couldn't read this file's audio.")
        }
        let meter = LoudnessMeter(rate: format.sampleRate, channels: channels)
        meter.liveUpdates = false

        var lastProgress = -1.0
        while file.framePosition < total {
            try Task.checkCancellation()
            try file.read(into: buffer)
            let n = Int(buffer.frameLength)
            guard n > 0, let data = buffer.floatChannelData else { break }
            meter.feed((0..<channels).map { Array(UnsafeBufferPointer(start: data[$0], count: n)) })
            let p = Double(file.framePosition) / Double(total)
            if p - lastProgress >= 0.01 {
                lastProgress = p
                progress(p)
            }
        }
        meter.finish()
        return FileResult(
            name: url.lastPathComponent,
            duration: Double(total) / format.sampleRate,
            rate: format.sampleRate,
            channels: channels,
            integrated: meter.integrated,
            range: meter.range,
            shortTermMax: meter.shortTermMax,
            momentaryMax: meter.momentaryMax,
            truePeak: ampToDB(meter.truePeakMax),
            samplePeak: ampToDB(meter.samplePeakMax))
    }

    private static func message(_ text: String) -> NSError {
        NSError(domain: "LufsMeter", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
}
