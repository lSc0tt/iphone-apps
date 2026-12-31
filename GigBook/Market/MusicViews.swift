import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

// An artist's music ("Your music"): MP3s and WAVs they upload, and links to their tracks elsewhere.
// Photos and videos go in posts instead.

/// Plays one uploaded track at a time, for a list of tracks on a profile.
@MainActor
final class TrackPlayer: ObservableObject {
    @Published private(set) var playing: String?
    private var player: AVPlayer?
    private var ended: NSObjectProtocol?

    func toggle(_ track: Track) {
        if playing == track.id {
            stop()
            return
        }
        stop()
        guard let u = URL(string: track.url) else { return }
        // Play the sound even with the silent switch on, like other music apps.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        let item = AVPlayerItem(url: u)
        player = AVPlayer(playerItem: item)
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        player?.play()
        playing = track.id
    }

    func stop() {
        player?.pause()
        player = nil
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        playing = nil
    }
}

/// The round icon for a track: play/pause for an uploaded file, the link's site otherwise.
private struct TrackIcon: View {
    let track: Track
    var playing = false

    private var symbol: String {
        if track.kind == .file { return playing ? "pause.fill" : "play.fill" }
        switch Music.site(of: track.url) {
        case "SoundCloud", "Mixcloud", "Audiomack": return "waveform"
        case "YouTube": return "play.rectangle.fill"
        default: return "link"
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.onBrand)
            .frame(width: 38, height: 38)
            .background(Color.brand, in: Circle())
    }
}

/// One line under the title: "MP3 · 3:42" or "SoundCloud".
private func trackDetail(_ t: Track) -> String {
    t.kind == .file && t.seconds > 0 ? "\(t.sourceLabel) · \(Portfolio.durationLabel(t.seconds))" : t.sourceLabel
}

/// The tracks on a profile. Uploaded ones play right here; links open in their app or Safari.
struct MusicList: View {
    let tracks: [Track]
    @StateObject private var player = TrackPlayer()
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            ForEach(tracks) { t in
                Button {
                    if t.kind == .file {
                        player.toggle(t)
                    } else if let u = URL(string: t.url) {
                        openURL(u)
                    }
                } label: {
                    HStack(spacing: 12) {
                        TrackIcon(track: t, playing: player.playing == t.id)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title.isEmpty ? (t.kind == .link ? "Listen on \(t.sourceLabel)" : "Untitled track") : t.title)
                                .font(.ui(.subheadline).bold())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(trackDetail(t))
                                .font(.mono(12, .medium, relativeTo: .caption))
                                .foregroundStyle(Color.textSecondary)
                        }
                        Spacer(minLength: 0)
                        if t.kind == .link {
                            Image(systemName: "arrow.up.right").font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                        }
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.kind == .file ? "\(player.playing == t.id ? "Pause" : "Play") \(t.title)" : "Open \(t.title) on \(t.sourceLabel)")
                if t.id != tracks.last?.id { Divider().padding(.leading, 50) }
            }
        }
        .onDisappear { player.stop() }
    }
}

/// The "Your music" section of the artist profile editor. Files upload as soon as they're picked;
/// `onUploaded` reports each one so the editor can delete them again if it's cancelled.
struct MusicEditorSection: View {
    @Binding var tracks: [Track]
    @Binding var busy: Bool
    let uid: String
    var onUploaded: (Track) -> Void
    @State private var importing = false
    @State private var addingLink = false
    @State private var linkText = ""
    @State private var status: String?
    @State private var progress: Double?
    @State private var error: String?

    private var room: Int { Music.maxTracks - tracks.count }
    private static let audioTypes: [UTType] = [.mp3, .wav]

    var body: some View {
        Section {
            ForEach($tracks) { $t in
                HStack(spacing: 12) {
                    TrackIcon(track: t)
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Track name", text: $t.title)
                        Text(trackDetail(t)).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                    }
                }
            }
            .onDelete { tracks.remove(atOffsets: $0) }
            .onMove { tracks.move(fromOffsets: $0, toOffset: $1) }

            if let status {
                VStack(alignment: .leading, spacing: 6) {
                    Text(status).font(.ui(.subheadline))
                    if let progress { ProgressView(value: progress) } else { ProgressView().frame(maxWidth: .infinity, alignment: .leading) }
                }
            } else if room > 0 {
                Button("Upload a WAV or MP3 file", systemImage: "square.and.arrow.up") { importing = true }
                Button("Add a link", systemImage: "link") {
                    linkText = ""
                    addingLink = true
                }
            }
        } header: {
            Text("Your music")
        } footer: {
            Text("Up to \(Music.maxTracks) tracks, so venues can hear what you play. Upload a WAV or MP3 (up to \(Music.maxFileBytes / 1_048_576) MB each) from Files, or add a link to SoundCloud, Spotify, YouTube, Bandcamp or anywhere else. Swipe left to remove one, or press and drag to reorder.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.audioTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let files):
                guard !files.isEmpty else { return }
                Task { await upload(Array(files.prefix(room))) }
            case .failure(let e):
                error = e.localizedDescription
            }
        }
        .alert("Add a link", isPresented: $addingLink) {
            TextField("https://soundcloud.com/...", text: $linkText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Add") { addLink() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Paste a link to a track, mix or playlist.")
        }
        .alert("Couldn't add everything", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func addLink() {
        guard let link = Music.normalizedLink(linkText) else {
            error = "That doesn't look like a link. Copy it from the share button in SoundCloud, Spotify or YouTube and paste it here."
            return
        }
        guard !tracks.contains(where: { $0.url == link }) else { return }
        tracks.append(Track(kind: .link, url: link, title: ""))
    }

    private func upload(_ files: [URL]) async {
        busy = true
        defer {
            busy = false
            status = nil
            progress = nil
        }
        var problems: [String] = []
        for (n, file) in files.enumerated() {
            guard tracks.count < Music.maxTracks else { break }
            status = files.count > 1 ? "Uploading \(n + 1) of \(files.count)…" : "Uploading \(file.lastPathComponent)…"
            progress = 0
            do {
                let t = try await Market.uploadTrack(file, uid: uid) { progress = $0 }
                tracks.append(t)
                onUploaded(t)
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        if !problems.isEmpty { error = problems.joined(separator: "\n\n") }
    }
}
