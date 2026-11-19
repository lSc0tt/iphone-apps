import SwiftUI
import UniformTypeIdentifiers

/// Pick a mix, master or podcast episode and see how it measures against each platform.
struct FileCheckView: View {
    @EnvironmentObject private var store: ProStore
    @AppStorage("target") private var targetName = LoudnessTarget.all[0].name
    @AppStorage("fileChecksUsed") private var checksUsed = 0
    @State private var picking = false
    @State private var showPro = false
    @State private var progress: Double?
    @State private var work: Task<Result<FileResult, Error>, Never>?
    @State private var results: [FileResult] = []
    @State private var error: String?

    private var target: LoudnessTarget { LoudnessTarget.named(targetName) }
    private var checksLeft: Int { max(0, Pro.freeFileChecks - checksUsed) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Target", selection: $targetName) {
                        ForEach(LoudnessTarget.all) { t in
                            Text("\(t.name)  \(Int(t.lufs)) LUFS").tag(t.name)
                        }
                    }
                    if let progress {
                        HStack {
                            ProgressView(value: progress)
                            Button("Cancel") { work?.cancel() }
                        }
                    } else {
                        Button {
                            if store.isPro || checksLeft > 0 { picking = true } else { showPro = true }
                        } label: {
                            Label("Choose an audio file", systemImage: "doc.badge.plus")
                        }
                    }
                } footer: {
                    if store.isPro {
                        Text("WAV, AIFF, MP3, M4A, FLAC or CAF, from Files, iCloud Drive, Dropbox and so on.")
                    } else {
                        Text(checksLeft > 0 ? "\(checksLeft) free \(checksLeft == 1 ? "check" : "checks") left. Pro checks as many as you like."
                                            : "You've used your free checks. Unlock Pro to keep checking files.")
                    }
                }

                ForEach(results) { r in
                    Section(r.name) { ResultRows(result: r, target: target) }
                }

                if results.isEmpty && progress == nil {
                    Section {
                        Text("Measures integrated loudness, true peak and loudness range the way streaming services and broadcasters do (EBU R128 / ITU-R BS.1770-4), and tells you what each will do to your track.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("LUFS Meter")
            .toolbar {
                if !store.isPro {
                    Button("Pro") { showPro = true }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls): if let url = urls.first { analyze(url) }
                case .failure(let e): error = e.localizedDescription
                }
            }
            .sheet(isPresented: $showPro) { ProSheet(store: store, appName: Pro.appName, features: Pro.features) }
            .alert("Couldn't check that file", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    private func analyze(_ url: URL) {
        progress = 0
        let w = Task.detached(priority: .userInitiated) {
            Result {
                try FileAnalyzer.analyze(url: url) { p in
                    DispatchQueue.main.async { if progress != nil { progress = p } }
                }
            }
        }
        work = w
        Task {
            let outcome = await w.value
            progress = nil
            work = nil
            switch outcome {
            case .success(let r):
                results.insert(r, at: 0)
                if !store.isPro { checksUsed += 1 }
            case .failure(let e):
                if !(e is CancellationError) { error = e.localizedDescription }
            }
        }
    }
}
private struct ResultRows: View {
    let result: FileResult
    let target: LoudnessTarget

    var body: some View {
        let r = result
        let tooHot = r.truePeak > target.truePeak
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(formatLUFS(r.integrated)).font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                Text("LUFS integrated").foregroundStyle(.secondary)
            }
            if let i = r.integrated {
                Text(target.verdict(integrated: i)).font(.subheadline)
            }
        }
        .padding(.vertical, 4)
        Grid(alignment: .leading, verticalSpacing: 10) {
            GridRow {
                Stat(label: "True peak", value: String(format: "%.1f", r.truePeak), unit: "dBTP", warn: tooHot)
                Stat(label: "Loudness range", value: formatLUFS(r.range), unit: "LU")
            }
            GridRow {
                Stat(label: "Max short-term", value: formatLUFS(r.shortTermMax), unit: "LUFS")
                Stat(label: "Length", value: formatDuration(r.duration))
            }
        }
        if tooHot {
            Label("True peak is above \(target.name)'s \(String(format: "%.0f", target.truePeak)) dBTP. Encoding to MP3/AAC may clip: lower the limiter's ceiling.",
                  systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
        ShareLink(item: r.report(for: target)) { Label("Share report", systemImage: "square.and.arrow.up") }
    }
}
