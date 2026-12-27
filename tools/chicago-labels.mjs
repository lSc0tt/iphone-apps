// Builds a list of record labels based in Chicago from MusicBrainz (the free, open music database),
// for tools/seed-labels.mjs. Keeps labels that are still going (no end date) and are record labels
// (not distributors, pressing plants, publishers or rights bodies), with their genres and links.
// MusicBrainz asks for at most one request a second and a User-Agent that says who's asking.
//
// Usage: node tools/chicago-labels.mjs [out.json]   (default ../chicago-scan/out/labels.json)
import { writeFileSync, mkdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const out = process.argv[2] || join(ROOT, '..', 'chicago-scan', 'out', 'labels.json')
const CHICAGO = '29a709d8-0320-493e-8d0c-f2c386662b7f' // MusicBrainz area: Chicago, Illinois
const UA = 'ArtistSphere/1.0 (https://artistsphere.app)'
const KEEP_TYPES = new Set(['Original Production', 'Production', 'Imprint', 'Bootleg Production', undefined, null])
const ELECTRONIC = /house|techno|trance|electro|electronic|dance|edm|juke|footwork|ghetto|acid|ambient|drum and bass|dubstep|bass music|disco|industrial|idm|breakbeat|garage|minimal|deep house|synth/i

const sleep = ms => new Promise(r => setTimeout(r, ms))
async function mb(path) {
  for (let tries = 0; tries < 4; tries++) {
    const r = await fetch(`https://musicbrainz.org/ws/2/${path}${path.includes('?') ? '&' : '?'}fmt=json`, { headers: { 'User-Agent': UA } })
    await sleep(1100)
    if (r.status === 503) { await sleep(3000); continue }
    if (!r.ok) throw new Error(`${r.status} ${path}`)
    return r.json()
  }
  throw new Error(`gave up: ${path}`)
}

// 1. Every label MusicBrainz places in Chicago.
const found = new Map()
for (let offset = 0; ; offset += 100) {
  // Browsing by area has no cap (search stops at 500 results).
  const d = await mb(`label?area=${CHICAGO}&limit=100&offset=${offset}`)
  for (const l of d.labels) found.set(l.id, l)
  const total = d['label-count']
  process.stdout.write(`\rsearch ${Math.min(offset + 100, total)}/${total}`)
  if (offset + 100 >= total || !d.labels.length) break
}
const candidates = [...found.values()].filter(l => !l['life-span']?.ended && KEEP_TYPES.has(l.type))
console.log(`\n${found.size} in Chicago, ${candidates.length} still going and record labels`)

// 2. Genres and links for each.
const labels = []
let i = 0
for (const l of candidates) {
  i++
  let d
  try { d = await mb(`label/${l.id}?inc=url-rels+genres+tags`) } catch { continue }
  const urls = (d.relations || []).filter(r => r.url?.resource && !r.ended).map(r => ({ type: r.type, url: r.url.resource }))
  const pick = re => urls.find(u => re.test(u.url))?.url || ''
  const homepage = urls.find(u => u.type === 'official homepage')?.url || ''
  const tags = [...(d.genres || []), ...(d.tags || [])].sort((a, b) => (b.count || 0) - (a.count || 0)).map(t => t.name)
  labels.push({
    mbid: l.id, name: d.name, type: d.type || '', disambiguation: d.disambiguation || '', begin: d['life-span']?.begin || '',
    tags: [...new Set(tags)].slice(0, 12), electronic: tags.some(t => ELECTRONIC.test(t)),
    homepage, bandcamp: pick(/bandcamp\.com/), soundcloud: pick(/soundcloud\.com/), instagram: pick(/instagram\.com/),
    spotify: pick(/open\.spotify\.com/), discogs: pick(/discogs\.com/), facebook: pick(/facebook\.com/),
  })
  process.stdout.write(`\rdetails ${i}/${candidates.length}`)
}
mkdirSync(dirname(out), { recursive: true })
writeFileSync(out, JSON.stringify(labels, null, 1))
const withLink = labels.filter(l => l.homepage || l.bandcamp || l.soundcloud || l.instagram)
console.log(`\n${labels.length} labels (${labels.filter(l => l.electronic).length} electronic), ${withLink.length} with a website or music page. Saved ${out}`)
