// Stage-light artwork: what shows wherever a profile has no photo (avatars, covers, list
// thumbnails), from the redesign (branding/redesign/board.png). Two or three soft coloured lights
// on near-black, placed by a hash of the name, so each profile always gets the same art and no two
// look quite alike. The iPhone app (Logic/StageLights.swift) and Android (logic/StageLights.kt)
// use the same recipe and must give identical lights for the same name (see the tests).

export interface StageLight {
  /** Centre, 0 to 1 across and down. */
  x: number;
  y: number;
  /** Radius as a share of the artwork's longer side. */
  radius: number;
  /** 0xRRGGBB */
  color: number;
  opacity: number;
}

/** The near-black the lights glow on. */
export const STAGE_BACKGROUND = 0x070306;
const PINKS = [0xff2e93, 0xff6fb5, 0xff1fd2];
const CYAN = 0x00e5ff;

export function stageLights(seed: string): StageLight[] {
  // FNV-1a over the name's UTF-8 bytes, then xorshift32 for the numbers.
  let h = 2166136261;
  for (const b of new TextEncoder().encode(seed.trim().toLowerCase())) {
    h ^= b;
    h = Math.imul(h, 16777619) >>> 0;
  }
  if (h === 0) h = 1;
  const next = () => {
    h ^= h << 13; h >>>= 0;
    h ^= h >>> 17;
    h ^= h << 5; h >>>= 0;
    return h / 4294967296;
  };
  const pink = () => PINKS[Math.floor(next() * 3) % 3];
  const out: StageLight[] = [];
  { const x = 0.15 + 0.3 * next(), y = 0.05 + 0.35 * next(), radius = 0.55 + 0.25 * next(), color = pink(); out.push({ x, y, radius, color, opacity: 0.9 }); }
  { const x = 0.55 + 0.3 * next(), y = 0.15 + 0.4 * next(), radius = 0.45 + 0.25 * next(), color = pink(); out.push({ x, y, radius, color, opacity: 0.7 }); }
  if (next() < 0.5) {
    const x = 0.3 + 0.4 * next(), y = 0.75 + 0.2 * next(), radius = 0.35 + 0.2 * next();
    out.push({ x, y, radius, color: CYAN, opacity: 0.55 });
  }
  return out;
}

const hex = (c: number) => "#" + c.toString(16).padStart(6, "0");
const rgba = (c: number, a: number) => `rgba(${(c >> 16) & 255}, ${(c >> 8) & 255}, ${c & 255}, ${a})`;

/** The art as a CSS background (radial gradients over the near-black), for any box. */
export function stageBackground(seed: string): string {
  const layers = stageLights(seed).map((l) =>
    `radial-gradient(circle at ${(l.x * 100).toFixed(1)}% ${(l.y * 100).toFixed(1)}%, ${rgba(l.color, l.opacity)} 0%, ${rgba(l.color, 0)} ${(l.radius * 100).toFixed(1)}%)`);
  return [...layers, hex(STAGE_BACKGROUND)].join(", ");
}
