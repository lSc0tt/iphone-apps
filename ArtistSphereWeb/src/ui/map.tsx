// Discover's venue map: Artist Sphere venues as pink pins, and "Search this area" for music venues,
// bars and clubs on Google Maps (gray pins). Drawn with Leaflet from Google roadmap tiles that come
// through the mapTiles function (data/places.ts), so no Google key is ever in the page. Loaded only
// when someone opens the map, so Leaflet isn't in the main bundle.

import { useEffect, useRef, useState } from "preact/hooks";
import L from "leaflet";
import "leaflet/dist/leaflet.css";
import { Building2, ExternalLink, MapPin, Search, X } from "lucide-preact";
import { type VenueProfile, venueKindLabel } from "../logic/market";
import { type LatLon, sameSpot, searchRadiusMiles, withoutListed, wrapLon } from "../logic/maps";
import { type NearbyPlace, Places } from "../data/places";
import { friendly, quietly } from "../data/backend";
import { Avatar, Button, Spinner, openURL } from "./kit";

const US: LatLon = [39.5, -98.35];

/** Leaflet tiles fetched with the signed-in user's tokens (an <img> can't send headers itself). */
const GoogleTiles = L.GridLayer.extend({
  createTile(coords: L.Coords, done: (err: Error | null, tile: HTMLElement) => void) {
    const img = document.createElement("img");
    img.alt = "";
    img.setAttribute("role", "presentation");
    const n = 2 ** coords.z;
    const x = ((coords.x % n) + n) % n;
    if (coords.y < 0 || coords.y >= n) { setTimeout(() => done(null, img), 0); return img; }
    const abort = new AbortController();
    (img as any)._abort = abort;
    Places.tile(coords.z, x, coords.y, abort.signal)
      .then((url) => {
        if (url) { img.onload = () => done(null, img); img.onerror = () => done(null, img); img.src = url; (img as any)._url = url; }
        else done(null, img);
      })
      .catch((e) => { if (!abort.signal.aborted) done(e instanceof Error ? e : new Error("tile"), img); });
    return img;
  },
});

type Selected = { venue: VenueProfile } | { place: NearbyPlace } | null;

export default function VenueMap({ venues, city, onOpenVenue }: {
  venues: VenueProfile[];
  /** The person's city, to start the map there. */
  city: string;
  onOpenVenue: (v: VenueProfile) => void;
}) {
  const box = useRef<HTMLDivElement>(null);
  const map = useRef<L.Map | null>(null);
  const venueLayer = useRef<L.LayerGroup | null>(null);
  const googleLayer = useRef<L.LayerGroup | null>(null);
  const [selected, setSelected] = useState<Selected>(null);
  const [google, setGoogle] = useState<NearbyPlace[]>([]);
  const googleNow = useRef<NearbyPlace[]>([]);
  googleNow.current = google;
  const [searching, setSearching] = useState(false);
  const [moved, setMoved] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [credit, setCredit] = useState("");

  // The map, once.
  useEffect(() => {
    const m = L.map(box.current!, { zoomControl: true, attributionControl: false, minZoom: 3, maxZoom: 19, worldCopyJump: true })
      .setView(US, 4);
    new (GoogleTiles as any)({ tileSize: 256, maxZoom: 19, keepBuffer: 1 }).on("tileunload", (e: L.TileEvent) => {
      const img = e.tile as any;
      img._abort?.abort();
      if (img._url) URL.revokeObjectURL(img._url);
    }).on("tileerror", (e: L.TileErrorEvent) => setError(friendly((e as any).error))).addTo(m);
    venueLayer.current = L.layerGroup().addTo(m);
    googleLayer.current = L.layerGroup().addTo(m);
    map.current = m;

    // Google's data credit for what's on screen, after the map settles.
    let timer = 0;
    const onMove = () => {
      setMoved(true);
      clearTimeout(timer);
      timer = window.setTimeout(() => {
        const b = m.getBounds();
        void quietly(() => Places.attribution(m.getZoom(), b.getNorth(), b.getSouth(), wrapLon(b.getEast()), wrapLon(b.getWest())))
          .then((c) => { if (c != null) setCredit(c); });
      }, 500);
    };
    m.on("moveend", onMove);
    m.on("click", () => setSelected(null));
    onMove();
    // The map's box can change size (sidebar, window); Leaflet needs telling.
    const ro = new ResizeObserver(() => m.invalidateSize());
    ro.observe(box.current!);
    return () => { clearTimeout(timer); ro.disconnect(); m.remove(); map.current = null; };
  }, []);

  // Start where the person is: their city's venues, else the city itself, else every venue.
  useEffect(() => {
    const m = map.current;
    if (!m) return;
    const pinned = venues.filter((v) => v.latitude != null && v.longitude != null);
    const here = city.trim().toLowerCase();
    const local = here ? pinned.filter((v) => v.city.trim().toLowerCase() === here) : [];
    const fit = (list: VenueProfile[]) => m.fitBounds(L.latLngBounds(list.map((v) => [v.latitude!, v.longitude!])).pad(0.3), { maxZoom: 13 });
    if (local.length > 0) fit(local);
    else if (here) {
      void quietly(() => Places.search(city)).then((r) => {
        if (r && r[0]) m.setView([r[0].latitude, r[0].longitude], 12);
        else if (pinned.length > 0) fit(pinned);
      });
    } else if (pinned.length > 0) fit(pinned);
    // Only on first load; after that the person moves the map themselves.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [venues.length > 0]);

  // Artist Sphere venues: pink pins.
  useEffect(() => {
    const layer = venueLayer.current;
    if (!layer) return;
    layer.clearLayers();
    for (const v of venues) {
      if (v.latitude == null || v.longitude == null) continue;
      L.marker([v.latitude, v.longitude], {
        icon: L.divIcon({ className: "map-pin listed", html: "<i></i>", iconSize: [26, 26], iconAnchor: [13, 31] }),
        title: v.name, keyboard: true, riseOnHover: true, zIndexOffset: 1000,
      }).on("click", (e) => {
        L.DomEvent.stopPropagation(e);
        // An unclaimed page (made from public listings) opens Google's card for the same place, as
        // before the page existed.
        const match = v.unclaimed ? googleNow.current.find((p) => sameSpot(p, v)) : undefined;
        setSelected(match ? { place: match } : { venue: v });
      }).addTo(layer);
    }
  }, [venues]);

  // Google places: small gray pins.
  useEffect(() => {
    const layer = googleLayer.current;
    if (!layer) return;
    layer.clearLayers();
    for (const p of withoutListed(google, venues)) {
      L.marker([p.latitude, p.longitude], {
        icon: L.divIcon({ className: "map-pin google", html: "<i></i>", iconSize: [18, 18], iconAnchor: [9, 22] }),
        title: p.name, keyboard: true, riseOnHover: true,
      }).on("click", (e) => { L.DomEvent.stopPropagation(e); setSelected({ place: p }); }).addTo(layer);
    }
  }, [google, venues]);

  async function searchArea() {
    const m = map.current;
    if (!m || searching) return;
    if (m.getZoom() < 9) { setError("Zoom in to a town or city first."); return; }
    setSearching(true);
    setError(null);
    try {
      const c = m.getCenter();
      const b = m.getBounds();
      const center: LatLon = [c.lat, wrapLon(c.lng)];
      const found = await Places.nearby(center, searchRadiusMiles(center, b.getNorth(), wrapLon(b.getEast())));
      setGoogle(found);
      setMoved(false);
      if (found.length === 0) setError("No music venues, bars or clubs found here on Google Maps.");
    } catch (e) {
      setError(friendly(e));
    }
    setSearching(false);
  }

  return (
    <div class="venue-map">
      <div class="map-box" ref={box} role="application" aria-label="Map of venues" />
      <div class="map-top">
        {moved && (
          <button class="map-chip" onClick={searchArea} disabled={searching}>
            {searching ? <Spinner small /> : <Search size={16} />} Search this area
          </button>
        )}
      </div>
      <div class="map-credit">
        <img src={`${import.meta.env.BASE_URL}google-maps-logo.svg`} alt="Google Maps" height={18} />
        {credit && <span>{credit}</span>}
      </div>
      {error && <div class="map-error" role="status">{error}</div>}
      {selected && (
        <div class="map-card card">
          <button class="icon-btn map-card-close" aria-label="Close" onClick={() => setSelected(null)}><X size={18} /></button>
          {"venue" in selected ? (
            <>
              <div class="row-plain map-card-head">
                <Avatar url={selected.venue.photoURL} name={selected.venue.name} size={44} />
                <span class="grow">
                  <b>{selected.venue.name}</b>
                  <small class="muted block">{[venueKindLabel(selected.venue.kind), selected.venue.city].filter(Boolean).join(" · ")}</small>
                </span>
              </div>
              <Button icon={<Building2 size={16} />} onClick={() => onOpenVenue(selected.venue)}>View venue</Button>
            </>
          ) : (
            <>
              <b class="map-card-head">{selected.place.name}</b>
              <small class="muted">{[selected.place.type, selected.place.address].filter(Boolean).join(" · ")}</small>
              <small class="muted row-plain"><MapPin size={12} /> On Google Maps, not on Artist Sphere yet</small>
              {selected.place.mapsURL && (
                <Button kind="secondary" icon={<ExternalLink size={16} />} onClick={() => openURL(selected.place.mapsURL)}>Open in Google Maps</Button>
              )}
            </>
          )}
        </div>
      )}
    </div>
  );
}
