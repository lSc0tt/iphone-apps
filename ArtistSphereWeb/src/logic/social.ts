// Posts, comments, follows and reviews. A port of GigBook/Logic/Social.swift and logic/Social.kt.
//
//   posts/{id}                    Post       anyone signed in reads; only the author writes it
//   posts/{id}/likes/{uid}        { uid, at } one per person; the post's likeCount moves with it
//   posts/{id}/comments/{id}      Comment    the post's commentCount moves with it
//   follows/{follower}_{target}   Follow
//   reviews/{bookingId}_{uid}     Review     only after a booked gig's date has passed

import {
  type ArtistProfile, type Booking, type LabelProfile, type PortfolioItem, type Role, type VenueProfile,
  Links, Portfolio, booker, clamp, clipped, otherParty, previewURL, searchKey,
} from "./market";

/** How someone appears on posts, comments and follows: copied in like a byline. */
export interface Identity {
  uid: string;
  role: Role;
  name: string;
  photoURL: string;
  city: string;
}
export const tagOf = (i: Identity): PostTag => ({ uid: i.uid, role: i.role, name: i.name, photoURL: i.photoURL });
export const artistIdentity = (a: ArtistProfile): Identity => ({ uid: a.id, role: "artist", name: a.name, photoURL: a.photoURL, city: a.city });
export const venueIdentity = (v: VenueProfile): Identity => ({ uid: v.id, role: "venue", name: v.name, photoURL: v.photoURL, city: v.city });
export const labelIdentity = (l: LabelProfile): Identity => ({ uid: l.id, role: "label", name: l.name, photoURL: l.photoURL, city: l.city });

export type PostKind = "update" | "opening" | "available";
export const postKindLabel: Record<PostKind, string> = { update: "Post", opening: "Gig opening", available: "Open date" };
export const postKindOf = (s: unknown): PostKind => (s === "opening" || s === "available" ? s : "update");
/** Venues post openings; artists post open dates. Both can post updates. */
/** Venues post openings; artists post open dates. Everyone can post updates (labels only those). */
export const allowedKinds = (r: Role): PostKind[] =>
  (r === "venue" ? ["update", "opening"] : r === "artist" ? ["update", "available"] : ["update"]);

/** Where a post happened, picked on the map (no GPS: the poster chooses the place). */
export interface PostPlace {
  name: string;
  address: string;
  city: string;
  latitude: number;
  longitude: number;
}

export const placeIsValid = (p: PostPlace) =>
  p.name.trim() !== "" && Number.isFinite(p.latitude) && Number.isFinite(p.longitude) &&
  Math.abs(p.latitude) <= 90 && Math.abs(p.longitude) <= 180 && !(p.latitude === 0 && p.longitude === 0);

/** "Flash · Washington", for the line under the poster's name. */
export function placeLabel(p: PostPlace): string {
  const c = p.city.trim();
  return !c || searchKey(p.name).includes(searchKey(c)) ? p.name : `${p.name} · ${c}`;
}

export const preparedPlace = (p: PostPlace): PostPlace | null =>
  placeIsValid(p)
    ? { name: clipped(p.name, 120), address: clipped(p.address, 300), city: clipped(p.city, 80), latitude: p.latitude, longitude: p.longitude }
    : null;

/** Google Maps on this place (no API key). */
export const mapsURL = (p: { latitude: number; longitude: number }) =>
  `https://www.google.com/maps/search/?api=1&query=${p.latitude},${p.longitude}`;

export function placeOfVenue(v: VenueProfile): PostPlace | null {
  if (v.latitude == null || v.longitude == null) return null;
  const p = { name: v.name, address: v.address, city: v.city, latitude: v.latitude, longitude: v.longitude };
  return placeIsValid(p) ? p : null;
}

export const emptyPlace = (): PostPlace => ({ name: "", address: "", city: "", latitude: 0, longitude: 0 });

/** Someone tagged in a post. Their name and photo are copied in, like a byline. */
export interface PostTag {
  uid: string;
  role: Role;
  name: string;
  photoURL: string;
}

export interface Post {
  id: string;
  authorId: string;
  authorRole: Role;
  authorName: string;
  authorPhotoURL: string;
  authorCity: string;
  kind: PostKind;
  text: string;
  link: string;
  /** The only picture on older posts. New posts copy the first picture here too. */
  photoURL: string;
  media: PortfolioItem[] | null;
  place: PostPlace | null;
  tags: PostTag[] | null;
  tagged: string[] | null;
  genres: string[];
  gigDate: Date | null;
  /** What the venue pays (openings) or what the artist asks (open dates); 0 means "ask". */
  pay: number;
  setMinutes: number;
  likeCount: number;
  commentCount: number;
  createdAt: Date;
}

export const POST_MAX_TEXT = 1000;
export const POST_MAX_MEDIA = 10;
export const POST_MAX_TAGS = 10;
export const POST_MEDIA_FOLDER = "posts";

export const newPost = (role: Role): Post => ({
  id: "", authorId: "", authorRole: role, authorName: "", authorPhotoURL: "", authorCity: "", kind: "update", text: "",
  link: "", photoURL: "", media: null, place: null, tags: null, tagged: null, genres: [], gigDate: null, pay: 0,
  setMinutes: 0, likeCount: 0, commentCount: 0, createdAt: new Date(),
});

export const isDated = (p: Post) => p.kind !== "update";

export function mediaItems(p: Post): PortfolioItem[] {
  if (p.media && p.media.length) return p.media;
  if (!p.photoURL) return [];
  return [{ id: `${p.id}_photo`, kind: "photo", url: p.photoURL, thumbURL: "", caption: "", seconds: 0 }];
}

export const tagList = (p: Post) => p.tags ?? [];
export const isTagged = (p: Post, uid: string) => (p.tagged ?? []).includes(uid);

/** What has to be fixed before posting. `hasPhoto`: media picked but not uploaded yet. */
export function postProblems(p: Post, hasPhoto = false, now = new Date()): string[] {
  const out: string[] = [];
  if (!allowedKinds(p.authorRole).includes(p.kind)) {
    out.push(p.authorRole === "venue" ? "Venues post gig openings, not open dates."
      : p.authorRole === "artist" ? "Artists post open dates, not gig openings."
      : "Labels post updates, not gig openings or open dates.");
  }
  if (p.kind === "update" && !p.text.trim() && !p.link.trim() && mediaItems(p).length === 0 && !hasPhoto) {
    out.push("Write something, or add a link, a photo or a video.");
  }
  if (tagList(p).length > POST_MAX_TAGS) out.push(`You can tag up to ${POST_MAX_TAGS} people.`);
  if (p.link.trim() && Links.url(p.link) == null) out.push("That link doesn't look right.");
  if (isDated(p)) {
    if (!p.gigDate) out.push("Pick the date.");
    else if (p.gigDate <= now) out.push("Pick a date that hasn't happened yet.");
  }
  if (p.pay < 0) out.push("Pay can't be negative.");
  return out;
}

/** Trimmed and clipped to what the database rules allow. Counts start at zero. */
export function preparedPost(p: Post): Post {
  const m = Portfolio.prepared(p.media ?? [], POST_MAX_MEDIA, false);
  let photo = clipped(p.photoURL, 300);
  const first = m?.[0] ? previewURL(m[0]) : null;
  if (!photo && first && first.length <= 300) photo = first;
  // Each person once, never the author, and the ID list matching the tags.
  const seen = new Set([p.authorId]);
  const people = tagList(p)
    .filter((t) => t.uid && t.name.trim() && !seen.has(t.uid) && seen.add(t.uid))
    .slice(0, POST_MAX_TAGS)
    .map((t) => ({ uid: t.uid, role: t.role, name: clipped(t.name, 80), photoURL: clipped(t.photoURL, 300) }));
  const base: Post = {
    ...p,
    text: clipped(p.text, POST_MAX_TEXT),
    link: p.link.trim() ? clipped(Links.url(p.link) ?? "", 300) : "",
    authorName: clipped(p.authorName, 80), authorCity: clipped(p.authorCity, 80), authorPhotoURL: clipped(p.authorPhotoURL, 300),
    media: m, photoURL: photo, place: p.place ? preparedPlace(p.place) : null,
    tags: people.length ? people : null, tagged: people.length ? people.map((t) => t.uid) : null,
    genres: p.genres.slice(0, 8), likeCount: 0, commentCount: 0,
  };
  return isDated(p)
    ? { ...base, pay: clamp(p.pay, 0, 999_999), setMinutes: clamp(p.setMinutes, 0, 24 * 60) }
    : { ...base, gigDate: null, pay: 0, setMinutes: 0, genres: [] };
}

/** Openings and open dates drop out of the feed once the date has passed. */
export const isCurrent = (p: Post, now = new Date()) => !isDated(p) || (p.gigDate != null && p.gigDate > now);

export interface Comment {
  id: string;
  from: string;
  fromRole: Role;
  fromName: string;
  fromPhotoURL: string;
  text: string;
  at: Date;
}
export const COMMENT_MAX = 500;

export interface Follow {
  id: string;
  follower: string;
  followerRole: Role;
  followerName: string;
  followerPhotoURL: string;
  target: string;
  targetRole: Role;
  targetName: string;
  targetPhotoURL: string;
  at: Date;
}
/** One document per pair, so following twice is impossible. */
export const followDocId = (follower: string, target: string) => `${follower}_${target}`;

/** A star rating one side of a booked gig leaves the other, after the gig. */
export interface Review {
  id: string;
  bookingId: string;
  reviewer: string;
  reviewerRole: Role;
  reviewerName: string;
  subject: string;
  stars: number;
  text: string;
  at: Date;
}
export const reviewDocId = (booking: string, reviewer: string) => `${booking}_${reviewer}`;

/** The review `me` would leave on this booking: the other side is the subject. */
export function makeReview(b: Booking, me: string, stars: number, text: string): Review | null {
  if (me !== b.venueId && me !== b.artistId) return null;
  const venue = me === b.venueId;
  return {
    id: reviewDocId(b.id, me), bookingId: b.id, reviewer: me, reviewerRole: venue ? booker(b) : "artist",
    reviewerName: venue ? b.venueName : b.artistName, subject: otherParty(b, me), stars: clamp(Math.round(stars), 1, 5),
    text: clipped(text, 1000), at: new Date(),
  };
}

/** Either side can rate the other once a booked gig's date has passed. */
export const canReview = (b: Booking, me: string, now = new Date()) =>
  b.status === "accepted" && b.date < now && (me === b.venueId || me === b.artistId);

export function ratingSummary(reviews: Review[]) {
  const stars = reviews.map((r) => r.stars).filter((s) => s >= 1 && s <= 5);
  const count = stars.length;
  const average = count ? stars.reduce((a, b) => a + b, 0) / count : 0;
  /** "4.7" or "–". */
  return { count, average, short: count ? average.toFixed(1) : "–" };
}

/**
 * Proof that an artist draws, or that a venue books: gigs actually played through Artist Sphere and
 * how many of the other side came back for more. Built from public reviews, since each one is tied
 * to a real booking and bookings themselves are private to the two sides.
 * `subjectRole`: the role of the profile being shown. Only reviews from the other side count.
 */
export function trackRecord(reviews: Review[], subjectRole: Role) {
  const byPartner = new Map<string, Set<string>>();
  for (const r of reviews) {
    if (r.reviewerRole === subjectRole || r.reviewerRole === "fan" || !r.bookingId) continue;
    if (!byPartner.has(r.reviewer)) byPartner.set(r.reviewer, new Set());
    byPartner.get(r.reviewer)!.add(r.bookingId);
  }
  const sets = [...byPartner.values()];
  const gigs = sets.reduce((n, s) => n + s.size, 0);
  const repeatPartners = sets.filter((s) => s.size > 1).length;
  let label = "";
  if (gigs > 0) {
    const parts = [gigs === 1 ? "1 gig on Artist Sphere" : `${gigs} gigs on Artist Sphere`];
    if (repeatPartners > 0) {
      // On an artist's page the partners are venues (or labels); on a venue's or label's, artists.
      const who = subjectRole === "artist" ? "venue" : "artist";
      parts.push(repeatPartners === 1 ? `1 ${who} rebooked` : `${repeatPartners} ${who}s rebooked`);
    }
    label = parts.join(" · ");
  }
  /** label: "12 gigs on Artist Sphere · 3 venues rebooked", or "" when there's nothing to show yet. */
  return { gigs, partners: byPartner.size, repeatPartners, label };
}

export type FeedScope = "following" | "everyone" | "gigs";
export const FEED_SCOPES: FeedScope[] = ["following", "everyone", "gigs"];
export function feedScopeLabel(s: FeedScope, role: Role) {
  if (s === "following") return "Following";
  if (s === "everyone") return "Everyone";
  return role === "artist" ? "Gig openings" : "Open dates";
}
/** The gigs filter shows what the other side posts: openings to artists, open dates to venues. */
export const gigKind = (role: Role): PostKind => (role === "artist" ? "opening" : "available");

export const Feed = {
  /** Leaves out blocked people and openings or open dates that have passed. */
  visible: (posts: Post[], blocked: Set<string>, now = new Date()) =>
    posts.filter((p) => !blocked.has(p.authorId) && isCurrent(p, now)),

  /** Firestore's `in` filter takes at most 30 values. */
  chunks<T>(ids: T[], size = 30): T[][] {
    const out: T[][] = [];
    for (let i = 0; i < ids.length; i += size) out.push(ids.slice(i, i + size));
    return out;
  },

  /** Joins the pages of several queries: newest first, each post once. */
  merge(pages: Post[][], limit = 60): Post[] {
    const seen = new Set<string>();
    return pages.flat().filter((p) => !seen.has(p.id) && seen.add(p.id))
      .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime()).slice(0, limit);
  },

  /** Gig openings and open dates: ones in my city first, then the soonest. */
  gigsFirst(posts: Post[], city: string): Post[] {
    const key = searchKey(city);
    const far = 8.64e15;
    return [...posts].sort((x, y) => {
      const xl = key !== "" && searchKey(x.authorCity).includes(key);
      const yl = key !== "" && searchKey(y.authorCity).includes(key);
      if (xl !== yl) return xl ? -1 : 1;
      return (x.gigDate?.getTime() ?? far) - (y.gigDate?.getTime() ?? far);
    });
  },
};

/** Finding people to tag in a post: published artists, venues and labels whose name matches. */
export const Tagging = {
  candidates(artists: ArtistProfile[], venues: VenueProfile[], text: string, me: string, blocked: Set<string>, limit = 50,
    labels: LabelProfile[] = []): PostTag[] {
    const w = searchKey(text).split(" ").filter(Boolean);
    const people = [
      ...artists.filter((a) => a.published).map((a) => tagOf(artistIdentity(a))),
      ...venues.filter((v) => v.published).map((v) => tagOf(venueIdentity(v))),
      ...labels.filter((l) => l.published).map((l) => tagOf(labelIdentity(l))),
    ];
    const seen = new Set<string>();
    const hits = people.filter((t) => {
      if (t.uid === me || blocked.has(t.uid) || !t.name.trim() || seen.has(t.uid)) return false;
      seen.add(t.uid);
      const name = searchKey(t.name);
      return w.every((x) => name.includes(x));
    });
    // Names that start with what was typed come first, then A to Z.
    const first = w[0] ?? "";
    return hits.sort((x, y) => {
      const xs = first !== "" && searchKey(x.name).startsWith(first);
      const ys = first !== "" && searchKey(y.name).startsWith(first);
      if (xs !== ys) return xs ? -1 : 1;
      const a = searchKey(x.name), b = searchKey(y.name);
      return a < b ? -1 : a > b ? 1 : 0;
    }).slice(0, limit);
  },

  /** Adds or removes someone; null when the post already has the most tags allowed. */
  toggle(t: PostTag, tags: PostTag[]): PostTag[] | null {
    if (tags.some((x) => x.uid === t.uid)) return tags.filter((x) => x.uid !== t.uid);
    if (tags.length >= POST_MAX_TAGS) return null;
    return [...tags, t];
  },
};

/** The tabs under a profile's header, in the order shown. Posts is the tab a profile opens on. */
export type ProfileTab = "about" | "posts" | "events" | "services" | "reviews" | "tagged";
export const PROFILE_TABS: [ProfileTab, string][] = [
  ["about", "About"], ["posts", "Posts"], ["events", "Events"], ["services", "Services"], ["reviews", "Reviews"], ["tagged", "Tagged"],
];
/**
 * The tabs a profile shows. Services and prices live inside the Events tab (under the tickets), so
 * there's no separate Services tab.
 */
export const shownTabs = (_hasServices: boolean) => PROFILE_TABS.filter(([t]) => t !== "services");

/** What a profile shows in its Posts or Tagged grid: nothing by blocked people, newest first. */
export function gridVisible(posts: Post[], blocked: Set<string>): Post[] {
  const seen = new Set<string>();
  return posts.filter((p) => !blocked.has(p.authorId) && !seen.has(p.id) && seen.add(p.id))
    .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime());
}
