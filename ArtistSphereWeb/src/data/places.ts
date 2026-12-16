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
    const r = await fetch(`${TILES}/${z}/${x}/${y}`, { headers: await tileHeaders(), signal });
    if (r.status === 404) return null;
    if (!r.ok) throw new MarketError(r.status === 429 ? "Too many map requests. Wait a few minutes." : "The map isn't loading right now.");
    return URL.createObjectURL(await r.blob());
  },

  /** Google's data credit for the area on screen ("Map data ©2026 Google"), shown under the map. */
  async attribution(zoom: number, north: number, south: number, east: number, west: number): Promise<string> {
    const clamp = (v: number, lim: number) => Math.max(-lim, Math.min(lim, v));
    const q = new URLSearchParams({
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
