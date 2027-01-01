import assert from "node:assert/strict";
import { test } from "node:test";
import { BONES, JOINTS, fitBox, frameAt, highlightBones } from "./skeleton.ts";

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
