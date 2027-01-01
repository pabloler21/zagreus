import assert from "node:assert/strict";
import { test } from "node:test";
import {
  BONES,
  JOINTS,
  fitBox,
  frameAt,
  highlightBones,
  limitPoint,
  turnShown,
  type XY,
} from "./skeleton.ts";

const frames = [0, 67, 133, 600].map((t_ms) => ({ t_ms, landmarks: null }));

test("nearest frame within 150 ms", () => {
  assert.equal(frameAt(frames, 0)?.t_ms, 0);
  assert.equal(frameAt(frames, 40)?.t_ms, 67);
  assert.equal(frameAt(frames, 283)?.t_ms, 133);
  assert.equal(frameAt(frames, 284), null);
  assert.equal(frameAt(frames, 500)?.t_ms, 600);
  assert.equal(frameAt(frames, 751), null);
  assert.equal(frameAt([], 0), null);
});

test("body lists", () => {
  assert.deepEqual([JOINTS.length, JOINTS[0], JOINTS.at(-1)], [22, 11, 32]);
  assert.ok(BONES.flat().every((i) => JOINTS.includes(i)));
  assert.deepEqual(highlightBones({ joint: "knee", side: "right" }), [
    [24, 26],
    [26, 28],
  ]);
  assert.equal(highlightBones({ joint: "elbow", side: "both" }).length, 4);
});

test("letterbox", () => {
  assert.deepEqual(fitBox(640, 360, 640, 480), {
    x: 0,
    y: 60,
    width: 640,
    height: 360,
  });
});

const near = (p: XY, q: XY) =>
  assert.ok(Math.hypot(p[0] - q[0], p[1] - q[1]) < 1e-9, `${p} != ${q}`);

test("limit point turns the moving end around the vertex", () => {
  const a: XY = [0, -10];
  const b: XY = [0, 0];
  const c: XY = [10, 0];
  near(limitPoint("knee", a, b, c, 90), a);
  near(limitPoint("knee", a, b, c, 180), [-10, 0]);
  // The elbow keeps a and turns c.
  near(limitPoint("elbow", a, b, c, 90), c);
  near(limitPoint("elbow", a, b, c, 180), [0, 10]);
  // Same length, same side of the fixed segment.
  near(limitPoint("hip", [0, 20], b, c, 90), [0, 20]);
  // A straight limb has no side: one is picked.
  near(limitPoint("knee", [-10, 0], b, c, 90), [0, 10]);
});

test("the turn shows within 150 ms", () => {
  assert.equal(turnShown(1000, 1000), true);
  assert.equal(turnShown(850, 1000), true);
  assert.equal(turnShown(1150, 1000), true);
  assert.equal(turnShown(849, 1000), false);
  assert.equal(turnShown(1151, 1000), false);
});
