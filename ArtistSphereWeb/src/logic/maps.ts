// Map math for Discover's venue map: distances, how wide "Search this area" looks, and leaving out
// Google places that are already Artist Sphere venues. The same as logic/Maps.kt on Android.

export type LatLon = [number, number];

const EARTH_MILES = 3958.8;
const rad = (d: number) => (d * Math.PI) / 180;

/** Straight-line miles between two points. */
export function milesBetween(a: LatLon, b: LatLon): number {
  const dLat = rad(b[0] - a[0]);
  const dLon = rad(b[1] - a[1]);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a[0])) * Math.cos(rad(b[0])) * Math.sin(dLon / 2) ** 2;
  return 2 * EARTH_MILES * Math.asin(Math.min(1, Math.sqrt(h)));
}

/**
 * The radius for a Nearby Search that covers what's on screen: from the center to the nearer edge,
 * so results land on the visible map. Between 0.5 and 30 miles (the server's limits).
 */
export function searchRadiusMiles(center: LatLon, north: number, east: number): number {
  const toEdge = Math.min(milesBetween(center, [north, center[1]]), milesBetween(center, [center[0], east]));
  return Math.max(0.5, Math.min(30, Math.round(toEdge * 10) / 10));
}

/** A longitude brought back into -180...180 (maps report more after panning around the world). */
export const wrapLon = (lon: number) => ((((lon + 180) % 360) + 360) % 360) - 180;

const nameKey = (s: string) => s.toLowerCase().replace(/^the\s+/, "").replace(/[^a-z0-9]/g, "");

/** A Google place and an Artist Sphere venue are the same spot: within a tenth of a mile, one name inside the other. */
export function sameSpot(p: { name: string; latitude: number; longitude: number }, v: { name: string; latitude: number | null; longitude: number | null }): boolean {
  if (v.latitude == null || v.longitude == null) return false;
  const a = nameKey(p.name), b = nameKey(v.name);
  return !!a && !!b && (a.includes(b) || b.includes(a)) && milesBetween([v.latitude, v.longitude], [p.latitude, p.longitude]) < 0.1;
}

/** The Google place for an unclaimed venue page: the same name (one inside the other, at least 4
 * letters) within about 1 km, nearest first. Its address-based spot can be a few hundred metres off
 * Google's, so the 160 m rule misses it. Same as the iPhone's googlePlace(for:). */
export function googleTwin<P extends { name: string; latitude: number; longitude: number }>(
  v: { name: string; latitude: number | null; longitude: number | null }, google: P[],
): P | undefined {
  if (v.latitude == null || v.longitude == null) return undefined;
  const vk = nameKey(v.name);
  if (vk.length < 4) return google.find((p) => sameSpot(p, v));
  let best: P | undefined, bestMiles = Infinity;
  for (const p of google) {
    if (Math.abs(p.latitude - v.latitude) >= 0.01 || Math.abs(p.longitude - v.longitude) >= 0.013) continue;
    const k = nameKey(p.name);
    if (k.length < 4 || !(k.includes(vk) || vk.includes(k))) continue;
    const miles = milesBetween([v.latitude, v.longitude], [p.latitude, p.longitude]);
    if (miles < 0.62 && miles < bestMiles) { best = p; bestMiles = miles; }
  }
  return best;
}

type Spot = { id: string; name: string; latitude: number; longitude: number };
type MapVenue = { id: string; name: string; latitude: number | null; longitude: number | null; unclaimed?: boolean; googlePlaceId?: string | null };

/**
 * Which Artist Sphere venue is which Google place, worked out in one pass. Claimed venues, plus
 * unclaimed pages whose Google place isn't loaded, get their own pins; the other unclaimed pages show
 * as their Google place (its own googlePlaceId, else the same name within about 1 km). Places are
 * bucketed by about a kilometre, so each venue only looks at those near it. Same as the iPhone MapIndex.
 */
export function mapIndex<V extends MapVenue, P extends Spot>(venues: V[], places: P[]) {
  const cell = (lat: number, lon: number) => `${Math.floor(lon * 100)},${Math.floor(lat * 100)}`;
  const keys = places.map((p) => nameKey(p.name));
  const grid = new Map<string, number[]>();
  places.forEach((p, i) => { const c = cell(p.latitude, p.longitude); (grid.get(c) ?? grid.set(c, []).get(c)!).push(i); });
  const near = (lat: number, lon: number) => {
    const out: number[] = [];
    const x = Math.floor(lon * 100), y = Math.floor(lat * 100);
    for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) out.push(...(grid.get(`${x + dx},${y + dy}`) ?? []));
    return out;
  };
  const byID = new Map(places.map((p, i) => [p.id, i]));
  const pinned: V[] = [];
  const twin = new Map<string, P>();
  const listed = new Set<number>();
  for (const v of venues) {
    if (v.latitude == null || v.longitude == null) continue;
    const at: LatLon = [v.latitude, v.longitude];
    const vk = nameKey(v.name);
    if (v.unclaimed) {
      const own = v.googlePlaceId ? byID.get(v.googlePlaceId) : undefined;
      if (own != null) { twin.set(v.id, places[own]); continue; }
      let best = -1, bestMiles = 0.62;
      if (vk.length >= 4) {
        for (const i of near(v.latitude, v.longitude)) {
          if (keys[i].length < 4 || !(keys[i].includes(vk) || vk.includes(keys[i]))) continue;
          const miles = milesBetween(at, [places[i].latitude, places[i].longitude]);
          if (miles < bestMiles) { best = i; bestMiles = miles; }
        }
      }
      if (best >= 0) { twin.set(v.id, places[best]); continue; }
    }
    pinned.push(v);
    for (const i of near(v.latitude, v.longitude)) {
      if (keys[i] && vk && (keys[i].includes(vk) || vk.includes(keys[i])) && milesBetween(at, [places[i].latitude, places[i].longitude]) < 0.1) listed.add(i);
    }
  }
  return { pinned, unlisted: places.filter((_, i) => !listed.has(i)), twin };
}

/**
 * Google places that aren't already on the map as an Artist Sphere venue: a Google place is the same
 * venue when it's within a tenth of a mile and one name contains the other ("The Basement East" and
 * "Basement East").
 */
export function withoutListed<P extends { name: string; latitude: number; longitude: number }>(
  google: P[],
  venues: { name: string; latitude: number | null; longitude: number | null }[],
): P[] {
  const listed = venues.flatMap((v) => (v.latitude != null && v.longitude != null ? [{ key: nameKey(v.name), at: [v.latitude, v.longitude] as LatLon }] : []));
  return google.filter((p) => {
    const key = nameKey(p.name);
    return !listed.some((v) => key && v.key && (key.includes(v.key) || v.key.includes(key)) && milesBetween(v.at, [p.latitude, p.longitude]) < 0.1);
  });
}
