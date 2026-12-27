// Gives venue pages made from public listings (unclaimed, seeded by seed-venues.mjs) a profile picture
// from their own website. Saves only the link, as photoURL, so the app shows it like any other profile
// picture and never asks Google for a photo. Google's own place photos can't be stored (Maps terms),
// which is why they aren't used here.
//
// For each venue without a picture:
//   1. Its website: the one on its page, or (if it has none) one found on OpenStreetMap by name near
//      its spot on the map (free, no key). Facebook/Instagram/Yelp links are skipped (they don't share
//      a picture without signing in).
//   2. The page is loaded as a normal browser would (some sites turn away anything else), trying the
//      address as given, then the home page, then with and without www and https.
//   3. The picture, in order: the link-preview image (og:image / twitter:image), the image in the
//      page's structured data (JSON-LD), <link rel="image_src">, then the biggest photo on the page.
//   4. The image has to load, be a JPEG, PNG or WebP, and not be tiny. A link over 300 characters
//      (the rules' limit) is tried without its ?query.
// Writes a report to <Desktop>/Venue photos.csv.
//
// Runs as you: your Firebase CLI login (or GCP_TOKEN), which bypasses the security rules.
//
// Usage: node tools/venue-photos.mjs [--dry-run] [--limit N] [--no-osm]
import { readFileSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'
import { execSync } from 'node:child_process'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const plist = readFileSync(join(ROOT, 'GigBook', 'GoogleService-Info.plist'), 'utf8')
const PROJECT = plist.match(/<key>PROJECT_ID<\/key>\s*<string>([^<]+)<\/string>/)[1]
const DB = `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents`
const dryRun = process.argv.includes('--dry-run')
const useOSM = !process.argv.includes('--no-osm')
const limitArg = process.argv.indexOf('--limit')
const limit = limitArg > 0 ? Number(process.argv[limitArg + 1]) : Infinity
const report = join(homedir(), 'Desktop', 'Venue photos.csv')

async function accessToken() {
  if (process.env.GCP_TOKEN) return process.env.GCP_TOKEN.trim()
  const require = createRequire(import.meta.url)
  const ft = join(execSync('npm root -g').toString().trim(), 'firebase-tools')
  const auth = require(join(ft, 'lib', 'auth.js'))
  const account = auth.getGlobalDefaultAccount()
  if (!account?.tokens?.refresh_token) throw new Error('Sign in with `firebase login` first.')
  const t = await auth.getAccessToken(account.tokens.refresh_token, [])
  return t.access_token
}

const token = await accessToken()
const api = async (url, init = {}) => {
  const r = await fetch(url, { ...init, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json', ...(init.headers || {}) } })
  if (!r.ok) throw new Error(`${r.status} ${(await r.text()).slice(0, 300)}`)
  return r.json()
}

/** Every venue page made from public listings. */
async function unclaimedVenues() {
  const rows = await api(`${DB}:runQuery`, {
    method: 'POST',
    body: JSON.stringify({ structuredQuery: { from: [{ collectionId: 'venues' }], where: { fieldFilter: { field: { fieldPath: 'unclaimed' }, op: 'EQUAL', value: { booleanValue: true } } } } }),
  })
  return rows.filter(r => r.document).map(r => {
    const f = r.document.fields
    const s = k => f[k]?.stringValue ?? ''
    const n = k => f[k]?.doubleValue ?? (f[k]?.integerValue != null ? Number(f[k].integerValue) : null)
    return { path: r.document.name, id: s('id'), name: s('name'), website: s('website'), photoURL: s('photoURL'), lat: n('latitude'), lng: n('longitude') }
  })
}

// A normal desktop browser: several venue sites (Cloudflare, Squarespace settings) turn away bots.
const BROWSER = {
  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
  'Accept-Language': 'en-US,en;q=0.9',
}
const decode = s => s.replace(/&amp;/g, '&').replace(/&#x2F;/gi, '/').replace(/&#47;/g, '/').replace(/&quot;/g, '"').replace(/\\\//g, '/').trim()
const SOCIAL = /(^|\.)(facebook|fb|instagram|yelp|tripadvisor|linktr|twitter|x|tiktok|google|goo|youtube|youtu)\.(com|me|gl|ee)$/i

async function get(url, accept, ms = 15000) {
  return fetch(url, { headers: { ...BROWSER, Accept: accept }, redirect: 'follow', signal: AbortSignal.timeout(ms) })
}

/** Addresses to try for a website, most likely first. */
function addresses(website) {
  let site = website.trim()
  if (!/^https?:\/\//i.test(site)) site = 'https://' + site
  let u
  try { u = new URL(site) } catch { return [] }
  const host = u.hostname.replace(/^www\./, '')
  const out = [u.href, `https://${u.hostname}/`, `https://${u.hostname.startsWith('www.') ? host : 'www.' + host}/`, `http://${u.hostname}/`]
  return [...new Set(out)]
}

/** Every image a page names as its picture, best first, as absolute URLs. */
function pageImages(html, base) {
  const found = []
  const add = c => { if (!c) return; try { found.push(new URL(decode(c), base).href) } catch {} }
  const tags = re => [...html.matchAll(re)].map(m => m[0])
  const val = (tag, a) => { const m = tag.match(new RegExp(`\\b${a}\\s*=\\s*("([^"]*)"|'([^']*)'|([^\\s>]+))`, 'i')) || []; return m[2] ?? m[3] ?? m[4] ?? '' }
  const metas = tags(/<meta\b[^>]*>/gi)
  for (const key of ['og:image:secure_url', 'og:image', 'og:image:url', 'twitter:image', 'twitter:image:src', 'thumbnail']) {
    for (const t of metas) if ([val(t, 'property'), val(t, 'name'), val(t, 'itemprop')].some(v => v.toLowerCase() === key)) add(val(t, 'content'))
  }
  // Structured data: "image": "..." or ["..."] or {"url": "..."}.
  for (const m of html.matchAll(/<script[^>]+application\/ld\+json[^>]*>([\s\S]*?)<\/script>/gi)) {
    for (const im of m[1].matchAll(/"image"\s*:\s*(?:\[\s*)?(?:\{[^}]*?"url"\s*:\s*)?"([^"]+)"/g)) add(im[1])
  }
  for (const t of tags(/<link\b[^>]*>/gi)) if (/image_src/i.test(val(t, 'rel'))) add(val(t, 'href'))
  // The page's photos: biggest stated width first, then in page order; skips logos, icons and pixels.
  const imgs = tags(/<img\b[^>]*>/gi).map((t, i) => {
    let src = val(t, 'data-src') || val(t, 'data-lazy-src') || val(t, 'src')
    const srcset = val(t, 'srcset') || val(t, 'data-srcset')
    if (srcset) {
      const best = srcset.split(',').map(s => s.trim().split(/\s+/)).map(([u, w]) => [u, parseInt(w) || 0]).sort((a, b) => b[1] - a[1])[0]
      if (best?.[0]) src = best[0]
    }
    const w = parseInt(val(t, 'width')) || 0
    const text = (t + ' ' + src).toLowerCase()
    return { src, w, i, skip: !src || src.startsWith('data:') || /logo|icon|sprite|pixel|spacer|badge|avatar|emoji|\.svg|\.gif|tracking|1x1/.test(text) || (w && w < 300) }
  }).filter(x => !x.skip)
  imgs.sort((a, b) => (b.w - a.w) || (a.i - b.i))
  for (const x of imgs.slice(0, 6)) add(x.src)
  // Background images in inline styles (hero banners).
  for (const m of html.matchAll(/background(?:-image)?\s*:\s*url\(\s*['"]?([^'")]+)['"]?\s*\)/gi)) {
    if (!/logo|icon|\.svg|\.gif/i.test(m[1])) add(m[1])
  }
  return [...new Set(found)]
}

/** Whether a link is a usable photo; the link to save (maybe shortened), or a reason it isn't. */
async function checkImage(img) {
  if (img.startsWith('http://')) img = 'https://' + img.slice(7)
  if (!img.startsWith('https://')) return { why: 'not https' }
  if (/favicon|\.ico(\?|$)|\.svg(\?|$)|\.gif(\?|$)/i.test(img)) return { why: 'icon or svg' }
  // Site-builder graphics, flags, and pictures that aren't of the place (maps, flyers, menus, appeals).
  if (/parastorage\.com\/services|gstatic\.com|\/flags?\/|\bmaps?\b|[-_]map[-_.]|brochure|giving|donat|sched|calendar|menu|flyer|coupon|gift-?card|qr|placeholder|loading|gravatar|floor-?plan|review|border|early_childhood/i.test(img)
      || /^https:\/\/[^/]+\.(pics|xyz|top|click|buzz|icu|cfd|sbs)\//i.test(img)) return { why: 'not a picture of the place' }
  const tries = img.length > 300 ? [img.split('?')[0]] : [img]
  if (tries[0].length > 300) return { why: 'link too long' }
  for (const u of tries) {
    try {
      const r = await get(u, 'image/avif,image/webp,image/png,image/jpeg,*/*;q=0.8', 15000)
      const type = r.headers.get('content-type') || ''
      const size = Number(r.headers.get('content-length') || 0)
      r.body?.cancel()
      if (!r.ok) return { why: `image answered ${r.status}` }
      if (!/^image\/(jpeg|jpg|png|webp)/i.test(type)) return { why: `not a photo (${type || 'unknown'})` }
      // Real photos are rarely under 15 KB; site graphics often are.
      if (size && size < 15000) return { why: 'image too small' }
      if (size > 10_000_000) return { why: 'image too big' }
      return { url: u }
    } catch { return { why: 'image did not load' } }
  }
  return { why: 'no image' }
}

/** The venue's picture from its website, or a reason there isn't one. */
async function photoFor(website) {
  let host
  try { host = new URL(/^https?:\/\//i.test(website) ? website : 'https://' + website).hostname.replace(/^www\./, '') } catch { return { why: 'bad website' } }
  if (SOCIAL.test(host)) return { why: 'social page, not a website' }
  let lastWhy = 'site did not load'
  const seen = new Set()
  for (const addr of addresses(website)) {
    let page
    try { page = await get(addr, 'text/html,application/xhtml+xml,*/*;q=0.8') } catch { lastWhy = 'site did not load'; continue }
    if (!page.ok) { lastWhy = `site answered ${page.status}`; page.body?.cancel(); continue }
    if (seen.has(page.url)) { page.body?.cancel(); continue }
    seen.add(page.url)
    const html = (await page.text()).slice(0, 1_500_000)
    const imgs = pageImages(html, page.url)
    if (!imgs.length) { lastWhy = 'no picture on the site'; continue }
    for (const img of imgs.slice(0, 8)) {
      const r = await checkImage(img)
      if (r.url) return r
      lastWhy = r.why
    }
  }
  return { why: lastWhy }
}

// OpenStreetMap: websites for venues with none on their page, matched by name within ~250 m.
const norm = s => s.toLowerCase().normalize('NFKD').replace(/&/g, 'and').replace(/\b(the|bar|pub|tavern|lounge|club|chicago|inc|llc)\b/g, '').replace(/[^a-z0-9]/g, '')
async function osmWebsites(venues) {
  const pts = venues.filter(v => v.lat != null && v.lng != null)
  if (!pts.length) return new Map()
  const south = Math.min(...pts.map(v => v.lat)) - 0.01, north = Math.max(...pts.map(v => v.lat)) + 0.01
  const west = Math.min(...pts.map(v => v.lng)) - 0.01, east = Math.max(...pts.map(v => v.lng)) + 0.01
  const q = `[out:json][timeout:120];nwr["name"]["website"](${south},${west},${north},${east});out center tags;`
  let els = []
  for (const server of ['https://overpass-api.de/api/interpreter', 'https://overpass.kumi.systems/api/interpreter']) {
    try {
      const r = await fetch(server, { method: 'POST', body: 'data=' + encodeURIComponent(q), headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'User-Agent': 'ArtistSphere venue photos (artistsphere.app)' }, signal: AbortSignal.timeout(180000) })
      if (r.ok) { els = (await r.json()).elements || []; break }
    } catch {}
  }
  const out = new Map()
  for (const v of pts) {
    const key = norm(v.name)
    if (key.length < 3) continue
    const hit = els.find(e => {
      const lat = e.lat ?? e.center?.lat, lon = e.lon ?? e.center?.lon
      if (lat == null) return false
      const close = Math.abs(lat - v.lat) < 0.0025 && Math.abs(lon - v.lng) < 0.0033
      const n = norm(e.tags.name || '')
      return close && n.length >= 3 && (n === key || n.includes(key) || key.includes(n))
    })
    if (hit) out.set(v.id, hit.tags.website || hit.tags['contact:website'])
  }
  return out
}

const all = await unclaimedVenues()
const todo = all.filter(v => !v.photoURL).slice(0, limit)
console.log(`${all.length} listed venues: ${all.length - all.filter(v => !v.photoURL).length} already have a picture, ${todo.length} to try` +
  ` (${todo.filter(v => !v.website).length} with no website on their page)${dryRun ? ' (dry run)' : ''}`)
const fromOSM = useOSM ? await osmWebsites(todo.filter(v => !v.website)) : new Map()
if (useOSM) console.log(`OpenStreetMap found websites for ${fromOSM.size} of them`)

const out = [['Venue', 'Website', 'Photo', 'Why not']]
let saved = 0
const queue = [...todo]
await Promise.all(Array.from({ length: 8 }, async () => {
  for (let v; (v = queue.shift());) {
    const site = v.website || fromOSM.get(v.id) || ''
    const { url, why } = site ? await photoFor(site) : { why: 'no website' }
    out.push([v.name, site, url || '', why || ''])
    if (url && !dryRun) {
      // Only photoURL: updatedAt is left alone, since Discover sorts by it.
      await api(`https://firestore.googleapis.com/v1/${v.path}?updateMask.fieldPaths=photoURL`, {
        method: 'PATCH', body: JSON.stringify({ fields: { photoURL: { stringValue: url } } }),
      })
    }
    if (url) saved++
    process.stdout.write(url ? '+' : '.')
  }
}))
writeFileSync(report, out.map(r => r.map(c => `"${String(c).replace(/"/g, '""')}"`).join(',')).join('\r\n'))
const total = all.length - todo.length + saved
console.log(`\n${saved} more ${dryRun ? 'would get' : 'got'} a picture: ${total} of ${all.length} listed venues${dryRun ? ' would' : ''} have one. Report: ${report}`)
