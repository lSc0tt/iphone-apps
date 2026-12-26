// The same numbers as CoreTests/StageLightsTests.swift and the Android StageLightsTest.kt: the three
// apps must draw the same stage lights for the same name.

import { describe, expect, it } from "vitest";
import { stageBackground, stageLights } from "../src/logic/stage";

const check = (seed: string, expected: [number, number, number, number, number][]) => {
  const got = stageLights(seed);
  expect(got).toHaveLength(expected.length);
  got.forEach((g, i) => {
    const [x, y, r, c, o] = expected[i];
    expect(g.x).toBeCloseTo(x, 6);
    expect(g.y).toBeCloseTo(y, 6);
    expect(g.radius).toBeCloseTo(r, 6);
    expect(g.color).toBe(c);
    expect(g.opacity).toBe(o);
  });
};

describe("stage lights", () => {
  it("matches the other apps", () => {
    check("Neon Avenue (Demo)", [[0.320911, 0.108648, 0.69759, 0xff2e93, 0.9], [0.630345, 0.457776, 0.483926, 0xff6fb5, 0.7],
      [0.57424, 0.943324, 0.426839, 0x00e5ff, 0.55]]);
    check("Night Shift Records (Demo)", [[0.332643, 0.322522, 0.748853, 0xff6fb5, 0.9], [0.587752, 0.509405, 0.558891, 0xff6fb5, 0.7]]);
    check("", [[0.23219, 0.158551, 0.716747, 0xff1fd2, 0.9], [0.56014, 0.370864, 0.656286, 0xff2e93, 0.7],
      [0.312467, 0.922796, 0.508517, 0x00e5ff, 0.55]]);
  });

  it("ignores case and spaces, and ends on the near-black", () => {
    expect(stageLights("  NEON avenue (demo) ")).toEqual(stageLights("Neon Avenue (Demo)"));
    expect(stageBackground("x").endsWith("#070306")).toBe(true);
  });
});
