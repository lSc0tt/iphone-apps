// Google Maps: venue and address search, music venues near a spot, driving distance, and the map
// pictures. The Google key never comes to the browser: these go through the placesSearch,
// placesNearby and drivingMiles Cloud Functions and the mapTiles function
// (firebase/functions/places.js), which add it on the server, check App Check and rate-limit.

import { getToken } from "firebase/app-check";
import { MarketError, appCheck, auth, call } from "./backend";

/** A place picked from map search. */
export interface Place {
  name: string;
  address: string;
  city: string;
  latitude: number;
  longitude: number;
}

/** A venue, bar, club or theater on Google Maps (not necessarily on Artist Sphere). */
export interface NearbyPlace {
  id: string;
  name: string;
  address: string;
  /** Google's word for it: "Live Music Venue", "Bar", "Night Club"... */
  type: string;
  latitude: number;
  longitude: number;
  /** Opens the place on Google Maps (directions, hours, photos). */
  mapsURL: string;
}

/** Where the map tiles come from: the same site (a Hosting rewrite), or the live site when running locally. */
const TILES = location.hostname === "localhost" || location.hostname === "127.0.0.1"
  ? "https://artistsphere.app/api/maptiles"
  : "/api/maptiles";

/** Black, with streets and names, roads in hot pink, no businesses (TILE_STYLES in places.js), like
 * the iPhone. The version is bumped with the iPhone's when TILE_STYLES changes. */
const STYLE = "venues";
const STYLE_VERSION = 4;

/** What the venue map's tapped-pin card shows about a place on Google Maps (placeDetails in
 * firebase/functions/places.js). Photo links carry no API key. Same as the iPhone PlaceDetails. */
export interface PlaceDetails {
  name: string; type: string; address: string; phone: string; website: string; mapsURL: string;
  rating: number | null; ratingCount: number; price: string; openNow: boolean | null; hours: string[];
  about: string; whatPeopleSay: string;
  /** Kinds of music, worked out from Google's summaries and reviews. */
  music: string[];
  /** Who plays there ("Live bands", "DJs", ...), and what the DJs play, worked out the same way. */
  performers: string[]; djStyles: string[];
  reviews: { author: string; rating: number | null; when: string; text: string }[];
  /** The place's main photo (the first one on its Google listing). */
  photos: { url: string; by: string }[];
}

/** Today's line of the weekly hours ("Friday: 5 PM – 2 AM"), without the day. */
export function hoursToday(d: PlaceDetails): string | null {
  const day = new Date().toLocaleDateString("en-US", { weekday: "long" });
  const line = d.hours.find((h) => h.startsWith(day));
  return line ? line.slice(line.indexOf(":") + 1).trim() : null;
}

const wrap = (lon: number) => { let l = lon % 360; if (l > 180) l -= 360; else if (l < -180) l += 360; return l; };

/** The headers that prove a tile request is from a signed-in person on the real site. */
async function tileHeaders(): Promise<Record<string, string>> {
  const user = auth.currentUser;
  if (!user || !appCheck) throw new MarketError("Sign in to see the map.");
  const [id, check] = await Promise.all([user.getIdToken(), getToken(appCheck)]);
  return { Authorization: `Bearer ${id}`, "X-Firebase-AppCheck": check.token };
}

/** A town or city from Google Maps: "Nashville" in "TN, USA". */
export interface City {
  name: string;
  region: string;
}

/**
 * Town and city search for an artist's or fan's location, through the citySearch Cloud Function.
 * Only cities come back, never street addresses or coordinates, so artists and fans never share
 * where they live.
 */
export async function searchCities(q: string): Promise<City[]> {
  const query = q.trim();
  if (query.length < 2) return [];
  const d = await call<{ cities?: unknown[] }>("citySearch", { query: query.slice(0, 100) },
    "City search isn't reachable right now. Check your connection.");
  return (d.cities ?? []).flatMap((c: any) =>
    typeof c?.name === "string" && c.name.trim() ? [{ name: c.name.slice(0, 80), region: String(c.region ?? "") }] : []);
}

/** Cards loaded this session, in memory only, for half an hour. */
const detailsCache = new Map<string, { details: PlaceDetails; at: number }>();

async function cachedDetails(kind: "id" | "venueId", value: string): Promise<PlaceDetails> {
  const saved = Places.detailsSaved(kind === "id" ? value : undefined, kind === "venueId" ? value : undefined);
  if (saved) return saved;
  const details = await Places.detailsBy({ [kind]: value });
  detailsCache.set(`${kind}:${value}`, { details, at: Date.now() });
  if (detailsCache.size > 200) detailsCache.delete(detailsCache.keys().next().value!);
  return details;
}

export const Places = {
  /** Places matching a name or address. With `near`, ones around there come first. */
  async search(q: string, near?: [number, number] | null): Promise<Place[]> {
    const query = q.trim();
    if (query.length < 2) return [];
    const d = await call<{ places?: unknown[] }>("placesSearch", {
      query: query.slice(0, 200),
      ...(near ? { near: { latitude: near[0], longitude: near[1] } } : {}),
    }, "Map search isn't reachable right now. Check your connection.");
    return (d.places ?? []).flatMap((p: any) =>
      typeof p?.latitude === "number" && typeof p?.longitude === "number"
        ? [{ name: String(p.name ?? ""), address: String(p.address ?? ""), city: String(p.city ?? ""), latitude: p.latitude, longitude: p.longitude }]
        : []);
  },

  /** Music venues, bars, clubs and theaters within `radiusMiles` (0.5 to 30) of a spot, most popular first. */
  async nearby(center: [number, number], radiusMiles: number): Promise<NearbyPlace[]> {
    const d = await call<{ places?: unknown[] }>("placesNearby", {
      center: { latitude: center[0], longitude: center[1] }, radiusMiles,
    }, "Map search isn't reachable right now. Check your connection.");
    return (d.places ?? []).flatMap((p: any) =>
      typeof p?.latitude === "number" && typeof p?.longitude === "number"
        ? [{
          id: String(p.id ?? ""), name: String(p.name ?? ""), address: String(p.address ?? ""), type: String(p.type ?? ""),
          latitude: p.latitude, longitude: p.longitude, mapsURL: String(p.mapsURL ?? ""),
        }]
        : []);
  },

  /** Every bar, club, music venue, theater and event space in a map area (up to about a big city
   * across), through the placesInArea function, which searches the area as a grid of squares at once. */
  async inArea(north: number, south: number, east: number, west: number): Promise<NearbyPlace[]> {
    const clamp = (v: number) => Math.max(-85, Math.min(85, v));
    const d = await call<{ places?: unknown[] }>("placesInArea", { north: clamp(north), south: clamp(south), east: wrap(east), west: wrap(west) },
      "Couldn't load bars and clubs here. Check your connection.");
    return (d.places ?? []).flatMap((p: any) =>
      typeof p?.id === "string" && p.id && typeof p?.latitude === "number" && typeof p?.longitude === "number"
        ? [{
          id: p.id, name: String(p.name ?? ""), address: String(p.address ?? ""), type: String(p.type ?? ""),
          latitude: p.latitude, longitude: p.longitude, mapsURL: String(p.mapsURL ?? ""),
        }]
        : []);
  },

  /** What the venue map's tapped-pin card shows about a Google place, from the placeDetails function. */
  details(id: string): Promise<PlaceDetails> { return cachedDetails("id", id); },

  /** For an unclaimed venue page: the server finds its Google place (once) and returns its details. */
  detailsForVenue(venueId: string): Promise<PlaceDetails> { return cachedDetails("venueId", venueId); },

  /** A card loaded in the last half hour, so opening it again shows at once (null if not). */
  detailsSaved(id?: string, venueId?: string): PlaceDetails | null {
    const key = id ? `id:${id}` : venueId ? `venueId:${venueId}` : "";
    const hit = key ? detailsCache.get(key) : undefined;
    return hit && Date.now() - hit.at < 30 * 60 * 1000 ? hit.details : null;
  },

  /** From the map's server (mapTiles' /details, the same as placeDetails), which is always running,
   *  so the card never waits a few seconds for a server to start. Signed in like the map squares. */
  async detailsBy(args: Record<string, string>): Promise<PlaceDetails> {
    let r: Response;
    try {
      r = await fetch(`${TILES}/details?${new URLSearchParams(args)}`, { headers: await tileHeaders() });
    } catch {
      throw new MarketError("Couldn't load this place. Check your connection.");
    }
    const d: Record<string, any> = await r.json().catch(() => ({}));
    if (!r.ok) throw new MarketError(typeof d.error === "string" && d.error ? d.error : "Couldn't load this place. Check your connection.");
    const s = (k: string) => (typeof d[k] === "string" ? d[k] : "");
    const list = (k: string): string[] => (Array.isArray(d[k]) ? d[k].filter((x: unknown) => typeof x === "string") : []);
    return {
      name: s("name"), type: s("type"), address: s("address"), phone: s("phone"), website: s("website"), mapsURL: s("mapsURL"),
      rating: typeof d.rating === "number" ? d.rating : null, ratingCount: typeof d.ratingCount === "number" ? d.ratingCount : 0,
      price: s("price"), openNow: typeof d.openNow === "boolean" ? d.openNow : null, hours: list("hours"), about: s("about"),
      whatPeopleSay: s("whatPeopleSay"), music: list("music"), performers: list("performers"), djStyles: list("djStyles"),
      reviews: (Array.isArray(d.reviews) ? d.reviews : []).flatMap((r: any) => typeof r?.text === "string" && r.text
        ? [{ author: String(r.author ?? "A Google user"), rating: typeof r.rating === "number" ? r.rating : null, when: String(r.when ?? ""), text: r.text }]
        : []),
      photos: (Array.isArray(d.photos) ? d.photos : []).flatMap((p: any) =>
        typeof p?.url === "string" && p.url.startsWith("https://") ? [{ url: p.url, by: String(p.by ?? "") }] : []),
    };
  },

  /** Driving distance in miles between two points. */
  async drivingMiles(from: [number, number], to: [number, number]): Promise<number> {
    const d = await call<{ miles?: number }>("drivingMiles", {
      from: { latitude: from[0], longitude: from[1] }, to: { latitude: to[0], longitude: to[1] },
    }, "Couldn't reach Google Maps. Check your connection.");
    if (typeof d.miles !== "number") throw new MarketError("No driving route found.");
    return d.miles;
  },

  /**
   * One map tile as an object URL for an <img> (revoke it when the tile goes away), or null where
   * Google has no map (open ocean at high zoom). The browser's HTTP cache keeps tiles as long as
   * Google's Cache-Control allows.
   */
  async tile(z: number, x: number, y: number, signal?: AbortSignal): Promise<string | null> {
    const r = await fetch(`${TILES}/${z}/${x}/${y}?style=${STYLE}&v=${STYLE_VERSION}`, { headers: await tileHeaders(), signal });
    if (r.status === 404) return null;
    if (!r.ok) throw new MarketError(r.status === 429 ? "Too many map requests. Wait a few minutes." : "The map isn't loading right now.");
    return URL.createObjectURL(await r.blob());
  },

  /** Google's data credit for the area on screen ("Map data ©2026 Google"), shown under the map. */
  async attribution(zoom: number, north: number, south: number, east: number, west: number): Promise<string> {
    const clamp = (v: number, lim: number) => Math.max(-lim, Math.min(lim, v));
    const q = new URLSearchParams({
      style: STYLE,
      zoom: String(Math.max(0, Math.min(22, Math.round(zoom)))),
      north: String(clamp(north, 89.9)), south: String(clamp(south, 89.9)),
      east: String(clamp(east, 180)), west: String(clamp(west, 180)),
    });
    const r = await fetch(`${TILES}/viewport?${q}`, { headers: await tileHeaders() });
    if (!r.ok) return "";
    const d = await r.json().catch(() => ({}));
    return typeof d.copyright === "string" ? d.copyright : "";
  },
};
