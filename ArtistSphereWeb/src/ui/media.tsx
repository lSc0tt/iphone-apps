// Photos and videos, places, tagged people and QR codes. The web version of ui/Media.kt.

import { useEffect, useRef, useState } from "preact/hooks";
import QRCodeLib from "qrcode";
import {
  Building2, CalendarCheck, ChevronLeft, ChevronRight, CircleCheck, CirclePlus, Images, ImagePlus, Map as MapIcon, MapPin, Megaphone,
  Play, Search, SquareUser, Trash2, ChevronUp, X,
} from "lucide-preact";
import { type ArtistProfile, type LabelProfile, type PortfolioItem, type Role, type VenueProfile, Portfolio, previewURL, roleLabel } from "../logic/market";
import { type Post, type PostPlace, type PostTag, POST_MAX_TAGS, Tagging, isDated, mapsURL, mediaItems, placeLabel, postKindLabel } from "../logic/social";
import { friendly, quietly } from "../data/backend";
import { Market } from "../data/market";
import { type City, type Place, Places, searchCities } from "../data/places";
import { Session } from "../data/session";
import { Uploads, isVideoFile } from "../data/uploads";
import {
  Avatar, Empty, Footnote, LabeledRow, Loading, Progress, Screen, SectionTitle, Spinner, fmt, notice, pickFiles, useNav,
} from "./kit";
import { ProfileScreen } from "./profiles";

// MARK: Photos and videos

const Duration = ({ seconds }: { seconds: number }) => <span class="duration"><Play size={10} fill="currentColor" />{Portfolio.durationLabel(seconds)}</span>;

/** A square thumbnail; videos get a play badge with their length. */
export function WorkThumb({ item, size = 120 }: { item: PortfolioItem; size?: number }) {
  return (
    <span class="thumb" style={{ width: `${size}px`, height: `${size}px` }}>
      <img src={previewURL(item)} alt={item.caption || (item.kind === "video" ? "Video" : "Photo")} loading="lazy" />
      {item.kind === "video" && <Duration seconds={item.seconds} />}
    </span>
  );
}

/** The row of thumbnails on a profile. Clicking one opens the full-screen viewer. */
export function PortfolioStrip({ items }: { items: PortfolioItem[] }) {
  const [opened, setOpened] = useState<number | null>(null);
  return (
    <>
      <div class="strip">
        {items.map((it, i) => <button class="plain" onClick={() => setOpened(i)}><WorkThumb item={it} /></button>)}
      </div>
      {opened != null && <MediaViewer items={items} start={opened} onClose={() => setOpened(null)} />}
    </>
  );
}

/** Photos and videos full screen, with their captions. Arrow keys or swipes move between them. */
export function MediaViewer({ items, start, onClose }: { items: PortfolioItem[]; start: number; onClose: () => void }) {
  const [i, setI] = useState(start);
  const touch = useRef<number | null>(null);
  const go = (d: number) => setI((x) => Math.min(items.length - 1, Math.max(0, x + d)));
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
      if (e.key === "ArrowRight") go(1);
      if (e.key === "ArrowLeft") go(-1);
    };
    document.addEventListener("keydown", key);
    return () => document.removeEventListener("keydown", key);
  }, []);
  const item = items[i];
  return (
    <div class="viewer" role="dialog" aria-modal="true" aria-label="Photos and videos"
      onTouchStart={(e) => (touch.current = e.touches[0].clientX)}
      onTouchEnd={(e) => {
        if (touch.current == null) return;
        const dx = e.changedTouches[0].clientX - touch.current;
        if (Math.abs(dx) > 50) go(dx < 0 ? 1 : -1);
        touch.current = null;
      }}>
      <div class="viewer-top">
        <button class="text-btn light" onClick={onClose}>Done</button>
        {items.length > 1 && <span>{i + 1} of {items.length}</span>}
      </div>
      <div class="viewer-body">
        {i > 0 && <button class="viewer-nav left" aria-label="Previous" onClick={() => go(-1)}><ChevronLeft size={32} /></button>}
        {item.kind === "video"
          ? <video key={item.id} src={item.url} poster={item.thumbURL || undefined} controls autoPlay playsInline />
          : <img key={item.id} src={item.url} alt={item.caption || "Photo"} />}
        {i < items.length - 1 && <button class="viewer-nav right" aria-label="Next" onClick={() => go(1)}><ChevronRight size={32} /></button>}
      </div>
      {item.caption && <p class="viewer-caption">{item.caption}</p>}
    </div>
  );
}

/** One photo or video, or several to swipe through. Clicking opens them full screen. */
export function PostMediaView({ items }: { items: PortfolioItem[] }) {
  const [viewing, setViewing] = useState<number | null>(null);
  const [page, setPage] = useState(0);
  const scroller = useRef<HTMLDivElement>(null);
  const to = (n: number) => scroller.current?.scrollTo({ left: n * scroller.current.clientWidth, behavior: "smooth" });
  return (
    <div class="post-media">
      <div class="post-media-track" ref={scroller}
        onScroll={(e) => setPage(Math.round(e.currentTarget.scrollLeft / Math.max(1, e.currentTarget.clientWidth)))}>
        {items.map((it, i) => (
          <button class="post-media-item" onClick={() => setViewing(i)} aria-label={it.kind === "video" ? "Play video" : "Open photo"}>
            <img src={previewURL(it)} alt="" loading="lazy" />
            {it.kind === "video" && <span class="play"><Play size={30} fill="currentColor" /></span>}
            {it.kind === "video" && it.seconds > 0 && <Duration seconds={it.seconds} />}
          </button>
        ))}
      </div>
      {items.length > 1 && (
        <>
          <span class="post-media-count">{page + 1}/{items.length}</span>
          {page > 0 && <button class="post-media-nav left" aria-label="Previous" onClick={() => to(page - 1)}><ChevronLeft size={22} /></button>}
          {page < items.length - 1 && <button class="post-media-nav right" aria-label="Next" onClick={() => to(page + 1)}><ChevronRight size={22} /></button>}
        </>
      )}
      {viewing != null && <MediaViewer items={items} start={viewing} onClose={() => setViewing(null)} />}
    </div>
  );
}

/** One square in a profile's grid: the first photo or video still, or the text or gig. */
export function PostTile({ post, onClick }: { post: Post; onClick: () => void }) {
  const media = mediaItems(post);
  return (
    <button class="tile" onClick={onClick}>
      {media.length > 0 ? <img src={previewURL(media[0])} alt="" loading="lazy" />
        : isDated(post) ? (
          <span class="tile-gig">
            {post.kind === "opening" ? <Megaphone size={22} /> : <CalendarCheck size={22} />}
            <b>{postKindLabel[post.kind].toUpperCase()}</b>
            {post.gigDate && <strong>{fmt.monthDay(post.gigDate)}</strong>}
          </span>
        ) : <span class="tile-text">{post.text || post.link}</span>}
      {media.length > 1 ? <Images size={16} class="tile-badge" /> : media[0]?.kind === "video" ? <Play size={16} class="tile-badge" fill="currentColor" /> : null}
      {post.place && <span class="tile-place">📍 {post.place.name}</span>}
    </button>
  );
}

/**
 * The "Your work" section of a profile editor. Files upload as soon as they're picked; `onUploaded`
 * reports each one so the editor can delete them again if it's cancelled.
 */
export function PortfolioEditor({ items, onChange, uid, role, onBusy, onUploaded, canAdd = true }: {
  items: PortfolioItem[]; onChange: (i: PortfolioItem[]) => void; uid: string; role: Role; onBusy: (b: boolean) => void;
  onUploaded: (i: PortfolioItem) => void;
  /** False for artists: their photos and videos go in posts now, and "Your music" holds tracks. */
  canAdd?: boolean;
}) {
  const [status, setStatus] = useState<string | null>(null);
  const [progress, setProgress] = useState<number | null>(null);
  const current = useRef(items);
  current.current = items;
  const room = Portfolio.MAX_ITEMS - items.length;

  async function add() {
    const files = await pickFiles("image/*,video/*", true);
    if (!files.length) return;
    onBusy(true);
    const problems: string[] = [];
    const take = files.slice(0, Math.max(0, Portfolio.MAX_ITEMS - current.current.length));
    for (let n = 0; n < take.length; n++) {
      const f = take[n];
      const video = isVideoFile(f);
      setProgress(null);
      setStatus(video
        ? (take.length > 1 ? `Shrinking and uploading video ${n + 1} of ${take.length}…` : "Shrinking and uploading your video…")
        : (take.length > 1 ? `Adding ${n + 1} of ${take.length}…` : "Adding your photo…"));
      try {
        const item = video ? await Uploads.video(f, uid, Portfolio.FOLDER, setProgress) : await Uploads.photo(f, uid);
        current.current = [...current.current, item];
        onChange(current.current);
        onUploaded(item);
      } catch (e) {
        problems.push(friendly(e));
      }
    }
    setStatus(null);
    setProgress(null);
    onBusy(false);
    if (problems.length) await notice(problems.join("\n\n"), "Couldn't add everything");
  }

  const update = (i: number, it: PortfolioItem | null) => {
    const next = [...items];
    if (it) next[i] = it;
    else next.splice(i, 1);
    onChange(next);
  };

  return (
    <>
      <SectionTitle>{!canAdd ? "Photos and videos" : role === "artist" ? "Your work" : role === "label" ? "Releases and nights" : "Photos and videos"}</SectionTitle>
      {items.map((it, i) => (
        <div class="work-row">
          <WorkThumb item={it} size={60} />
          <input class="plain-input" value={it.caption} maxLength={Portfolio.CAPTION_LENGTH}
            placeholder={it.kind === "video" ? "What's this clip? (optional)" : "Caption (optional)"}
            onInput={(e) => update(i, { ...it, caption: e.currentTarget.value })} />
          <button type="button" class="icon-btn" aria-label="Move up" disabled={i === 0}
            onClick={() => { const n = [...items]; const [x] = n.splice(i, 1); n.splice(i - 1, 0, x); onChange(n); }}><ChevronUp size={18} /></button>
          <button type="button" class="icon-btn" aria-label="Remove" onClick={() => update(i, null)}><Trash2 size={18} /></button>
        </div>
      ))}
      {status ? (<><p>{status}</p><Progress value={progress} /></>)
        : canAdd && room > 0 && <button type="button" class="text-btn icon" onClick={add}><ImagePlus size={18} />{items.length ? "Add more" : "Add photos or videos"}</button>}
      {!canAdd ? <Footnote>Photos and videos now go in your posts. Remove these, or keep them here.</Footnote> : <Footnote>
        Up to {Portfolio.MAX_ITEMS} photos and videos {role === "artist" ? "of you performing" : role === "label" ? "of releases, artwork, your artists and label nights" : "of the room, stage, sound and a busy night"}.
        Videos can be up to {Portfolio.MAX_VIDEO_SECONDS} seconds and are shrunk to 720p.
      </Footnote>}
    </>
  );
}

// MARK: Location

/** The location line under the poster's name. Clicking opens Google Maps. */
export const PlaceLine = ({ place }: { place: PostPlace }) => (
  <a class="place-line" href={mapsURL(place)} target="_blank" rel="noopener noreferrer"><MapPin size={13} />{placeLabel(place)}</a>
);

/** The place on a post's or venue's page: click for directions in Google Maps. */
export const PlaceCard = ({ place }: { place: PostPlace }) => (
  <a class="place-card" href={mapsURL(place)} target="_blank" rel="noopener noreferrer">
    <MapIcon size={30} />
    <span class="grow"><b>{place.name}</b>{place.address && <small>{place.address}</small>}</span>
    <span class="accent small">Open in Maps</span>
  </a>
);

/** A search field with Google Maps suggestions; calls `picked` with the chosen place. */
export function PlacePicker({ prompt, picked }: { prompt: string; picked: (p: Place) => void }) {
  const nav = useNav();
  const [q, setQ] = useState("");
  const [results, setResults] = useState<Place[]>([]);
  const [searching, setSearching] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // Waits until typing pauses, so each search is one request (they cost money past Google's free allowance).
  useEffect(() => {
    if (q.trim().length < 2) { setResults([]); return; }
    let live = true;
    const t = setTimeout(async () => {
      setSearching(true);
      try {
        const r = await Places.search(q);
        if (live) { setResults(r); setError(null); }
      } catch (e) {
        if (live) setError(friendly(e));
      }
      if (live) setSearching(false);
    }, 450);
    return () => { live = false; clearTimeout(t); };
  }, [q]);
  return (
    <Screen title={prompt} left={<button class="text-btn" onClick={() => nav.pop()}>Cancel</button>}>
      <div class="pad">
        <label class="search">
          <Search size={18} />
          <input autoFocus value={q} placeholder="Type a venue name or an address" onInput={(e) => setQ(e.currentTarget.value)} />
          {searching && <Spinner small />}
        </label>
        {error && <Footnote tone="error">{error}</Footnote>}
      </div>
      {!q && <Empty title="Search Google Maps" icon={<Search size={40} />} detail="Type a venue name or an address." />}
      <div class="list">
        {results.map((p) => (
          <button class="list-row" onClick={() => { picked(p); nav.pop(); }}>
            <MapPin size={18} class="muted" />
            <span class="grow"><span>{p.name}</span>{p.address && <small class="muted block">{p.address}</small>}</span>
          </button>
        ))}
      </div>
    </Screen>
  );
}

/** Search for a town or city; calls `picked` with just its name. Addresses are never asked for. */
export function CityPicker({ picked }: { picked: (city: string) => void }) {
  const nav = useNav();
  const [q, setQ] = useState("");
  const [results, setResults] = useState<City[]>([]);
  const [searching, setSearching] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // Waits until typing pauses, so each search is one request (they cost money past Google's free allowance).
  useEffect(() => {
    if (q.trim().length < 2) { setResults([]); return; }
    let live = true;
    const t = setTimeout(async () => {
      setSearching(true);
      try {
        const r = await searchCities(q);
        if (live) { setResults(r); setError(null); }
      } catch (e) {
        if (live) setError(friendly(e));
      }
      if (live) setSearching(false);
    }, 450);
    return () => { live = false; clearTimeout(t); };
  }, [q]);
  return (
    <Screen title="Your city" left={<button class="text-btn" onClick={() => nav.pop()}>Cancel</button>}>
      <div class="pad">
        <label class="search">
          <Search size={18} />
          <input autoFocus value={q} maxLength={100} placeholder="City, e.g. Nashville" onInput={(e) => setQ(e.currentTarget.value)} />
          {searching && <Spinner small />}
        </label>
        {error && <Footnote tone="error">{error}</Footnote>}
      </div>
      {!q && <Empty title="Find your city" icon={<Building2 size={40} />} detail="Just the town or city: your address is never asked for or shared." />}
      <div class="list">
        {results.map((c) => (
          <button class="list-row" onClick={() => { picked(c.name); nav.pop(); }}>
            <MapPin size={18} class="muted" />
            <span class="grow"><span>{c.name}</span>{c.region && <small class="muted block">{c.region}</small>}</span>
          </button>
        ))}
      </div>
    </Screen>
  );
}

/** A row showing a city; clicking it opens the city search. */
export function CityRow({ label, city, picked }: { label: string; city: string; picked: (city: string) => void }) {
  const nav = useNav();
  return <LabeledRow label={label} value={city || "Choose"} onClick={() => nav.push(() => <CityPicker picked={picked} />)} />;
}

export const placeFrom =(p: Place): PostPlace => ({ name: p.name, address: p.address, city: p.city, latitude: p.latitude, longitude: p.longitude });

// MARK: Tagged people

/** "With DJ Lo, Flash": each name opens that profile. */
export function TagLine({ tags }: { tags: PostTag[] }) {
  const nav = useNav();
  return (
    <div class="tagline">
      <SquareUser size={16} class="muted" />
      {tags.map((t) => (
        <button class="tag-chip" onClick={() => nav.push(() => <ProfileScreen uid={t.uid} role={t.role} />)}>
          <Avatar url={t.photoURL} name={t.name} size={18} />{t.name}
        </button>
      ))}
    </div>
  );
}

/** Search artists, venues and labels and pick who's in the post (up to POST_MAX_TAGS). */
export function TagPicker({ start, onChange, onVenue }: { start: PostTag[]; onChange: (t: PostTag[]) => void; onVenue: (v: VenueProfile) => void }) {
  const [tags, setTags] = useState(start);
  const [text, setText] = useState("");
  const [artists, setArtists] = useState<ArtistProfile[]>([]);
  const [venues, setVenues] = useState<VenueProfile[]>([]);
  const [labels, setLabels] = useState<LabelProfile[]>([]);
  const [loading, setLoading] = useState(true);
  useEffect(() => {
    void (async () => {
      try {
        const [a, v] = await Promise.all([Market.artists(null), Market.venues()]);
        setArtists(a);
        setVenues(v);
        setLabels((await quietly(() => Market.labels())) ?? []);
      } catch { /* shown as empty */ }
      setLoading(false);
    })();
  }, []);
  const toggle = (t: PostTag, on: boolean) => {
    const next = Tagging.toggle(t, tags);
    if (!next) { void notice(`A post can tag up to ${POST_MAX_TAGS} people.`, "That's the most"); return; }
    setTags(next);
    onChange(next);
    if (!on && t.role === "venue") { const v = venues.find((x) => x.id === t.uid); if (v) onVenue(v); }
  };
  const found = Tagging.candidates(artists, venues, text, Session.me, Session.blocked, 50, labels).filter((t) => !tags.some((x) => x.uid === t.uid));
  return (
    <Screen title={tags.length ? `Tagged ${tags.length}` : "Tag people"}>
      <div class="pad">
        <label class="search"><Search size={18} /><input autoFocus value={text} placeholder="Search artists, venues and labels" onInput={(e) => setText(e.currentTarget.value)} /></label>
      </div>
      {tags.length > 0 && <div class="pad-x"><SectionTitle>In this post</SectionTitle></div>}
      <div class="list">
        {tags.map((t) => <PersonRow photo={t.photoURL} name={t.name} detail={roleLabel(t.role)} trailing={<CircleCheck class="accent" size={20} />} onClick={() => toggle(t, true)} />)}
      </div>
      <div class="pad-x"><SectionTitle>{text ? "Results" : "Artists, venues and labels"}</SectionTitle></div>
      {loading ? <Loading /> : found.length === 0 && tags.length === 0 &&
        <Empty title={text ? `No one called "${text}"` : "Nobody to tag yet"} icon={<SquareUser size={40} />} detail="Only artists, venues and labels on Artist Sphere can be tagged." />}
      <div class="list">
        {found.map((t) => <PersonRow photo={t.photoURL} name={t.name} detail={roleLabel(t.role)} trailing={<CirclePlus size={20} class="muted" />} onClick={() => toggle(t, false)} />)}
      </div>
      <div class="pad"><Footnote>They're told they were tagged, and the post shows on their profile under Tagged. They can remove themselves.</Footnote></div>
    </Screen>
  );
}

export function PersonRow({ photo, name, detail, trailing, onClick }: { photo: string; name: string; detail: string; trailing?: preact.ComponentChildren; onClick: () => void }) {
  return (
    <button class="list-row" onClick={onClick}>
      <Avatar url={photo} name={name} size={40} />
      <span class="grow"><b>{name}</b><small class="muted block">{detail}</small></span>
      {trailing}
    </button>
  );
}

// MARK: QR codes

/** A QR code drawn here (no network), crisp at any size. */
export function QRCode({ text, size = 220 }: { text: string; size?: number }) {
  const [svg, setSvg] = useState("");
  useEffect(() => {
    QRCodeLib.toString(text, { type: "svg", errorCorrectionLevel: "M", margin: 2, color: { dark: "#000000", light: "#ffffff" } })
      .then(setSvg).catch(() => setSvg(""));
  }, [text]);
  return <span class="qr" style={{ width: `${size}px`, height: `${size}px` }} role="img" aria-label="Ticket QR code" dangerouslySetInnerHTML={{ __html: svg }} />;
}

export const RemoveX = ({ label, onClick }: { label: string; onClick: () => void }) =>
  <button type="button" class="remove-x" aria-label={label} onClick={onClick}><X size={14} /></button>;
