// Talks to the pose worker: one request in flight at a time, never hangs.
import { aborted } from "./frames.ts";
import type { Landmark } from "./types.ts";

export type Delegate = "GPU" | "CPU";

export type PoseRequest =
  | { type: "init"; delegate: Delegate }
  | { type: "frame"; t_ms: number; bitmap: ImageBitmap };

export type PoseReply =
  | { type: "ready" }
  | { type: "pose"; landmarks: Landmark[] | null }
  | { type: "error"; message: string };

export class PoseError extends Error {
  /** Technical reason, for the console. */
  detail: string;
  constructor(detail: string) {
    super(
      "No pudimos detectar la pose en este navegador. Recargá la página o probá con otro.",
    );
    this.name = "PoseError";
    this.detail = detail;
  }
}

export interface Pose {
  /** Takes ownership of the bitmap. t_ms must increase between calls. */
  detect(t_ms: number, bitmap: ImageBitmap): Promise<Landmark[] | null>;
  close(): void;
}

export async function createPose(
  delegate: Delegate,
  signal?: AbortSignal,
): Promise<Pose> {
  if (signal?.aborted) throw aborted();
  const worker = new Worker(new URL("./pose.worker.ts", import.meta.url), {
    type: "module",
  });

  function ask(
    message: PoseRequest,
    transfer: Transferable[],
    ms: number,
  ): Promise<PoseReply> {
    return new Promise((resolve, reject) => {
      const done = () => {
        clearTimeout(timer);
        signal?.removeEventListener("abort", cancel);
      };
      const fail = (error: Error) => {
        done();
        worker.terminate(); // a failed wasm instance is not reused
        reject(error);
      };
      const cancel = () => fail(aborted());
      const timer = setTimeout(() => fail(new PoseError("worker timeout")), ms);
      signal?.addEventListener("abort", cancel);
      if (signal?.aborted) return cancel();
      worker.onerror = (event) =>
        fail(new PoseError(event.message || "worker failed to load"));
      worker.onmessageerror = () =>
        fail(new PoseError("unreadable worker message"));
      worker.onmessage = ({ data }: MessageEvent<PoseReply>) => {
        if (data.type === "error") return fail(new PoseError(data.message));
        done();
        resolve(data);
      };
      worker.postMessage(message, transfer);
    });
  }

  await ask({ type: "init", delegate }, [], 120_000);
  return {
    async detect(t_ms, bitmap) {
      const reply = await ask(
        { type: "frame", t_ms, bitmap },
        [bitmap],
        30_000,
      );
      return reply.type === "pose" ? reply.landmarks : null;
    },
    close: () => worker.terminate(),
  };
}
