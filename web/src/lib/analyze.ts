// A video in, keypoints out. Everything happens in the browser.
import { readFrames } from "./frames.ts";
import { createPose, PoseError, type Delegate } from "./pose.ts";
import { progress, type Progress } from "./progress.ts";
import type { Points, PoseFrame } from "./types.ts";

export interface ExtractOptions {
  signal?: AbortSignal;
  onProgress?: (progress: Progress) => void;
}

async function extract(
  blob: Blob,
  delegate: Delegate,
  { signal, onProgress }: ExtractOptions,
): Promise<Points> {
  const pose = await createPose(delegate, signal);
  try {
    const frames: PoseFrame[] = [];
    const start = performance.now();
    const video = await readFrames(
      blob,
      async ({ t_ms, bitmap, index, total }) => {
        frames.push({ t_ms, landmarks: await pose.detect(t_ms, bitmap) });
        onProgress?.(progress(index + 1, total, performance.now() - start));
      },
      { signal },
    );
    return { schema: 1, video: "web", ...video, frames };
  } finally {
    pose.close();
  }
}

/** GPU first; if the detector fails, the whole video is done again on CPU. */
export async function extractPoints(
  blob: Blob,
  options: ExtractOptions = {},
): Promise<Points> {
  try {
    return await extract(blob, "GPU", options);
  } catch (error) {
    if (!(error instanceof PoseError)) throw error;
    console.warn("GPU pose detection failed, using CPU:", error.detail);
    options.onProgress?.(progress(0, 0, 0));
    return extract(blob, "CPU", options);
  }
}
