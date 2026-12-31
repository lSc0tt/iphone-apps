package com.loganscott.gigbook.data

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.Effects
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import com.google.firebase.storage.StorageMetadata
import com.loganscott.gigbook.logic.Portfolio
import com.loganscott.gigbook.logic.PortfolioItem
import com.loganscott.gigbook.logic.Music
import com.loganscott.gigbook.logic.Track
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext

/** A photo or video picked for a post, not uploaded yet. */
data class DraftMedia(val uri: android.net.Uri, val isVideo: Boolean, val thumb: Bitmap?, val seconds: Int = 0) {
    val id = uri.toString()
}

/**
 * Uploads for portfolios ("Your work") and posts. Files go to {folder}/{uid}/ in Cloud Storage
 * (firebase/storage.rules): portfolio/ for profiles, posts/ for posts. A port of PortfolioBackend.swift.
 */
object Uploads {
    private fun ref(path: String) = Backend.storage.reference.child(path)

    /** Shrinks the photo to 1600 px and uploads it. */
    suspend fun photo(uri: Uri, uid: String, folder: String = Portfolio.FOLDER): PortfolioItem {
        val item = PortfolioItem(kind = PortfolioItem.Kind.PHOTO)
        return item.copy(url = Market.uploadJPEG(uri, Portfolio.path(uid, item, folder), 1600))
    }

    /** How long a picked video is, in seconds. */
    suspend fun videoSeconds(uri: Uri): Double = withContext(Dispatchers.IO) {
        MediaMetadataRetriever().use { r ->
            r.setDataSource(Backend.context, uri)
            (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull() ?: 0.0) / 1000
        }
    }

    /** A frame from about a second in (or halfway, for very short clips). */
    suspend fun videoStill(uri: Uri, maxSide: Int = 1024): Bitmap? = withContext(Dispatchers.IO) {
        runCatching {
            MediaMetadataRetriever().use { r ->
                r.setDataSource(Backend.context, uri)
                val ms = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
                val at = minOf(1000L, ms / 2) * 1000
                r.getScaledFrameAtTime(at, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, maxSide, maxSide)
            }
        }.getOrNull()
    }

    /** Checks the length, shrinks the video to 720p, and uploads it with a still for the thumbnail. */
    suspend fun video(uri: Uri, uid: String, folder: String = Portfolio.FOLDER, onProgress: (Float) -> Unit = {}): PortfolioItem {
        val seconds = videoSeconds(uri)
        Portfolio.videoProblem(seconds)?.let { throw MarketError(it) }
        val item = PortfolioItem(kind = PortfolioItem.Kind.VIDEO, seconds = Math.round(seconds).toInt())
        val out = File(Backend.context.cacheDir, "${item.id}.mp4")
        try {
            shrink(uri, out) { onProgress(it * 0.3f) }
            if (out.length() <= 0) throw MarketError("Couldn't prepare the video.")
            if (out.length() >= Portfolio.MAX_VIDEO_BYTES) throw MarketError("That video is too big to upload, even shrunk. Try a shorter clip.")
            val still = videoStill(uri) ?: throw MarketError("Couldn't prepare the video.")
            try {
                val video = ref(Portfolio.path(uid, item, folder))
                video.putFile(Uri.fromFile(out), StorageMetadata.Builder().setContentType("video/mp4").build())
                    .addOnProgressListener { s -> if (s.totalByteCount > 0) onProgress(0.3f + 0.7f * s.bytesTransferred / s.totalByteCount) }
                    .await()
                val url = video.downloadUrl.await().toString()
                val thumb = Market.uploadJPEG(Market.jpeg(still), Portfolio.thumbPath(uid, item, folder))
                return item.copy(url = url, thumbURL = thumb)
            } catch (e: Exception) {
                deleteFiles(listOf(item), uid, folder)
                throw e
            }
        } finally {
            out.delete()
        }
    }

    /** H.264 at 720p (the short side), which plays everywhere and keeps a minute around 20-40 MB. */
    private suspend fun shrink(uri: Uri, out: File, onProgress: (Float) -> Unit) = withContext(Dispatchers.Main) {
        suspendCancellableCoroutine<Unit> { cont ->
            val transformer = Transformer.Builder(Backend.context)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, result: ExportResult) {
                        if (cont.isActive) cont.resume(Unit)
                    }

                    override fun onError(composition: Composition, result: ExportResult, e: ExportException) {
                        if (cont.isActive) cont.resumeWithException(MarketError("Couldn't prepare the video: ${e.message}"))
                    }
                })
                .build()
            val edited = EditedMediaItem.Builder(MediaItem.fromUri(uri))
                .setEffects(Effects(emptyList(), listOf(Presentation.createForShortSide(720))))
                .build()
            transformer.start(edited, out.absolutePath)
            val holder = ProgressHolder()
            val poll = Backend.scope.launch {
                while (cont.isActive) {
                    if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) onProgress(holder.progress / 100f)
                    delay(300)
                }
            }
            cont.invokeOnCancellation {
                poll.cancel()
                Backend.scope.launch { transformer.cancel() }
            }
        }
    }

    /** Deletes the files behind these items (removed from a profile, or never saved). */
    suspend fun deleteFiles(items: List<PortfolioItem>, uid: String, folder: String = Portfolio.FOLDER) {
        for (item in items) {
            runCatching { ref(Portfolio.path(uid, item, folder)).delete().await() }
            if (item.kind == PortfolioItem.Kind.VIDEO) runCatching { ref(Portfolio.thumbPath(uid, item, folder)).delete().await() }
        }
    }

    /** The picked file's name ("my track.wav"), from the file picker's document. */
    private fun fileName(uri: Uri): String =
        runCatching {
            Backend.context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        }.getOrNull() ?: uri.lastPathSegment.orEmpty().substringAfterLast('/')

    private fun fileSize(uri: Uri): Long =
        runCatching {
            Backend.context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.SIZE), null, null, null)?.use { c ->
                if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null
            }
        }.getOrNull() ?: -1L

    /**
     * Uploads an MP3 or WAV picked in Files, as it is (no re-encoding, so a WAV stays lossless). A port of
     * Market.uploadTrack in PortfolioBackend.swift. `onProgress` gets 0..1.
     */
    suspend fun track(uri: Uri, uid: String, onProgress: (Float) -> Unit = {}): Track {
        val name = fileName(uri)
        val mime = Backend.context.contentResolver.getType(uri).orEmpty()
        val ext = Music.fileExtension(name) ?: when {
            mime.contains("wav") -> "wav"
            mime == "audio/mpeg" || mime == "audio/mp3" -> "mp3"
            else -> throw MarketError("$name isn't an MP3 or WAV file.")
        }
        val size = fileSize(uri)
        if (size == 0L) throw MarketError("$name is empty.")
        if (size >= Music.MAX_FILE_BYTES) {
            throw MarketError("$name is ${size / 1_048_576} MB. Tracks can be up to ${Music.MAX_FILE_BYTES / 1_048_576} MB; an MP3 of it will fit.")
        }
        val seconds = runCatching { videoSeconds(uri) }.getOrDefault(0.0)
        if (!seconds.isFinite() || seconds <= 0) throw MarketError("$name couldn't be played. Try exporting it again as an MP3 or WAV.")

        val track = Track(kind = Track.Kind.FILE, title = Music.titleFromFileName(name),
            seconds = minOf(Math.round(seconds).toInt(), Music.MAX_SECONDS))
        val audio = ref(Music.path(uid, track, ext))
        try {
            audio.putFile(uri, StorageMetadata.Builder().setContentType(if (ext == "wav") "audio/wav" else "audio/mpeg").build())
                .addOnProgressListener { s -> if (s.totalByteCount > 0) onProgress(s.bytesTransferred.toFloat() / s.totalByteCount) }
                .await()
            return track.copy(url = audio.downloadUrl.await().toString())
        } catch (e: Exception) {
            runCatching { audio.delete().await() }
            throw e
        }
    }

    /** Deletes the files behind uploaded tracks (removed from the profile, or never saved). Links have none. */
    suspend fun deleteTrackFiles(tracks: List<Track>, uid: String) {
        for (t in tracks) {
            if (t.kind != Track.Kind.FILE) continue
            val ext = Music.fileExtension(t.url) ?: continue
            runCatching { ref(Music.path(uid, t, ext)).delete().await() }
        }
    }

    /** Everything in portfolio/{uid}/ (photos, videos and tracks), when the account is deleted. */
    suspend fun deleteAllPortfolioFiles(uid: String) {
        val list = runCatching { ref("portfolio/$uid").listAll().await() }.getOrNull() ?: return
        for (f in list.items) runCatching { f.delete().await() }
    }
}
