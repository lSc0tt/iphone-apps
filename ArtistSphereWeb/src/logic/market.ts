import { GENRE_FAMILIES as GENRE_FAMILIES_LIST } from "./genres";
// The artist/venue marketplace: profiles, booking requests and the rules for them. A port of
// GigBook/Logic/Market.swift (iPhone) and logic/Market.kt (Android): change all three together.
// Plain TypeScript, so the tests run it without a browser; the Firebase code is in data/.
//
// Firestore layout (firebase/firestore.rules enforces the same rules as BookingRules):
//   users/{uid}            { role, blocked[], createdAt }          private to the owner
//   artists/{uid}          ArtistProfile                            public once published
//   venues/{uid}           VenueProfile                             public once published
//   bookings/{id}          Booking                                  the venue and the artist only
//   bookings/{id}/messages Message
//   reports/{id}           Report                                   write-only; reviewed in the console

/** Each account is one or the other, chosen at sign-up and never changed. */
/**
 * Each account is one of these, chosen at sign-up and never changed. Artists, venues and record labels
 * have public profiles and do business together (venues and labels book artists); fans browse them and
 * buy tickets (no public profile, so they don't post, comment or follow).
 */
export type Role = "artist" | "venue" | "label" | "fan";
export const roleLabel = (r: Role) => ({ artist: "Artist", venue: "Venue", label: "Label", fan: "Fan" })[r];
export const roleOf = (s: unknown): Role | null =>
  (s === "artist" || s === "venue" || s === "label" || s === "fan" ? s : null);
/** Has a public profile (artists/, venues/ or labels/{uid}) and can post, comment, follow and message. */
export const hasProfile = (r: Role | null | undefined) => r === "artist" || r === "venue" || r === "label";
/** Venues and labels book artists (and pay them); artists are the ones booked. */
export const books = (r: Role | null | undefined) => r === "venue" || r === "label";
/** Where the public profile lives, for artists, venues and labels. */
export const profileCollection = (r: Role) =>
  (r === "artist" ? "artists" : r === "venue" ? "venues" : r === "label" ? "labels" : null);

/** Every genre, grouped (the list itself is genres.ts, made by tools/genres.py). */
export { GENRE_FAMILIES } from "./genres";
export const GENRES: string[] = GENRE_FAMILIES_LIST.flatMap((f) => f.genres);
/** What a genre filter should match: a group's broad genre finds every genre in the group. */
export const genresMatching = (g: string): string[] => GENRE_FAMILIES_LIST.find((f) => f.genres[0] === g)?.genres ?? [g];

// What an artist account does: performers, then the crew and staff venues pay for a night.
// Keep in step with the iPhone Market.swift, the Android Market.kt and firebase/firestore.rules.
export const ARTIST_KINDS = [
  ["dj", "DJ"], ["band", "Band"], ["solo", "Solo artist"], ["duo", "Duo"], ["mc", "MC"],
  ["producer", "Producer"], ["dancer", "Dancer"], ["comedian", "Comedian"], ["variety", "Variety act (magic, fire, aerial)"],
  ["photographer", "Photographer"], ["videographer", "Videographer / camera"], ["audio", "Audio engineer"],
  ["lighting", "Lighting technician"], ["visuals", "Visuals / VJ"], ["stagehand", "Stage crew / builder"],
  ["bartender", "Bartender"], ["server", "Server / bottle service"], ["hostess", "Host / hostess"],
  ["security", "Security"], ["promoter", "Promoter"], ["other", "Other"],
] as const;
export type ArtistKind = (typeof ARTIST_KINDS)[number][0];
const PERFORMERS: readonly string[] = ["dj", "band", "solo", "duo", "mc", "producer", "dancer", "comedian", "variety"];
/** Performers pick genres; crew and staff don't have to. */
export const isPerformer = (k: ArtistKind) => PERFORMERS.includes(k);
export const artistKindLabel = (k: ArtistKind) => ARTIST_KINDS.find((x) => x[0] === k)?.[1] ?? "Other";
/** Unknown values (a kind added later) read as Other. */
export const artistKindOf = (s: unknown): ArtistKind =>
  ARTIST_KINDS.find((x) => x[0] === s)?.[0] ?? (s == null ? "dj" : "other");

export const VENUE_KINDS = [
  ["bar", "Bar"], ["club", "Club"], ["restaurant", "Restaurant"], ["brewery", "Brewery / winery"],
  ["theater", "Theater / concert hall"], ["eventSpace", "Event space"], ["hotel", "Hotel"],
  ["privateEvents", "Private events"], ["other", "Other"],
] as const;
export type VenueKind = (typeof VENUE_KINDS)[number][0];
export const venueKindLabel = (k: VenueKind) => VENUE_KINDS.find((x) => x[0] === k)?.[1] ?? "Bar";
export const venueKindOf = (s: unknown): VenueKind => (VENUE_KINDS.find((x) => x[0] === s)?.[0] ?? "bar");

/** What kind of record label. Keep in step with the iPhone Market.swift, the Android Market.kt and firestore.rules. */
export const LABEL_KINDS = [
  ["independent", "Independent label"], ["imprint", "Imprint"], ["major", "Major label"],
  ["collective", "Collective / crew"], ["other", "Other"],
] as const;
export type LabelKind = (typeof LABEL_KINDS)[number][0];
export const labelKindLabel = (k: LabelKind) => LABEL_KINDS.find((x) => x[0] === k)?.[1] ?? "Other";
export const labelKindOf = (s: unknown): LabelKind => (LABEL_KINDS.find((x) => x[0] === s)?.[0] ?? "other");

/** A random ID like the apps make: uppercase UUID for services, hex for files and tiers. */
export const uuid = () => crypto.randomUUID().toUpperCase();
export const hexId = () => crypto.randomUUID().replace(/-/g, "").toLowerCase();

/** Something an artist offers, with a starting price: "DJ set, 2 h, $300". */
export interface Service {
  id: string;
  name: string;
  minutes: number;
  /** Starting price; 0 means "ask". */
  price: number;
  details: string;
}
export const newService = (): Service => ({ id: uuid(), name: "", minutes: 60, price: 0, details: "" });

/** A photo or short video, on a profile or a post. Files are in Cloud Storage (Portfolio.path). */
export interface PortfolioItem {
  id: string;
  kind: "photo" | "video";
  url: string;
  /** A still from the video, for the thumbnail. Empty for photos. */
  thumbURL: string;
  caption: string;
  seconds: number;
}
export const previewURL = (i: PortfolioItem) => (i.kind === "video" && i.thumbURL ? i.thumbURL : i.url);

export const Portfolio = {
  MAX_ITEMS: 12,
  MAX_VIDEO_SECONDS: 60,
  /** After shrinking to 720p a minute is usually 20-40 MB. storage.rules allows up to 50 MB. */
  MAX_VIDEO_BYTES: 50 * 1024 * 1024,
  CAPTION_LENGTH: 140,
  FOLDER: "portfolio",

  newItem(kind: "photo" | "video", seconds = 0): PortfolioItem {
    return { id: hexId(), kind, url: "", thumbURL: "", caption: "", seconds };
  },
  path: (uid: string, item: PortfolioItem, folder = "portfolio") =>
    `${folder}/${uid}/${item.id}.${item.kind === "video" ? "mp4" : "jpg"}`,
  thumbPath: (uid: string, item: PortfolioItem, folder = "portfolio") => `${folder}/${uid}/${item.id}_thumb.jpg`,

  /** Items in `old` that aren't in `kept`: their files can be deleted once the profile is saved. */
  removed(old: PortfolioItem[], kept: PortfolioItem[]): PortfolioItem[] {
    const ids = new Set(kept.map((k) => k.id));
    const seen = new Set<string>();
    return old.filter((o) => !ids.has(o.id) && !seen.has(o.id) && seen.add(o.id));
  },

  /** Clipped to what the database rules allow; null (not saved at all) when empty. */
  prepared(work: PortfolioItem[], limit = 12, captions = true): PortfolioItem[] | null {
    const items = work.filter((w) => w.url).slice(0, limit).map((w) => ({
      ...w,
      caption: captions ? clipped(w.caption, 140) : "",
      seconds: w.kind === "video" ? Math.min(Math.max(w.seconds, 0), 60) : 0,
      thumbURL: w.kind === "photo" ? "" : w.thumbURL,
    }));
    return items.length ? items : null;
  },

  /** Why a video can't be added, or null if it's fine. */
  videoProblem(seconds: number): string | null {
    if (!Number.isFinite(seconds) || seconds <= 0) return "That video couldn't be read.";
    if (seconds > 60.5) {
      return `Videos can be up to 60 seconds, and that one is ${Portfolio.durationLabel(Math.round(seconds))}. Trim it and add it again.`;
    }
    return null;
  },

  /** 0:42, 1:00 */
  durationLabel(seconds: number): string {
    const s = Math.max(0, Math.floor(seconds));
    return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
  },
};

/**
 * A track on an artist's profile ("Your music"): an MP3 or WAV they uploaded, or a link to it somewhere
 * else (SoundCloud, Spotify, YouTube, Bandcamp...). Uploaded files are at portfolio/{uid}/{id}.mp3 or .wav
 * (Music.path). Track in Market.swift.
 */
export interface Track {
  id: string;
  kind: "file" | "link";
  /** The uploaded file's download URL, or the link. */
  url: string;
  title: string;
  /** Length of an uploaded file; 0 for links. */
  seconds: number;
}

const KNOWN_SITES: [string, string][] = [
  ["soundcloud", "SoundCloud"], ["spotify", "Spotify"], ["youtube", "YouTube"], ["youtu.be", "YouTube"],
  ["bandcamp", "Bandcamp"], ["music.apple", "Apple Music"], ["mixcloud", "Mixcloud"], ["tidal", "Tidal"],
  ["audiomack", "Audiomack"], ["beatport", "Beatport"], ["drive.google", "Google Drive"], ["dropbox", "Dropbox"],
];

const hostOf = (link: string) => { try { return new URL(link).host.toLowerCase(); } catch { return ""; } };

export const Music = {
  MAX_TRACKS: 10,
  TITLE_LENGTH: 100,
  /** A WAV at CD quality is about 10 MB a minute, so this fits a 9-10 minute WAV. storage.rules matches. */
  MAX_FILE_BYTES: 100 * 1024 * 1024,
  MAX_SECONDS: 2 * 60 * 60,
  FILE_TYPES: ["mp3", "wav"],

  path: (uid: string, t: Track, ext: string) => `${Portfolio.FOLDER}/${uid}/${t.id}.${ext}`,

  /** "mp3" or "wav" from a file name or download URL (which has the path encoded before the "?"). */
  fileExtension(url: string): string | null {
    const name = url.split("?")[0];
    const dot = name.lastIndexOf(".");
    if (dot < 0) return null;
    const ext = name.slice(dot + 1).toLowerCase();
    return Music.FILE_TYPES.includes(ext) ? ext : null;
  },

  /** A pasted link, cleaned up: "soundcloud.com/x" becomes "https://soundcloud.com/x". Null if it isn't a web link. */
  normalizedLink(text: string): string | null {
    let s = text.trim();
    if (!s || s.includes(" ")) return null;
    if (s.toLowerCase().startsWith("http://")) s = "https://" + s.slice(7);
    if (!s.toLowerCase().startsWith("https://")) s = "https://" + s;
    if (s.length > 300) return null;
    return hostOf(s).includes(".") ? s : null;
  },

  /** The site a link goes to, for its label and icon. */
  site(link: string): string {
    const host = hostOf(link);
    const hit = KNOWN_SITES.find(([k]) => host.includes(k));
    if (hit) return hit[1];
    return host.startsWith("www.") ? host.slice(4) : host || "Link";
  },

  /** A title from a file name: "my_track-final.wav" becomes "my track-final". */
  titleFromFileName(name: string): string {
    const dot = name.lastIndexOf(".");
    return clipped((dot > 0 ? name.slice(0, dot) : name).replace(/_/g, " "), Music.TITLE_LENGTH);
  },

  /** "MP3" or "WAV" for files, or the site a link goes to. */
  sourceLabel: (t: Track) => (t.kind === "file" ? Music.fileExtension(t.url)?.toUpperCase() ?? "Audio" : Music.site(t.url)),
  /** "MP3 · 3:42" or "SoundCloud". */
  detail: (t: Track) => (t.kind === "file" && t.seconds > 0 ? `${Music.sourceLabel(t)} · ${Portfolio.durationLabel(t.seconds)}` : Music.sourceLabel(t)),
  shownTitle: (t: Track) => t.title || (t.kind === "link" ? `Listen on ${Music.sourceLabel(t)}` : "Untitled track"),

  /** Clipped to the sizes the database rules allow; null (not saved at all) when empty. */
  prepared(tracks: Track[]): Track[] | null {
    const items = tracks.filter((t) => t.url).slice(0, Music.MAX_TRACKS).map((t) => ({
      ...t, title: clipped(t.title, Music.TITLE_LENGTH),
      seconds: t.kind === "file" ? clamp(Math.round(t.seconds), 0, Music.MAX_SECONDS) : 0,
    }));
    return items.length ? items : null;
  },

  /** Uploaded tracks in `old` that aren't in `kept`: their files can be deleted once the profile is saved. */
  removed(old: Track[], kept: Track[]): Track[] {
    const ids = new Set(kept.map((k) => k.id));
    const seen = new Set<string>();
    return old.filter((o) => o.kind === "file" && !ids.has(o.id) && !seen.has(o.id) && seen.add(o.id));
  },
};

export const MAX_ROLES = 6;

/** Every role, main one first (`kind` is always the first; older apps only read `kind`). */
export const rolesOf = (a: ArtistProfile): ArtistKind[] => (a.kinds?.length ? a.kinds : [a.kind]);
/** A copy with these roles; `kind` becomes the first. */
export function withRoles(a: ArtistProfile, list: ArtistKind[]): ArtistProfile {
  const clean = [...new Set(list)];
  return { ...a, kinds: clean.length ? clean : null, kind: clean[0] ?? a.kind };
}
/** "Producer, DJ" */
export const rolesLabel = (a: ArtistProfile) => rolesOf(a).map(artistKindLabel).join(", ");
/** Any performing role: performers pick genres and get an artist name. */
export const isPerformerArtist = (a: ArtistProfile) => rolesOf(a).some(isPerformer);

export interface ArtistProfile {
  id: string;
  name: string;
  /** Their main role: the first of `kinds`. Use rolesOf(). */
  kind: ArtistKind;
  /** Every role they do ("Producer" and "DJ"), main one first; null for profiles saved with one role. */
  kinds?: ArtistKind[] | null;
  /** Their music: uploaded MP3s and WAVs and links; null for older profiles. */
  tracks?: Track[] | null;
  bio: string;
  city: string;
  genres: string[];
  services: Service[];
  photoURL: string;
  portfolio: PortfolioItem[] | null;
  instagram: string;
  soundcloud: string;
  spotify: string;
  youtube: string;
  website: string;
  minPrice: number;
  published: boolean;
  updatedAt: Date;
}

export const newArtist = (): ArtistProfile => ({
  id: "", name: "", kind: "dj", bio: "", city: "", genres: [], services: [], photoURL: "", portfolio: null,
  instagram: "", soundcloud: "", spotify: "", youtube: "", website: "", minPrice: 0, published: true, updatedAt: new Date(),
});

export function artistProblems(a: ArtistProfile): string[] {
  const out: string[] = [];
  const performer = isPerformerArtist(a);
  if (!a.name.trim()) out.push(performer ? "Add your artist or band name." : "Add your name or business name.");
  if (!a.city.trim()) out.push("Add the city you're based in.");
  if (performer && a.genres.length === 0) out.push("Pick at least one genre.");
  if (a.services.length === 0)
    out.push(performer ? 'Add at least one service, like "DJ set, 2 hours".' : 'Add at least one service, like "Event photos, 3 hours".');
  if (a.services.some((s) => !s.name.trim())) out.push("Every service needs a name.");
  if (a.services.some((s) => s.price < 0)) out.push("Prices can't be negative.");
  return out;
}

/** Trimmed and clipped to the sizes the database rules allow, with `minPrice` filled in. */
export function preparedArtist(a: ArtistProfile, uid: string): ArtistProfile {
  const s = a.services.slice(0, 20).map((x) => ({
    ...x, name: clipped(x.name, 80), details: clipped(x.details, 500), minutes: clamp(x.minutes, 0, 24 * 60),
  }));
  const prices = s.map((x) => x.price).filter((p) => p > 0);
  return {
    ...withRoles(a, rolesOf(a).slice(0, MAX_ROLES)), tracks: Music.prepared(a.tracks ?? []), id: uid, name: clipped(a.name, 80), bio: clipped(a.bio, 2000), city: clipped(a.city, 80), genres: a.genres.slice(0, 8),
    services: s, instagram: clipped(a.instagram, 300), soundcloud: clipped(a.soundcloud, 300), spotify: clipped(a.spotify, 300),
    youtube: clipped(a.youtube, 300), website: clipped(a.website, 300), photoURL: clipped(a.photoURL, 300),
    minPrice: prices.length ? Math.min(...prices) : 0, portfolio: Portfolio.prepared(a.portfolio ?? []),
  };
}

export interface VenueProfile {
  id: string;
  name: string;
  kind: VenueKind;
  about: string;
  address: string;
  city: string;
  latitude: number | null;
  longitude: number | null;
  capacity: number;
  genres: string[];
  stage: string;
  soundSystem: string;
  backline: string;
  hours: string;
  /** What the venue usually pays, in their own words ("$200-400 + bar tab"). */
  typicalPay: string;
  photoURL: string;
  portfolio: PortfolioItem[] | null;
  contactName: string;
  phone: string;
  email: string;
  website: string;
  instagram: string;
  published: boolean;
  updatedAt: Date;
  /** A page we made from public listings before the venue joined. Nobody can sign in to it until the
   * venue claims it at artistsphere.app/claim (functions/claim.js clears this); requests and messages
   * to it are off until then. Read only: venueMap never writes it. */
  unclaimed?: boolean;
  /** An unclaimed page's Google place, found once by the placeDetails function and kept on the page
   * (with Google's spot for its pin). Read only. */
  googlePlaceId?: string | null;
}

export const newVenue = (): VenueProfile => ({
  id: "", name: "", kind: "bar", about: "", address: "", city: "", latitude: null, longitude: null, capacity: 0, genres: [],
  stage: "", soundSystem: "", backline: "", hours: "", typicalPay: "", photoURL: "", portfolio: null, contactName: "",
  phone: "", email: "", website: "", instagram: "", published: true, updatedAt: new Date(),
});

export function venueProblems(v: VenueProfile): string[] {
  const out: string[] = [];
  if (!v.name.trim()) out.push("Add the venue's name.");
  if (!v.address.trim()) out.push("Add the address (search the map).");
  if (!v.city.trim()) out.push("Add the city.");
  if (!v.phone.trim() && !v.email.trim()) out.push("Add a phone number or email so artists can reach you.");
  if (v.capacity < 0) out.push("Capacity can't be negative.");
  return out;
}

export function preparedVenue(v: VenueProfile, uid: string): VenueProfile {
  return {
    ...v, id: uid, name: clipped(v.name, 80), city: clipped(v.city, 80), contactName: clipped(v.contactName, 80),
    phone: clipped(v.phone, 80), hours: clipped(v.hours, 80), typicalPay: clipped(v.typicalPay, 80),
    address: clipped(v.address, 300), email: clipped(v.email, 300), website: clipped(v.website, 300),
    instagram: clipped(v.instagram, 300), photoURL: clipped(v.photoURL, 300), stage: clipped(v.stage, 1000),
    soundSystem: clipped(v.soundSystem, 1000), backline: clipped(v.backline, 1000), about: clipped(v.about, 2000),
    genres: v.genres.slice(0, 8), capacity: clamp(v.capacity, 0, 1_000_000), portfolio: Portfolio.prepared(v.portfolio ?? []),
  };
}

/** A record label's page: who they are, the sound, the roster and whether they take demos. Labels book
 * artists for their own shows the same way venues do (Booking.bookerRole). */
export interface LabelProfile {
  id: string;
  name: string;
  kind: LabelKind;
  about: string;
  city: string;
  genres: string[];
  /** Names of artists on the label, in the order they're shown. */
  roster: string[];
  /** Shows a Send a demo button to artists. */
  acceptingDemos: boolean;
  /** What to send and how ("Private SoundCloud links, 3 tracks max"). */
  demoNotes: string;
  photoURL: string;
  portfolio: PortfolioItem[] | null;
  contactName: string;
  phone: string;
  email: string;
  website: string;
  instagram: string;
  soundcloud: string;
  spotify: string;
  published: boolean;
  updatedAt: Date;
  /** Set on label pages we made from public listings (tools/seed-labels.mjs) before the label joined.
   * Nobody can sign in to them until the label claims it; messages and demos are off until then.
   * The app never writes it. */
  unclaimed?: boolean;
}

export const LABEL_MAX_ROSTER = 50;
export const LABEL_DEMO_NOTES_LENGTH = 1000;

export const newLabel = (): LabelProfile => ({
  id: "", name: "", kind: "independent", about: "", city: "", genres: [], roster: [], acceptingDemos: true, demoNotes: "",
  photoURL: "", portfolio: null, contactName: "", phone: "", email: "", website: "", instagram: "", soundcloud: "", spotify: "",
  published: true, updatedAt: new Date(),
});

export function labelProblems(l: LabelProfile): string[] {
  const out: string[] = [];
  if (!l.name.trim()) out.push("Add the label's name.");
  if (!l.city.trim()) out.push("Add the city the label is based in.");
  if (!l.phone.trim() && !l.email.trim()) out.push("Add a phone number or email so artists can reach you.");
  return out;
}

export function preparedLabel(l: LabelProfile, uid: string): LabelProfile {
  const seen = new Set<string>();
  return {
    ...l, id: uid, name: clipped(l.name, 80), city: clipped(l.city, 80), contactName: clipped(l.contactName, 80),
    phone: clipped(l.phone, 80), email: clipped(l.email, 300), website: clipped(l.website, 300), instagram: clipped(l.instagram, 300),
    soundcloud: clipped(l.soundcloud, 300), spotify: clipped(l.spotify, 300), photoURL: clipped(l.photoURL, 300),
    about: clipped(l.about, 2000), demoNotes: clipped(l.demoNotes, LABEL_DEMO_NOTES_LENGTH), genres: l.genres.slice(0, 8),
    roster: l.roster.map((r) => clipped(r, 80)).filter((r) => {
      const k = searchKey(r);
      if (!r || seen.has(k)) return false;
      seen.add(k);
      return true;
    }).slice(0, LABEL_MAX_ROSTER),
    portfolio: Portfolio.prepared(l.portfolio ?? []),
  };
}

/** An artist sending a label a demo: it arrives as a direct message, so the label can reply there. */
export const Demo = {
  titleLength: 120,
  noteLength: 1200,
  problems: (link: string) => (Links.url(link) == null ? ["Add a link to the track (SoundCloud, Dropbox, Google Drive...)."] : []),
  /** The message the label gets. */
  message(title: string, link: string, note: string): string {
    const url = Links.url(link) ?? link.trim();
    const lines = ["Demo" + (title.trim() ? `: ${clipped(title, Demo.titleLength)}` : ""), url];
    if (note.trim()) lines.push("", clipped(note, Demo.noteLength));
    return lines.join("\n").slice(0, MESSAGE_MAX);
  },
};

/** Discover's label search, done on the published labels. */
export function filterLabels(
  labels: LabelProfile[],
  o: { text?: string; city?: string; demosOnly?: boolean; blocked?: Set<string> } = {},
): LabelProfile[] {
  const w = words(o.text ?? "");
  const blocked = o.blocked ?? new Set();
  const hits = labels.filter((l) => {
    if (!l.published || blocked.has(l.id)) return false;
    if (o.demosOnly && !l.acceptingDemos) return false;
    const hay = searchKey([l.name, l.about, l.city, labelKindLabel(l.kind), ...l.genres, ...l.roster].join(" "));
    return w.every((x) => hay.includes(x));
  });
  return byCityThenNewest(hits, searchKey(o.city ?? ""), (l) => l.city, (l) => l.updatedAt);
}

export type BookingStatus = "pending" | "countered" | "accepted" | "declined" | "cancelled";
export const bookingStatusLabel: Record<BookingStatus, string> = {
  pending: "Requested", countered: "Counter offer", accepted: "Booked", declined: "Declined", cancelled: "Cancelled",
};
export const bookingStatusOf = (s: unknown): BookingStatus =>
  (["pending", "countered", "accepted", "declined", "cancelled"] as const).find((x) => x === s) ?? "pending";
/** Still being worked out: someone has to answer. */
export const isOpen = (s: BookingStatus) => s === "pending" || s === "countered";

/** A booking between a venue (or a label) and an artist. The booker's details are copied in for the gig
 * tracker. A label sits on the venue side with `bookerRole` "label"; the address is wherever the show is
 * and `placeName` names the room. */
export interface Booking {
  id: string;
  venueId: string;
  artistId: string;
  venueName: string;
  artistName: string;
  venueAddress: string;
  venueLatitude: number | null;
  venueLongitude: number | null;
  venueContactName: string;
  venuePhone: string;
  venueEmail: string;
  serviceName: string;
  /** When the set starts. */
  date: Date;
  loadIn: Date | null;
  setMinutes: number;
  offer: number;
  status: BookingStatus;
  /** Who made the latest offer or change; the other side is the one who answers. */
  lastBy: string;
  createdAt: Date;
  updatedAt: Date;
  /** "label" when a label books; missing (a venue) on everything else. */
  bookerRole?: Role | null;
  /** Where a label's show is ("Flash"). */
  placeName?: string | null;
}

/** Who's on the venue side: a venue or a label. */
export const booker = (b: Booking): Role => (b.bookerRole === "label" ? "label" : "venue");
export const byLabel = (b: Booking) => booker(b) === "label";
/** The room's name: the venue, or where the label's show is. */
export const whereName = (b: Booking) => b.placeName?.trim() || (byLabel(b) ? "" : b.venueName);

export const otherParty = (b: Booking, me: string) => (me === b.venueId ? b.artistId : b.venueId);
export const otherName = (b: Booking, me: string) => (me === b.venueId ? b.artistName : b.venueName);
/** Needs my answer. */
export const waitingOn = (b: Booking, me: string) =>
  isOpen(b.status) && b.lastBy !== me && (me === b.venueId || me === b.artistId);

export interface Message {
  id: string;
  from: string;
  text: string;
  at: Date;
}
export const MESSAGE_MAX = 2000;

export type BookingAction = "accept" | "counter" | "decline" | "cancel";
export const bookingActionLabel: Record<BookingAction, string> = {
  accept: "Accept", counter: "Counter offer", decline: "Decline", cancel: "Cancel booking",
};

/** Who can do what to a booking. firebase/firestore.rules checks the same thing on the server. */
export const BookingRules = {
  actions(b: Booking, me: string, now = new Date()): BookingAction[] {
    if (me !== b.venueId && me !== b.artistId) return [];
    switch (b.status) {
      // The side that made the last offer can only withdraw it; the other side answers.
      case "pending":
      case "countered":
        return b.lastBy === me ? ["cancel"] : ["accept", "counter", "decline"];
      case "accepted":
        return b.date > now ? ["cancel"] : [];
      default:
        return [];
    }
  },
  /**
   * The button for `a`, worded for who's pressing it. Artists accept gigs; a venue doesn't
   * "accept" anything, it books the artist who pitched it, or agrees to the artist's counter
   * price. `price` is `b.offer` formatted as money.
   */
  label(a: BookingAction, b: Booking, me: string, price: string): string {
    if (a !== "accept" || me !== b.venueId) return bookingActionLabel[a];
    return b.status === "countered" ? `Agree to ${price}` : `Book ${b.artistName}`;
  },
  statusAfter(a: BookingAction): BookingStatus {
    return ({ accept: "accepted", counter: "countered", decline: "declined", cancel: "cancelled" } as const)[a];
  },
};

function byCityThenNewest<T>(list: T[], cityKey: string, city: (t: T) => string, updated: (t: T) => Date): T[] {
  return [...list].sort((x, y) => {
    const xl = cityKey !== "" && searchKey(city(x)).includes(cityKey);
    const yl = cityKey !== "" && searchKey(city(y)).includes(cityKey);
    if (xl !== yl) return xl ? -1 : 1;
    return updated(y).getTime() - updated(x).getTime();
  });
}

const words = (text: string) => searchKey(text).split(" ").filter(Boolean);

/** Venue-side search, done on the results of the Firestore query (published, optional genre). */
export function filterArtists(
  artists: ArtistProfile[],
  o: { text?: string; city?: string; maxPrice?: number | null; kind?: ArtistKind | null; blocked?: Set<string> } = {},
): ArtistProfile[] {
  const w = words(o.text ?? "");
  const blocked = o.blocked ?? new Set();
  const hits = artists.filter((a) => {
    if (!a.published || blocked.has(a.id)) return false;
    if (o.kind && !rolesOf(a).includes(o.kind)) return false;
    if (o.maxPrice && o.maxPrice > 0 && a.minPrice > o.maxPrice) return false;
    const hay = searchKey([a.name, a.bio, a.city, ...rolesOf(a).map(artistKindLabel), ...a.genres, ...a.services.map((s) => s.name)].join(" "));
    return w.every((x) => hay.includes(x));
  });
  // Artists in the venue's city first, then the most recently updated.
  return byCityThenNewest(hits, searchKey(o.city ?? ""), (a) => a.city, (a) => a.updatedAt);
}

/** Artist-side venue search, done on the published venues. */
export function filterVenues(
  venues: VenueProfile[],
  o: { text?: string; city?: string; kind?: VenueKind | null; blocked?: Set<string> } = {},
): VenueProfile[] {
  const w = words(o.text ?? "");
  const blocked = o.blocked ?? new Set();
  const hits = venues.filter((v) => {
    if (!v.published || blocked.has(v.id)) return false;
    if (o.kind && v.kind !== o.kind) return false;
    const hay = searchKey([v.name, v.about, v.city, v.address, venueKindLabel(v.kind), ...v.genres].join(" "));
    return w.every((x) => hay.includes(x));
  });
  return byCityThenNewest(hits, searchKey(o.city ?? ""), (v) => v.city, (v) => v.updatedAt);
}

export const Links = {
  /** A web link from what someone typed: a full URL, a bare domain, or (for social sites) a handle. */
  url(s: string, handleBase?: string): string | null {
    let t = s.trim();
    if (!t || /\s/.test(t)) return null;
    if (handleBase && !t.includes("/") && (!t.includes(".") || t.startsWith("@"))) {
      t = handleBase + t.replace(/^@+|@+$/g, "");
    }
    if (!/^https?:\/\//i.test(t)) t = "https://" + t;
    try {
      const host = new URL(t).hostname;
      return host.includes(".") ? t : null;
    } catch {
      return null;
    }
  },
  instagram: (s: string) => Links.url(s, "https://instagram.com/"),
};

export const clipped = (s: string, n: number) => Array.from(s.trim()).slice(0, n).join("");
export const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, Number.isFinite(v) ? v : lo));

/** Lowercased, accents removed, for matching ("Café" finds "cafe"). */
export const searchKey = (s: string) => s.normalize("NFD").replace(/\p{Mn}+/gu, "").toLowerCase().trim();
