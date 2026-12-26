// Discover's venue map, the same as the iPhone VenueMapView: Google map tiles in the black-and-pink
// "venues" style (through the mapTiles function, data/places.ts, so no Google key is in the page),
// every Artist Sphere venue plus the bars, clubs, music venues, theaters and event spaces on screen
// (placesInArea, loaded on their own once the map settles), as laser cyan dots, acid lime where you
// have an upcoming booked gig. Tapping a pin opens its card (VenuePinCard). Drawn with Leaflet, which
// loads only when someone opens the map, so it isn't in the main bundle.

import { useEffect, useMemo, useRef, useState } from "preact/hooks";
import L from "leaflet";
import "leaflet/dist/leaflet.css";
import { Building2, CalendarCheck, ChevronDown, ChevronUp, ExternalLink, Globe, Phone, Star, X } from "lucide-preact";
import { type VenueProfile, venueKindLabel } from "../logic/market";
import { gigStatus } from "../logic/gigs";
import { type LatLon, mapIndex, milesBetween, wrapLon } from "../logic/maps";
import { type NearbyPlace, type PlaceDetails, Places, hoursToday } from "../data/places";
import { friendly, quietly } from "../data/backend";
import { BookingsModel } from "../data/market";
import { GigStore } from "../data/gigstore";
import { Session } from "../data/session";
import { useStores } from "../data/store";
import { Spinner, confirmDialog, notice, openURL } from "./kit";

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

/** A name boiled down for matching ("The Basement East" and "Basement East" match). */
const nameKey = (s: string) => s.toLowerCase().replace(/^the /, "").replace(/[^\p{L}\p{N}]/gu, "");

interface Pin { key: string; name: string; at: LatLon; booked: boolean; listed: boolean }

export default function VenueMap({ venues, city, onOpenVenue, onAskToBook }: {
  venues: VenueProfile[];
  /** The person's city, to start the map there. */
  city: string;
  onOpenVenue: (v: VenueProfile) => void;
  /** An artist asking an Artist Sphere venue for a gig (the "Ask to play" form). */
  onAskToBook?: (v: VenueProfile) => void;
}) {
  useStores(BookingsModel.all, GigStore.gigs);
  const box = useRef<HTMLDivElement>(null);
  const map = useRef<L.Map | null>(null);
  const pinLayer = useRef<L.LayerGroup | null>(null);
  /** The tapped pin: the one real marker, over the dots. */
  const picked = useRef<L.Marker | null>(null);
  const [selection, setSelection] = useState<string | null>(null);
  const [google, setGoogle] = useState<NearbyPlace[]>([]);
  const searched = useRef<L.LatLngBounds[]>([]);
  const busy = useRef(false);
  const [searching, setSearching] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [credit, setCredit] = useState("");

  const pinned = venues.filter((v) => v.latitude != null && v.longitude != null);

  // Whenever the map settles: every bar, club, music venue and event space on screen plus a margin
  // (one search per new area: each costs money past Google's free monthly allowance), unless zoomed
  // in a lot further, where a closer look can show more.
  async function lookAround(m: L.Map) {
    const visible = m.getBounds();
    // Wider than a big metro area: too many places for one look.
    if (visible.getNorth() - visible.getSouth() >= 1.0 || busy.current) return;
    const width = visible.getEast() - visible.getWest();
    if (searched.current.some((r) => r.contains(visible) && r.getEast() - r.getWest() < width * 3)) return;
    const area = visible.pad(0.25);
    busy.current = true;
    setSearching(true);
    try {
      const found = await Places.inArea(area.getNorth(), area.getSouth(), area.getEast(), area.getWest());
      searched.current.push(area);
      setGoogle((old) => {
        const byID = new Map(old.map((p) => [p.id, p]));
        for (const p of found) byID.set(p.id, p);
        return [...byID.values()].slice(0, 2000);
      });
      setError(null);
    } catch (e) {
      setError(friendly(e));
    }
    busy.current = false;
    setSearching(false);
  }

  // The map, once.
  useEffect(() => {
    const m = L.map(box.current!, { zoomControl: true, attributionControl: false, minZoom: 3, maxZoom: 19, worldCopyJump: true })
      .setView(US, 4);
    new (GoogleTiles as any)({ tileSize: 256, maxZoom: 19, keepBuffer: 4 }).on("tileunload", (e: L.TileEvent) => {
      const img = e.tile as any;
      img._abort?.abort();
      if (img._url) URL.revokeObjectURL(img._url);
    }).on("tileerror", (e: L.TileErrorEvent) => setError(friendly((e as any).error))).addTo(m);
    pinLayer.current = L.layerGroup().addTo(m);
    map.current = m;

    // Google's data credit, and the places on screen, after the map settles.
    let timer = 0;
    const onMove = () => {
      clearTimeout(timer);
      timer = window.setTimeout(() => {
        const b = m.getBounds();
        void quietly(() => Places.attribution(m.getZoom(), b.getNorth(), b.getSouth(), wrapLon(b.getEast()), wrapLon(b.getWest())))
          .then((c) => { if (c != null) setCredit(c); });
        void lookAround(m);
      }, 250);
    };
    m.on("moveend", onMove);
    m.on("click", () => setSelection(null));
    onMove();
    // The map's box can change size (sidebar, window); Leaflet needs telling.
    const ro = new ResizeObserver(() => m.invalidateSize());
    ro.observe(box.current!);
    return () => { clearTimeout(timer); ro.disconnect(); m.remove(); map.current = null; };
  }, []);

  useEffect(() => {
    if (!error) return;
    const t = setTimeout(() => setError(null), 5000);
    return () => clearTimeout(t);
  }, [error]);

  // Start where the person is: their city's venues, else the city itself, else every venue.
  useEffect(() => {
    const m = map.current;
    if (!m) return;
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

  // Booked pins: accepted Artist Sphere bookings still to come, plus confirmed gigs in the gig tracker
  // matched to a pin by name and place (a similar name within about 160 m, or any gig within 40 m).
  const today = new Date(); today.setHours(0, 0, 0, 0);
  const bookedIDs = new Set(BookingsModel.all.get()
    .filter((b) => b.status === "accepted" && b.date >= today && (b.artistId === Session.me || b.venueId === Session.me))
    .map((b) => b.venueId));
  const spots = GigStore.gigs.get()
    .filter((g) => gigStatus(g) === "CONFIRMED" && g.date >= today.getTime() && g.latitude != null && g.longitude != null)
    .map((g) => ({ key: nameKey(g.venueName), at: [g.latitude!, g.longitude!] as LatLon }));
  const hasBookedGig = (name: string, at: LatLon) => {
    const k = nameKey(name);
    return spots.some((s) => {
      const miles = milesBetween(at, s.at);
      return miles < 0.025 || (miles < 0.1 && !!k && !!s.key && (k.includes(s.key) || s.key.includes(k)));
    });
  };
  // An unclaimed page whose business is among the Google places loaded shows as that Google pin, so
  // tapping it opens Google's card with the photo, reviews and hours (and there's one pin, not two).
  // Worked out once each time the venues or Google places change, not on every redraw.
  const index = useMemo(() => mapIndex(pinned, google), [venues, google]);
  const twin = (v: VenueProfile) => index.twin.get(v.id);
  const shownVenues = index.pinned;
  const pins: Pin[] = [
    ...index.unlisted.map((p) => ({ key: `g:${p.id}`, name: p.name, at: [p.latitude, p.longitude] as LatLon, booked: hasBookedGig(p.name, [p.latitude, p.longitude]), listed: false })),
    ...shownVenues.map((v) => {
      const at: LatLon = [v.latitude!, v.longitude!];
      return { key: `as:${v.id}`, name: v.name, at, booked: bookedIDs.has(v.id) || hasBookedGig(v.name, at), listed: true };
    }),
  ];
  const pinsKey = pins.map((p) => `${p.key}${p.booked ? "*" : ""}`).join("|");

  // The pins: dots with a black ring (cyan, or lime where booked), all drawn on one canvas rather than
  // an element per pin (hundreds of those made dragging and zooming stutter), and only redrawn when
  // the pins change, not when one is tapped. Later dots are drawn on top: Google places, then Artist
  // Sphere venues, then booked ones.
  const byKey = useMemo(() => new Map(pins.map((p) => [p.key, p])), [pinsKey]);
  useEffect(() => {
    const layer = pinLayer.current;
    if (!layer) return;
    layer.clearLayers();
    const canvas = L.canvas({ padding: 0.5, tolerance: 8 });
    const order = (p: Pin) => (p.booked ? 2 : 0) + (p.listed ? 1 : 0);
    for (const p of [...pins].sort((a, b) => order(a) - order(b))) {
      L.circleMarker(p.at, {
        renderer: canvas, radius: 8.75, weight: 2.5, color: "#000", opacity: 1,
        fillColor: p.booked ? "#C6FF1A" : "#00E5FF", fillOpacity: 1,
      }).on("click", (e) => { L.DomEvent.stopPropagation(e); setSelection(p.key); }).addTo(layer);
      L.circleMarker(p.at, { renderer: canvas, radius: 3, stroke: false, fillColor: "#fff", fillOpacity: 1, interactive: false }).addTo(layer);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [pinsKey]);

  // The tapped pin: bigger, with its name over it.
  useEffect(() => {
    picked.current?.remove();
    picked.current = null;
    const m = map.current;
    const p = selection ? byKey.get(selection) : undefined;
    if (!m || !p) return;
    picked.current = L.marker(p.at, {
      icon: L.divIcon({ className: `map-dot${p.booked ? " booked" : ""} selected`, html: "<i></i>", iconSize: [46, 46], iconAnchor: [23, 23] }),
      title: p.name, keyboard: false, interactive: false, zIndexOffset: 3000,
    }).addTo(m);
    picked.current.bindTooltip((p.booked ? "Booked · " : "") + p.name, { permanent: true, direction: "top", offset: [0, -22], className: "map-name" }).openTooltip();
  }, [selection, byKey]);

  // The tapped pin's card. An unclaimed page (made from public listings) shows Google's card for the
  // same place, with its photos, reviews and hours, as before the page existed.
  const pin = selection ? byKey.get(selection) : undefined;
  const venue = selection?.startsWith("as:") ? pinned.find((v) => `as:${v.id}` === selection) : undefined;
  const match = venue ? twin(venue) : undefined;
  const place = match ?? (selection?.startsWith("g:") ? google.find((p) => `g:${p.id}` === selection) : undefined);

  return (
    <div class="venue-map">
      <div class="map-box" ref={box} role="application" aria-label="Map of venues" />
      <div class="map-top">
        {error ? <div class="map-error" role="status">{error}</div> : searching && <span class="map-spinner"><Spinner small /></span>}
      </div>
      <div class="map-credit">
        <img src={`${import.meta.env.BASE_URL}google-maps-logo.svg`} alt="Google Maps" height={18} />
        {credit && <span>{credit}</span>}
      </div>
      {selection && (place || venue) && (
        <div class="pin-card" role="dialog" aria-label={place?.name ?? venue?.name}>
          <button class="icon-btn pin-card-close" aria-label="Close" onClick={() => setSelection(null)}><X size={18} /></button>
          {place
            ? <VenuePinCard key={place.id} title={place.name} subtitle={place.type} booked={pin?.booked ?? false} googleID={place.id} />
            : venue!.unclaimed
              // An unclaimed page whose Google place isn't loaded (zoomed out): Google's card all the same,
              // found by the server from the page (and kept on it, so next time it's one step).
              ? <VenuePinCard key={venue!.id} title={venue!.name} subtitle={venueKindLabel(venue!.kind)} booked={pin?.booked ?? false}
                googleID={venue!.googlePlaceId ?? undefined} lookupVenueID={venue!.googlePlaceId ? undefined : venue!.id} />
              : <VenuePinCard key={venue!.id} title={venue!.name} subtitle={venueKindLabel(venue!.kind)} booked={pin?.booked ?? false} venue={venue}
              onOpenVenue={(v) => { setSelection(null); onOpenVenue(v); }}
              onAskToBook={onAskToBook && ((v) => { setSelection(null); onAskToBook(v); })} />}
        </div>
      )}
    </div>
  );
}

/**
 * The card for a tapped pin, the same as the iPhone VenuePinCard: the photo, open now / closed and
 * booked badges, the kind and price in pink capitals, the rating, name and address, the kinds of music
 * as outlined cyan chips, who plays here, about, what people say, Google's latest reviews, today's
 * hours (tap for the week), and Open in Google Maps / Call / Website. Artist Sphere venues show their
 * profile's photo, genres and details with View venue.
 */
function VenuePinCard({ title, subtitle, booked, googleID, lookupVenueID, venue, onOpenVenue, onAskToBook }: {
  title: string; subtitle: string; booked: boolean; googleID?: string;
  /** An unclaimed venue page whose Google place the server should find (when googleID is missing). */
  lookupVenueID?: string;
  venue?: VenueProfile; onOpenVenue?: (v: VenueProfile) => void; onAskToBook?: (v: VenueProfile) => void;
}) {
  // A card opened in the last half hour shows at once.
  const [details, setDetails] = useState<PlaceDetails | null>(() => Places.detailsSaved(googleID, lookupVenueID));
  const [problem, setProblem] = useState<string | null>(null);
  const [showWeek, setShowWeek] = useState(false);
  useEffect(() => {
    if (details) return;
    if (googleID) Places.details(googleID).then(setDetails, (e) => setProblem(friendly(e)));
    else if (lookupVenueID) Places.detailsForVenue(lookupVenueID).then(setDetails, (e) => setProblem(friendly(e)));
  }, [googleID, lookupVenueID]);
  const fromGoogle = !!(googleID || lookupVenueID);
  const d = details;

  const photo = venue
    ? [venue.photoURL, ...(venue.portfolio ?? []).filter((w) => w.kind !== "video").map((w) => w.url)].find((u) => u.startsWith("https://"))
    : d?.photos[0]?.url;
  const photoBy = venue ? "" : d?.photos[0]?.by ?? "";
  const kind = venue ? venueKindLabel(venue.kind) : d?.type || subtitle;
  const line = d?.address || (venue ? [venue.address, venue.city].filter(Boolean).join(", ") : "");
  const phone = venue?.phone ?? d?.phone ?? "";
  const website = venue?.website ?? d?.website ?? "";
  const phoneLink = phone ? `tel:${phone.replace(/[^\d+]/g, "")}` : "";
  const websiteLink = website ? (website.startsWith("http") ? website : `https://${website}`) : "";
  // Artists get "Ask to book" on every venue card. An Artist Sphere venue opens the same form as
  // "Ask to play here" on its page; a place that isn't on the app says so and offers its phone or site.
  const canAsk = Session.role === "artist";
  const askToBook = async () => {
    if (venue) { onAskToBook?.(venue); return; }
    const head = `${d?.name || title} isn't on Artist Sphere yet`;
    if (phoneLink && await confirmDialog(head, "Booking requests open once the venue joins. Until then, ask them directly.", "Call", false)) window.location.href = phoneLink;
    else if (!phoneLink && websiteLink && await confirmDialog(head, "Booking requests open once the venue joins. Until then, ask them directly.", "Website", false)) openURL(websiteLink);
    else if (!phoneLink && !websiteLink) await notice("Booking requests open once the venue joins. Google doesn't list a phone number or website for it.", head);
  };
  const chips = (items: string[], color: "cyan" | "pink") => (
    <div class={`pin-chips ${color}`}>{items.map((i) => <span><i />{i}</span>)}</div>
  );

  return (
    <div class="pin-body">
      {photo ? (
        <div class="pin-photo">
          <img src={photo} alt="" loading="lazy" />
          {photoBy && <span>Photo: {photoBy}</span>}
        </div>
      ) : fromGoogle && !d && !problem && <div class="pin-photo loading"><Spinner /></div>}

      <div class="pin-head">
        <div class="pin-line">
          {booked && <b class="pin-badge lime">BOOKED</b>}
          {d?.openNow === true && <b class="pin-badge cyan">OPEN NOW</b>}
          {d?.openNow === false && <b class="pin-badge outline">CLOSED</b>}
          <span class="pin-kind">{[kind, d?.price ?? ""].filter(Boolean).join(" · ").toUpperCase()}</span>
          {d?.rating != null && (
            <span class="pin-rating"><Star size={13} fill="currentColor" /> {d.rating.toFixed(1)}{d.ratingCount > 0 && <small> ({d.ratingCount.toLocaleString()})</small>}</span>
          )}
        </div>
        <h2>{d?.name || title}</h2>
        {line && <p class="muted">{line}</p>}
      </div>

      {venue ? (
        <>
          <section><h3>MUSIC</h3>{venue.genres.length ? chips(venue.genres, "cyan") : <p class="muted">This venue hasn't listed its music yet.</p>}</section>
          {venue.about && <section><h3>ABOUT</h3><p class="clamp6">{venue.about}</p></section>}
          {(() => {
            const facts = [venue.capacity > 0 ? `Holds ${venue.capacity}` : "", venue.hours, venue.typicalPay ? `Pays ${venue.typicalPay}` : ""].filter(Boolean);
            return facts.length > 0 && <section><h3>DETAILS</h3>{facts.map((f) => <p class="muted">{f}</p>)}</section>;
          })()}
        </>
      ) : problem ? (
        <p class="muted small">{problem}</p>
      ) : d && (
        <>
          <section>
            <h3>MUSIC</h3>
            {d.music.length ? (
              <>{chips(d.music, "cyan")}<small class="muted faint">From what Google and its reviewers say about this place.</small></>
            ) : <p class="muted">Google doesn't say what kind of music plays here yet.</p>}
          </section>
          {d.performers.length > 0 && (
            <section><h3>WHO PLAYS HERE</h3>{chips(d.performers.map((p) => (p === "DJs" && d.djStyles.length ? `DJs: ${d.djStyles.join(", ")}` : p)), "pink")}</section>
          )}
          {d.about && <section><h3>ABOUT</h3><p>{d.about}</p></section>}
          {d.whatPeopleSay && <section><h3>WHAT PEOPLE SAY</h3><p class="muted">{d.whatPeopleSay}</p></section>}
          {d.reviews.length > 0 && (
            <section>
              <h3>REVIEWS</h3>
              {d.reviews.map((r) => (
                <div class="pin-review">
                  <div class="pin-line"><b class="ellipsis">{r.author}</b>{r.rating != null && <span class="accent small">{"★".repeat(Math.max(0, Math.min(5, r.rating)))}</span>}<span class="grow" /><small class="muted">{r.when}</small></div>
                  <p class="muted clamp6">{r.text}</p>
                </div>
              ))}
            </section>
          )}
          {d.hours.length > 0 && (
            <section>
              <h3>HOURS</h3>
              <button class="pin-hours" onClick={() => setShowWeek(!showWeek)} aria-expanded={showWeek}>
                <span class="grow">{hoursToday(d) ? `Today: ${hoursToday(d)}` : "This week"}</span>
                {showWeek ? <ChevronUp size={16} /> : <ChevronDown size={16} />}
              </button>
              {showWeek && d.hours.map((h) => <small class="muted block">{h}</small>)}
            </section>
          )}
        </>
      )}

      <div class="pin-buttons">
        {canAsk && <button class="btn primary" onClick={() => void askToBook()}><CalendarCheck size={18} /> Ask to book</button>}
        {venue ? (
          <button class={"btn " + (canAsk ? "outline" : "primary")} onClick={() => onOpenVenue?.(venue)}><Building2 size={18} /> View venue</button>
        ) : d?.mapsURL && (
          <button class={"btn " + (canAsk ? "outline" : "primary")} onClick={() => openURL(d.mapsURL)}><ExternalLink size={18} /> Open in Google Maps</button>
        )}
        <div class="two">
          {phoneLink && <a class="btn outline" href={phoneLink}><Phone size={18} /> Call</a>}
          {websiteLink && <button class="btn outline" onClick={() => openURL(websiteLink)}><Globe size={18} /> Website</button>}
        </div>
      </div>
      {fromGoogle && <small class="muted faint center">Place details and photos from Google</small>}
    </div>
  );
}
