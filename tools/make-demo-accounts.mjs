// Makes (or refreshes) demo accounts for Artist Sphere: an artist, a venue and a label, each with a
// filled-in, published profile, and a fan with a name for messages, so a reviewer (or you) can try
// search, booking requests, demos and messages.
// It signs up through Firebase Auth and writes the profiles as that user, so firebase/firestore.rules
// check them exactly as they check the app. Nothing secret is stored here: pass the passwords in.
//
// Usage (PowerShell):
//   $env:DEMO_PASSWORD = '<a long random password>'; node tools/make-demo-accounts.mjs
// Emails default to Gmail "+" aliases of DEMO_EMAIL_BASE (user@gmail.com -> user+artistsphere-artist@gmail.com).
// DEMO_TAG changes the "artistsphere" part, for a separate set of test accounts.
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const plist = readFileSync(join(ROOT, 'GigBook', 'GoogleService-Info.plist'), 'utf8')
const val = k => plist.match(new RegExp(`<key>${k}</key>\\s*<string>([^<]+)</string>`))[1]
const API_KEY = val('API_KEY'), PROJECT = val('PROJECT_ID'), BUNDLE = val('BUNDLE_ID')

const password = process.env.DEMO_PASSWORD
const base = process.env.DEMO_EMAIL_BASE
if (!password || password.length < 12 || !base?.includes('@')) {
  console.error('Set DEMO_PASSWORD (12+ characters) and DEMO_EMAIL_BASE (an email you own).')
  process.exit(1)
}
const prefix = process.env.DEMO_TAG || 'artistsphere'
const alias = tag => base.replace('@', `+${tag.replace('artistsphere', prefix)}@`)

const headers = { 'Content-Type': 'application/json', 'X-Ios-Bundle-Identifier': BUNDLE }
async function call(url, body, token) {
  const res = await fetch(url, { method: 'POST', headers: token ? { ...headers, Authorization: `Bearer ${token}` } : headers, body: JSON.stringify(body) })
  const json = await res.json().catch(() => ({}))
  if (!res.ok) throw new Error(`${url.split('?')[0].split('/').pop()}: ${json.error?.message ?? res.status}`)
  return json
}
/** Signs up, or signs in if the account already exists. */
async function account(email) {
  const auth = 'https://identitytoolkit.googleapis.com/v1/accounts'
  try {
    return await call(`${auth}:signUp?key=${API_KEY}`, { email, password, returnSecureToken: true })
  } catch (e) {
    if (!String(e.message).includes('EMAIL_EXISTS')) throw e
    return await call(`${auth}:signInWithPassword?key=${API_KEY}`, { email, password, returnSecureToken: true })
  }
}

// Firestore REST values.
const v = x => {
  if (x === null || x === undefined) return { nullValue: null }
  if (typeof x === 'boolean') return { booleanValue: x }
  if (Number.isInteger(x)) return { integerValue: String(x) }
  if (typeof x === 'number') return { doubleValue: x }
  if (typeof x === 'string') return { stringValue: x }
  if (Array.isArray(x)) return { arrayValue: { values: x.map(v) } }
  return { mapValue: { fields: Object.fromEntries(Object.entries(x).map(([k, y]) => [k, v(y)])) } }
}
const docs = `projects/${PROJECT}/databases/(default)/documents`
const commitURL = `https://firestore.googleapis.com/v1/${docs}:commit`
const getDoc = async (path, token) =>
  (await fetch(`https://firestore.googleapis.com/v1/${docs}/${path}`, { headers: { ...headers, Authorization: `Bearer ${token}` } })).ok
/** Writes doc `path` with `data`, plus a server timestamp in `stampField` (the rules require request.time). */
const write = (path, data, stampField, token) => call(commitURL, {
  writes: [{ update: { name: `${docs}/${path}`, fields: v(data).mapValue.fields },
    updateTransforms: [{ fieldPath: stampField, setToServerValue: 'REQUEST_TIME' }] }],
}, token)

async function makeDemo(role, email, profile) {
  const a = await account(email), uid = a.localId, token = a.idToken
  if (!(await getDoc(`users/${uid}`, token))) await write(`users/${uid}`, { role, blocked: [] }, 'createdAt', token)
  // Fans have no profile page, just the card (name and photo) other people see in messages.
  await write(`${role}s/${uid}`, { ...profile, id: uid }, 'updatedAt', token)
  console.log(`${role}: ${email} (uid ${uid})`)
}

await makeDemo('artist', alias('artistsphere-artist'), {
  name: 'Neon Avenue (Demo)', kind: 'dj',
  bio: 'Demo account for App Review. Open-format DJ playing house, disco and Top 40 for bars, clubs and private events.',
  city: 'Miami', genres: ['House', 'Disco', 'Open format', 'Top 40'],
  services: [
    { id: 'demo-set-2h', name: 'DJ set, 2 hours', minutes: 120, price: 300, details: 'Own controller and headphones; venue provides PA.' },
    { id: 'demo-set-4h', name: 'DJ set, 4 hours', minutes: 240, price: 550, details: 'Includes a short break and a requests hour.' },
  ],
  photoURL: '', instagram: '', soundcloud: '', spotify: '', youtube: '', website: '',
  minPrice: 300, published: true,
})
await makeDemo('venue', alias('artistsphere-venue'), {
  name: 'The Lantern Room (Demo)', kind: 'bar',
  about: 'Demo account for App Review. A cocktail bar with live DJs Thursday to Saturday.',
  address: '100 Biscayne Blvd, Miami, FL 33132', city: 'Miami', latitude: 25.7743, longitude: -80.1863,
  capacity: 150, genres: ['House', 'Disco', 'R&B'],
  stage: 'DJ booth by the bar', soundSystem: 'Two QSC K12.2 tops and a KS118 sub', backline: 'Pioneer DJM-900 mixer, two CDJ-3000s',
  hours: 'Thu-Sat 8 pm - 2 am', typicalPay: '$250-400 per night', photoURL: '',
  contactName: 'Demo Booker', phone: '', email: alias('artistsphere-venue'), website: '', instagram: '', published: true,
})
await makeDemo('label', alias('artistsphere-label'), {
  name: 'Night Shift Records (Demo)', kind: 'independent',
  about: 'Demo account. An independent house and disco label putting on monthly label nights.',
  city: 'Miami', genres: ['House', 'Disco'], roster: ['Neon Avenue (Demo)'],
  acceptingDemos: true, demoNotes: 'Private SoundCloud links, up to 3 tracks.',
  photoURL: '', contactName: 'Demo A&R', phone: '', email: alias('artistsphere-label'), website: '', instagram: '',
  soundcloud: '', spotify: '', published: true,
})
await makeDemo('fan', alias('artistsphere-fan'), { name: 'Demo Fan', photoURL: '' })
console.log('Done. The artist, venue and label profiles are published and can find each other in Discover.')
