// An artist's music ("Your music"): MP3s and WAVs they upload, and links to their tracks elsewhere,
// plus the "I'm a" role list. Photos and videos go in posts instead. A port of MusicViews.swift and
// the RolePicker in ProfileViews.swift (Android: ui/Music.kt).

import { useEffect, useRef, useState } from "preact/hooks";
import { AudioLines, Check, ChevronUp, ExternalLink, Link as LinkIcon, Pause, Play, SquarePlay, Trash2, Upload } from "lucide-preact";
import { type ArtistKind, type Track, ARTIST_KINDS, MAX_ROLES, Music, artistKindLabel, isPerformer } from "../logic/market";
import { friendly } from "../data/backend";
import { Uploads } from "../data/uploads";
import { Footnote, LabeledRow, Screen, SectionTitle, notice, pickFiles, promptDialog, useNav } from "./kit";

/** The round icon for a track: play/pause for an uploaded file, the link's site otherwise. */
function TrackIcon({ track, playing = false }: { track: Track; playing?: boolean }) {
  const site = Music.site(track.url);
  const icon = track.kind === "file" ? (playing ? <Pause size={17} fill="currentColor" /> : <Play size={17} fill="currentColor" />)
    : ["SoundCloud", "Mixcloud", "Audiomack"].includes(site) ? <AudioLines size={17} />
      : site === "YouTube" ? <SquarePlay size={17} /> : <LinkIcon size={17} />;
  return <span class="track-icon" aria-hidden="true">{icon}</span>;
}

/** The tracks on a profile. Uploaded ones play right here, one at a time; links open in a new tab. */
export function MusicList({ tracks }: { tracks: Track[] }) {
  const [playing, setPlaying] = useState<string | null>(null);
  const audio = useRef<HTMLAudioElement | null>(null);
  useEffect(() => () => { audio.current?.pause(); }, []);
  const toggle = (t: Track) => {
    audio.current?.pause();
    if (playing === t.id) { setPlaying(null); return; }
    const a = new Audio(t.url);
    a.onended = () => setPlaying(null);
    audio.current = a;
    void a.play().catch(() => setPlaying(null));
    setPlaying(t.id);
  };
  return (
    <div class="music-list">
      {tracks.map((t) => {
        const body = (
          <>
            <TrackIcon track={t} playing={playing === t.id} />
            <span class="grow">
              <b class="track-title">{Music.shownTitle(t)}</b>
              <small class="mono muted block">{Music.detail(t)}</small>
            </span>
            {t.kind === "link" && <ExternalLink size={15} class="muted" />}
          </>
        );
        return t.kind === "file"
          ? <button type="button" class="track-row" aria-label={`${playing === t.id ? "Pause" : "Play"} ${Music.shownTitle(t)}`} onClick={() => toggle(t)}>{body}</button>
          : <a class="track-row" href={t.url} target="_blank" rel="noopener noreferrer" aria-label={`Open ${Music.shownTitle(t)} on ${Music.sourceLabel(t)}`}>{body}</a>;
      })}
    </div>
  );
}

/**
 * The "Your music" section of the artist profile editor. Files upload as soon as they're picked;
 * `onUploaded` reports each one so the editor can delete them again if it's cancelled.
 */
export function MusicEditor({ tracks, onChange, uid, onBusy, onUploaded }: {
  tracks: Track[]; onChange: (t: Track[]) => void; uid: string; onBusy: (b: boolean) => void; onUploaded: (t: Track) => void;
}) {
  const [status, setStatus] = useState<string | null>(null);
  const [progress, setProgress] = useState(0);
  const current = useRef(tracks);
  current.current = tracks;
  const room = Music.MAX_TRACKS - tracks.length;

  async function upload() {
    const files = await pickFiles(".mp3,.wav,audio/mpeg,audio/wav,audio/x-wav", true);
    if (!files.length) return;
    onBusy(true);
    const problems: string[] = [];
    const take = files.slice(0, Math.max(0, Music.MAX_TRACKS - current.current.length));
    for (let n = 0; n < take.length; n++) {
      setStatus(take.length > 1 ? `Uploading ${n + 1} of ${take.length}…` : `Uploading ${take[n].name}…`);
      setProgress(0);
      try {
        const t = await Uploads.track(take[n], uid, setProgress);
        current.current = [...current.current, t];
        onChange(current.current);
        onUploaded(t);
      } catch (e) {
        problems.push(friendly(e));
      }
    }
    setStatus(null);
    onBusy(false);
    if (problems.length) await notice(problems.join("\n\n"), "Couldn't add everything");
  }

  async function addLink() {
    const text = await promptDialog("Add a link", "https://soundcloud.com/...", "Add");
    if (text == null) return;
    const link = Music.normalizedLink(text);
    if (!link) {
      await notice("That doesn't look like a link. Copy it from the share button in SoundCloud, Spotify or YouTube and paste it here.", "Couldn't add it");
      return;
    }
    if (!current.current.some((t) => t.url === link)) onChange([...current.current, { id: crypto.randomUUID().replace(/-/g, ""), kind: "link", url: link, title: "", seconds: 0 }]);
  }

  return (
    <>
      <SectionTitle>Your music</SectionTitle>
      {tracks.map((t, i) => (
        <div class="work-row">
          <TrackIcon track={t} />
          <span class="grow">
            <input class="plain-input" value={t.title} maxLength={Music.TITLE_LENGTH} placeholder="Track name"
              onInput={(e) => onChange(tracks.map((x, j) => (j === i ? { ...x, title: e.currentTarget.value } : x)))} />
            <small class="muted block">{Music.detail(t)}</small>
          </span>
          <button type="button" class="icon-btn" aria-label="Move up" disabled={i === 0}
            onClick={() => { const n = [...tracks]; const [x] = n.splice(i, 1); n.splice(i - 1, 0, x); onChange(n); }}><ChevronUp size={18} /></button>
          <button type="button" class="icon-btn" aria-label="Remove" onClick={() => onChange(tracks.filter((_, j) => j !== i))}><Trash2 size={18} /></button>
        </div>
      ))}
      {status ? (<><p>{status}</p><progress value={progress} max={1} class="progress" /></>)
        : room > 0 && (
          <>
            <button type="button" class="text-btn icon" onClick={upload}><Upload size={18} />Upload a WAV or MP3 file</button>
            <button type="button" class="text-btn icon" onClick={addLink}><LinkIcon size={18} />Add a link</button>
          </>
        )}
      <Footnote>
        Up to {Music.MAX_TRACKS} tracks, so venues can hear what you play. Upload a WAV or MP3 (up to {Music.MAX_FILE_BYTES / 1_048_576} MB
        each), or add a link to SoundCloud, Spotify, YouTube, Bandcamp or anywhere else.
      </Footnote>
    </>
  );
}

/** "I'm a": every role an artist does (Producer and DJ...), up to MAX_ROLES. The first one picked is the main one. */
export function RolePicker({ roles, onChange }: { roles: ArtistKind[]; onChange: (r: ArtistKind[]) => void }) {
  const nav = useNav();
  return <LabeledRow label="I'm a" value={roles.map(artistKindLabel).join(", ")} onClick={() => nav.push(() => <RoleScreen start={roles} onChange={onChange} />)} />;
}

function RoleScreen({ start, onChange }: { start: ArtistKind[]; onChange: (r: ArtistKind[]) => void }) {
  const [picked, setPicked] = useState(start);
  const row = (k: ArtistKind) => {
    const i = picked.indexOf(k);
    return (
      <button class="list-row" role="checkbox" aria-checked={i >= 0} onClick={() => {
        const next = i >= 0 ? (picked.length > 1 ? picked.filter((x) => x !== k) : picked) // keep at least one role
          : picked.length < MAX_ROLES ? [...picked, k] : picked;
        setPicked(next);
        onChange(next);
      }}>
        <span class="grow">{artistKindLabel(k)}</span>
        {i === 0 && picked.length > 1 && <small class="muted">Main</small>}
        {i >= 0 && <Check size={18} class="accent" />}
      </button>
    );
  };
  const kinds = ARTIST_KINDS.map((k) => k[0]);
  return (
    <Screen title="What you do">
      <SectionTitle>Performers</SectionTitle>
      <div class="list">{kinds.filter(isPerformer).map(row)}</div>
      <Footnote>Pick everything you do, up to {MAX_ROLES}. The first one you picked shows first on your profile.</Footnote>
      <SectionTitle>Crew and staff</SectionTitle>
      <div class="list">{kinds.filter((k) => !isPerformer(k) && k !== "other").map(row)}</div>
      <div class="list">{row("other")}</div>
    </Screen>
  );
}
