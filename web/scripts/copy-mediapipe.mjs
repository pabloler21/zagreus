// Puts the MediaPipe wasm and the pose model where the worker loads them from.
import { copyFileSync, existsSync, mkdirSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";

const web = fileURLToPath(new URL("..", import.meta.url));
const model = process.env.POSE_MODEL
  ? resolve(process.env.POSE_MODEL)
  : resolve(web, "../models/pose_landmarker_full.task");

if (!existsSync(model)) {
  // Same URL as MODEL_URL in analysis/pose.py.
  console.error(
    `Missing pose model at ${model}\n` +
      "Download it from the repository root (or point POSE_MODEL to a copy):\n" +
      "  mkdir -p models && curl -L -o models/pose_landmarker_full.task " +
      "https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_full/float16/latest/pose_landmarker_full.task",
  );
  process.exit(1);
}

const out = resolve(web, "public/mediapipe");
const wasm = resolve(web, "node_modules/@mediapipe/tasks-vision/wasm");
mkdirSync(resolve(out, "wasm"), { recursive: true });
// The worker is an ES module, so only the "module" build is ever loaded.
for (const name of [
  "vision_wasm_module_internal.js",
  "vision_wasm_module_internal.wasm",
]) {
  copyFileSync(resolve(wasm, name), resolve(out, "wasm", name));
}
copyFileSync(model, resolve(out, "pose_landmarker_full.task"));
