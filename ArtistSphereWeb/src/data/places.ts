// Venue and address search, and driving distance, with Google Maps. The Google key never comes to
// the browser: these go through the placesSearch and drivingMiles Cloud Functions
// (firebase/functions/places.js), which add it on the server, check App Check and rate-limit.

import { MarketError, call } from "./backend";

/** A place picked from map search. */
export interface Place {
  name: string;
  address: string;
  city: string;
  latitude: number;
  longitude: number;
}

export const Places = {
  async search(q: string): Promise<Place[]> {
    const query = q.trim();
    if (query.length < 2) return [];
    const d = await call<{ places?: unknown[] }>("placesSearch", { query: query.slice(0, 200) }, "Map search isn't reachable right now. Check your connection.");
    return (d.places ?? []).flatMap((p: any) =>
      typeof p?.latitude === "number" && typeof p?.longitude === "number"
        ? [{ name: String(p.name ?? ""), address: String(p.address ?? ""), city: String(p.city ?? ""), latitude: p.latitude, longitude: p.longitude }]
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
};
