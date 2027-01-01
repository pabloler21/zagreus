// The same body the app draws (app/lib/pose_track.dart and replay.dart),
// on MediaPipe landmark indices.
import type { JointName, Landmark, PoseFrame, Side } from "./types.ts";

const MAX_GAP_MS = 150;
const MIN_VISIBILITY = 0.5; // signal.min_visibility in rules/

/** The 22 body points: no face. */
export const JOINTS: readonly number[] = Array.from(
  { length: 22 },
  (_, i) => i + 11,
);

export const BONES: readonly (readonly [number, number])[] = [
  [11, 12],
  [11, 13],
  [13, 15],
  [12, 14],
  [14, 16],
  [11, 23],
  [12, 24],
  [23, 24],
  [23, 25],
  [25, 27],
  [24, 26],
  [26, 28],
  [27, 31],
  [28, 32],
];

// Left side; the right one is each point plus one.
const MEASURED: Record<JointName, readonly (readonly [number, number])[]> = {
  elbow: [
    [11, 13],
    [13, 15],
  ],
  knee: [
    [23, 25],
    [25, 27],
  ],
  hip: [
    [11, 23],
    [23, 25],
  ],
  armpit: [
    [11, 13],
    [11, 23],
  ],
};

export interface Highlight {
  joint: JointName;
  side: Side;
}

/** The two segments that meet at the joint the reps are counted on. */
export function highlightBones({ joint, side }: Highlight): [number, number][] {
  const offsets = side === "left" ? [0] : side === "right" ? [1] : [0, 1];
  return offsets.flatMap((o) =>
    MEASURED[joint].map(([a, b]): [number, number] => [a + o, b + o]),
  );
}

export type XY = [number, number];

/**
 * Where the moving end would be with the angle a-b-c at the limit: it turns
 * around b, keeping its length and its side of the other segment.
 */
export function limitPoint(
  joint: JointName,
  a: XY,
  b: XY,
  c: XY,
  limitDeg: number,
): XY {
  // The elbow is measured with the upper arm still; the rest, with c's segment.
  const [moving, fixed] = joint === "elbow" ? [c, a] : [a, c];
  const [fx, fy] = [fixed[0] - b[0], fixed[1] - b[1]];
  const [mx, my] = [moving[0] - b[0], moving[1] - b[1]];
  const side = fx * my - fy * mx < 0 ? -1 : 1;
  const angle = Math.atan2(fy, fx) + (side * limitDeg * Math.PI) / 180;
  const length = Math.hypot(mx, my);
  return [b[0] + length * Math.cos(angle), b[1] + length * Math.sin(angle)];
}

/** Whether a time is close enough to the turn to draw its angle. */
export function turnShown(ms: number, turnMs: number): boolean {
  return Math.abs(ms - turnMs) <= MAX_GAP_MS;
}

/** Nearest frame to a time, or null when none is within 150 ms. Frames are sorted. */
export function frameAt(
  frames: readonly PoseFrame[],
  ms: number,
): PoseFrame | null {
  let lo = 0;
  let hi = frames.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (frames[mid]!.t_ms < ms) lo = mid + 1;
    else hi = mid;
  }
  const before = frames[lo - 1];
  const after = frames[lo];
  const nearest =
    before && (!after || ms - before.t_ms <= after.t_ms - ms) ? before : after;
  return nearest && Math.abs(nearest.t_ms - ms) <= MAX_GAP_MS ? nearest : null;
}

export interface Box {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** Where a video shown with object-fit: contain really is inside its view. */
export function fitBox(
  width: number,
  height: number,
  viewWidth: number,
  viewHeight: number,
): Box {
  const scale = Math.min(viewWidth / width, viewHeight / height);
  const w = width * scale;
  const h = height * scale;
  return {
    x: (viewWidth - w) / 2,
    y: (viewHeight - h) / 2,
    width: w,
    height: h,
  };
}

/** Draws over whatever is on the canvas; clearing it is the caller's job. */
export function drawSkeleton(
  ctx: CanvasRenderingContext2D,
  landmarks: readonly Landmark[],
  box: Box,
  {
    color,
    highlight,
    highlightColor = color,
  }: { color: string; highlight?: Highlight; highlightColor?: string },
): void {
  const point = (i: number): [number, number] | null => {
    const p = landmarks[i];
    return p && p[3] >= MIN_VISIBILITY
      ? [box.x + box.width * p[0], box.y + box.height * p[1]]
      : null;
  };
  const draw = (
    bones: readonly (readonly [number, number])[],
    stroke: string,
    width: number,
    squares: boolean,
  ) => {
    ctx.strokeStyle = stroke;
    ctx.lineWidth = width;
    for (const [a, b] of bones) {
      const p = point(a);
      const q = point(b);
      if (!p || !q) continue;
      ctx.beginPath();
      ctx.moveTo(...p);
      ctx.lineTo(...q);
      ctx.stroke();
      if (squares)
        for (const [x, y] of [p, q]) ctx.strokeRect(x - 4, y - 4, 8, 8);
    }
  };
  ctx.save();
  ctx.beginPath();
  ctx.rect(box.x, box.y, box.width, box.height);
  ctx.clip();
  draw(BONES, color, 2, false);
  if (highlight) draw(highlightBones(highlight), highlightColor, 4, true);
  ctx.restore();
}
