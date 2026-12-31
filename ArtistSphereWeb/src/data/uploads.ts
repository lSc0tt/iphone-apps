// Uploads for profile photos, portfolios ("Your work") and posts. Files go to {folder}/{uid}/ in
// Cloud Storage (firebase/storage.rules): portfolio/ for profiles, posts/ for posts. A port of
// PortfolioBackend.swift and data/Uploads.kt.
//
// Photos are shrunk on this computer (a canvas) before uploading. Videos are shrunk to 720p H.264
// with the browser's own recorder where it can make MP4s (Chrome, Edge, Safari); elsewhere an MP4
// that's already small enough is uploaded as it is.

import { deleteObject, getDownloadURL, listAll, ref, uploadBytes, uploadBytesResumable } from "firebase/storage";
import { type PortfolioItem, type Track, Music, Portfolio, hexId } from "../logic/market";
import { MarketError, quietly, storage } from "./backend";

const sref = (path: string) => ref(storage, path);

/** How long an audio file is, in seconds (0 if the browser can't read it). */
function audioSeconds(file: Blob): Promise<number> {
  return new Promise((ok) => {
    const a = document.createElement("audio");
    a.preload = "metadata";
    const url = URL.createObjectURL(file);
    const done = (s: number) => { URL.revokeObjectURL(url); ok(s); };
    a.onloadedmetadata = () => done(a.duration);
    a.onerror = () => done(0);
    a.src = url;
  });
}

/** Reads a photo (turned the right way up), shrinks it to `maxSide` px and makes a JPEG under 2 MB. */
export async function shrinkPhoto(file: Blob, maxSide: number): Promise<Blob> {
  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(file, { imageOrientation: "from-image" });
  } catch {
    throw new MarketError("That file isn't a photo Artist Sphere can read.");
  }
  const scale = Math.min(1, maxSide / Math.max(bitmap.width, bitmap.height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.round(bitmap.width * scale));
  canvas.height = Math.max(1, Math.round(bitmap.height * scale));
  const g = canvas.getContext("2d")!;
  g.fillStyle = "#000";
  g.fillRect(0, 0, canvas.width, canvas.height);
  g.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  bitmap.close();
  return jpeg(canvas);
}

async function jpeg(canvas: HTMLCanvasElement): Promise<Blob> {
  for (const q of [0.8, 0.65, 0.5]) {
    const blob = await new Promise<Blob | null>((r) => canvas.toBlob(r, "image/jpeg", q));
    if (blob && blob.size < 2 * 1024 * 1024 - 1024) return blob;
  }
  throw new MarketError("That photo is too big to upload.");
}

/** Shrinks a photo, uploads it as a JPEG to `path`, and returns its download URL. */
export async function uploadJPEG(file: Blob, path: string, maxSide: number): Promise<string> {
  return uploadBlob(await shrinkPhoto(file, maxSide), path, "image/jpeg");
}

async function uploadBlob(blob: Blob, path: string, contentType: string, onProgress?: (f: number) => void): Promise<string> {
  const r = sref(path);
  if (onProgress) {
    const task = uploadBytesResumable(r, blob, { contentType });
    task.on("state_changed", (s) => s.totalBytes > 0 && onProgress(s.bytesTransferred / s.totalBytes));
    await task;
  } else {
    await uploadBytes(r, blob, { contentType });
  }
  return getDownloadURL(r);
}

/** A <video> element with the file loaded, ready to read. */
async function loadVideo(file: Blob): Promise<HTMLVideoElement> {
  const v = document.createElement("video");
  v.preload = "auto";
  v.playsInline = true;
  v.src = URL.createObjectURL(file);
  await new Promise<void>((ok, fail) => {
    v.onloadedmetadata = () => ok();
    v.onerror = () => fail(new MarketError("That video couldn't be read. Try an MP4 or MOV file."));
  });
  return v;
}

const release = (v: HTMLVideoElement) => {
  URL.revokeObjectURL(v.src);
  v.removeAttribute("src");
  v.load();
};

/** How long a picked video is, in seconds. */
export async function videoSeconds(file: Blob): Promise<number> {
  const v = await loadVideo(file);
  const d = v.duration;
  release(v);
  return d;
}

/** A frame from about a second in (or halfway, for very short clips), as a JPEG. */
export async function videoStill(file: Blob, maxSide = 1024): Promise<Blob | null> {
  try {
    const v = await loadVideo(file);
    v.muted = true;
    v.currentTime = Math.min(1, v.duration / 2);
    await new Promise<void>((ok) => (v.onseeked = () => ok()));
    const scale = Math.min(1, maxSide / Math.max(v.videoWidth, v.videoHeight));
    const c = document.createElement("canvas");
    c.width = Math.max(1, Math.round(v.videoWidth * scale));
    c.height = Math.max(1, Math.round(v.videoHeight * scale));
    c.getContext("2d")!.drawImage(v, 0, 0, c.width, c.height);
    release(v);
    return await jpeg(c);
  } catch {
    return null;
  }
}

const MP4_TYPES = ["video/mp4;codecs=avc1.42E01F,mp4a.40.2", "video/mp4;codecs=avc1,mp4a", "video/mp4"];
const recorderType = () =>
  typeof MediaRecorder === "undefined" ? null : MP4_TYPES.find((t) => MediaRecorder.isTypeSupported(t)) ?? null;

/**
 * H.264 at 720p (the short side), which plays everywhere and keeps a minute around 20-40 MB. The
 * video plays silently into a recorder, so this takes as long as the clip (up to a minute).
 */
async function shrinkVideo(file: Blob, onProgress: (f: number) => void): Promise<Blob | null> {
  const type = recorderType();
  if (!type) return null;
  const v = await loadVideo(file);
  try {
    const short = Math.min(v.videoWidth, v.videoHeight);
    const scale = short > 720 ? 720 / short : 1;
    const w = Math.round((v.videoWidth * scale) / 2) * 2;
    const h = Math.round((v.videoHeight * scale) / 2) * 2;
    const canvas = document.createElement("canvas");
    canvas.width = w;
    canvas.height = h;
    const g = canvas.getContext("2d")!;
    const stream = canvas.captureStream(30);
    // The sound goes to the recorder, not the speakers.
    const audio = new AudioContext();
    const src = audio.createMediaElementSource(v);
    const dest = audio.createMediaStreamDestination();
    src.connect(dest);
    dest.stream.getAudioTracks().forEach((t) => stream.addTrack(t));
    const rec = new MediaRecorder(stream, { mimeType: type, videoBitsPerSecond: 3_000_000, audioBitsPerSecond: 128_000 });
    const chunks: Blob[] = [];
    rec.ondataavailable = (e) => e.data.size && chunks.push(e.data);
    const done = new Promise<void>((ok) => (rec.onstop = () => ok()));
    let raf = 0;
    const draw = () => {
      g.drawImage(v, 0, 0, w, h);
      onProgress(v.duration ? v.currentTime / v.duration : 0);
      if (!v.ended) raf = requestAnimationFrame(draw);
    };
    rec.start(1000);
    await v.play();
    draw();
    await new Promise<void>((ok) => (v.onended = () => ok()));
    cancelAnimationFrame(raf);
    rec.stop();
    await done;
    await audio.close();
    return new Blob(chunks, { type: "video/mp4" });
  } catch {
    return null;
  } finally {
    release(v);
  }
}

export const Uploads = {
  /** Shrinks the photo to 1600 px and uploads it. */
  async photo(file: Blob, uid: string, folder = Portfolio.FOLDER): Promise<PortfolioItem> {
    const item = Portfolio.newItem("photo");
    return { ...item, url: await uploadJPEG(file, Portfolio.path(uid, item, folder), 1600) };
  },

  /** Checks the length, shrinks the video to 720p, and uploads it with a still for the thumbnail. */
  async video(file: Blob, uid: string, folder = Portfolio.FOLDER, onProgress: (f: number) => void = () => {}): Promise<PortfolioItem> {
    const seconds = await videoSeconds(file);
    const problem = Portfolio.videoProblem(seconds);
    if (problem) throw new MarketError(problem);
    const item = Portfolio.newItem("video", Math.round(seconds));
    let out = await shrinkVideo(file, (f) => onProgress(f * 0.4));
    if (!out || out.size === 0) {
      if (file.type !== "video/mp4") {
        throw new MarketError("This browser can't convert that video. Use an MP4 file, or Chrome or Edge, which can convert it.");
      }
      out = file;
    }
    if (out.size >= Portfolio.MAX_VIDEO_BYTES) throw new MarketError("That video is too big to upload, even shrunk. Try a shorter clip.");
    const still = await videoStill(file);
    if (!still) throw new MarketError("Couldn't prepare the video.");
    try {
      const url = await uploadBlob(out, Portfolio.path(uid, item, folder), "video/mp4", (f) => onProgress(0.4 + 0.6 * f));
      const thumbURL = await uploadBlob(still, Portfolio.thumbPath(uid, item, folder), "image/jpeg");
      return { ...item, url, thumbURL };
    } catch (e) {
      await Uploads.deleteFiles([item], uid, folder);
      throw e;
    }
  },

  /** Deletes the files behind these items (removed from a profile, or never saved). */
  async deleteFiles(items: PortfolioItem[], uid: string, folder = Portfolio.FOLDER) {
    for (const item of items) {
      await quietly(() => deleteObject(sref(Portfolio.path(uid, item, folder))));
      if (item.kind === "video") await quietly(() => deleteObject(sref(Portfolio.thumbPath(uid, item, folder))));
    }
  },

  /** Uploads an MP3 or WAV as it is (no re-encoding, so a WAV stays lossless). Market.uploadTrack in PortfolioBackend.swift. */
  async track(file: File, uid: string, onProgress: (f: number) => void = () => {}): Promise<Track> {
    const ext = Music.fileExtension(file.name) ?? (/wav/.test(file.type) ? "wav" : /mpeg|mp3/.test(file.type) ? "mp3" : null);
    if (!ext) throw new MarketError(`${file.name} isn't an MP3 or WAV file.`);
    if (file.size === 0) throw new MarketError(`${file.name} is empty.`);
    if (file.size >= Music.MAX_FILE_BYTES) {
      throw new MarketError(`${file.name} is ${Math.floor(file.size / 1_048_576)} MB. Tracks can be up to ${Music.MAX_FILE_BYTES / 1_048_576} MB; an MP3 of it will fit.`);
    }
    const seconds = await audioSeconds(file);
    if (!Number.isFinite(seconds) || seconds <= 0) throw new MarketError(`${file.name} couldn't be played. Try exporting it again as an MP3 or WAV.`);
    const t: Track = { id: hexId(), kind: "file", url: "", title: Music.titleFromFileName(file.name), seconds: Math.min(Math.round(seconds), Music.MAX_SECONDS) };
    const path = Music.path(uid, t, ext);
    try {
      return { ...t, url: await uploadBlob(file, path, ext === "wav" ? "audio/wav" : "audio/mpeg", onProgress) };
    } catch (e) {
      await quietly(() => deleteObject(sref(path)));
      throw e;
    }
  },

  /** Deletes the files behind uploaded tracks (removed from the profile, or never saved). Links have none. */
  async deleteTrackFiles(tracks: Track[], uid: string) {
    for (const t of tracks) {
      const ext = t.kind === "file" ? Music.fileExtension(t.url) : null;
      if (ext) await quietly(() => deleteObject(sref(Music.path(uid, t, ext))));
    }
  },

  /** Everything in portfolio/{uid}/ (photos, videos and tracks), when the account is deleted. */
  async deleteAllPortfolioFiles(uid: string) {
    const list = await quietly(() => listAll(sref(`portfolio/${uid}`)));
    for (const f of list?.items ?? []) await quietly(() => deleteObject(f));
  },
};

/** A photo or video picked for a post, not uploaded yet. */
export interface DraftMedia {
  id: string;
  file: File;
  isVideo: boolean;
  thumb: string;
  seconds: number;
}

export const isVideoFile = (f: File) => f.type.startsWith("video/") || /\.(mp4|mov|m4v|webm)$/i.test(f.name);
