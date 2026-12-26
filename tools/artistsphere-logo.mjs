// Artist Sphere's logo, "Orbit" (branding/redesign/board.png): a heavy hot-pink letter A on black
// whose crossbar is an arrow pointing right, flying through one tilted white ring. The ring passes
// behind the A at the top and in front of it at the bottom, with a thin black gap where it crosses
// the pink so the two never blur together, even at notification size.
// No dependencies. Writes every icon from the same drawing:
//   GigBook/Assets.xcassets/AppIcon.appiconset/icon-1024.png   App Store icon (opaque RGB)
//   GigBook/Assets.xcassets/Logo.imageset/                      160 pt logo (launch + welcome screens)
//   GigBook/Assets.xcassets/LaunchBackground.colorset/          black behind the launch logo
//   ArtistSphereAndroid/.../mipmap-*/ic_launcher.png, drawable-nodpi/logo.png
//   ArtistSphereWeb/public/icons/icon-{512,1024}.png, ArtistSphereWeb/public/mark.svg
//   firebase/site/logo.png, firebase/site/mark.svg, ArtistSphereDesktop/assets/icon.png
//   branding/artistsphere-logo-1024.png, -play-icon-512, -stripe-icon-{128,512}, -preview.png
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
/** Coverage of a shape at distance d (negative inside): exact one-pixel anti-aliasing. */
const cover = d => clamp(0.5 - d)

// ── Palette: the Neon Afterhours primary pink (branding/Neon Afterhours Theme Design Board.png).
const BLACK = [0, 0, 0]
const WHITE = [255, 255, 255]
const PINK = hex('#ff2e93')
const PINK_HEX = '#ff2e93'

// ── Geometry, in a 1024 × 1024 square. The SVG mark below uses the same numbers.
const A = { apex: [512, 252], left: [318, 800], right: [706, 800], half: 66 } // one even, heavy stroke
const SHAFT = { from: [190, 556], to: [770, 556], half: 39 }
const HEAD = { pts: [[746, 470], [866, 556], [746, 642]], round: 17 }
const RING = { cx: 512, cy: 540, rx: 392, ry: 182, tilt: -12 * Math.PI / 180, half: 15, gap: 11 }

// ── Distance functions (negative inside).
function segDist(x, y, ax, ay, bx, by) {
  const dx = bx - ax, dy = by - ay
  const t = clamp(((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy))
  return Math.hypot(x - ax - t * dx, y - ay - t * dy)
}
const aDist = (x, y) => Math.min(segDist(x, y, ...A.left, ...A.apex), segDist(x, y, ...A.apex, ...A.right)) - A.half
const shaftDist = (x, y) => segDist(x, y, ...SHAFT.from, ...SHAFT.to) - SHAFT.half
// Rounded arrowhead: the triangle shrunk toward its incenter, then grown back by `round`.
const head = (() => {
  const [a, b, c] = HEAD.pts, la = Math.hypot(b[0] - c[0], b[1] - c[1]), lb = Math.hypot(a[0] - c[0], a[1] - c[1]), lc = Math.hypot(a[0] - b[0], a[1] - b[1])
  const per = la + lb + lc, I = [(la * a[0] + lb * b[0] + lc * c[0]) / per, (la * a[1] + lb * b[1] + lc * c[1]) / per]
  const s = per / 2, inr = Math.sqrt((s - la) * (s - lb) * (s - lc) / s), k = (inr - HEAD.round) / inr
  return HEAD.pts.map(([x, y]) => [I[0] + (x - I[0]) * k, I[1] + (y - I[1]) * k])
})()
const headDist = (x, y) => {
  const t = head, side = (p, q) => (q[0] - p[0]) * (y - p[1]) - (q[1] - p[1]) * (x - p[0])
  const s1 = side(t[0], t[1]), s2 = side(t[1], t[2]), s3 = side(t[2], t[0])
  const e = Math.min(segDist(x, y, ...t[0], ...t[1]), segDist(x, y, ...t[1], ...t[2]), segDist(x, y, ...t[2], ...t[0]))
  const inside = (s1 >= 0 && s2 >= 0 && s3 >= 0) || (s1 <= 0 && s2 <= 0 && s3 <= 0)
  return (inside ? -e : e) - HEAD.round
}
const pinkDist = (x, y) => Math.min(aDist(x, y), shaftDist(x, y), headDist(x, y))

// The ring as a fine polyline, split into the back half (top, behind the A) and the front half.
const ringPts = (from, to) => Array.from({ length: 241 }, (_, i) => {
  const t = from + (to - from) * i / 240, u = RING.rx * Math.cos(t), v = RING.ry * Math.sin(t)
  return [RING.cx + u * Math.cos(RING.tilt) - v * Math.sin(RING.tilt), RING.cy + u * Math.sin(RING.tilt) + v * Math.cos(RING.tilt)]
})
const BACK = ringPts(Math.PI, 2 * Math.PI)   // local v < 0: the upper half
const FRONT = ringPts(0, Math.PI)            // local v > 0: the lower half
const polyDist = (x, y, pts) => {
  let d = 1e9
  for (let k = 0; k < pts.length - 1; k++) d = Math.min(d, segDist(x, y, ...pts[k], ...pts[k + 1]))
  return d
}

// ── Render.
const rgb = Buffer.alloc(S * S * 3)
for (let py = 0; py < S; py++) for (let px = 0; px < S; px++) {
  const x = px + 0.5, y = py + 0.5
  let c = BLACK
  // Only near the ring is the polyline worth measuring.
  const nearRing = Math.abs(Math.hypot((x - RING.cx) / RING.rx, (y - RING.cy) / RING.ry) - 1) < 0.5
  const back = nearRing ? polyDist(x, y, BACK) : 1e9
  const front = nearRing ? polyDist(x, y, FRONT) : 1e9
  c = mix(c, WHITE, cover(back - RING.half))
  const pink = cover(pinkDist(x, y))
  c = mix(c, PINK, pink)
  // A thin black gap where the front of the ring crosses the pink (and only there, so it never
  // nicks the back of the ring where the two halves meet).
  c = mix(c, BLACK, cover(front - RING.half - RING.gap) * pink)
  c = mix(c, WHITE, cover(front - RING.half))
  const o = (py * S + px) * 3
  rgb[o] = Math.round(c[0]); rgb[o + 1] = Math.round(c[1]); rgb[o + 2] = Math.round(c[2])
}

// ── The same drawing as SVG, for the web (favicon, header) and anywhere it needs to scale.
const pathOf = pts => 'M' + pts.map(p => p.map(v => v.toFixed(1)).join(' ')).join('L')
const svgMark = (rounded) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">` +
  `<rect width="1024" height="1024"${rounded ? ' rx="230"' : ''} fill="#000"/>` +
  `<path d="${pathOf(BACK)}" fill="none" stroke="#fff" stroke-width="${RING.half * 2}" stroke-linecap="round"/>` +
  `<g fill="none" stroke="${PINK_HEX}" stroke-linecap="round" stroke-linejoin="round">` +
  `<path d="M${A.left.join(' ')}L${A.apex.join(' ')}L${A.right.join(' ')}" stroke-width="${A.half * 2}"/>` +
  `<path d="M${SHAFT.from.join(' ')}L${SHAFT.to.join(' ')}" stroke-width="${SHAFT.half * 2}"/></g>` +
  `<path d="M${HEAD.pts.map(p => p.join(' ')).join('L')}Z" fill="${PINK_HEX}" stroke="${PINK_HEX}" stroke-width="${HEAD.round * 2}" stroke-linejoin="round"/>` +
  `<clipPath id="p"><path d="M${A.left.join(' ')}L${A.apex.join(' ')}L${A.right.join(' ')}" fill="none" stroke="#000" stroke-width="${A.half * 2}" stroke-linecap="round" stroke-linejoin="round"/>` +
  `<path d="M${SHAFT.from.join(' ')}L${SHAFT.to.join(' ')}" stroke="#000" stroke-width="${SHAFT.half * 2}" stroke-linecap="round"/><path d="M${HEAD.pts.map(p => p.join(' ')).join('L')}Z" stroke="#000" stroke-width="${HEAD.round * 2}" stroke-linejoin="round"/></clipPath>` +
  `<path d="${pathOf(FRONT)}" fill="none" stroke="#000" stroke-width="${(RING.half + RING.gap) * 2}" stroke-linecap="round" clip-path="url(#p)"/>` +
  `<path d="${pathOf(FRONT)}" fill="none" stroke="#fff" stroke-width="${RING.half * 2}" stroke-linecap="round"/></svg>\n`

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

/** The logo area-averaged down to size × size pixels (exact for any size). */
function shrink(size) {
  if (size === S) return rgb
  const out = Buffer.alloc(size * size * 3), k = S / size
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
    let r = 0, g = 0, b = 0, n = 0
    for (let sy = Math.floor(y * k); sy < Math.max(Math.floor((y + 1) * k), Math.floor(y * k) + 1); sy++)
      for (let sx = Math.floor(x * k); sx < Math.max(Math.floor((x + 1) * k), Math.floor(x * k) + 1); sx++) {
        const i = (sy * S + sx) * 3; r += rgb[i]; g += rgb[i + 1]; b += rgb[i + 2]; n++
      }
    const o = (y * size + x) * 3
    out[o] = Math.round(r / n); out[o + 1] = Math.round(g / n); out[o + 2] = Math.round(b / n)
  }
  return out
}
const write = (rel, size) => {
  const p = join(ROOT, rel)
  mkdirSync(dirname(p), { recursive: true })
  writeFileSync(p, png(size, size, shrink(size)))
}
const json = o => JSON.stringify(o, null, 2) + '\n'

// iPhone
const ASSETS = 'GigBook/Assets.xcassets'
write(`${ASSETS}/AppIcon.appiconset/icon-1024.png`, S)
const LOGO_PT = 160
for (const scale of [2, 3]) write(`${ASSETS}/Logo.imageset/logo@${scale}x.png`, LOGO_PT * scale)
writeFileSync(join(ROOT, ASSETS, 'Logo.imageset', 'Contents.json'), json({
  images: [{ idiom: 'universal', scale: '1x' },
    ...[2, 3].map(scale => ({ filename: `logo@${scale}x.png`, idiom: 'universal', scale: `${scale}x` }))],
  info: { author: 'xcode', version: 1 },
}))
mkdirSync(join(ROOT, ASSETS, 'LaunchBackground.colorset'), { recursive: true })
writeFileSync(join(ROOT, ASSETS, 'LaunchBackground.colorset', 'Contents.json'), json({
  colors: [{ color: { 'color-space': 'srgb', components: { red: '0.000', green: '0.000', blue: '0.000', alpha: '1.000' } }, idiom: 'universal' }],
  info: { author: 'xcode', version: 1 },
}))

// Android
const RES = 'ArtistSphereAndroid/app/src/main/res'
for (const [dpi, size] of [['mdpi', 48], ['hdpi', 72], ['xhdpi', 96], ['xxhdpi', 144], ['xxxhdpi', 192]]) write(`${RES}/mipmap-${dpi}/ic_launcher.png`, size)
write(`${RES}/drawable-nodpi/logo.png`, 512)

// Web, the website and the Windows app
write('ArtistSphereWeb/public/icons/icon-1024.png', 1024)
write('ArtistSphereWeb/public/icons/icon-512.png', 512)
write('firebase/site/logo.png', 320)
write('ArtistSphereDesktop/assets/icon.png', 512)
writeFileSync(join(ROOT, 'ArtistSphereWeb/public/mark.svg'), svgMark(true))
writeFileSync(join(ROOT, 'firebase/site/mark.svg'), svgMark(true))

// Branding: the master, the Play Store and Stripe icons
write('branding/artistsphere-logo-1024.png', 1024)
write('branding/artistsphere-play-icon-512.png', 512)
write('branding/artistsphere-stripe-icon-512.png', 512)
write('branding/artistsphere-stripe-icon-128.png', 128)
writeFileSync(join(ROOT, 'branding/artistsphere-logo.svg'), svgMark(false))

// Preview: 540 px, home-screen size (180) and tiny (60), each with iOS-ish rounded corners.
const W = 900, H = 620, sheet = Buffer.alloc(W * H * 3, 0x2a)
function tile(tx, ty, size) {
  const small = shrink(size), rad = size * 0.2237
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
    const cx = clamp(x, rad, size - rad), cy = clamp(y, rad, size - rad)
    if ((x - cx) ** 2 + (y - cy) ** 2 > rad * rad) continue
    const i = (y * size + x) * 3, o = ((ty + y) * W + tx + x) * 3
    sheet[o] = small[i]; sheet[o + 1] = small[i + 1]; sheet[o + 2] = small[i + 2]
  }
}
tile(40, 40, 540); tile(640, 40, 180); tile(640, 260, 60); tile(720, 260, 40)
writeFileSync(join(ROOT, 'branding', 'artistsphere-preview.png'), png(W, H, sheet))
console.log('wrote the Orbit logo for iPhone, Android, web, the website, desktop and branding/')
