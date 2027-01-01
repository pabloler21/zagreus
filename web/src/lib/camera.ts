// Webcam preview and recording. Never asks for the microphone.
import { MAX_MS } from "./frames.ts";

export type CameraErrorCode =
  "denied" | "no_camera" | "in_use" | "lost" | "unsupported" | "failed";

const MESSAGES: Record<CameraErrorCode, string> = {
  denied:
    "No tenemos permiso para usar la cámara. Habilitalo desde el ícono de la barra de direcciones y probá de nuevo.",
  no_camera:
    "No encontramos ninguna cámara. Conectá una o elegí un video grabado.",
  in_use: "Otra aplicación está usando la cámara. Cerrala y probá de nuevo.",
  lost: "La cámara se desconectó. Volvé a conectarla y grabá de nuevo.",
  unsupported: "Este navegador no puede grabar video. Elegí un video grabado.",
  failed: "No pudimos usar la cámara. Recargá la página y probá de nuevo.",
};

export class CameraError extends Error {
  code: CameraErrorCode;
  constructor(code: CameraErrorCode) {
    super(MESSAGES[code]);
    this.name = "CameraError";
    this.code = code;
  }
}

const CODES: Record<string, CameraErrorCode> = {
  NotAllowedError: "denied",
  SecurityError: "denied",
  NotFoundError: "no_camera",
  OverconstrainedError: "no_camera",
  NotReadableError: "in_use",
  AbortError: "in_use",
};

export async function openCamera(deviceId?: string): Promise<MediaStream> {
  if (!navigator.mediaDevices?.getUserMedia)
    throw new CameraError("unsupported");
  try {
    return await navigator.mediaDevices.getUserMedia({
      video: {
        width: { ideal: 1280 },
        height: { ideal: 720 },
        ...(deviceId && { deviceId: { exact: deviceId } }),
      },
      audio: false,
    });
  } catch (error) {
    throw new CameraError(CODES[(error as Error).name] ?? "failed");
  }
}

export function closeCamera(stream: MediaStream): void {
  stream.getTracks().forEach((track) => track.stop());
}

/** Calls back if the camera goes away. Returns the function that stops watching. */
export function watchCamera(
  stream: MediaStream,
  onLost: (error: CameraError) => void,
) {
  const lost = () => onLost(new CameraError("lost"));
  const tracks = stream.getVideoTracks();
  tracks.forEach((track) => track.addEventListener("ended", lost));
  return () =>
    tracks.forEach((track) => track.removeEventListener("ended", lost));
}

/** Labels are empty until the user has granted the camera once. */
export async function listCameras(): Promise<{ id: string; label: string }[]> {
  const devices = (await navigator.mediaDevices?.enumerateDevices()) ?? [];
  return devices
    .filter((d) => d.kind === "videoinput")
    .map((d, i) => ({ id: d.deviceId, label: d.label || `Cámara ${i + 1}` }));
}

export interface Recording {
  stop(): Promise<Blob>;
  cancel(): void;
}

export function startRecording(
  stream: MediaStream,
  { onAutoStop }: { onAutoStop?: (blob: Blob) => void } = {},
): Recording {
  if (typeof MediaRecorder === "undefined")
    throw new CameraError("unsupported");
  const mimeType = ["video/webm;codecs=vp9", "video/webm;codecs=vp8"].find(
    (type) => MediaRecorder.isTypeSupported(type),
  );
  const chunks: Blob[] = [];
  let recorder: MediaRecorder;
  try {
    recorder = new MediaRecorder(stream, mimeType ? { mimeType } : {});
    recorder.ondataavailable = (event) => chunks.push(event.data);
    recorder.start();
  } catch {
    throw new CameraError("failed");
  }
  const done = new Promise<Blob>((resolve, reject) => {
    recorder.onstop = () => {
      clearTimeout(timer);
      // A lost camera ends its track and stops the recorder by itself.
      if (stream.getVideoTracks().some((t) => t.readyState === "ended")) {
        reject(new CameraError("lost"));
      } else resolve(new Blob(chunks, { type: recorder.mimeType }));
    };
    recorder.onerror = () => {
      clearTimeout(timer);
      reject(new CameraError("failed"));
    };
  });
  done.catch(() => {}); // reported by stop() and watchCamera
  const halt = () => recorder.state !== "inactive" && recorder.stop();
  const timer = setTimeout(() => {
    halt();
    done.then(onAutoStop, () => {});
  }, MAX_MS);
  return {
    stop() {
      halt();
      return done;
    },
    cancel() {
      clearTimeout(timer);
      halt();
    },
  };
}
