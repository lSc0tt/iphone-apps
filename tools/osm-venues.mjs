// Every bar, pub, club, music venue, theater, event space and live-music spot in Chicago and the
// surrounding area (AREA below: Chicagoland plus northwest Indiana) from OpenStreetMap, saved into the apps so the venue map never asks Google (or anyone) for places:
// no per-search cost, ever. OpenStreetMap data is free to use, including in a paid app, as long as
// the map shows "© OpenStreetMap contributors" (ODbL).
//
// It asks the free Overpass API one state at a time (politely, one request at a time, with a pause
// between), keeps each state's answer in tools/.osm-cache/ so a re-run only fetches what's missing
// (delete the folder to refresh everything), then writes:
//   GigBook/Resources/venues-us.json                         (the iPhone app)
//   ArtistSphereAndroid/app/src/main/assets/venues-us.json   (the Android app)
//   ArtistSphereWeb/public/venues/<lat>_<lon>.json           (the web app, in 2° squares)
//
// File format (compact, so the whole US is a few MB):
//   { v: 1, made: "2026-12-27", types: ["Bar", ...],
//     rows: [[id, name, lat, lon, typeIndex, address, city, state, phone, website, instagram, facebook], ...] }
// Trailing empty fields are left off each row.
//
// While testing, only the Chicago area is kept (AREA). Pass --all for every state.
//
// Usage: node tools/osm-venues.mjs [--all] [--only TN,IL]   (re-run every few months to pick up new places)
import { mkdirSync, readFileSync, writeFileSync, existsSync, rmSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const CACHE = join(ROOT, 'tools', '.osm-cache')
const ENDPOINTS = ['https://overpass-api.de/api/interpreter', 'https://overpass.private.coffee/api/interpreter']
const UA = 'ArtistSphere-venue-import/1.0 (loganscott3691@gmail.com)'

const STATES = ('AL AK AZ AR CA CO CT DE DC FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH ' +
  'OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY PR').split(' ')
// Chicago and the area around it: north to Waukegan, west to Elgin and Aurora, south to Joliet,
// east into northwest Indiana (Hammond, Gary, Valparaiso).
const AREA = { south: 41.35, north: 42.5, west: -88.45, east: -87.0 }
const allStates = process.argv.includes('--all')
const only = (() => {
  const i = process.argv.indexOf('--only')
  if (i > 0) return new Set(process.argv[i + 1].toUpperCase().split(','))
  return allStates ? null : new Set(['IL', 'IN', 'WI'])
})()
const inArea = (r) => allStates || (r[2] >= AREA.south && r[2] <= AREA.north && r[3] >= AREA.west && r[3] <= AREA.east)

// What each kind of place is called in the app, in this order (rows store the index).
const TYPES = ['Bar', 'Pub', 'Night club', 'Beer garden', 'Live music venue', 'Theater', 'Event venue', 'Concert hall',
  'Karaoke', 'Dance hall', 'Comedy club', 'Brewery', 'Restaurant · Live music', 'Cafe · Live music', 'Live music']

function typeOf(t) {
  const a = t.amenity, live = t.live_music === 'yes'
  if (a === 'music_venue') return 'Live music venue'
  if (a === 'nightclub') return 'Night club'
  if (a === 'concert_hall') return 'Concert hall'
  if (a === 'events_venue' || a === 'conference_centre' && live) return 'Event venue'
  if (a === 'theatre') return /comedy/i.test(t['theatre:genre'] || t.name || '') ? 'Comedy club' : 'Theater'
  if (a === 'karaoke_box') return 'Karaoke'
  if (a === 'biergarten') return 'Beer garden'
  if (a === 'pub') return 'Pub'
  if (a === 'bar') return 'Bar'
  if (t.leisure === 'dance') return 'Dance hall'
  if (t.craft === 'brewery' || t.microbrewery === 'yes') return 'Brewery'
  if (live && (a === 'restaurant' || a === 'fast_food')) return 'Restaurant · Live music'
  if (live && a === 'cafe') return 'Cafe · Live music'
  if (live) return 'Live music'
  return null
}

const query = (st) => `[out:json][timeout:600][maxsize:1073741824];
area["ISO3166-2"="US-${st}"]["admin_level"="4"]->.a;
(
  nwr["amenity"~"^(bar|pub|nightclub|biergarten|music_venue|theatre|events_venue|concert_hall|karaoke_box)$"]["name"](area.a);
  nwr["leisure"="dance"]["name"](area.a);
  nwr["live_music"="yes"]["name"](area.a);
  nwr["craft"="brewery"]["name"]["amenity"](area.a);
);
out center tags qt;`

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function fetchState(st) {
  const file = join(CACHE, `${st}.json`)
  if (existsSync(file)) return JSON.parse(readFileSync(file, 'utf8'))
  for (let attempt = 0; attempt < 6; attempt++) {
    const url = ENDPOINTS[attempt % ENDPOINTS.length]
    try {
      const res = await fetch(url, {
        method: 'POST',
        headers: { 'User-Agent': UA, 'Content-Type': 'application/x-www-form-urlencoded' },
        body: 'data=' + encodeURIComponent(query(st)),
        signal: AbortSignal.timeout(15 * 60 * 1000),
      })
      if (res.status === 429 || res.status >= 500) throw new Error(`HTTP ${res.status}`)
      if (!res.ok) throw new Error(`HTTP ${res.status}: ${(await res.text()).slice(0, 200)}`)
      const d = await res.json()
      if (d.remark && /runtime error|timed out|out of memory/i.test(d.remark)) throw new Error(d.remark)
      writeFileSync(file, JSON.stringify(d.elements || []))
      return d.elements || []
    } catch (e) {
      console.warn(`  ${st}: ${e.message}; waiting before trying again`)
      await sleep(30000 * (attempt + 1))
    }
  }
  throw new Error(`Couldn't fetch ${st}`)
}

const clean = (s, max = 200) => String(s || '').replace(/\s+/g, ' ').trim().slice(0, max)

function website(t) {
  let w = clean(t.website || t['contact:website'] || t.url, 300)
  if (!w) return ''
  if (!/^https?:\/\//i.test(w)) w = 'https://' + w
  return /^https?:\/\/[^\s/$.?#][^\s]*$/i.test(w) ? w : ''
}

/** An Instagram or Facebook handle or link, boiled down to the handle. */
function handle(v, site) {
  const s = clean(v, 200)
  if (!s) return ''
  const m = s.match(new RegExp(`${site}\\.com/([A-Za-z0-9._-]+)`, 'i'))
  const h = (m ? m[1] : s.replace(/^@/, '')).replace(/[/?#].*$/, '')
  return /^[A-Za-z0-9._-]{1,80}$/.test(h) && !/^(pages|profile\.php|people)$/i.test(h) ? h : ''
}

function row(el, st) {
  const t = el.tags || {}
  if (t['disused:amenity'] || t['abandoned:amenity'] || /^(no|closed)$/i.test(t.opening_hours || '')) return null
  if (t.access === 'private' || /^(club|private)$/i.test(t.membership || '')) return null
  const type = typeOf(t)
  const name = clean(t.name)
  const lat = el.lat ?? el.center?.lat, lon = el.lon ?? el.center?.lon
  if (!type || !name || !Number.isFinite(lat) || !Number.isFinite(lon)) return null
  // Dance and theater schools are often tagged like dance halls and theaters.
  if (/studio|academy|school|lessons|ballet|university|college|church|cinema|movie/i.test(name) && type !== 'Bar' && type !== 'Pub') return null
  const street = clean([t['addr:housenumber'], t['addr:street']].filter(Boolean).join(' '), 200)
  return [
    `${el.type[0]}${el.id}`, name, Math.round(lat * 1e5) / 1e5, Math.round(lon * 1e5) / 1e5, TYPES.indexOf(type),
    street, clean(t['addr:city'], 80), clean(t['addr:state'], 20) || st,
    clean(t.phone || t['contact:phone'], 40), website(t),
    handle(t['contact:instagram'] || t.instagram, 'instagram'), handle(t['contact:facebook'] || t.facebook, 'facebook'),
  ]
}

function trim(r) {
  while (r.length > 5 && r[r.length - 1] === '') r.pop()
  return r
}

mkdirSync(CACHE, { recursive: true })
const rows = []
const seen = new Set()
for (const st of STATES) {
  if (only && !only.has(st)) continue
  const had = existsSync(join(CACHE, `${st}.json`))
  const els = await fetchState(st)
  let n = 0
  for (const el of els) {
    const r = row(el, st)
    if (!r || seen.has(r[0]) || !inArea(r)) continue
    seen.add(r[0])
    rows.push(trim(r))
    n++
  }
  console.log(`${st}: ${n} places${had ? ' (saved earlier)' : ''}`)
  if (!had) await sleep(8000)
}
rows.sort((a, b) => a[2] - b[2] || a[3] - b[3])

const made = new Date().toISOString().slice(0, 10)
const all = JSON.stringify({ v: 1, made, types: TYPES, rows })
for (const out of [join(ROOT, 'GigBook', 'Resources', 'venues-us.json'), join(ROOT, 'ArtistSphereAndroid', 'app', 'src', 'main', 'assets', 'venues-us.json')]) {
  mkdirSync(dirname(out), { recursive: true })
  writeFileSync(out, all)
}

// The web app loads only the 2° squares on screen.
const webDir = join(ROOT, 'ArtistSphereWeb', 'public', 'venues')
rmSync(webDir, { recursive: true, force: true })
mkdirSync(webDir, { recursive: true })
const cells = new Map()
for (const r of rows) {
  const k = `${Math.floor(r[2] / 2) * 2}_${Math.floor(r[3] / 2) * 2}`
  if (!cells.has(k)) cells.set(k, [])
  cells.get(k).push(r)
}
for (const [k, list] of cells) writeFileSync(join(webDir, `${k}.json`), JSON.stringify({ v: 1, made, types: TYPES, rows: list }))
writeFileSync(join(webDir, 'index.json'), JSON.stringify({ v: 1, made, cells: [...cells.keys()].sort() }))

console.log(`\n${rows.length} places, ${(all.length / 1e6).toFixed(1)} MB; ${cells.size} web squares.`)
