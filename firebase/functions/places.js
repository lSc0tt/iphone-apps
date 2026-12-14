// Venue/address search and driving distance for the Android and web apps. The iPhone app uses Apple Maps
// (MapKit), which is free and runs on the phone; Android has no Apple Maps, so it asks Google Maps
// through these two functions instead. The Google key never leaves this server: it's in Secret
// Manager (firebase functions:secrets:set GOOGLE_MAPS_KEY).
//
// The key needs two APIs turned on in Google Cloud (console.cloud.google.com → APIs & Services, in
// project giga-451c3): "Places API (New)" and "Routes API". Restrict the key to just those two.
//
// Each call requires a signed-in user and App Check, checks its input and is rate-limited per user
// and per IP, because every Google request costs money past the free monthly allowance.

const { logger } = require("firebase-functions/v2");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { defineSecret } = require("firebase-functions/params");
const { limiter, requireUser, WEB_ORIGINS } = require("./common");

const GOOGLE_MAPS_KEY = defineSecret("GOOGLE_MAPS_KEY");

// The Android app and the web app call these. CORS allows only Artist Sphere's own site (common.js);
// App Check proves it's the real app or site.
const callable = { enforceAppCheck: true, cors: WEB_ORIGINS, secrets: [GOOGLE_MAPS_KEY], timeoutSeconds: 15 };

const METERS_PER_MILE = 1609.344;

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

module.exports = ({ db }) => {
  const { limitBoth } = limiter(db);

  return {
    /** Places matching a venue name or address: [{ name, address, city, latitude, longitude }]. */
    placesSearch: onCall(callable, async (req) => {
      const uid = requireUser(req);
      const query = String((req.data && req.data.query) || "").trim().slice(0, 200);
      if (query.length < 2) return { places: [] };
      await limitBoth(req, uid, "places", 300, 600);

      const d = await google(
        "https://places.googleapis.com/v1/places:searchText",
        "places.displayName,places.formattedAddress,places.location,places.addressComponents",
        { textQuery: query, pageSize: 8, languageCode: "en" },
      );
      const places = (d.places || [])
        .filter((p) => p.location && Number.isFinite(p.location.latitude) && Number.isFinite(p.location.longitude))
        .map((p) => ({
          name: String((p.displayName && p.displayName.text) || p.formattedAddress || "").slice(0, 200),
          address: String(p.formattedAddress || "").slice(0, 300),
          city: cityOf(p.addressComponents).slice(0, 100),
          latitude: p.location.latitude,
          longitude: p.location.longitude,
        }));
      return { places };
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
  };
};
