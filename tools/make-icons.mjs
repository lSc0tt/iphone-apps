// Draws each app's 1024×1024 App Store icon (opaque RGB, as Apple requires) and writes it into
// the app's AppIcon.appiconset. No dependencies. Usage: node tools/make-icons.mjs
import { deflateSync } from 'node:zlib'
import { mkdirSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const S = 1024
const SS = 3 // supersamples per axis

const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t)
const clamp = (v, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, v))
const hex = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16))
const inRoundRect = (x, y, x0, y0, x1, y1, r) => {
  const cx = clamp(x, x0 + r, x1 - r), cy = clamp(y, y0 + r, y1 - r)
  return (x - cx) ** 2 + (y - cy) ** 2 <= r * r
}
const vertical = (top, bottom) => (x, y) => mix(hex(top), hex(bottom), y / S)

// The eighth note's flag, stamped once as discs along a curve at supersampled resolution.
let flag
function flagMask() {
  if (flag) return flag
  const N = S * SS
  flag = new Uint8Array(N * N)
  const p0 = [550, 232], p1 = [800, 360], p2 = [700, 560]
  for (let i = 0; i <= 800; i++) {
    const t = i / 800, u = 1 - t
    const bx = u * u * p0[0] + 2 * u * t * p1[0] + t * t * p2[0]
    const by = u * u * p0[1] + 2 * u * t * p1[1] + t * t * p2[1]
    const r = (44 - 30 * t) * SS
    const cx = bx * SS, cy = by * SS
    for (let yy = Math.floor(cy - r); yy <= cy + r; yy++)
      for (let xx = Math.floor(cx - r); xx <= cx + r; xx++)
        if ((xx - cx) ** 2 + (yy - cy) ** 2 <= r * r && xx >= 528 * SS && yy >= 230 * SS && xx < N && yy < N) flag[yy * N + xx] = 1
  }
  return flag
}

const icons = {
  // Loudness bars rising to an orange target line.
  LufsMeter(x, y) {
    let c = vertical('#10161f', '#05080c')(x, y)
    const heights = [0.38, 0.55, 0.72, 0.62, 0.48]
    const w = 112, gap = 40, total = heights.length * w + (heights.length - 1) * gap
    const left = (S - total) / 2, base = 800
    heights.forEach((h, i) => {
      const x0 = left + i * (w + gap), top = base - h * 640
      if (inRoundRect(x, y, x0, top, x0 + w, base, 22)) c = mix(hex('#1ed760'), hex('#0e8f3d'), (y - top) / (base - top))
    })
    const target = base - 0.6 * 640
    if (Math.abs(y - target) < 9 && x > 150 && x < S - 150 && Math.floor((x - 150) / 44) % 2 === 0) c = hex('#ff9f1a')
    return c
  },
  // Sound waves spreading from a point, warming from yellow to red.
  NoiseLog(x, y) {
    let c = vertical('#1b1d3a', '#0b0c1c')(x, y)
    const cx = 270, cy = 512
    const d = Math.hypot(x - cx, y - cy), ang = Math.atan2(y - cy, x - cx)
    if (d < 64) return hex('#ffd23f')
    const rings = [[160, '#ffd23f'], [270, '#ff9f1a'], [380, '#ff5a36'], [490, '#e8304a']]
    for (const [r, col] of rings) {
      if (Math.abs(d - r) < 34 && Math.abs(ang) < 0.85) {
        // Rounded ends.
        c = hex(col)
      }
    }
    for (const [r, col] of rings) {
      for (const s of [-1, 1]) {
        const ex = cx + r * Math.cos(0.85 * s), ey = cy + r * Math.sin(0.85 * s)
        if (Math.hypot(x - ex, y - ey) < 34) c = hex(col)
      }
    }
    return c
  },
  // A white eighth note on purple.
  GigBook(x, y) {
    let c = mix(hex('#8e44ff'), hex('#4a12b8'), clamp((x + y) / (2 * S)))
    const white = [255, 255, 255]
    // Note head: a tilted ellipse.
    const hx = 420, hy = 720, a = -0.45
    const dx = x - hx, dy = y - hy
    const u = dx * Math.cos(a) - dy * Math.sin(a), v = dx * Math.sin(a) + dy * Math.cos(a)
    if ((u / 150) ** 2 + (v / 105) ** 2 <= 1) c = white
    // Stem.
    if (x >= 528 && x <= 572 && y >= 230 && y <= 690) c = white
    // Flag: a tapering curve off the top of the stem.
    if (flagMask()[Math.floor(y * SS) * S * SS + Math.floor(x * SS)]) c = white
    return c
  },
}

function png(width, height, rgb) {
  const crcTable = Array.from({ length: 256 }, (_, n) => {
    let c = n
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    return c >>> 0
  })
  const crc = buf => {
    let c = 0xffffffff
    for (const b of buf) c = crcTable[(c ^ b) & 0xff] ^ (c >>> 8)
    return (c ^ 0xffffffff) >>> 0
  }
  const chunk = (type, data) => {
    const len = Buffer.alloc(4)
    len.writeUInt32BE(data.length)
    const td = Buffer.concat([Buffer.from(type), data])
    const c = Buffer.alloc(4)
    c.writeUInt32BE(crc(td))
    return Buffer.concat([len, td, c])
  }
  const ihdr = Buffer.alloc(13)
  ihdr.writeUInt32BE(width, 0)
  ihdr.writeUInt32BE(height, 4)
  ihdr[8] = 8 // bit depth
  ihdr[9] = 2 // RGB
  const raw = Buffer.alloc((width * 3 + 1) * height)
  for (let y = 0; y < height; y++) {
    raw[y * (width * 3 + 1)] = 0
    rgb.copy(raw, y * (width * 3 + 1) + 1, y * width * 3, (y + 1) * width * 3)
  }
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ])
}

for (const [app, draw] of Object.entries(icons)) {
  const rgb = Buffer.alloc(S * S * 3)
  for (let y = 0; y < S; y++) {
    for (let x = 0; x < S; x++) {
      let r = 0, g = 0, b = 0
      for (let sy = 0; sy < SS; sy++) {
        for (let sx = 0; sx < SS; sx++) {
          const c = draw(x + (sx + 0.5) / SS, y + (sy + 0.5) / SS)
          r += c[0]; g += c[1]; b += c[2]
        }
      }
      const n = SS * SS, i = (y * S + x) * 3
      rgb[i] = Math.round(r / n); rgb[i + 1] = Math.round(g / n); rgb[i + 2] = Math.round(b / n)
    }
  }
  const dir = join(ROOT, app, 'Assets.xcassets', 'AppIcon.appiconset')
  mkdirSync(dir, { recursive: true })
  writeFileSync(join(dir, 'icon-1024.png'), png(S, S, rgb))
  writeFileSync(join(dir, 'Contents.json'), JSON.stringify({
    images: [{ filename: 'icon-1024.png', idiom: 'universal', platform: 'ios', size: '1024x1024' }],
    info: { author: 'xcode', version: 1 },
  }, null, 2) + '\n')
  writeFileSync(join(ROOT, app, 'Assets.xcassets', 'Contents.json'), JSON.stringify({ info: { author: 'xcode', version: 1 } }, null, 2) + '\n')
  console.log('wrote', app)
}
