import assert from "node:assert/strict";
import { test } from "node:test";
import { sampleGrid, scaledSize } from "./frames.ts";

test("grid of 15 per second with 1 ms slack", () => {
  const grid = sampleGrid(1);
  assert.equal(grid.length, 16);
  assert.deepEqual(grid[0], { t_ms: 0, target_s: 0.001 });
  assert.equal(grid[1]!.t_ms, 67);
  assert.deepEqual(grid.at(-1), { t_ms: 1000, target_s: 1 });
});

test("grid stops at 60 s and always increases", () => {
  const grid = sampleGrid(60.4);
  assert.equal(grid.at(-1)!.t_ms, 60_000);
  assert.ok(
    grid.every((s, i) => i === 0 || s.target_s > grid[i - 1]!.target_s),
  );
});

test("long side limited to 1280", () => {
  assert.equal(scaledSize(1280, 720), null);
  assert.deepEqual(scaledSize(1920, 1080), {
    resizeWidth: 1280,
    resizeHeight: 720,
  });
  assert.deepEqual(scaledSize(2160, 3840), {
    resizeWidth: 720,
    resizeHeight: 1280,
  });
});
