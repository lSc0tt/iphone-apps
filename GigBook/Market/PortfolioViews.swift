import AVFoundation
import AVKit
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// An artist's portfolio ("Your work"): photos and short videos on their profile.

/// A square thumbnail; videos get a play badge with their length.
struct WorkThumb: View {
    let item: PortfolioItem
    var size: CGFloat = 120

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: URL(string: item.previewURL)) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                Color.brand.opacity(0.15)
            }
            .frame(width: size, height: size)
            .clipped()
            if item.kind == .video {
                Label(Portfolio.durationLabel(item.seconds), systemImage: "play.fill")
                    .font(.ui(.caption2).bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(6)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel(item.caption.isEmpty ? (item.kind == .video ? "Video" : "Photo") : item.caption)
    }
}

/// The row of thumbnails on a profile. Tapping one opens the full-screen viewer.
struct PortfolioStrip: View {
    let items: [PortfolioItem]
    @State private var opened: PortfolioItem?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(items) { item in
                    Button { opened = item } label: { WorkThumb(item: item) }
                        .buttonStyle(.plain)
                }
            }
        }
        .fullScreenCover(item: $opened) { item in
            PortfolioViewer(items: items, index: items.firstIndex(of: item) ?? 0)
        }
    }
}

/// Swipe through photos and videos, full screen, with their captions.
struct PortfolioViewer: View {
    let items: [PortfolioItem]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(items.indices, id: \.self) { i in
                    WorkPage(item: items[i], isCurrent: i == index).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .always : .never))
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(items.count > 1 ? "\(index + 1) of \(items.count)" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct WorkPage: View {
    let item: PortfolioItem
    let isCurrent: Bool
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 12) {
            if item.kind == .video {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AsyncImage(url: URL(string: item.url)) { img in
                    img.resizable().scaledToFit()
                } placeholder: {
                    ProgressView().tint(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !item.caption.isEmpty {
                Text(item.caption)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
            }
        }
        .padding(.bottom, 44)  // room for the page dots
        .onAppear {
            guard item.kind == .video, player == nil, let u = URL(string: item.url) else { return }
            // Play the sound even with the silent switch on, like other video apps.
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            player = AVPlayer(url: u)
            if isCurrent { player?.play() }
        }
        .onChange(of: isCurrent) { _, now in
            if now { player?.play() } else { player?.pause() }
        }
        .onDisappear { player?.pause() }
    }
}

/// A video from the photo library, copied to a temporary file (deleted after upload).
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// The "Your work" section of the artist profile editor. Files upload as soon as they're picked;
/// `onUploaded` reports each one so the editor can delete them again if it's cancelled.
struct PortfolioEditorSection: View {
    @Binding var items: [PortfolioItem]
    @Binding var busy: Bool
    let uid: String
    var role: Role = .artist
    /// False for artists: their photos and videos go in posts now, and "Your music" holds tracks.
    /// Items they added before can still be captioned, reordered and removed.
    var canAdd = true
    var onUploaded: (PortfolioItem) -> Void
    @State private var picks: [PhotosPickerItem] = []
    @State private var status: String?
    @State private var progress: Double?
    @State private var error: String?

    private var room: Int { Portfolio.maxItems - items.count }

    var body: some View {
        Section {
            ForEach($items) { $item in
                HStack(spacing: 12) {
                    WorkThumb(item: item, size: 60)
                    TextField(item.kind == .video ? "What's this clip? (optional)" : "Caption (optional)",
                              text: $item.caption, axis: .vertical)
                        .lineLimit(1...3)
                }
            }
            .onDelete { items.remove(atOffsets: $0) }
            .onMove { items.move(fromOffsets: $0, toOffset: $1) }

            if let status {
                VStack(alignment: .leading, spacing: 6) {
                    Text(status).font(.ui(.subheadline))
                    if let progress { ProgressView(value: progress) } else { ProgressView().frame(maxWidth: .infinity, alignment: .leading) }
                }
            } else if canAdd && room > 0 {
                PhotosPicker(selection: $picks, maxSelectionCount: room, matching: .any(of: [.images, .videos])) {
                    Label(items.isEmpty ? "Add photos or videos" : "Add more", systemImage: "plus")
                }
            }
        } header: {
            Text(!canAdd ? "Photos and videos" : role == .artist ? "Your work" : role == .label ? "Releases and nights" : "Photos and videos")
        } footer: {
            if !canAdd {
                Text("Photos and videos now go in your posts. Swipe left to remove these, or keep them here.")
            } else {
            Text("Up to \(Portfolio.maxItems) photos and videos \(role == .artist ? "of you performing" : role == .label ? "of releases, artwork, your artists and label nights" : "of the room, stage, sound and a busy night"). Videos can be up to \(Portfolio.maxVideoSeconds) seconds and are shrunk to 720p. Swipe left to remove one, or press and drag to reorder.")
            }
        }
        .onChange(of: picks) { _, picked in
            guard !picked.isEmpty else { return }
            picks = []
            Task { await upload(picked) }
        }
        .alert("Couldn't add everything", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func upload(_ picked: [PhotosPickerItem]) async {
        busy = true
        defer {
            busy = false
            status = nil
            progress = nil
        }
        var problems: [String] = []
        for (n, pick) in picked.enumerated() {
            guard items.count < Portfolio.maxItems else { break }
            let isVideo = pick.supportedContentTypes.contains { $0.conforms(to: .movie) }
            let what = isVideo ? "video" : "photo"
            status = picked.count > 1 ? "Adding \(n + 1) of \(picked.count)…" : "Adding your \(what)…"
            progress = nil
            do {
                let item: PortfolioItem
                if isVideo {
                    guard let movie = try await pick.loadTransferable(type: PickedMovie.self) else { continue }
                    status = picked.count > 1 ? "Shrinking and uploading video \(n + 1) of \(picked.count)…" : "Shrinking and uploading your video…"
                    item = try await Market.uploadPortfolioVideo(movie.url, uid: uid) { progress = $0 }
                } else {
                    guard let data = try await pick.loadTransferable(type: Data.self) else { continue }
                    item = try await Market.uploadPortfolioPhoto(data, uid: uid)
                }
                items.append(item)
                onUploaded(item)
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        if !problems.isEmpty { error = problems.joined(separator: "\n\n") }
    }
}
