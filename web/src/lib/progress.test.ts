import assert from "node:assert/strict";
import { test } from "node:test";
import { progress } from "./progress.ts";

test("fraction and seconds left from the measured speed", () => {
  assert.deepEqual(progress(0, 100, 0), { fraction: 0, secondsLeft: null });
  assert.deepEqual(progress(25, 100, 5000), {
    fraction: 0.25,
    secondsLeft: 15,
  });
  assert.deepEqual(progress(100, 100, 9000), { fraction: 1, secondsLeft: 0 });
});
