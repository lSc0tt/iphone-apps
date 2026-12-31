import AVFoundation
import FirebaseStorage
import Foundation
import UIKit

/// Uploads for an artist's portfolio ("Your work"). Files go to portfolio/{uid}/ in Cloud Storage
/// (firebase/storage.rules); the list of items is saved on the artist's profile.
extension Market {
    private static func ref(_ path: String) -> StorageReference { Storage.storage().reference().child(path) }

    /// Shrinks the photo to 1600 px and uploads it. `folder`: "portfolio", or "posts" for a post.
    static func uploadPortfolioPhoto(_ data: Data, uid: String, folder: String = Portfolio.folder) async throws -> PortfolioItem {
        var item = PortfolioItem(kind: .photo)
        item.url = try await uploadJPEG(data, path: Portfolio.path(uid, item, in: folder), maxSide: 1600)
        return item
    }

    /// Checks the length, shrinks the video to 720p, and uploads it with a still for the thumbnail.
    /// `file` is a temporary copy, deleted afterwards unless `keepSource` (a post draft keeps it so
    /// posting can be retried). `onProgress` gets 0...1 while the video uploads.
    static func uploadPortfolioVideo(_ file: URL, uid: String, folder: String = Portfolio.folder, keepSource: Bool = false,
                                     onProgress: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> PortfolioItem {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(Portfolio.newId()).mp4")
        defer {
            if !keepSource { try? FileManager.default.removeItem(at: file) }
            try? FileManager.default.removeItem(at: out)
        }
        let asset = AVURLAsset(url: file)
        let seconds = try await asset.load(.duration).seconds
        if let problem = Portfolio.videoProblem(seconds: seconds) { throw MarketError(message: problem) }

        var item = PortfolioItem(kind: .video)
        item.seconds = Int(seconds.rounded())
        try await shrink(asset, to: out)
        let size = (try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else { throw MarketError(message: "Couldn't prepare the video.") }
        guard size < Portfolio.maxVideoBytes else {
            throw MarketError(message: "That video is too big to upload, even shrunk. Try a shorter clip.")
        }
        let still = try await still(of: asset, seconds: seconds)

        do {
            let video = ref(Portfolio.path(uid, item, in: folder))
            let meta = StorageMetadata()
            meta.contentType = "video/mp4"
            _ = try await video.putFileAsync(from: out, metadata: meta) { progress in
                let f = progress?.fractionCompleted ?? 0
                Task { @MainActor in onProgress(f) }
            }
            item.url = try await video.downloadURL().absoluteString
            item.thumbURL = try await uploadJPEG(still, path: Portfolio.thumbPath(uid, item, in: folder))
            return item
        } catch {
            await deletePortfolioFiles([item], uid: uid, folder: folder)
            throw error
        }
    }

    /// How long a picked video is, so a too-long one is turned away before posting.
    static func videoSeconds(_ file: URL) async throws -> Double {
        try await AVURLAsset(url: file).load(.duration).seconds
    }

    /// A still from a picked video, for the draft's thumbnail.
    static func videoStill(_ file: URL) async -> UIImage? {
        let asset = AVURLAsset(url: file)
        guard let seconds = try? await asset.load(.duration).seconds,
              let jpeg = try? await still(of: asset, seconds: seconds) else { return nil }
        return UIImage(data: jpeg)
    }

    /// H.264 at up to 1280×720, which plays everywhere and keeps a minute around 20-40 MB.
    private static func shrink(_ asset: AVURLAsset, to out: URL) async throws {
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720) else {
            throw MarketError(message: "Couldn't prepare the video.")
        }
        export.outputURL = out
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        await export.export()
        guard export.status == .completed else {
            throw MarketError(message: "Couldn't prepare the video: \(export.error?.localizedDescription ?? "unknown error").")
        }
    }

    /// A frame from about a second in (or halfway, for very short clips), as a JPEG.
    private static func still(of asset: AVURLAsset, seconds: Double) async throws -> Data {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1024, height: 1024)
        let (frame, _) = try await gen.image(at: CMTime(seconds: min(1, seconds / 2), preferredTimescale: 600))
        guard let jpeg = UIImage(cgImage: frame).jpegData(compressionQuality: 0.8) else {
            throw MarketError(message: "Couldn't prepare the video.")
        }
        return jpeg
    }

    /// Deletes the files behind these items (for items removed from the profile, or never saved).
    static func deletePortfolioFiles(_ items: [PortfolioItem], uid: String, folder: String = Portfolio.folder) async {
        for item in items {
            try? await ref(Portfolio.path(uid, item, in: folder)).delete()
            if item.kind == .video { try? await ref(Portfolio.thumbPath(uid, item, in: folder)).delete() }
        }
    }

    /// Uploads an MP3 or WAV picked in Files, as it is (no re-encoding, so a WAV stays lossless).
    /// `file` is a security-scoped URL from the file picker. `onProgress` gets 0...1.
    static func uploadTrack(_ file: URL, uid: String,
                            onProgress: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> Track {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }

        guard let ext = Music.fileExtension(of: file.lastPathComponent) else {
            throw MarketError(message: "\(file.lastPathComponent) isn't an MP3 or WAV file.")
        }
        // Copy it out first: files in iCloud Drive download here, and the upload reads a local file.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(Portfolio.newId()).\(ext)")
        defer { try? FileManager.default.removeItem(at: copy) }
        try FileManager.default.copyItem(at: file, to: copy)

        let size = (try? copy.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else { throw MarketError(message: "\(file.lastPathComponent) is empty.") }
        guard size < Music.maxFileBytes else {
            throw MarketError(message: "\(file.lastPathComponent) is \(size / 1_048_576) MB. Tracks can be up to \(Music.maxFileBytes / 1_048_576) MB; an MP3 of it will fit.")
        }
        let seconds = (try? await AVURLAsset(url: copy).load(.duration).seconds) ?? 0
        guard seconds.isFinite, seconds > 0 else {
            throw MarketError(message: "\(file.lastPathComponent) couldn't be played. Try exporting it again as an MP3 or WAV.")
        }

        var track = Track(kind: .file, title: Music.title(fromFileName: file.lastPathComponent))
        track.seconds = min(Int(seconds.rounded()), Music.maxSeconds)
        let audio = ref(Music.path(uid, track, ext: ext))
        let meta = StorageMetadata()
        meta.contentType = ext == "wav" ? "audio/wav" : "audio/mpeg"
        do {
            _ = try await audio.putFileAsync(from: copy, metadata: meta) { progress in
                let f = progress?.fractionCompleted ?? 0
                Task { @MainActor in onProgress(f) }
            }
            track.url = try await audio.downloadURL().absoluteString
            return track
        } catch {
            try? await audio.delete()
            throw error
        }
    }

    /// Deletes the files behind uploaded tracks (removed from the profile, or never saved). Links have none.
    static func deleteTrackFiles(_ tracks: [Track], uid: String) async {
        for t in tracks where t.kind == .file {
            guard let ext = Music.fileExtension(of: t.url) else { continue }
            try? await ref(Music.path(uid, t, ext: ext)).delete()
        }
    }

    /// Everything in portfolio/{uid}/ (photos, videos and tracks), when the account is deleted.
    static func deleteAllPortfolioFiles(uid: String) async {
        guard let list = try? await ref("portfolio/\(uid)").listAll() else { return }
        for file in list.items { try? await file.delete() }
    }
}
