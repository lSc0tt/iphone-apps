// Gives venue pages made from public listings (unclaimed, seeded by seed-venues.mjs) a profile picture
// from their own website: the image the site shares for link previews (og:image / twitter:image), the
// one you see when the site is pasted into a text. Saves only the link, as photoURL, so the app shows
// it like any other profile picture and never asks Google for a photo. Google's own place photos can't
// be stored (Maps terms), which is why they aren't used here.
//
// Skips venues that already have a picture or no website, and images that aren't a plain https JPEG,
// PNG or WebP. Writes a report to <Desktop>/Venue photos.csv.
//
// Runs as you: your Firebase CLI login (or GCP_TOKEN), which bypasses the security rules; photoURL is
// checked against the same 300-character limit the rules use.
//
// Usage: node tools/venue-photos.mjs [--dry-run] [--limit N]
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
    return { path: r.document.name, id: s('id'), name: s('name'), website: s('website'), photoURL: s('photoURL') }
  })
}

const UA = 'Mozilla/5.0 (compatible; ArtistSphereBot/1.0; +https://artistsphere.app)'
const decode = s => s.replace(/&amp;/g, '&').replace(/&#x2F;/gi, '/').replace(/&#47;/g, '/').replace(/&quot;/g, '"').trim()

/** The link-preview image a page names, as an absolute URL. */
function previewImage(html, base) {
  const metas = [...html.matchAll(/<meta\b[^>]*>/gi)].map(m => m[0])
  const attr = (tag, a) => (tag.match(new RegExp(`\\b${a}\\s*=\\s*("([^"]*)"|'([^']*)')`, 'i')) || [])
  const val = (tag, a) => { const m = attr(tag, a); return m[2] ?? m[3] ?? '' }
  for (const key of ['og:image:secure_url', 'og:image', 'og:image:url', 'twitter:image', 'twitter:image:src']) {
    const tag = metas.find(t => [val(t, 'property'), val(t, 'name')].some(v => v.toLowerCase() === key))
    const c = tag && decode(val(tag, 'content'))
    if (c) { try { return new URL(c, base).href } catch {} }
  }
  return ''
}

async function get(url, ms = 12000) {
  return fetch(url, { headers: { 'User-Agent': UA, Accept: 'text/html,image/*;q=0.9,*/*;q=0.8' }, redirect: 'follow', signal: AbortSignal.timeout(ms) })
}

/** The venue's picture from its website, or a reason there isn't one. */
async function photoFor(website) {
  let site = website.trim()
  if (!/^https?:\/\//i.test(site)) site = 'https://' + site
  let page
  try { page = await get(site) } catch (e) { return { why: 'site did not load' } }
  if (!page.ok) return { why: `site answered ${page.status}` }
  const html = (await page.text()).slice(0, 600000)
  let img = previewImage(html, page.url)
  if (!img) return { why: 'no preview image' }
  if (img.startsWith('http://')) img = 'https://' + img.slice(7)
  if (!img.startsWith('https://')) return { why: 'not https' }
  if (img.length > 300) return { why: 'link too long' }
  if (/favicon|\.ico(\?|$)|\.svg(\?|$)|\.gif(\?|$)/i.test(img)) return { why: 'icon or svg' }
  try {
    const r = await get(img, 12000)
    const type = r.headers.get('content-type') || ''
    const size = Number(r.headers.get('content-length') || 0)
    r.body?.cancel()
    if (!r.ok) return { why: `image answered ${r.status}` }
    if (!/^image\/(jpeg|jpg|png|webp)/i.test(type)) return { why: `not a photo (${type || 'unknown'})` }
    if (size && size < 3000) return { why: 'image too small' }
    if (size > 8_000_000) return { why: 'image too big' }
  } catch { return { why: 'image did not load' } }
  return { url: img }
}

const venues = (await unclaimedVenues()).filter(v => !v.photoURL && v.website).slice(0, limit)
console.log(`${venues.length} venues without a picture that have a website${dryRun ? ' (dry run)' : ''}`)
const out = [['Venue', 'Website', 'Photo', 'Why not']]
let saved = 0
const queue = [...venues]
await Promise.all(Array.from({ length: 6 }, async () => {
  for (let v; (v = queue.shift());) {
    const { url, why } = await photoFor(v.website)
    out.push([v.name, v.website, url || '', why || ''])
    if (url && !dryRun) {
      await api(`https://firestore.googleapis.com/v1/${v.path}?updateMask.fieldPaths=photoURL`, {
        method: 'PATCH',
        // updatedAt is left alone: Discover sorts by it, and these shouldn't jump above real venues.
        body: JSON.stringify({ fields: { photoURL: { stringValue: url } } }),
      })
    }
    if (url) saved++
    process.stdout.write(url ? '+' : '.')
  }
}))
const csv = out.map(r => r.map(c => `"${String(c).replace(/"/g, '""')}"`).join(',')).join('\r\n')
writeFileSync(report, csv)
console.log(`\n${saved} of ${venues.length} ${dryRun ? 'would get' : 'got'} a picture. Report: ${report}`)
