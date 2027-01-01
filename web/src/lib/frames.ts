// Reads a video by seeking along its own timeline, so the speed of the computer
// does not change which frames are analysed.

export const FPS = 15;
export const STEP_MS = 1000 / FPS;
export const MAX_MS = 60_000;
export const MAX_SIDE = 1280;
// A 60 s recording stopped by a timer can last a few frames more.
const SLACK_MS = 1000;

export type VideoErrorCode =
  "unsupported" | "too_long" | "no_duration" | "read_failed";

const MESSAGES: Record<VideoErrorCode, string> = {
  unsupported:
    "Este navegador no puede leer ese video. Probá con un archivo MP4 o WebM.",
  too_long:
    "El video dura más de 60 segundos. Recortalo a una sola serie y probá de nuevo.",
  no_duration:
    "El video no informa cuánto dura. Probá con otro archivo o grabá de nuevo.",
  read_failed:
    "La lectura del video se trabó. Dejá esta pestaña a la vista y probá de nuevo.",
};

export class VideoError extends Error {
  code: VideoErrorCode;
  constructor(code: VideoErrorCode) {
    super(MESSAGES[code]);
    this.name = "VideoError";
    this.code = code;
  }
}

export const aborted = () =>
  new DOMException("Análisis cancelado.", "AbortError");

/** Times to sample. target_s carries +1 ms so a seek never lands just before a frame. */
export function sampleGrid(
  duration_s: number,
): { t_ms: number; target_s: number }[] {
  const span = Math.min(Math.floor(duration_s * 1000), MAX_MS);
  const grid = [];
  let last = -1;
  for (let i = 0; i * STEP_MS <= span + 1e-6; i++) {
    const t = i * STEP_MS;
    const target = Math.min((t + 1) / 1000, duration_s);
    if (target <= last) continue; // past the end: it would repeat the previous frame
    last = target;
    grid.push({ t_ms: Math.round(t), target_s: target });
  }
  return grid;
}

/** Size with the long side at most MAX_SIDE, or null when no resize is needed. */
export function scaledSize(width: number, height: number) {
  const ratio = MAX_SIDE / Math.max(width, height);
  if (ratio >= 1) return null;
  return {
    resizeWidth: Math.round(width * ratio),
    resizeHeight: Math.round(height * ratio),
  };
}

// Listens first, then runs the action, so the event cannot be missed.
function once(
  video: HTMLVideoElement,
  event: string,
  action: () => void,
  ms: number,
  signal?: AbortSignal,
): Promise<void> {
  return new Promise((resolve, reject) => {
    const done = (error?: Error) => {
      clearTimeout(timer);
      video.removeEventListener(event, ok);
      video.removeEventListener("error", failed);
      signal?.removeEventListener("abort", cancel);
      if (error) reject(error);
      else resolve();
    };
    const ok = () => done();
    const failed = () => done(new VideoError("unsupported"));
    const cancel = () => done(aborted());
    const timer = setTimeout(() => done(new VideoError("read_failed")), ms);
    video.addEventListener(event, ok);
    video.addEventListener("error", failed);
    signal?.addEventListener("abort", cancel);
    if (signal?.aborted) return cancel();
    action();
  });
}

export interface VideoFrameSample {
  t_ms: number;
  /** Time of the frame really shown, when the browser reports it. */
  media_ms: number | null;
  /** The receiver owns it and has to close or transfer it. */
  bitmap: ImageBitmap;
  index: number;
  total: number;
}

export async function readFrames(
  blob: Blob,
  onFrame: (frame: VideoFrameSample) => void | Promise<void>,
  { signal }: { signal?: AbortSignal } = {},
): Promise<{ width: number; height: number; duration_ms: number }> {
  const url = URL.createObjectURL(blob);
  const video = document.createElement("video");
  try {
    video.muted = true;
    video.preload = "auto";
    await once(video, "loadeddata", () => (video.src = url), 30_000, signal);
    if (video.duration === Infinity) {
      // MediaRecorder blobs: seeking far past the end makes the browser find the duration.
      await Promise.all([
        once(video, "durationchange", () => {}, 5000, signal),
        once(video, "seeked", () => (video.currentTime = 1e101), 5000, signal),
      ]);
    }
    const duration = video.duration;
    if (!Number.isFinite(duration) || duration <= 0)
      throw new VideoError("no_duration");
    if (duration * 1000 > MAX_MS + SLACK_MS) throw new VideoError("too_long");
    const { videoWidth: width, videoHeight: height } = video;
    if (!width || !height) throw new VideoError("unsupported");
    const resize = scaledSize(width, height);

    const seek = async (target: number) => {
      let media: number | null = null;
      // It fires before "seeked"; never waited for.
      const callback = video.requestVideoFrameCallback?.(
        (_, meta) => (media = meta.mediaTime * 1000),
      );
      await once(
        video,
        "seeked",
        () => (video.currentTime = target),
        5000,
        signal,
      );
      if (callback !== undefined) video.cancelVideoFrameCallback(callback);
      return media as number | null;
    };

    const grid = sampleGrid(duration);
    let last: number | null = null;
    for (const [index, { t_ms, target_s }] of grid.entries()) {
      let media_ms = await seek(target_s);
      if (media_ms !== null && last !== null && media_ms < last)
        media_ms = await seek(target_s);
      last = media_ms ?? last;
      const bitmap = await createImageBitmap(video, resize ?? {});
      if (signal?.aborted) {
        bitmap.close();
        throw aborted();
      }
      await onFrame({ t_ms, media_ms, bitmap, index, total: grid.length });
    }
    return {
      width,
      height,
      duration_ms: Math.min(Math.round(duration * 1000), MAX_MS),
    };
  } finally {
    video.removeAttribute("src");
    video.load();
    URL.revokeObjectURL(url);
  }
}
