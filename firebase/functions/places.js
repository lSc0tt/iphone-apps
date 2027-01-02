// Google Maps for the apps: venue/address search, city search, music venues near a spot, driving
// distance, and the map itself (Map Tiles). Android and the web use all of these; the iPhone app
// uses mapTiles for Discover's venue map (the "venues" style) and Apple's free MapKit for the rest.
// The Google key never leaves this server: it's in Secret Manager
// (firebase functions:secrets:set GOOGLE_MAPS_KEY).
//
// The key needs these APIs turned on in Google Cloud (console.cloud.google.com → APIs & Services, in
// project giga-451c3): "Places API (New)", "Routes API" and "Map Tiles API". Restrict the key to
// just those three.
//
// Each call requires a signed-in user and App Check, checks its input and is rate-limited per user
// and per IP, because every Google request costs money past the free monthly allowance.

const { logger } = require("firebase-functions/v2");
const { onCall, onRequest, HttpsError } = require("firebase-functions/v2/https");
const { defineSecret } = require("firebase-functions/params");
const { getAuth } = require("firebase-admin/auth");
const { getAppCheck } = require("firebase-admin/app-check");
const { limiter, requireUser, WEB_ORIGINS } = require("./common");

const GOOGLE_MAPS_KEY = defineSecret("GOOGLE_MAPS_KEY");

// The Android app and the web app call these. CORS allows only Artist Sphere's own site (common.js);
// App Check proves it's the real app or site.
const callable = { enforceAppCheck: true, cors: WEB_ORIGINS, secrets: [GOOGLE_MAPS_KEY], timeoutSeconds: 15 };

const METERS_PER_MILE = 1609.344;

// Places an artist could play or a fan could see a show at: bars, clubs, music venues and spaces
// people book for events (weddings, parties). Matched on a place's MAIN type (Places API (New)
// "Table A" types), so a trampoline park that also lists "event venue" as a side type stays off the
// map; amusement-type places are excluded outright.
const VENUE_TYPES = [
  "bar", "pub", "cocktail_bar", "lounge_bar", "sports_bar", "wine_bar", "beer_garden", "brewpub",
  "night_club", "dance_hall", "karaoke", "comedy_club",
  "live_music_venue", "concert_hall", "amphitheatre", "performing_arts_theater",
  "event_venue", "wedding_venue", "banquet_hall",
];
const NOT_VENUES = [
  "amusement_center", "amusement_park", "bowling_alley", "go_karting_venue", "adventure_sports_center",
  "childrens_camp",
];
// Google's main-type filter still lets these through (stadiums, campus halls, restaurants), so they
// are excluded in the request too, and every result is checked against VENUE_TYPES afterwards.
const NOT_VENUE_MAIN_TYPES = [
  "stadium", "arena", "sports_complex", "race_course", "community_center", "convention_center",
  "auditorium", "bar_and_grill",
];

/** One Google Nearby Search per circle, all at once; the places, deduplicated, in circle order. */
async function venueSearch(circles) {
  const results = await Promise.all(circles.map((circle) => google(
    "https://places.googleapis.com/v1/places:searchNearby",
    "places.id,places.displayName,places.formattedAddress,places.location,places.primaryType,places.primaryTypeDisplayName,places.googleMapsUri",
    {
      includedPrimaryTypes: VENUE_TYPES, excludedPrimaryTypes: NOT_VENUE_MAIN_TYPES, excludedTypes: NOT_VENUES,
      maxResultCount: 20, rankPreference: "POPULARITY", languageCode: "en",
      locationRestriction: { circle },
    },
  ).catch((e) => ({ failed: e }))));
  if (results.every((d) => d.failed)) throw results[0].failed;
  const seen = new Set();
  return results.flatMap((d) => d.places || [])
    .filter((p) => p.id && hasLocation(p) && VENUE_TYPES.includes(p.primaryType) && !seen.has(p.id) && seen.add(p.id))
    .map((p) => ({
      id: String(p.id || "").slice(0, 300),
      name: String((p.displayName && p.displayName.text) || "").slice(0, 200),
      address: String(p.formattedAddress || "").slice(0, 300),
      type: String((p.primaryTypeDisplayName && p.primaryTypeDisplayName.text) || "").slice(0, 80),
      latitude: p.location.latitude,
      longitude: p.location.longitude,
      mapsURL: /^https:\/\/maps\.google\.com\//.test(p.googleMapsUri || "") ? p.googleMapsUri : "",
    }));
}

/** A latitude/longitude from the app, or an error. */
function point(p, what) {
  const lat = Number(p && p.latitude);
  const lon = Number(p && p.longitude);
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
    throw new HttpsError("invalid-argument", `Bad ${what} location.`);
  }
  return { latitude: lat, longitude: lon };
}

/** The town from Google's address parts (like MapKit's `locality`). */
function cityOf(components) {
  const pick = (type) => (components || []).find((c) => (c.types || []).includes(type));
  const c = pick("locality") || pick("postal_town") || pick("sublocality") || pick("administrative_area_level_3");
  return c ? String(c.longText || c.shortText || "") : "";
}

async function google(url, fieldMask, body) {
  const res = await fetch(url, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "X-Goog-Api-Key": GOOGLE_MAPS_KEY.value(),
      "X-Goog-FieldMask": fieldMask,
    },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(10000),
  });
  if (!res.ok) {
    logger.error("google maps request failed", { url, status: res.status, body: (await res.text()).slice(0, 500) });
    throw new HttpsError("unavailable", "Map search isn't working right now. Try again in a bit.");
  }
  return res.json();
}

const hasLocation = (p) => p.location && Number.isFinite(p.location.latitude) && Number.isFinite(p.location.longitude);

// MARK: Map Tiles (the map picture itself)
//
// The apps draw the map from 256-point Google roadmap tiles, fetched through mapTiles below so the
// key stays here. Google needs a session token for tiles; one lasts about two weeks and is shared by
// every user, so each server instance makes one and reuses it.

// Map looks, picked with ?style= on a tile or viewport request. "standard" is Google's normal
// roadmap (Android and the web). "venues" is the iPhone's Discover map, always black and pink
// whatever the phone's light/dark setting: a black map with streets, towns and parks, roads in hot
// pink (Miami Vice pink, no red anywhere, not even road shields), pink-white names, and none of
// Google's own business icons. The only businesses on it are the bars, clubs and event spaces the
// app pins itself (placesNearby), plus Artist Sphere venues. Map Tiles style reference: later rules
// win.
const TILE_STYLES = {
  standard: null,
  venues: [
    // Neon Afterhours (branding/Neon Afterhours Theme Design Board.png): everything black with
    // pale pink names, then the parts below picked out.
    { elementType: "geometry", stylers: [{ color: "#000000" }] },
    { elementType: "labels.icon", stylers: [{ visibility: "off" }] },
    { elementType: "labels.text.fill", stylers: [{ color: "#ffc2e2" }] },
    { elementType: "labels.text.stroke", stylers: [{ color: "#000000" }] },
    { featureType: "administrative", elementType: "geometry.stroke", stylers: [{ color: "#4d4d4d" }] },
    { featureType: "administrative.locality", elementType: "labels.text.fill", stylers: [{ color: "#ffe8f4" }] },
    { featureType: "poi", stylers: [{ visibility: "off" }] },
    { featureType: "poi.park", elementType: "geometry", stylers: [{ visibility: "on" }, { color: "#101010" }] },
    { featureType: "poi.park", elementType: "labels.text", stylers: [{ visibility: "on" }] },
    { featureType: "poi.park", elementType: "labels.text.fill", stylers: [{ color: "#f7a8d2" }] },
    { featureType: "transit", stylers: [{ visibility: "off" }] },
    { featureType: "administrative.land_parcel", stylers: [{ visibility: "off" }] },
    { featureType: "landscape", elementType: "geometry", stylers: [{ color: "#000000" }] },
    { featureType: "water", elementType: "geometry", stylers: [{ color: "#0b0b0c" }] },
    { featureType: "water", elementType: "labels.text.fill", stylers: [{ color: "#c9c3c6" }] },
    { featureType: "road", elementType: "geometry.stroke", stylers: [{ visibility: "off" }] },
    // Every road pink, whatever Google files it under (the black "geometry" rule above otherwise
    // catches any road type not named below, so zoomed in close some streets went black).
    { featureType: "road", elementType: "geometry.fill", stylers: [{ color: "#e8158c" }] },
    { featureType: "road.highway", elementType: "geometry.fill", stylers: [{ color: "#ff2e93" }] },
    { featureType: "road.arterial", elementType: "geometry.fill", stylers: [{ color: "#f01a8f" }] },
    // Side streets fully pink too, a touch deeper than the main roads so those still stand out.
    { featureType: "road.local", elementType: "geometry.fill", stylers: [{ color: "#e8158c" }] },
    { featureType: "road", elementType: "labels.icon", stylers: [{ visibility: "off" }] },
    { featureType: "road", elementType: "labels.text.fill", stylers: [{ color: "#ffd6ec" }] },
    { featureType: "road", elementType: "labels.text.stroke", stylers: [{ color: "#000000" }] },
  ],
};

const tileSessions = new Map(); // style → { token, expiresMs }

async function tilesSessionToken(style = "standard", fresh = false) {
  const s = tileSessions.get(style);
  if (!fresh && s && s.expiresMs - Date.now() > 24 * 3600 * 1000) return s.token;
  const styles = TILE_STYLES[style];
  const res = await fetch(`https://tile.googleapis.com/v1/createSession?key=${encodeURIComponent(GOOGLE_MAPS_KEY.value())}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    // highDpi + 2x: 512-pixel tiles drawn at 256 points, so the map is sharp on phones and retina screens.
    body: JSON.stringify({
      mapType: "roadmap", language: "en-US", region: "US", scale: "scaleFactor2x", highDpi: true,
      ...(styles ? { styles } : {}),
    }),
    signal: AbortSignal.timeout(10000),
  });
  if (!res.ok) {
    logger.error("map tiles session failed", { style, status: res.status, body: (await res.text()).slice(0, 500) });
    throw new Error("tiles session");
  }
  const d = await res.json();
  const made = { token: String(d.session), expiresMs: Number(d.expiry) * 1000 || Date.now() + 7 * 24 * 3600 * 1000 };
  tileSessions.set(style, made);
  return made.token;
}

// Tiles come dozens at a time as people pan, so a Firestore write per tile (the callables' limiter)
// would cost more than the tile. Instead each server instance counts in memory. With at most 10
// instances, one user can fetch at most 10 × these numbers an hour.
const TILES_PER_USER_HOUR = 3000;
const TILES_PER_IP_HOUR = 6000;
const hits = new Map(); // key → { count, resetMs }

function overLimit(key, max) {
  const now = Date.now();
  let h = hits.get(key);
  if (!h || h.resetMs < now) {
    h = { count: 0, resetMs: now + 3600 * 1000 };
    hits.set(key, h);
    if (hits.size > 20000) for (const [k, v] of hits) if (v.resetMs < now) hits.delete(k);
  }
  h.count += 1;
  return h.count > max;
}

const int = (s, lo, hi) => {
  const n = Number(s);
  return Number.isInteger(n) && n >= lo && n <= hi ? n : null;
};

const num = (s, lo, hi) => {
  const n = Number(s);
  return Number.isFinite(n) && n >= lo && n <= hi ? n : null;
};


// MARK: Place details (the card that opens when a pin is tapped)

// Kinds of music, worked out from what Google says about a place (its summaries and reviews):
// Google has no genre field. [label, pattern], most specific first.
const MUSIC_WORDS = [
  ["Singer-songwriter", /songwriter|singer-songwriter|writers? (?:night|round)|in the round/i],
  ["Open mic", /open[- ]mic/i],
  ["Country", /\bcountry\b|honky[- ]?tonk/i],
  ["Bluegrass", /bluegrass/i],
  ["Americana", /americana|folk\b/i],
  ["Rock", /\brock\b|rock ['n&]+ roll|rock and roll/i],
  ["Blues", /\bblues\b/i],
  ["Jazz", /\bjazz\b/i],
  ["Soul & R&B", /\br&b\b|\brnb\b|\bsoul\b|\bfunk\b|motown/i],
  ["Hip-hop", /hip[- ]?hop|\brap\b/i],
  ["DJ sets", /\bdjs?\b|\bdj sets?\b/i],
  ["Electronic", /\bedm\b|techno|house music|electronic|\brave\b/i],
  ["Latin", /\blatin\b|salsa|bachata|reggaeton|merengue|cumbia/i],
  ["Pop", /\bpop\b|top 40/i],
  ["Punk & metal", /\bpunk\b|\bmetal\b|hardcore/i],
  ["Indie", /\bindie\b|alternative/i],
  ["Reggae", /reggae/i],
  ["Classical", /classical|orchestra|symphony|chamber music/i],
  ["Cover bands", /cover bands?|tribute bands?|\bcovers\b/i],
  ["Karaoke", /karaoke/i],
  ["Dueling pianos", /dueling pianos?|piano bar/i],
  ["Comedy", /comedy|stand-?up|comedians?/i],
];

// Who plays there, worked out the same way. [label, pattern]
const PERFORMER_WORDS = [
  ["Live bands", /live bands?|\bbands?\b/i],
  ["Singer-songwriters", /songwriters?/i],
  ["Solo acoustic acts", /acoustic|solo (?:artists?|performers?|guitarists?|singers?|acts?)/i],
  ["Cover bands", /cover bands?|\bcovers\b/i],
  ["Tribute bands", /tribute (?:bands?|acts?|shows?)/i],
  ["DJs", /\bdjs?\b/i],
  ["Open mic performers", /open[- ]mic/i],
  ["Jazz groups", /jazz (?:trios?|quartets?|bands?|combos?|ensembles?)/i],
  ["Piano players", /pian(?:o|ist)/i],
  ["Comedians", /comedians?|stand-?up/i],
  ["Karaoke hosts", /karaoke/i],
  ["Drag performers", /\bdrag (?:shows?|queens?|brunch)/i],
  ["Touring acts", /touring|national acts?|big names?|headliners?/i],
  ["Local artists", /local (?:bands?|artists?|musicians?|talent|acts?)/i],
];
// Music labels that describe a sound (for "DJs: Hip-hop, House"), not a format.
const NOT_DJ_STYLES = new Set(["DJ sets", "Karaoke", "Comedy", "Open mic", "Singer-songwriter", "Cover bands", "Dueling pianos"]);

function counted(words, all, max) {
  return words
    .map(([label, re]) => [label, (all.match(new RegExp(re.source, "gi")) || []).length])
    .filter(([, n]) => n > 0)
    .sort((a, b) => b[1] - a[1])
    .slice(0, max)
    .map(([label]) => label);
}

/** Who plays there, and what DJs play (from sentences that mention DJs). */
function performersFrom(texts) {
  const all = texts.filter(Boolean).join("\n");
  const performers = counted(PERFORMER_WORDS, all, 6);
  const djText = all.split(/(?<=[.!?\n])\s+/).filter((t) => /\bdjs?\b/i.test(t)).join("\n");
  const djStyles = djText ? counted(MUSIC_WORDS.filter(([l]) => !NOT_DJ_STYLES.has(l)), djText, 4) : [];
  return { performers, djStyles };
}

function musicFrom(texts) {
  const all = texts.filter(Boolean).join("\n");
  return MUSIC_WORDS
    .map(([label, re]) => [label, (all.match(new RegExp(re.source, "gi")) || []).length])
    .filter(([, n]) => n > 0)
    .sort((a, b) => b[1] - a[1])
    .slice(0, 6)
    .map(([label]) => label);
}

const DETAIL_FIELDS = [
  "id", "displayName", "primaryTypeDisplayName", "formattedAddress", "location", "nationalPhoneNumber",
  "websiteUri", "googleMapsUri", "rating", "userRatingCount", "priceLevel", "currentOpeningHours.openNow",
  "regularOpeningHours.weekdayDescriptions", "editorialSummary", "generativeSummary", "reviewSummary",
  "reviews", "photos",
].join(",");

const PRICE = { PRICE_LEVEL_INEXPENSIVE: "$", PRICE_LEVEL_MODERATE: "$$", PRICE_LEVEL_EXPENSIVE: "$$$", PRICE_LEVEL_VERY_EXPENSIVE: "$$$$" };

module.exports = ({ db }) => {
  const { limitBoth } = limiter(db);

  /** The Google place ID for an unclaimed venue page, found once and kept on the page. */
  async function placeIdForVenue(venueId) {
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(venueId)) throw new HttpsError("invalid-argument", "Bad venue.");
    const ref = db.doc(`venues/${venueId}`);
    const v = (await ref.get()).data();
    if (!v || v.unclaimed !== true) throw new HttpsError("not-found", "No Google details for this venue.");
    if (typeof v.googlePlaceId === "string" && v.googlePlaceId) return v.googlePlaceId;
    const near = typeof v.latitude === "number" && typeof v.longitude === "number" ? { latitude: v.latitude, longitude: v.longitude } : null;
    const d = await google("https://places.googleapis.com/v1/places:searchText", "places.id,places.location", {
      textQuery: `${v.name}, ${v.address}`.slice(0, 300), pageSize: 1, languageCode: "en",
      ...(near ? { locationBias: { circle: { center: near, radius: 2000 } } } : {}),
    });
    const p = (d.places || [])[0];
    if (!p || !p.id) throw new HttpsError("not-found", "Google doesn't have this venue.");
    await ref.update({
      googlePlaceId: p.id,
      ...(hasLocation(p) ? { latitude: p.location.latitude, longitude: p.location.longitude } : {}),
    });
    return p.id;
  }

  /** Everything for a tapped pin's card ({ id } or { venueId }); see placeDetails. */
  async function loadDetails(data) {
    // Or { venueId } for a venue page made from public listings (unclaimed): its Google place is
    // looked up once by name and address, then kept on the page as googlePlaceId, with Google's
    // spot for its pin (the address-based one can be a few hundred metres off).
    const id = data && data.venueId ? await placeIdForVenue(String(data.venueId)) : String((data && data.id) || "");
    if (!/^[A-Za-z0-9_-]{10,300}$/.test(id)) throw new HttpsError("invalid-argument", "Bad place.");

    const res = await fetch(`https://places.googleapis.com/v1/places/${id}?languageCode=en`, {
      headers: { "X-Goog-Api-Key": GOOGLE_MAPS_KEY.value(), "X-Goog-FieldMask": DETAIL_FIELDS },
      signal: AbortSignal.timeout(10000),
    });
    if (res.status === 404) throw new HttpsError("not-found", "Google doesn't have that place anymore.");
    if (!res.ok) {
      logger.error("place details failed", { status: res.status, body: (await res.text()).slice(0, 500) });
      throw new HttpsError("unavailable", "Couldn't load this place right now. Try again in a bit.");
    }
    const d = await res.json();
    const text = (x) => String((x && (x.text || (x.text && x.text.text))) || "");
    const reviewTexts = (d.reviews || []).map((r) => text(r.text) || text(r.originalText));
    const about = text(d.editorialSummary) || text(d.generativeSummary && d.generativeSummary.overview);
    const whatPeopleSay = text(d.reviewSummary && d.reviewSummary.text);
    const allText = [about, text(d.generativeSummary && d.generativeSummary.overview), whatPeopleSay, ...reviewTexts, text(d.primaryTypeDisplayName)];

    // The place's main photo (the first one on its Google listing); the link is fetched here (it
    // needs the key) and handed over without it.
    const photos = (await Promise.all((d.photos || []).slice(0, 1).map(async (ph) => {
      try {
        const m = await fetch(`https://places.googleapis.com/v1/${ph.name}/media?maxWidthPx=1000&skipHttpRedirect=true`, {
          headers: { "X-Goog-Api-Key": GOOGLE_MAPS_KEY.value() }, signal: AbortSignal.timeout(8000),
        });
        if (!m.ok) return null;
        const u = String((await m.json()).photoUri || "");
        if (!/^https:\/\/[a-z0-9.-]+\.googleusercontent\.com\//.test(u)) return null;
        const by = (ph.authorAttributions || []).map((a) => String(a.displayName || "")).filter(Boolean).join(", ");
        return { url: u, by: by.slice(0, 120) };
      } catch {
        return null;
      }
    }))).filter(Boolean);

    return {
      id: d.id,
      name: text(d.displayName).slice(0, 200),
      type: text(d.primaryTypeDisplayName).slice(0, 80),
      address: String(d.formattedAddress || "").slice(0, 300),
      phone: String(d.nationalPhoneNumber || "").slice(0, 40),
      website: /^https?:\/\//.test(d.websiteUri || "") ? String(d.websiteUri).slice(0, 500) : "",
      mapsURL: /^https:\/\/maps\.google\.com\//.test(d.googleMapsUri || "") ? d.googleMapsUri : "",
      rating: Number.isFinite(d.rating) ? d.rating : null,
      ratingCount: Number.isFinite(d.userRatingCount) ? d.userRatingCount : 0,
      price: PRICE[d.priceLevel] || "",
      openNow: d.currentOpeningHours && typeof d.currentOpeningHours.openNow === "boolean" ? d.currentOpeningHours.openNow : null,
      hours: ((d.regularOpeningHours && d.regularOpeningHours.weekdayDescriptions) || []).slice(0, 7).map((h) => String(h).slice(0, 120)),
      about: about.slice(0, 600),
      whatPeopleSay: whatPeopleSay.slice(0, 600),
      music: musicFrom(allText),
      ...performersFrom(allText),
      // Google's most recent reviews, with who wrote them (Google requires the credit).
      reviews: (d.reviews || []).slice(0, 5).map((rv) => ({
        author: String((rv.authorAttribution && rv.authorAttribution.displayName) || "A Google user").slice(0, 80),
        rating: Number.isFinite(rv.rating) ? rv.rating : null,
        when: String(rv.relativePublishTimeDescription || "").slice(0, 40),
        text: (text(rv.text) || text(rv.originalText)).slice(0, 700),
      })).filter((rv) => rv.text),
      photos,
    };
  }

  return {
    /**
     * Places matching a venue name or address: [{ name, address, city, latitude, longitude }].
     * With `near` ({ latitude, longitude }), places around there come first.
     */
    placesSearch: onCall(callable, async (req) => {
      const uid = requireUser(req);
      const query = String((req.data && req.data.query) || "").trim().slice(0, 200);
      if (query.length < 2) return { places: [] };
      const near = req.data && req.data.near ? point(req.data.near, "search") : null;
      await limitBoth(req, uid, "places", 300, 600);

      const d = await google(
        "https://places.googleapis.com/v1/places:searchText",
        "places.displayName,places.formattedAddress,places.location,places.addressComponents",
        {
          textQuery: query, pageSize: 8, languageCode: "en",
          // A bias, not a limit: a venue in another city still shows up if you type its name.
          ...(near ? { locationBias: { circle: { center: near, radius: 50000 } } } : {}),
        },
      );
      const places = (d.places || []).filter(hasLocation).map((p) => ({
        name: String((p.displayName && p.displayName.text) || p.formattedAddress || "").slice(0, 200),
        address: String(p.formattedAddress || "").slice(0, 300),
        city: cityOf(p.addressComponents).slice(0, 100),
        latitude: p.location.latitude,
        longitude: p.location.longitude,
      }));
      return { places };
    }),

    /**
     * Towns and cities matching what's typed, for an artist's or fan's location:
     * { cities: [{ name: "Nashville", region: "TN, USA" }] }. Google's "(cities)" filter means no
     * street addresses come back, and no coordinates are returned: artists and fans only share a city.
     */
    citySearch: onCall(callable, async (req) => {
      const uid = requireUser(req);
      const query = String((req.data && req.data.query) || "").trim().slice(0, 100);
      if (query.length < 2) return { cities: [] };
      await limitBoth(req, uid, "cities", 300, 600);

      const d = await google(
        "https://places.googleapis.com/v1/places:autocomplete",
        "suggestions.placePrediction.structuredFormat",
        { input: query, includedPrimaryTypes: ["(cities)"], languageCode: "en" },
      );
      const cities = (d.suggestions || []).flatMap((s) => {
        const f = s.placePrediction && s.placePrediction.structuredFormat;
        const name = String((f && f.mainText && f.mainText.text) || "").slice(0, 80);
        return name ? [{ name, region: String((f.secondaryText && f.secondaryText.text) || "").slice(0, 120) }] : [];
      });
      return { cities };
    }),

    /**
     * Music venues, bars, clubs and theaters around a spot on the map, most popular first:
     * { places: [{ id, name, address, type, latitude, longitude, mapsURL }] }. `radiusMiles` is 0.5 to 30.
     * Google gives at most 20 places per search, so past 2 miles the area is searched as the whole
     * circle plus its four quarters at once (up to 100 places), and the map fills in one go instead
     * of a few at a time as you zoom in.
     */
    placesNearby: onCall(callable, async (req) => {
      const uid = requireUser(req);
      const center = point(req.data && req.data.center, "map");
      const miles = Number(req.data && req.data.radiusMiles);
      const radius = Math.round((Number.isFinite(miles) ? Math.min(30, Math.max(0.5, miles)) : 5) * METERS_PER_MILE);
      // Up to 5 Google searches per call, so fewer calls an hour than the other map functions.
      await limitBoth(req, uid, "nearby", 60, 150);

      const circles = [{ center, radius }];
      if (radius > 2 * METERS_PER_MILE) {
        // Four circles, one over each quarter of the area (each quarter fits in a circle 0.71 × as big).
        const dLat = (radius / 2) / 111320;
        const dLon = dLat / Math.max(0.05, Math.cos(center.latitude * Math.PI / 180));
        for (const [sy, sx] of [[1, 1], [1, -1], [-1, 1], [-1, -1]]) {
          circles.push({
            center: {
              latitude: Math.max(-90, Math.min(90, center.latitude + sy * dLat)),
              longitude: ((center.longitude + sx * dLon + 540) % 360) - 180,
            },
            radius: Math.round(radius * 0.71),
          });
        }
      }
      // The whole-area search first, so the most popular places stay first; then the quarters'.
      return { places: await venueSearch(circles) };
    }),

    /**
     * Every bar, club, music venue and event space in a map area, for the iPhone's venue map:
     * { places: [...] } as placesNearby, plus { cells }. The area (north/south/east/west, at most
     * about a big city across) is cut into a grid of up to 4 x 4 squares of about 6 km and each
     * square is searched at once (Google gives at most 20 places per search), so a whole city's
     * pins arrive in one go, up to 320 places.
     */
    /**
     * Everything for the card that opens when a pin is tapped: { name, type, address, phone,
     * website, mapsURL, rating, ratingCount, price, openNow, hours: [7 lines], about, whatPeopleSay,
     * music: ["Country", ...], performers: ["Live bands", ...], djStyles: ["Hip-hop", ...],
     * reviews: [{ author, rating, when, text }], photos: [{ url, by }] (the main photo only) }. Photo links come from Google's photo service
     * and carry no API key. `music` is worked out from Google's summaries and reviews.
     */
    placeDetails: onCall({ ...callable, timeoutSeconds: 20 }, async (req) => {
      const uid = requireUser(req);
      // { warm: true } when the map opens: just starts a server so the first tapped pin's card
      // doesn't wait for one to boot. Nothing is asked of Google (no cost, no rate-limit write).
      if (req.data && req.data.warm === true) return { warm: true };
      await limitBoth(req, uid, "details", 200, 400);
      return loadDetails(req.data);
    }),

    placesInArea: onCall(callable, async (req) => {
      const uid = requireUser(req);
      const d = req.data || {};
      const north = Number(d.north), south = Number(d.south), east = Number(d.east), west = Number(d.west);
      if (![north, south, east, west].every(Number.isFinite) || north > 85 || south < -85 || north <= south
          || Math.abs(east) > 180 || Math.abs(west) > 180) {
        throw new HttpsError("invalid-argument", "Bad map area.");
      }
      const latSpan = north - south;
      const lonSpan = east >= west ? east - west : east - west + 360;
      if (latSpan > 1.2 || lonSpan > 1.6) throw new HttpsError("invalid-argument", "Zoom in to a city first.");
      // Up to 16 Google searches per call.
      await limitBoth(req, uid, "area", 40, 100);

      const midLat = (north + south) / 2;
      const kmTall = latSpan * 111.32;
      const kmWide = lonSpan * 111.32 * Math.max(0.05, Math.cos(midLat * Math.PI / 180));
      const rows = Math.min(4, Math.max(1, Math.ceil(kmTall / 6)));
      const cols = Math.min(4, Math.max(1, Math.ceil(kmWide / 6)));
      // Each square's circle reaches its corners.
      const radius = Math.min(50000, Math.round(Math.hypot(kmTall / rows, kmWide / cols) / 2 * 1000 * 1.05));
      const circles = [];
      for (let i = 0; i < rows; i++) {
        for (let j = 0; j < cols; j++) {
          circles.push({
            center: {
              latitude: south + (i + 0.5) * latSpan / rows,
              longitude: ((west + (j + 0.5) * lonSpan / cols + 540) % 360) - 180,
            },
            radius,
          });
        }
      }
      return { places: await venueSearch(circles), cells: circles.length };
    }),

    /** Driving distance in miles between two points: { miles }. */
    drivingMiles: onCall(callable, async (req) => {
      const uid = requireUser(req);
      const from = point(req.data && req.data.from, "start");
      const to = point(req.data && req.data.to, "end");
      await limitBoth(req, uid, "miles", 100, 300);

      const d = await google(
        "https://routes.googleapis.com/directions/v2:computeRoutes",
        "routes.distanceMeters",
        {
          origin: { location: { latLng: from } },
          destination: { location: { latLng: to } },
          travelMode: "DRIVE",
          units: "IMPERIAL",
        },
      );
      const meters = d.routes && d.routes[0] && d.routes[0].distanceMeters;
      if (!Number.isFinite(meters)) throw new HttpsError("not-found", "No driving route found.");
      return { miles: meters / METERS_PER_MILE };
    }),

    /**
     * The map's pictures, through artistsphere.app/api/maptiles (a Hosting rewrite):
     *   GET /api/maptiles/{z}/{x}/{y}  → a 512-pixel PNG roadmap tile
     *   GET /api/maptiles/viewport?zoom=&north=&south=&east=&west=  → { copyright }, the data credit
     *     Google requires under the map for that area.
     *   GET /api/maptiles/details?id= (or ?venueId=)  → a tapped pin's card, as placeDetails returns.
     * Both take an optional ?style= (TILE_STYLES): "standard" (the default) or "venues".
     * The apps send `Authorization: Bearer <Firebase ID token>` and `X-Firebase-AppCheck`. Responses
     * keep Google's Cache-Control and ETag (its terms say to honor them) but are always `private`,
     * so only that person's browser or phone keeps a copy.
     */
    // No server kept running while the app is being tested (an always-on one costs a few dollars a
    // month even with nobody using it), so the first map squares after a quiet spell wait a few
    // seconds for one to start. Set minInstances: 1 again at launch for an instant map.
    mapTiles: onRequest({ secrets: [GOOGLE_MAPS_KEY], timeoutSeconds: 20, concurrency: 80, minInstances: 0 }, async (req, res) => {
      const origin = req.get("Origin");
      if (origin && WEB_ORIGINS.includes(origin)) {
        res.set("Access-Control-Allow-Origin", origin);
        res.set("Vary", "Origin");
        res.set("Access-Control-Expose-Headers", "ETag");
      }
      if (req.method === "OPTIONS") {
        res.set("Access-Control-Allow-Methods", "GET");
        res.set("Access-Control-Allow-Headers", "Authorization, X-Firebase-AppCheck, If-None-Match");
        res.set("Access-Control-Max-Age", "3600");
        res.status(204).end();
        return;
      }
      if (req.method !== "GET") { res.status(405).end(); return; }

      // Who's asking: a signed-in Artist Sphere user, from the real app or site.
      let uid;
      try {
        const idToken = (req.get("Authorization") || "").replace(/^Bearer\s+/i, "");
        const appCheckToken = req.get("X-Firebase-AppCheck") || "";
        if (!idToken || !appCheckToken) throw new Error("missing token");
        const [user] = await Promise.all([getAuth().verifyIdToken(idToken), getAppCheck().verifyToken(appCheckToken)]);
        uid = user.uid;
      } catch {
        res.status(401).json({ error: "Sign in first." });
        return;
      }
      if (overLimit(`u_${uid}`, TILES_PER_USER_HOUR) || overLimit(`ip_${req.ip}`, TILES_PER_IP_HOUR)) {
        res.status(429).json({ error: "Too many map requests. Wait a few minutes." });
        return;
      }

      // The path after /api/maptiles (Hosting keeps the full path; a direct call to the function doesn't).
      const path = req.path.replace(/^\/api\/maptiles/, "").replace(/^\/+|\/+$/g, "");
      const key = encodeURIComponent(GOOGLE_MAPS_KEY.value());
      const style = req.query.style === undefined ? "standard" : String(req.query.style);
      if (!Object.prototype.hasOwnProperty.call(TILE_STYLES, style)) { res.status(400).json({ error: "Bad style." }); return; }

      try {
        // A tapped pin's card, the same as placeDetails: ?id=<Google place> or ?venueId=<unclaimed
        // page>. Served here because this server is always running, so the first card never waits
        // for a server to start (keeping placeDetails always running would cost about $8 a month).
        if (path === "details") {
          const id = typeof req.query.id === "string" ? req.query.id : "";
          const venueId = typeof req.query.venueId === "string" ? req.query.venueId : "";
          if (!id && !venueId) { res.status(400).json({ error: "Bad place." }); return; }
          res.set("Cache-Control", "private, no-store");
          try {
            await limitBoth({ rawRequest: req }, uid, "details", 200, 400);
            res.json(await loadDetails(venueId ? { venueId } : { id }));
          } catch (e) {
            const status = { "invalid-argument": 400, "not-found": 404, "resource-exhausted": 429, unavailable: 503 }[e && e.code];
            if (!status) logger.error("details failed", { error: String(e && e.message) });
            res.status(status || 502).json({ error: status ? String(e.message) : "Couldn't load this place right now. Try again in a bit." });
          }
          return;
        }

        if (path === "viewport") {
          const zoom = int(req.query.zoom, 0, 22);
          const north = num(req.query.north, -90, 90);
          const south = num(req.query.south, -90, 90);
          const east = num(req.query.east, -180, 180);
          const west = num(req.query.west, -180, 180);
          if ([zoom, north, south, east, west].includes(null)) { res.status(400).json({ error: "Bad viewport." }); return; }
          const ask = async (fresh) => fetch(
            `https://tile.googleapis.com/tile/v1/viewport?session=${encodeURIComponent(await tilesSessionToken(style, fresh))}&key=${key}` +
            `&zoom=${zoom}&north=${north}&south=${south}&east=${east}&west=${west}`,
            { signal: AbortSignal.timeout(8000) },
          );
          let g = await ask(false);
          if (g.status === 400 || g.status === 401 || g.status === 403) g = await ask(true);
          if (!g.ok) throw new Error(`viewport ${g.status}`);
          const d = await g.json();
          res.set("Cache-Control", "private, max-age=300");
          res.json({ copyright: String(d.copyright || "").slice(0, 500) });
          return;
        }

        const m = /^(\d{1,2})\/(\d{1,7})\/(\d{1,7})$/.exec(path);
        const z = m && int(m[1], 0, 22);
        const x = m && int(m[2], 0, 2 ** 22 - 1);
        const y = m && int(m[3], 0, 2 ** 22 - 1);
        if (z === null || x === null || y === null || x >= 2 ** z || y >= 2 ** z) { res.status(400).json({ error: "Bad tile." }); return; }

        const etag = req.get("If-None-Match");
        const ask = async (fresh) => fetch(
          `https://tile.googleapis.com/v1/2dtiles/${z}/${x}/${y}?session=${encodeURIComponent(await tilesSessionToken(style, fresh))}&key=${key}`,
          { headers: etag ? { "If-None-Match": etag } : {}, signal: AbortSignal.timeout(8000) },
        );
        let g = await ask(false);
        // An expired or revoked session: make a new one and try once more.
        if (g.status === 400 || g.status === 401 || g.status === 403) g = await ask(true);
        if (g.status === 404) { res.status(404).end(); return; } // No map there at this zoom (open ocean).

        const cc = g.headers.get("Cache-Control");
        res.set("Cache-Control", cc ? (/\bprivate\b/.test(cc) ? cc : `private, ${cc.replace(/\bpublic,?\s*/g, "")}`) : "private, max-age=3600");
        if (g.headers.get("ETag")) res.set("ETag", g.headers.get("ETag"));
        if (g.status === 304) { res.status(304).end(); return; }
        if (!g.ok) throw new Error(`tile ${g.status}`);
        res.set("Content-Type", g.headers.get("Content-Type") || "image/png");
        res.send(Buffer.from(await g.arrayBuffer()));
      } catch (e) {
        logger.error("map tiles failed", { path, error: String(e && e.message) });
        res.status(502).json({ error: "The map isn't loading right now." });
      }
    }),
  };
};
