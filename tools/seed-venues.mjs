// Makes unclaimed venue pages from a list of real venues (chicago-scan/out/venues.json), so artists can
// find them before the venues join. For each venue it creates:
//   - an Auth account with a placeholder email (…@venues.artistsphere.app) and NO password, so nobody
//     can sign in to it until the venue claims it at artistsphere.app/claim (functions/claim.js);
//   - users/{uid} (role venue) and venues/{uid} (published, with `unclaimed: true`);
//   - venueClaims/{sha256 of its claim code}.
// It writes the claim codes to a CSV (default: Desktop/Chicago venue claim codes.csv) for outreach, and
// keeps its progress in <list>.seeded.json beside the list, so running it again only adds new venues
// and reuses the same codes. Codes are never stored in the repo or in Firestore, only their hashes.
//
// Runs as you (your Google Cloud login), which bypasses the security rules, so it checks every profile
// against the same limits the rules use.
//
// Usage (PowerShell):
//   $env:GCP_TOKEN = (gcloud auth print-access-token); node tools/seed-venues.mjs ..\chicago-scan\out\venues.json [--dry-run]
import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { homedir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const require = createRequire(import.meta.url)
const { newCode, hashCode, PLACEHOLDER_DOMAIN } = require(join(ROOT, 'firebase', 'functions', 'claim.js'))
const plist = readFileSync(join(ROOT, 'GigBook', 'GoogleService-Info.plist'), 'utf8')
const PROJECT = plist.match(/<key>PROJECT_ID<\/key>\s*<string>([^<]+)<\/string>/)[1]
const GENRES = new Set([...readFileSync(join(ROOT, 'GigBook', 'Logic', 'GenreList.swift'), 'utf8').matchAll(/"([^"]+)"/g)].map(m => m[1]))

const listPath = process.argv[2]
const dryRun = process.argv.includes('--dry-run')
const outCSV = process.env.CODES_CSV || join(homedir(), 'Desktop', 'Chicago venue claim codes.csv')
const token = process.env.GCP_TOKEN?.trim()
if (!listPath || (!token && !dryRun)) {
  console.error('Usage: GCP_TOKEN=$(gcloud auth print-access-token) node tools/seed-venues.mjs <venues.json> [--dry-run]')
  process.exit(1)
}
const statePath = listPath.replace(/\.json$/, '') + '.seeded.json'
const state = existsSync(statePath) ? JSON.parse(readFileSync(statePath, 'utf8')) : {}

// Not venues (DJ companies, agencies, school theaters), even though Google files them as one.
const NOT_VENUES = /disc jockey|dorothy menker|stage center theatre|sound & entertainment|^tag entertainment|^entertainment zone|university|college|school|conservatory/i

const KIND = {
  'Bar': 'bar', 'Pub': 'bar', 'Cocktail bar': 'bar', 'Lounge bar': 'bar', 'Sports bar': 'bar', 'Wine bar': 'bar', 'Beer garden': 'bar',
  'Brewpub': 'brewery', 'Night club': 'club', 'Comedy club': 'theater', 'Performing arts theater': 'theater', 'Amphitheater': 'theater',
  'Event venue': 'eventSpace', 'Banquet hall': 'eventSpace', 'Wedding venue': 'eventSpace',
}
function kindOf(v) {
  if (KIND[v.Type]) return KIND[v.Type]
  if (/tavern|\bbar\b|pub|saloon|lounge/i.test(v.Name)) return 'bar'
  if (/theat|hall|ballroom|auditorium|amphi/i.test(v.Name)) return 'theater'
  return 'club'
}
const GENRE_MAP = { 'R&B / Soul': ['R&B', 'Soul'], 'Irish': ['Celtic & Irish'] }
const NIGHTS = { 'Karaoke': 'karaoke', 'Open mic': 'open mic nights', 'Piano bar': 'a piano bar' }

function profile(v, uid) {
  const music = v.Music.split(',').map(s => s.trim()).filter(Boolean)
  const genres = [...new Set(music.flatMap(g => GENRE_MAP[g] ?? [g]).filter(g => GENRES.has(g)))].slice(0, 8)
  const nights = music.map(g => NIGHTS[g]).filter(Boolean)
  const books = v.Books.split(',').map(s => s.trim())
  const djs = books.includes('DJs'), bands = books.includes('Musicians / bands')
  const forEvents = books.some(b => b.includes('(events)')) && !djs && !bands
  const who = djs && bands ? 'musicians and DJs' : djs ? 'DJs' : bands ? 'bands and musicians' : 'DJs and musicians'
  const address = v.Address.replace(/, USA$/, '')
  const city = (address.match(/,\s*([^,]+),\s*[A-Z]{2}\b/) || [])[1] || 'Chicago'
  let about = `${v.Type} in ${city} that books ${who}${forEvents ? ' for private events' : ''}.`
  if (genres.length) about += ` Music: ${genres.join(', ')}.`
  if (nights.length) about += ` Also hosts ${nights.join(' and ')}.`
  return {
    id: uid, name: v.Name.slice(0, 80), kind: kindOf(v), about, address: address.slice(0, 300), city: city.slice(0, 80),
    ...(v.lat != null ? { latitude: v.lat, longitude: v.lng } : {}),
    capacity: 0, genres, stage: '', soundSystem: '', backline: '', hours: '', typicalPay: '', photoURL: '',
    contactName: '', phone: (v.Phone || '').slice(0, 80), email: '', website: (v.Website || '').slice(0, 300), instagram: '',
    published: true, unclaimed: true,
  }
}

const slug = s => s.toLowerCase().normalize('NFKD').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40) || 'venue'
function uidOf(v) {
  const cid = (v['Google Maps'].match(/cid=(\d+)/) || [])[1]
  if (cid) return `chi${cid}`
  return 'chi' + hashCode(v.Name + v.Address).slice(0, 20)
}

// --- Google APIs, as you ---
const headers = { Authorization: `Bearer ${token}`, 'x-goog-user-project': PROJECT, 'Content-Type': 'application/json' }
async function call(url, body) {
  const res = await fetch(url, { method: 'POST', headers, body: JSON.stringify(body) })
  const json = await res.json().catch(() => ({}))
  if (!res.ok) throw new Error(`${url.split('/').pop()}: ${res.status} ${json.error?.message ?? ''}`)
  return json
}
const val = x => {
  if (x === null || x === undefined) return { nullValue: null }
  if (typeof x === 'boolean') return { booleanValue: x }
  if (Number.isInteger(x)) return { integerValue: String(x) }
  if (typeof x === 'number') return { doubleValue: x }
  if (typeof x === 'string') return { stringValue: x }
  if (Array.isArray(x)) return { arrayValue: { values: x.map(val) } }
  return { mapValue: { fields: Object.fromEntries(Object.entries(x).map(([k, y]) => [k, val(y)])) } }
}
const docs = `projects/${PROJECT}/databases/(default)/documents`
const setDoc = (path, data, stamp) => ({
  update: { name: `${docs}/${path}`, fields: val(data).mapValue.fields },
  updateTransforms: [{ fieldPath: stamp, setToServerValue: 'REQUEST_TIME' }],
})

// --- Main ---
const list = JSON.parse(readFileSync(listPath, 'utf8'))
const venues = [], seen = new Set()
for (const v of list) {
  if (NOT_VENUES.test(v.Name)) continue
  const uid = uidOf(v)
  if (seen.has(uid)) continue
  seen.add(uid)
  venues.push({ v, uid })
}
const fresh = venues.filter(x => !state[x.uid]?.seeded)
console.log(`${venues.length} venues in the list, ${fresh.length} not made yet.${dryRun ? ' (dry run)' : ''}`)

for (const x of fresh) {
  const p = profile(x.v, x.uid)
  if (!p.name || p.about.length > 2000 || p.genres.length > 8 || !['bar', 'club', 'brewery', 'theater', 'eventSpace'].includes(p.kind)) {
    throw new Error(`Bad profile for ${x.v.Name}`)
  }
  x.profile = p
  x.code = state[x.uid]?.code ?? newCode()
  x.login = state[x.uid]?.login ?? `${slug(x.v.Name)}-${x.uid.slice(-6)}@${PLACEHOLDER_DOMAIN}`
}
if (dryRun) {
  for (const x of fresh.slice(0, 5)) console.log(JSON.stringify(x.profile), x.login)
  process.exit(0)
}

for (let i = 0; i < fresh.length; i += 100) {
  const chunk = fresh.slice(i, i + 100)
  // Accounts: no password, so they can't be signed in to until claimed.
  const r = await call(`https://identitytoolkit.googleapis.com/v1/projects/${PROJECT}/accounts:batchCreate`, {
    users: chunk.map(x => ({ localId: x.uid, email: x.login, displayName: x.profile.name, emailVerified: false })),
    allowOverwrite: false,
  })
  const failed = new Map((r.error || []).map(e => [chunk[e.index].uid, e.message]))
  // Already made on an earlier run that stopped before saving its progress: fine.
  for (const [uid, msg] of failed) if (!/exist/i.test(msg)) throw new Error(`Account ${uid}: ${msg}`)

  const writes = chunk.flatMap(x => [
    setDoc(`users/${x.uid}`, { role: 'venue', blocked: [] }, 'createdAt'),
    setDoc(`venues/${x.uid}`, x.profile, 'updatedAt'),
    setDoc(`venueClaims/${hashCode(x.code)}`, { uid: x.uid, name: x.profile.name }, 'createdAt'),
  ])
  await call(`https://firestore.googleapis.com/v1/${docs}:commit`, { writes })
  for (const x of chunk) state[x.uid] = { seeded: true, code: x.code, login: x.login, name: x.profile.name }
  writeFileSync(statePath, JSON.stringify(state, null, 1))
  console.log(`made ${Math.min(i + 100, fresh.length)} / ${fresh.length}`)
}

// Outreach sheet: every venue made so far, with its code and link.
const esc = s => `"${String(s ?? '').replace(/"/g, '""')}"`
const rows = venues.filter(x => state[x.uid]?.seeded).map(({ v, uid }) => [
  v.Confidence, v.Name, v.Type, v.Address, v.Phone, v.Email, v.Website, state[uid].code,
  `https://artistsphere.app/claim?code=${state[uid].code}`, uid,
])
writeFileSync(outCSV, '﻿' + [['Confidence', 'Name', 'Type', 'Address', 'Phone', 'Email (from their website)', 'Website', 'Claim code', 'Claim link', 'Account ID'], ...rows]
  .map(r => r.map(esc).join(',')).join('\r\n'))
console.log(`Done. Claim codes for ${rows.length} venues are in ${outCSV}`)
