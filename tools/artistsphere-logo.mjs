// Artist Sphere's logo (the GigBook app): a white grid-line globe on black with a heavy, rounded
// hot-magenta letter A filling it. The A has a round domed top and even, straight-sided legs; its
// crossbar is an arrow lying on the globe's equator, pointing right.
// No dependencies. Writes:
//   GigBook/Assets.xcassets/AppIcon.appiconset/icon-1024.png   App Store icon (opaque RGB)
//   GigBook/Assets.xcassets/Logo.imageset/                      160 pt logo (launch + welcome screens)
//   GigBook/Assets.xcassets/LaunchBackground.colorset/          black behind the launch logo
//   branding/artistsphere-logo-1024.png                         same icon, for the website etc.
//   branding/artistsphere-preview.png                           big, home-screen and tiny sizes
// Usage: node tools/artistsphere-logo.mjs
import { deflateSync } from 'node:zlib'
import { mkdirSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const S = 1024

const hex = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16))
const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t)
const clamp = (v, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, v))
const smooth = t => { t = clamp(t); return t * t * (3 - 2 * t) }
/** Smooth union of two distances: like min, but rounds the join with a fillet of size k. */
const smin = (a, b, k) => { const h = clamp(0.5 + 0.5 * (b - a) / k); return b + (a - b) * h - k * h * (1 - h) }

// ── Palette: black background, white globe and grid, the A and arrow in high-contrast hot
// pink (#FF2E93, the Neon Afterhours primary pink: branding/Neon Afterhours Theme Design Board.png).
const BLACK = [0, 0, 0]
const WHITE = [255, 255, 255]
const PINK = hex('#ff2e93')

// ── Sizes.
const G = { x: 512, y: 512, r: 400 } // the globe
const RIM = 14       // rim half-width
const GRID = 9       // grid line half-width
const ARROW = 38     // arrow shaft half-width
const FILLET = 3     // a tiny soft join where a white line meets the pink (no white webbing)
const BLEND = 1.5    // pink/white edge stays crisp: white never tints or creeps onto the A

// ── Geometry on the sphere. Points are [x, y, z]: unit sphere, x right, y down, z toward you.
const proj = v => [G.x + G.r * v[0], G.y + G.r * v[1]]
// A gentle taper: full width facing you, a bit thinner toward the rim.
const facing = z => 0.78 + 0.22 * Math.sqrt(clamp(z))

// The letter A (the easel), lettered like a blend of the two reference fonts:
//  - Goji: one heavy, even stroke weight, fully rounded ends, smooth geometric curves.
//  - Bubble "Street Style": a round domed top instead of a point and a small counter.
// Its centerline is a true circular arch at the top (so both the outside and the little counter
// inside are round, not pointed), then straight legs tangent to it. The feet keep the same width
// as the rest of the stroke and end in plain round caps.
const A_TOP = 176, A_FOOT = 760   // y of the dome's centerline and of the feet
const A_SPREAD = 206              // how far each foot sits from center
const A_HALF = 54                 // stroke half-width (heavy, like Goji)
const DOME = 78                   // radius of the arch's centerline; counter top radius = DOME - A_HALF
const legPts = side => {
  const C = [0, A_TOP + DOME], F = [A_SPREAD, A_FOOT]            // right-hand leg, x from center
  const d = [F[0] - C[0], F[1] - C[1]], L = Math.hypot(...d), th = Math.acos(DOME / L)
  const rot = a => [(d[0] * Math.cos(a) - d[1] * Math.sin(a)) / L, (d[0] * Math.sin(a) + d[1] * Math.cos(a)) / L]
  const T = [rot(th), rot(-th)].map(u => [C[0] + DOME * u[0], C[1] + DOME * u[1]]).sort((a, b) => a[1] - b[1])[0]
  const pts = []
  const a1 = Math.atan2(T[1] - C[1], T[0] - C[0])                    // arc from straight up round to T
  for (let i = 0; i <= 30; i++) { const a = -Math.PI / 2 + (a1 + Math.PI / 2) * i / 30; pts.push([C[0] + DOME * Math.cos(a), C[1] + DOME * Math.sin(a)]) }
  for (let i = 1; i <= 60; i++) { const t = i / 60; pts.push([T[0] + (F[0] - T[0]) * t, T[1] + (F[1] - T[1]) * t]) }
  return pts.map(([x, y]) => [side * x / G.r, (y - G.y) / G.r, 1]) // z = 1: even weight
}
const legs = [legPts(-1), legPts(1)]

// The arrow lies exactly on the globe's center line (the equator), covering it from the left rim
// to just short of the right rim, and points right.
const HEAD_L = 150, HEAD_W = 100, HEAD_ROUND = 22 // a chunky, well-rounded head to match the A
const TIP_GAP = -14 // sharp tip's offset from the rim; rounding pulls the visible tip ~10 px inside
const tip = [G.x + G.r - RIM - TIP_GAP, G.y], ux = 1, uy = 0
const [bx, by] = [tip[0] - HEAD_L, G.y]
const TAIL_X = G.x - (G.r - RIM) + ARROW          // the round tail end just meets the rim
const shaft = Array.from({ length: 41 }, (_, i) => {
  const x = TAIL_X + (bx + 8 - TAIL_X) * i / 40
  return [(x - G.x) / G.r, 0, 1] // z = 1: even weight along the whole line
})
const head = [tip, [bx - uy * HEAD_W, by + ux * HEAD_W], [bx + uy * HEAD_W, by - ux * HEAD_W]]

// ── Distance functions (negative inside).
function segDist(x, y, ax, ay, bx, by) {
  const dx = bx - ax, dy = by - ay
  const t = clamp(((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy))
  return Math.hypot(x - ax - t * dx, y - ay - t * dy)
}
/** A wrapped line as screen segments with their half-widths, plus a padded bounding box. */
const toSegs = (pts, half) => {
  const segs = []
  for (let k = 0; k < pts.length - 1; k++) {
    const [ax, ay] = proj(pts[k]), [bx, by] = proj(pts[k + 1])
    segs.push([ax, ay, bx, by, half * facing((pts[k][2] + pts[k + 1][2]) / 2)])
  }
  const xs = segs.flatMap(s => [s[0], s[2]]), ys = segs.flatMap(s => [s[1], s[3]]), pad = half + FILLET + BLEND + 4
  return { segs, box: [Math.min(...xs) - pad, Math.min(...ys) - pad, Math.max(...xs) + pad, Math.max(...ys) + pad] }
}
const lineDist = (x, y, { segs, box }) => {
  if (x < box[0] || y < box[1] || x > box[2] || y > box[3]) return 1e9
  let d = 1e9
  for (const s of segs) d = Math.min(d, segDist(x, y, s[0], s[1], s[2], s[3]) - s[4])
  return d
}
// Rounded arrowhead: the triangle shrunk toward its incenter, then grown back by HEAD_ROUND.
const roundedHead = (() => {
  const [a, b, c] = head, la = Math.hypot(b[0] - c[0], b[1] - c[1]), lb = Math.hypot(a[0] - c[0], a[1] - c[1]), lc = Math.hypot(a[0] - b[0], a[1] - b[1])
  const per = la + lb + lc, I = [(la * a[0] + lb * b[0] + lc * c[0]) / per, (la * a[1] + lb * b[1] + lc * c[1]) / per]
  const s = per / 2, inr = Math.sqrt((s - la) * (s - lb) * (s - lc) / s), k = (inr - HEAD_ROUND) / inr
  return head.map(([x, y]) => [I[0] + (x - I[0]) * k, I[1] + (y - I[1]) * k])
})()
const headDist = (x, y) => {
  const t = roundedHead, side = (p, q) => (q[0] - p[0]) * (y - p[1]) - (q[1] - p[1]) * (x - p[0])
  const s1 = side(t[0], t[1]), s2 = side(t[1], t[2]), s3 = side(t[2], t[0])
  const e = Math.min(segDist(x, y, ...t[0], ...t[1]), segDist(x, y, ...t[1], ...t[2]), segDist(x, y, ...t[2], ...t[0]))
  const inside = (s1 >= 0 && s2 >= 0 && s3 >= 0) || (s1 <= 0 && s2 <= 0 && s3 <= 0)
  return (inside ? -e : e) - HEAD_ROUND
}

const legShapes = legs.map(l => toSegs(l, A_HALF))
const shaftShape = toSegs(shaft, ARROW)

/** The pink mark: the A and the arrow fused with soft joins, trimmed to the globe. */
const pinkDist = (x, y, disc) => {
  let d = 1e9
  for (const l of legShapes) d = smin(d, lineDist(x, y, l), 10)
  d = smin(d, lineDist(x, y, shaftShape), 10)
  d = smin(d, headDist(x, y), 6)
  return -smin(-d, RIM - disc, 8) // never past the globe's outer curve, with rounded corners
}

const LATS = [-60, -30, 0, 30, 60].map(a => a * Math.PI / 180)
const LONS = [-52, -24, 0, 24, 52].map(a => Math.sin(a * Math.PI / 180))
/** The white globe: lat/long grid and rim, every crossing and T-join softly filleted. */
const whiteDist = (x, y, disc) => {
  const dx = x - G.x, dy = y - G.y
  let d = Math.abs(disc) - RIM
  const inside = Math.max(0, G.r * G.r - dy * dy), half = Math.sqrt(inside)
  for (const lat of LATS) d = smin(d, Math.max(Math.abs(dy + G.r * Math.sin(lat)) - GRID, disc), 7)
  for (const s of LONS) {
    const slope = half > 1 ? dy * s / half : 1e3 // dx/dy of the meridian, to get true distance
    d = smin(d, Math.max(Math.abs(dx - half * s) / Math.sqrt(1 + slope * slope) - GRID, disc), 7)
  }
  return d
}

// ── Render: one sample per pixel; distances give exact anti-aliasing.
const rgb = Buffer.alloc(S * S * 3)
for (let py = 0; py < S; py++) for (let px = 0; px < S; px++) {
  const x = px + 0.5, y = py + 0.5, disc = Math.hypot(x - G.x, y - G.y) - G.r
  let c = BLACK
  if (disc < RIM + 2) {
    const dw = whiteDist(x, y, disc), dp = pinkDist(x, y, disc)
    const d = smin(dw, dp, FILLET)                 // white and pink flow together
    // Pink on top. Outside it, color follows whichever shape is nearer, so the pink edge stays
    // crisp against black and only a white line that runs into the pink warms toward it.
    const pink = dp <= 0 ? 1 : smooth(0.5 + (dw - dp) / (2 * BLEND))
    c = mix(BLACK, mix(WHITE, PINK, pink), clamp(0.5 - d))
  }
  const o = (py * S + px) * 3
  rgb[o] = Math.round(c[0]); rgb[o + 1] = Math.round(c[1]); rgb[o + 2] = Math.round(c[2])
}

// ── Write.
function png(width, height, data) {
  const table = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0 })
  const crc = b => { let c = 0xffffffff; for (const v of b) c = table[(c ^ v) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0 }
  const chunk = (type, d) => {
    const len = Buffer.alloc(4); len.writeUInt32BE(d.length)
    const td = Buffer.concat([Buffer.from(type), d]), c = Buffer.alloc(4); c.writeUInt32BE(crc(td))
    return Buffer.concat([len, td, c])
  }
  const ihdr = Buffer.alloc(13)
  ihdr.writeUInt32BE(width, 0); ihdr.writeUInt32BE(height, 4); ihdr[8] = 8; ihdr[9] = 2
  const raw = Buffer.alloc((width * 3 + 1) * height)
  for (let y = 0; y < height; y++) data.copy(raw, y * (width * 3 + 1) + 1, y * width * 3, (y + 1) * width * 3)
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw, { level: 9 })), chunk('IEND', Buffer.alloc(0))])
}

/** The logo box-filtered down to size x size pixels. */
function shrink(size) {
  const out = Buffer.alloc(size * size * 3), k = S / size
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
    let r = 0, g = 0, b = 0, n = 0
    for (let sy = Math.floor(y * k); sy < Math.floor((y + 1) * k); sy++) for (let sx = Math.floor(x * k); sx < Math.floor((x + 1) * k); sx++) {
      const i = (sy * S + sx) * 3; r += rgb[i]; g += rgb[i + 1]; b += rgb[i + 2]; n++
    }
    const o = (y * size + x) * 3
    out[o] = Math.round(r / n); out[o + 1] = Math.round(g / n); out[o + 2] = Math.round(b / n)
  }
  return out
}
const json = o => JSON.stringify(o, null, 2) + '\n'
const ASSETS = join(ROOT, 'GigBook', 'Assets.xcassets')

const iconDir = join(ASSETS, 'AppIcon.appiconset')
mkdirSync(iconDir, { recursive: true })
writeFileSync(join(iconDir, 'icon-1024.png'), png(S, S, rgb))

// "Logo": the same art at 160 pt for the launch screen and the welcome screen.
const LOGO_PT = 160
const logoDir = join(ASSETS, 'Logo.imageset')
mkdirSync(logoDir, { recursive: true })
for (const scale of [2, 3]) writeFileSync(join(logoDir, `logo@${scale}x.png`), png(LOGO_PT * scale, LOGO_PT * scale, shrink(LOGO_PT * scale)))
writeFileSync(join(logoDir, 'Contents.json'), json({
  images: [{ idiom: 'universal', scale: '1x' },
    ...[2, 3].map(scale => ({ filename: `logo@${scale}x.png`, idiom: 'universal', scale: `${scale}x` }))],
  info: { author: 'xcode', version: 1 },
}))
// "LaunchBackground": black, so the launch screen's logo has no visible edge.
const bgDir = join(ASSETS, 'LaunchBackground.colorset')
mkdirSync(bgDir, { recursive: true })
writeFileSync(join(bgDir, 'Contents.json'), json({
  colors: [{ color: { 'color-space': 'srgb', components: { red: '0.000', green: '0.000', blue: '0.000', alpha: '1.000' } }, idiom: 'universal' }],
  info: { author: 'xcode', version: 1 },
}))

mkdirSync(join(ROOT, 'branding'), { recursive: true })
writeFileSync(join(ROOT, 'branding', 'artistsphere-logo-1024.png'), png(S, S, rgb))

// Preview: 540 px, home-screen size (180) and tiny (60), each with iOS-ish rounded corners.
const W = 900, H = 620, sheet = Buffer.alloc(W * H * 3, 0x2a)
function tile(tx, ty, size) {
  const k = S / size, rad = size * 0.2237
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
    const cx = clamp(x, rad, size - rad), cy = clamp(y, rad, size - rad)
    if ((x - cx) ** 2 + (y - cy) ** 2 > rad * rad) continue
    let r = 0, g = 0, b = 0, n = 0
    for (let sy = Math.floor(y * k); sy < Math.floor((y + 1) * k); sy++) for (let sx = Math.floor(x * k); sx < Math.floor((x + 1) * k); sx++) {
      const i = (sy * S + sx) * 3; r += rgb[i]; g += rgb[i + 1]; b += rgb[i + 2]; n++
    }
    const o = ((ty + y) * W + tx + x) * 3
    sheet[o] = r / n; sheet[o + 1] = g / n; sheet[o + 2] = b / n
  }
}
tile(40, 40, 540); tile(640, 40, 180); tile(640, 260, 60)
writeFileSync(join(ROOT, 'branding', 'artistsphere-preview.png'), png(W, H, sheet))
console.log('wrote GigBook icon, Logo, LaunchBackground and branding/artistsphere-*')
