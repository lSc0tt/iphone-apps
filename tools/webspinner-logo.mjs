// Web Spinner's logo, in the same chunky pixel style as the G2 app icons: a vinyl record whose
// grooves and spokes are a spider web, a spider in the middle spinning it, and a tonearm.
// Drawn on a 32x32 grid. Writes:
//   branding/webspinner-logo-1024.png      App Store icon (opaque, near-black background)
//   branding/webspinner-logo-mark.png      the mark alone on transparent, 32 px cells (1024 px)
//   branding/webspinner-preview.png        a preview sheet (big, small, light background)
// Usage: node tools/webspinner-logo.mjs
import { deflateSync } from 'node:zlib'
import { mkdirSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const N = 32
const INK = [0xf4, 0xf4, 0xf4]
const BG = [0x11, 0x12, 0x14]

const blank = () => Array.from({ length: N }, () => Array(N).fill(0))
const set = (g, x, y, v = 1) => { if (x >= 0 && x < N && y >= 0 && y < N) g[y][x] = v }
function line(g, x0, y0, x1, y1) {
  x0 = Math.round(x0); y0 = Math.round(y0); x1 = Math.round(x1); y1 = Math.round(y1)
  const dx = Math.abs(x1 - x0), dy = -Math.abs(y1 - y0), sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1
  let e = dx + dy
  for (;;) {
    set(g, x0, y0)
    if (x0 === x1 && y0 === y1) break
    const e2 = 2 * e
    if (e2 >= dy) { e += dy; x0 += sx }
    if (e2 <= dx) { e += dx; y0 += sy }
  }
}

// The spider, top view: head, body, abdomen, four legs a side bent at the knee.
const SPIDER = [
  '##.........##',
  '..#.......#..',
  '...#.###.#...',
  '####.###.####',
  '....#####....',
  '.###.###.###.',
  '#...#####...#',
  '...#######...',
  '..#.#####.#..',
  '.#..#####..#.',
  '#....###....#',
]

/** Lays `cells` over the grid with a 1-cell dark gap around them, so they stand apart from the web. */
function stamp(g, cells) {
  const on = new Set(cells.map(([x, y]) => `${x},${y}`))
  for (const [x, y] of cells) for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
    if (!on.has(`${x + dx},${y + dy}`)) set(g, x + dx, y + dy, 0)
  }
  for (const [x, y] of cells) set(g, x, y)
}

function draw() {
  const g = blank()
  const cx = 14, cy = 17, R = 12.8, inner = 9.4

  // The record: its edge and one groove are the web's circles; the spokes run between them,
  // leaving the middle clear for the spider.
  for (let y = 0; y < N; y++) {
    for (let x = 0; x < N; x++) {
      const d = Math.hypot(x - cx, y - cy)
      if (Math.abs(d - R) < 0.55 || Math.abs(d - inner) < 0.5) set(g, x, y)
    }
  }
  for (let k = 0; k < 8; k++) {
    const a = (k / 8) * Math.PI * 2 + Math.PI / 8
    line(g, cx + Math.cos(a) * inner, cy + Math.sin(a) * inner, cx + Math.cos(a) * (R - 0.6), cy + Math.sin(a) * (R - 0.6))
  }

  // The spider, right on the spindle.
  const sw = SPIDER[0].length, sh = SPIDER.length
  const ox = cx - Math.floor(sw / 2), oy = cy - Math.floor(sh / 2)
  const spider = []
  SPIDER.forEach((row, sy) => [...row].forEach((c, sx) => { if (c === '#') spider.push([ox + sx, oy + sy]) }))
  stamp(g, spider)

  // Tonearm: pivot block top right, the arm down and angled in, the headshell on the record's edge.
  const arm = []
  for (let y = 2; y <= 4; y++) for (let x = 27; x <= 29; x++) arm.push([x, y])
  for (let y = 5; y <= 12; y++) arm.push([28, y])
  for (let i = 1; i <= 4; i++) arm.push([28 - i, 12 + i])
  arm.push([23, 16], [22, 16], [23, 17], [22, 17])
  stamp(g, arm)
  return g
}

// ── PNG writing
function crc32(buf) {
  let c, crc = 0xffffffff
  for (const b of buf) {
    c = (crc ^ b) & 0xff
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    crc = (crc >>> 8) ^ c
  }
  return (crc ^ 0xffffffff) >>> 0
}
function chunk(type, data) {
  const out = Buffer.alloc(12 + data.length)
  out.writeUInt32BE(data.length, 0)
  out.write(type, 4, 'ascii')
  data.copy(out, 8)
  out.writeUInt32BE(crc32(out.subarray(4, 8 + data.length)), 8 + data.length)
  return out
}
/** pixel(x, y) → [r,g,b,a] */
function png(w, h, pixel) {
  const raw = Buffer.alloc(h * (1 + w * 4))
  for (let y = 0; y < h; y++) {
    raw[y * (1 + w * 4)] = 0
    for (let x = 0; x < w; x++) raw.set(pixel(x, y), y * (1 + w * 4) + 1 + x * 4)
  }
  const ihdr = Buffer.alloc(13)
  ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 6
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw, { level: 9 })), chunk('IEND', Buffer.alloc(0)),
  ])
}

const g = draw()
for (const row of g) console.log(row.map(v => (v ? '##' : '. ')).join(''))

const out = join(ROOT, 'branding')
mkdirSync(out, { recursive: true })

// App Store icon: 1024, opaque, the 32-cell mark at 28 px a cell, centred.
const cell = 28, pad = (1024 - N * cell) / 2
const icon = (x, y) => {
  const gx = Math.floor((x - pad) / cell), gy = Math.floor((y - pad) / cell)
  const on = gx >= 0 && gy >= 0 && gx < N && gy < N && g[gy][gx]
  return [...(on ? INK : BG), 255]
}
writeFileSync(join(out, 'webspinner-logo-1024.png'), png(1024, 1024, icon))

// The mark alone, transparent background.
writeFileSync(join(out, 'webspinner-logo-mark.png'), png(1024, 1024, (x, y) => (g[Math.floor(y / 32)][Math.floor(x / 32)] ? [...INK, 255] : [0, 0, 0, 0])))

// Preview sheet: big icon, home-screen size, tiny, and dark-on-light.
const W = 1400, H = 620
const sheet = (x, y) => {
  const tile = (tx, ty, size, fg, bg) => {
    if (x < tx || y < ty || x >= tx + size || y >= ty + size) return null
    const c = size / (N + 4), gx = Math.floor((x - tx) / c) - 2, gy = Math.floor((y - ty) / c) - 2
    return gx >= 0 && gy >= 0 && gx < N && gy < N && g[gy][gx] ? fg : bg
  }
  const hit = tile(40, 40, 540, INK, BG) || tile(640, 40, 180, INK, BG) || tile(640, 260, 60, INK, BG)
    || tile(880, 40, 480, BG, [0xf4, 0xf4, 0xf4]) || [0x2a, 0x2b, 0x2e]
  return [...hit, 255]
}
writeFileSync(join(out, 'webspinner-preview.png'), png(W, H, sheet))
console.log('wrote branding/')
