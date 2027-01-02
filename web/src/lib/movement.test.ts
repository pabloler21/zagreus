import assert from "node:assert/strict";
import { test } from "node:test";
import data from "../movements.json" with { type: "json" };
import { bonesPath, poseAt, viewBox, type Movements } from "./movement.ts";

const { points, moves }: Movements = data;

test("a pose between two is halfway, and stays inside the half rep", () => {
  const poses = [
    [0, 0, null, null],
    [1, 2, null, null],
    [3, 2, null, null],
  ];
  assert.deepEqual(poseAt(poses, 0.25), [0.5, 1, null, null]);
  assert.deepEqual(poseAt(poses, 1), poses[2]);
  assert.deepEqual(poseAt(poses, 7), poses[2]);
  assert.deepEqual(poseAt(poses, -1), poses[0]);
});

test("a bone with a hidden end is not drawn", () => {
  // Shoulder, elbow and wrist of the left arm; the wrist is hidden.
  assert.equal(
    bonesPath([11, 13, 15], [0, 0, 0.5, 1, null, null]),
    "M0.0 0.0L100.0 200.0",
  );
});

test("the box holds every pose with its margin", () => {
  assert.equal(
    viewBox([
      [0.5, 0.5, null, null],
      [1, 0.75, null, null],
    ]),
    "96.0 96.0 108.0 58.0",
  );
});

test("the 16 exercises can be drawn", () => {
  assert.equal(Object.keys(moves).length, 16);
  for (const [id, poses] of Object.entries(moves)) {
    assert.ok(bonesPath(points, poseAt(poses, 0.5)).startsWith("M"), id);
    assert.doesNotMatch(viewBox(poses), /NaN|Infinity/, id);
  }
});
