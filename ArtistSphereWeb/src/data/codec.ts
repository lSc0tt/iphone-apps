// Firestore documents <-> the models in logic/. The field names and types are exactly what the iPhone
// app's Codable models and Android's Codec.kt write, and what firebase/firestore.rules checks: change
// all of them together. Optional values that are null are left out of the document.

import { type DocumentData, type DocumentSnapshot, Timestamp, serverTimestamp } from "firebase/firestore";
import {
  type ArtistKind, type Track, type ArtistProfile, type Booking, type Message, type PortfolioItem, type Service, type VenueProfile,
  type LabelProfile, artistKindOf, bookingStatusOf, labelKindOf, roleOf, venueKindOf,
} from "../logic/market";
import type { Comment, Follow, Post, PostPlace, PostTag, Review } from "../logic/social";
import { postKindOf } from "../logic/social";
import { type Activity, type Chat, activityKindOf } from "../logic/connect";
import { type Payment, type PayoutAccount, payMethodOf, paymentStatusOf } from "../logic/payments";
import { type EventListing, type Ticket, type TicketOrder, eventStatusOf, orderStatusOf, ticketStatusOf } from "../logic/tickets";

type Doc = Record<string, any>;

const s = (m: Doc, k: string) => (typeof m[k] === "string" ? (m[k] as string) : "");
const n = (m: Doc, k: string) => (typeof m[k] === "number" && Number.isFinite(m[k]) ? (m[k] as number) : 0);
const nOrNull = (m: Doc, k: string) => (typeof m[k] === "number" && Number.isFinite(m[k]) ? (m[k] as number) : null);
const b = (m: Doc, k: string, d = false) => (typeof m[k] === "boolean" ? (m[k] as boolean) : d);
const strings = (m: Doc, k: string) => (Array.isArray(m[k]) ? (m[k] as unknown[]).filter((x): x is string => typeof x === "string") : []);
const list = (m: Doc, k: string): Doc[] => (Array.isArray(m[k]) ? (m[k] as unknown[]).filter((x): x is Doc => !!x && typeof x === "object") : []);
const map = (m: Doc, k: string): Doc | null => (m[k] && typeof m[k] === "object" && !Array.isArray(m[k]) ? (m[k] as Doc) : null);
const role = (v: unknown) => roleOf(v) ?? "artist";

function t(m: Doc, k: string): Date | null {
  const v = m[k];
  if (v instanceof Timestamp) return v.toDate();
  if (v instanceof Date) return v;
  return null;
}
/** A date that may still be on its way to the server (a pending serverTimestamp): treat it as now. */
const now = (m: Doc, k: string) => t(m, k) ?? new Date();
export const ts = (d: Date) => Timestamp.fromDate(d);

/** The document's fields, with server timestamps that haven't arrived yet estimated. */
export function fields(snap: DocumentSnapshot<DocumentData>): Doc | null {
  if (!snap.exists()) return null;
  const d = snap.data({ serverTimestamps: "estimate" });
  return { ...d, id: d.id ?? snap.id };
}

// MARK: Profiles

export const service = (m: Doc): Service => ({ id: s(m, "id"), name: s(m, "name"), minutes: n(m, "minutes"), price: n(m, "price"), details: s(m, "details") });
export const serviceMap = (x: Service) => ({ id: x.id, name: x.name, minutes: x.minutes, price: x.price, details: x.details });

export const item = (m: Doc): PortfolioItem => ({
  id: s(m, "id"), kind: m.kind === "video" ? "video" : "photo", url: s(m, "url"), thumbURL: s(m, "thumbURL"),
  caption: s(m, "caption"), seconds: n(m, "seconds"),
});
export const itemMap = (w: PortfolioItem) => ({ id: w.id, kind: w.kind, url: w.url, thumbURL: w.thumbURL, caption: w.caption, seconds: w.seconds });

export const track = (m: Doc): Track => ({
  id: s(m, "id"), kind: m.kind === "link" ? "link" : "file", url: s(m, "url"), title: s(m, "title"), seconds: n(m, "seconds"),
});
export const trackMap = (x: Track) => ({ id: x.id, kind: x.kind, url: x.url, title: x.title, seconds: x.seconds });

export const artist = (m: Doc): ArtistProfile => ({
  kinds: m.kinds != null ? ([...new Set(strings(m, "kinds").map(artistKindOf))] as ArtistKind[]) : null,
  tracks: m.tracks != null ? list(m, "tracks").map(track) : null,
  id: s(m, "id"), name: s(m, "name"), kind: artistKindOf(m.kind), bio: s(m, "bio"), city: s(m, "city"), genres: strings(m, "genres"),
  services: list(m, "services").map(service), photoURL: s(m, "photoURL"), portfolio: m.portfolio != null ? list(m, "portfolio").map(item) : null,
  instagram: s(m, "instagram"), soundcloud: s(m, "soundcloud"), spotify: s(m, "spotify"), youtube: s(m, "youtube"),
  website: s(m, "website"), minPrice: n(m, "minPrice"), published: b(m, "published", true), updatedAt: now(m, "updatedAt"),
});

/** For saving: `updatedAt` is stamped by the server (the rules check it). */
export function artistMap(a: ArtistProfile): Doc {
  const out: Doc = {
    id: a.id, name: a.name, kind: a.kind, bio: a.bio, city: a.city, genres: a.genres, services: a.services.map(serviceMap),
    photoURL: a.photoURL, instagram: a.instagram, soundcloud: a.soundcloud, spotify: a.spotify, youtube: a.youtube,
    website: a.website, minPrice: a.minPrice, published: a.published, updatedAt: serverTimestamp(),
  };
  if (a.portfolio) out.portfolio = a.portfolio.map(itemMap);
  // Every role, main one first (the rules check kinds[0] == kind).
  if (a.kinds?.length) out.kinds = [a.kind, ...a.kinds.filter((k) => k !== a.kind)];
  if (a.tracks) out.tracks = a.tracks.map(trackMap);
  return out;
}

export const venue = (m: Doc): VenueProfile => ({
  id: s(m, "id"), name: s(m, "name"), kind: venueKindOf(m.kind), about: s(m, "about"), address: s(m, "address"), city: s(m, "city"),
  latitude: nOrNull(m, "latitude"), longitude: nOrNull(m, "longitude"), capacity: n(m, "capacity"), genres: strings(m, "genres"),
  stage: s(m, "stage"), soundSystem: s(m, "soundSystem"), backline: s(m, "backline"), hours: s(m, "hours"), typicalPay: s(m, "typicalPay"),
  photoURL: s(m, "photoURL"), portfolio: m.portfolio != null ? list(m, "portfolio").map(item) : null, contactName: s(m, "contactName"),
  phone: s(m, "phone"), email: s(m, "email"), website: s(m, "website"), instagram: s(m, "instagram"),
  published: b(m, "published", true), updatedAt: now(m, "updatedAt"), unclaimed: m.unclaimed === true,
  googlePlaceId: typeof m.googlePlaceId === "string" && m.googlePlaceId ? m.googlePlaceId : null,
});

export function venueMap(v: VenueProfile): Doc {
  const out: Doc = {
    id: v.id, name: v.name, kind: v.kind, about: v.about, address: v.address, city: v.city, capacity: v.capacity, genres: v.genres,
    stage: v.stage, soundSystem: v.soundSystem, backline: v.backline, hours: v.hours, typicalPay: v.typicalPay, photoURL: v.photoURL,
    contactName: v.contactName, phone: v.phone, email: v.email, website: v.website, instagram: v.instagram, published: v.published,
    updatedAt: serverTimestamp(),
  };
  if (v.latitude != null) out.latitude = v.latitude;
  if (v.longitude != null) out.longitude = v.longitude;
  if (v.portfolio) out.portfolio = v.portfolio.map(itemMap);
  return out;
}

export const label = (m: Doc): LabelProfile => ({
  id: s(m, "id"), name: s(m, "name"), kind: labelKindOf(m.kind), about: s(m, "about"), city: s(m, "city"),
  genres: strings(m, "genres"), roster: strings(m, "roster"), acceptingDemos: b(m, "acceptingDemos", true),
  demoNotes: s(m, "demoNotes"), photoURL: s(m, "photoURL"), portfolio: m.portfolio != null ? list(m, "portfolio").map(item) : null,
  contactName: s(m, "contactName"), phone: s(m, "phone"), email: s(m, "email"), website: s(m, "website"),
  instagram: s(m, "instagram"), soundcloud: s(m, "soundcloud"), spotify: s(m, "spotify"),
  published: b(m, "published", true), updatedAt: now(m, "updatedAt"), unclaimed: m.unclaimed === true,
});

export function labelMap(l: LabelProfile): Doc {
  const out: Doc = {
    id: l.id, name: l.name, kind: l.kind, about: l.about, city: l.city, genres: l.genres, roster: l.roster,
    acceptingDemos: l.acceptingDemos, demoNotes: l.demoNotes, photoURL: l.photoURL, contactName: l.contactName,
    phone: l.phone, email: l.email, website: l.website, instagram: l.instagram, soundcloud: l.soundcloud, spotify: l.spotify,
    published: l.published, updatedAt: serverTimestamp(),
  };
  if (l.portfolio) out.portfolio = l.portfolio.map(itemMap);
  return out;
}

// MARK: Bookings

export const booking = (m: Doc): Booking => ({
  id: s(m, "id"), venueId: s(m, "venueId"), artistId: s(m, "artistId"), venueName: s(m, "venueName"), artistName: s(m, "artistName"),
  venueAddress: s(m, "venueAddress"), venueLatitude: nOrNull(m, "venueLatitude"), venueLongitude: nOrNull(m, "venueLongitude"),
  venueContactName: s(m, "venueContactName"), venuePhone: s(m, "venuePhone"), venueEmail: s(m, "venueEmail"),
  serviceName: s(m, "serviceName"), date: now(m, "date"), loadIn: t(m, "loadIn"), setMinutes: n(m, "setMinutes"), offer: n(m, "offer"),
  status: bookingStatusOf(m.status), lastBy: s(m, "lastBy"), createdAt: now(m, "createdAt"), updatedAt: now(m, "updatedAt"),
  bookerRole: m.bookerRole === "label" ? "label" : null, placeName: s(m, "placeName") || null,
});

/** A new booking: both dates are stamped by the server. */
export function bookingMap(x: Booking): Doc {
  const out: Doc = {
    id: x.id, venueId: x.venueId, artistId: x.artistId, venueName: x.venueName, artistName: x.artistName, venueAddress: x.venueAddress,
    venueContactName: x.venueContactName, venuePhone: x.venuePhone, venueEmail: x.venueEmail, serviceName: x.serviceName,
    date: ts(x.date), setMinutes: x.setMinutes, offer: x.offer, status: x.status, lastBy: x.lastBy,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  };
  if (x.venueLatitude != null) out.venueLatitude = x.venueLatitude;
  if (x.venueLongitude != null) out.venueLongitude = x.venueLongitude;
  if (x.loadIn) out.loadIn = ts(x.loadIn);
  if (x.bookerRole === "label") out.bookerRole = "label";
  if (x.placeName) out.placeName = Array.from(x.placeName.trim()).slice(0, 120).join("");
  return out;
}

export const message = (m: Doc): Message => ({ id: s(m, "id"), from: s(m, "from"), text: s(m, "text"), at: now(m, "at") });

// MARK: Social

export const place = (m: Doc | null): PostPlace | null =>
  m ? { name: s(m, "name"), address: s(m, "address"), city: s(m, "city"), latitude: n(m, "latitude"), longitude: n(m, "longitude") } : null;
export const placeMap = (p: PostPlace) => ({ name: p.name, address: p.address, city: p.city, latitude: p.latitude, longitude: p.longitude });

export const tag = (m: Doc): PostTag => ({ uid: s(m, "uid"), role: role(m.role), name: s(m, "name"), photoURL: s(m, "photoURL") });
export const tagMap = (x: PostTag) => ({ uid: x.uid, role: x.role, name: x.name, photoURL: x.photoURL });

export const post = (m: Doc): Post => ({
  id: s(m, "id"), authorId: s(m, "authorId"), authorRole: role(m.authorRole), authorName: s(m, "authorName"),
  authorPhotoURL: s(m, "authorPhotoURL"), authorCity: s(m, "authorCity"), kind: postKindOf(m.kind), text: s(m, "text"),
  link: s(m, "link"), photoURL: s(m, "photoURL"), media: m.media != null ? list(m, "media").map(item) : null,
  place: place(map(m, "place")), tags: m.tags != null ? list(m, "tags").map(tag) : null, tagged: m.tagged != null ? strings(m, "tagged") : null,
  genres: strings(m, "genres"), gigDate: t(m, "gigDate"), pay: n(m, "pay"), setMinutes: n(m, "setMinutes"),
  likeCount: n(m, "likeCount"), commentCount: n(m, "commentCount"), createdAt: now(m, "createdAt"),
});

/** A new post (already prepared): `createdAt` is stamped by the server. */
export function postMap(p: Post): Doc {
  const out: Doc = {
    id: p.id, authorId: p.authorId, authorRole: p.authorRole, authorName: p.authorName, authorPhotoURL: p.authorPhotoURL,
    authorCity: p.authorCity, kind: p.kind, text: p.text, link: p.link, photoURL: p.photoURL, genres: p.genres,
    pay: p.pay, setMinutes: p.setMinutes, likeCount: 0, commentCount: 0, createdAt: serverTimestamp(),
  };
  if (p.media) out.media = p.media.map(itemMap);
  if (p.place) out.place = placeMap(p.place);
  if (p.tags) out.tags = p.tags.map(tagMap);
  if (p.tagged) out.tagged = p.tagged;
  if (p.gigDate) out.gigDate = ts(p.gigDate);
  return out;
}

export const comment = (m: Doc): Comment => ({
  id: s(m, "id"), from: s(m, "from"), fromRole: role(m.fromRole), fromName: s(m, "fromName"), fromPhotoURL: s(m, "fromPhotoURL"),
  text: s(m, "text"), at: now(m, "at"),
});

export const follow = (m: Doc): Follow => ({
  id: s(m, "id"), follower: s(m, "follower"), followerRole: role(m.followerRole), followerName: s(m, "followerName"),
  followerPhotoURL: s(m, "followerPhotoURL"), target: s(m, "target"), targetRole: role(m.targetRole), targetName: s(m, "targetName"),
  targetPhotoURL: s(m, "targetPhotoURL"), at: now(m, "at"),
});

export const review = (m: Doc): Review => ({
  id: s(m, "id"), bookingId: s(m, "bookingId"), reviewer: s(m, "reviewer"), reviewerRole: role(m.reviewerRole),
  reviewerName: s(m, "reviewerName"), subject: s(m, "subject"), stars: n(m, "stars"), text: s(m, "text"), at: now(m, "at"),
});

// MARK: Messages and activity

export function chat(m: Doc): Chat {
  const names = map(m, "names") ?? {};
  const photos = map(m, "photos") ?? {};
  const roles = map(m, "roles") ?? {};
  const read = map(m, "read") ?? {};
  return {
    id: s(m, "id"), members: strings(m, "members"),
    names: Object.fromEntries(Object.entries(names).map(([k, v]) => [k, typeof v === "string" ? v : ""])),
    photos: Object.fromEntries(Object.entries(photos).map(([k, v]) => [k, typeof v === "string" ? v : ""])),
    roles: Object.fromEntries(Object.entries(roles).filter(([, v]) => roleOf(v)).map(([k, v]) => [k, roleOf(v)!])),
    lastText: s(m, "lastText"), lastFrom: s(m, "lastFrom"), lastAt: now(m, "lastAt"),
    read: Object.fromEntries(Object.keys(read).map((k) => [k, t(read, k)]).filter(([, v]) => v) as [string, Date][]),
  };
}

export function activity(m: Doc): Activity | null {
  const kind = activityKindOf(m.kind);
  if (!kind) return null;
  return {
    id: s(m, "id"), to: s(m, "to"), from: s(m, "from"), fromRole: role(m.fromRole), fromName: s(m, "fromName"),
    fromPhotoURL: s(m, "fromPhotoURL"), kind, postId: s(m, "postId"), ref: s(m, "ref"), text: s(m, "text"),
    stars: typeof m.stars === "number" ? m.stars : null, at: now(m, "at"),
  };
}

// MARK: Payments

export const payment = (m: Doc): Payment => ({
  id: s(m, "id"), from: s(m, "from"), to: s(m, "to"), fromName: s(m, "fromName"), toName: s(m, "toName"),
  fromRole: role(m.fromRole), toRole: role(m.toRole), participants: strings(m, "participants"), amount: n(m, "amount"),
  fee: n(m, "fee"), total: n(m, "total"), currency: s(m, "currency") || "usd", method: payMethodOf(m.method), note: s(m, "note"),
  bookingId: s(m, "bookingId"), status: paymentStatusOf(m.status), createdAt: now(m, "createdAt"), updatedAt: now(m, "updatedAt"),
});

export const payout = (m: Doc): PayoutAccount => ({ accountId: s(m, "accountId"), ready: b(m, "ready"), detailsSubmitted: b(m, "detailsSubmitted") });

// MARK: Tickets

const counts = (m: Doc | null) => Object.fromEntries(Object.entries(m ?? {}).map(([k, v]) => [k, typeof v === "number" ? v : 0]));

export const event = (m: Doc): EventListing => ({
  id: s(m, "id"), hostId: s(m, "hostId"), hostRole: role(m.hostRole), hostName: s(m, "hostName"), hostPhotoURL: s(m, "hostPhotoURL"),
  title: s(m, "title"), details: s(m, "details"), startsAt: now(m, "startsAt"), timeZone: s(m, "timeZone") || "America/New_York",
  place: place(map(m, "place")) ?? { name: "", address: "", city: "", latitude: 0, longitude: 0 },
  tiers: list(m, "tiers").map((x) => ({ id: s(x, "id"), name: s(x, "name"), price: n(x, "price"), capacity: n(x, "capacity"), details: s(x, "details") })),
  sold: counts(map(m, "sold")), held: counts(map(m, "held")), status: eventStatusOf(m.status),
});

export const order = (m: Doc): TicketOrder => ({
  id: s(m, "id"), eventId: s(m, "eventId"), hostId: s(m, "hostId"), name: s(m, "name"), email: s(m, "email"),
  lines: list(m, "lines").map((x) => ({ tierId: s(x, "tierId"), name: s(x, "name"), price: n(x, "price"), qty: n(x, "qty") })),
  count: n(m, "count"), subtotal: n(m, "subtotal"), fee: n(m, "fee"), total: n(m, "total"), status: orderStatusOf(m.status),
});

export const ticket = (m: Doc): Ticket => ({
  id: s(m, "id"), eventId: s(m, "eventId"), orderId: s(m, "orderId"), tierId: s(m, "tierId"), tierName: s(m, "tierName"),
  holderName: s(m, "holderName"), n: Math.max(1, n(m, "n")), of: Math.max(1, n(m, "of")), status: ticketStatusOf(m.status),
});
