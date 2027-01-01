import assert from "node:assert/strict";
import { test } from "node:test";

test("the pose worker only reaches its own site", async () => {
  const asked: string[] = [];
  Object.assign(globalThis, {
    self: {
      location: new URL("https://app.example.com/worker.js"),
      fetch: async (url: string) => void asked.push(String(url)),
    },
  });
  await import("./offline.ts");
  await self.fetch("/mediapipe/model.task");
  await assert.rejects(
    self.fetch("https://odml.pa.googleapis.com/v1/log"),
    TypeError,
  );
  assert.deepEqual(asked, ["/mediapipe/model.task"]);
});
