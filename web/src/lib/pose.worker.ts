import "./offline.ts"; // first: it has to run before the package
import { FilesetResolver, PoseLandmarker } from "@mediapipe/tasks-vision";
import type { Delegate, PoseReply, PoseRequest } from "./pose.ts";
import type { Landmark } from "./types.ts";

let landmarker: PoseLandmarker | undefined;

async function init(delegate: Delegate) {
  // Absolute URLs: the dev server rewrites import() of root-relative paths in public/.
  const base = new URL("/mediapipe/", self.location.origin);
  const fileset = await FilesetResolver.forVisionTasks(
    new URL("wasm", base).href,
    true,
  );
  // The library clears self.ModuleFactory after each creation, and a second
  // import() of the cached loader does not set it again: set it ourselves.
  const loader = await import(/* @vite-ignore */ fileset.wasmLoaderPath);
  Object.assign(self, { ModuleFactory: loader.default });
  const response = await fetch(new URL("pose_landmarker_full.task", base));
  if (!response.ok) throw new Error(`model: HTTP ${response.status}`);
  landmarker = await PoseLandmarker.createFromOptions(fileset, {
    baseOptions: {
      modelAssetBuffer: new Uint8Array(await response.arrayBuffer()),
      delegate,
    },
    runningMode: "VIDEO",
    numPoses: 1,
  });
}

const round = (v: number) => Math.round(v * 1e5) / 1e5;

function detect(t_ms: number, bitmap: ImageBitmap): Landmark[] | null {
  const pose = landmarker!.detectForVideo(bitmap, t_ms).landmarks[0];
  return (
    pose?.map((p): Landmark => [
      round(p.x),
      round(p.y),
      round(p.z),
      round(p.visibility),
    ]) ?? null
  );
}

const reply = (message: PoseReply) => self.postMessage(message);

self.onmessage = async ({ data }: MessageEvent<PoseRequest>) => {
  try {
    if (data.type === "init") {
      await init(data.delegate);
      reply({ type: "ready" });
    } else {
      reply({ type: "pose", landmarks: detect(data.t_ms, data.bitmap) });
    }
  } catch (error) {
    reply({ type: "error", message: String(error) });
  } finally {
    if (data.type === "frame") data.bitmap.close();
  }
};
