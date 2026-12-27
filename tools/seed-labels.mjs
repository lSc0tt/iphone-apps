// Makes unclaimed label pages from the Chicago label list (tools/chicago-labels.mjs ->
// chicago-scan/out/labels.json), so artists can find local labels before they join. Works like
// seed-venues.mjs. For each label with a website or music page, it creates:
//   - an Auth account with a placeholder email (…@venues.artistsphere.app) and NO password, so nobody
//     can sign in to it until the label claims it at artistsphere.app/claim (functions/claim.js);
//   - users/{uid} (role label) and labels/{uid} (published, `unclaimed: true`, demos off);
//   - venueClaims/{sha256 of its claim code} with kind "label".
// Claim codes go to a CSV (default: Desktop/Chicago label claim codes.csv) and progress to
// <list>.seeded.json, so running it again only adds new labels and keeps the same codes.
//
// Runs as you (your Firebase CLI login, or GCP_TOKEN), which bypasses the security rules, so it
// checks every profile against the limits the rules use.
//
// Usage: node tools/seed-labels.mjs [labels.json] [--dry-run]
import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { homedir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'
import { execSync } from 'node:child_process'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const require = createRequire(import.meta.url)
const { newCode, hashCode, PLACEHOLDER_DOMAIN } = require(join(ROOT, 'firebase', 'functions', 'claim.js'))
const plist = readFileSync(join(ROOT, 'GigBook', 'GoogleService-Info.plist'), 'utf8')
const PROJECT = plist.match(/<key>PROJECT_ID<\/key>\s*<string>([^<]+)<\/string>/)[1]
const GENRES = [...readFileSync(join(ROOT, 'GigBook', 'Logic', 'GenreList.swift'), 'utf8').matchAll(/"([^"]+)"/g)].map(m => m[1])
const GENRE_BY_KEY = new Map(GENRES.map(g => [g.toLowerCase(), g]))
// MusicBrainz tags that differ from the app's genre names.
const ALIAS = {
  'electronic': 'Electronic', 'drum and bass': 'Drum & bass', 'hip hop': 'Hip-hop', 'hip-hop': 'Hip-hop', 'rhythm and blues': 'R&B',
  'r&b': 'R&B', 'rnb': 'R&B', 'juke': 'Footwork', 'footwork': 'Footwork', 'deep house': 'Deep house', 'acid house': 'Acid house',
  'chicago house': 'Chicago house', 'ghetto house': 'Ghetto house', 'minimal techno': 'Minimal / deep tech', 'detroit techno': 'Detroit techno',
  'dub techno': 'Dub techno', 'industrial': 'Industrial techno', 'post-punk': 'Post-punk', 'indie rock': 'Indie rock', 'free jazz': 'Free jazz',
}

const args = process.argv.slice(2)
const dryRun = args.includes('--dry-run')
const listPath = args.find(a => !a.startsWith('--')) || join(ROOT, '..', 'chicago-scan', 'out', 'labels.json')
const outCSV = process.env.CODES_CSV || join(homedir(), 'Desktop', 'Chicago label claim codes.csv')
const statePath = listPath.replace(/\.json$/, '') + '.seeded.json'
const state = existsSync(statePath) ? JSON.parse(readFileSync(statePath, 'utf8')) : {}

async function accessToken() {
  if (process.env.GCP_TOKEN) return process.env.GCP_TOKEN.trim()
  const auth = require(join(execSync('npm root -g').toString().trim(), 'firebase-tools', 'lib', 'auth.js'))
  return (await auth.getAccessToken(auth.getGlobalDefaultAccount().tokens.refresh_token, [])).access_token
}

const handle = url => (url.match(/instagram\.com\/([A-Za-z0-9._]+)/) || [])[1] || ''
function genresOf(tags) {
  const out = []
  for (const t of tags) {
    const k = t.toLowerCase().trim()
    const g = GENRE_BY_KEY.get(k) || (ALIAS[k] && (GENRE_BY_KEY.get(ALIAS[k].toLowerCase()) || null))
    if (g && !out.includes(g)) out.push(g)
  }
  return out.slice(0, 8)
}

function profile(l, uid) {
  const genres = genresOf(l.tags)
  const since = /^\d{4}/.test(l.begin) ? `, started in ${l.begin.slice(0, 4)}` : ''
  let about = `Record label in Chicago${since}.`
  if (genres.length) about += ` Music: ${genres.join(', ')}.`
  const site = l.homepage || l.bandcamp || ''
  return {
    id: uid, name: l.name.slice(0, 80), kind: l.type === 'Imprint' ? 'imprint' : 'independent', about: about.slice(0, 2000),
    city: 'Chicago', genres, roster: [], acceptingDemos: false, demoNotes: '', photoURL: '', contactName: '', phone: '', email: '',
    website: site.slice(0, 300), instagram: handle(l.instagram).slice(0, 300), soundcloud: (l.soundcloud || '').slice(0, 300),
    spotify: (l.spotify || '').slice(0, 300), published: true, unclaimed: true,
  }
}
const slug = s => s.toLowerCase().normalize('NFKD').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40) || 'label'

// --- Google APIs, as you ---
const token = dryRun ? '' : await accessToken()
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
const labels = list.filter(l => l.homepage || l.bandcamp || l.soundcloud || l.instagram)
  .map(l => ({ l, uid: 'chilabel' + l.mbid.replace(/-/g, '').slice(0, 20) }))
const fresh = labels.filter(x => !state[x.uid]?.seeded)
console.log(`${list.length} labels in the list, ${labels.length} with a website or music page, ${fresh.length} not made yet.${dryRun ? ' (dry run)' : ''}`)

for (const x of fresh) {
  const p = profile(x.l, x.uid)
  if (!p.name || p.genres.length > 8) throw new Error(`Bad profile for ${x.l.name}`)
  x.profile = p
  x.code = state[x.uid]?.code ?? newCode()
  x.login = state[x.uid]?.login ?? `label-${slug(x.l.name)}-${x.uid.slice(-6)}@${PLACEHOLDER_DOMAIN}`
}
if (dryRun) {
  for (const x of fresh.slice(0, 5)) console.log(JSON.stringify(x.profile), x.login)
  process.exit(0)
}

for (let i = 0; i < fresh.length; i += 100) {
  const chunk = fresh.slice(i, i + 100)
  const r = await call(`https://identitytoolkit.googleapis.com/v1/projects/${PROJECT}/accounts:batchCreate`, {
    users: chunk.map(x => ({ localId: x.uid, email: x.login, displayName: x.profile.name, emailVerified: false })),
    allowOverwrite: false,
  })
  for (const e of r.error || []) if (!/exist/i.test(e.message)) throw new Error(`Account ${chunk[e.index].uid}: ${e.message}`)
  const writes = chunk.flatMap(x => [
    setDoc(`users/${x.uid}`, { role: 'label', blocked: [] }, 'createdAt'),
    setDoc(`labels/${x.uid}`, x.profile, 'updatedAt'),
    setDoc(`venueClaims/${hashCode(x.code)}`, { uid: x.uid, name: x.profile.name, kind: 'label' }, 'createdAt'),
  ])
  await call(`https://firestore.googleapis.com/v1/${docs}:commit`, { writes })
  for (const x of chunk) state[x.uid] = { seeded: true, code: x.code, login: x.login, name: x.profile.name }
  writeFileSync(statePath, JSON.stringify(state, null, 1))
  console.log(`made ${Math.min(i + 100, fresh.length)} / ${fresh.length}`)
}

const esc = s => `"${String(s ?? '').replace(/"/g, '""')}"`
const rows = labels.filter(x => state[x.uid]?.seeded).map(({ l, uid }) => [
  l.name, l.electronic ? 'yes' : '', l.tags.slice(0, 5).join(', '), l.homepage, l.bandcamp, l.instagram, l.soundcloud,
  state[uid].code, `https://artistsphere.app/claim?code=${state[uid].code}`, uid,
])
writeFileSync(outCSV, '﻿' + [['Label', 'Electronic', 'Styles', 'Website', 'Bandcamp', 'Instagram', 'SoundCloud', 'Claim code', 'Claim link', 'Account ID'], ...rows]
  .map(r => r.map(esc).join(',')).join('\r\n'))
console.log(`Done. Claim codes for ${rows.length} labels are in ${outCSV}`)
