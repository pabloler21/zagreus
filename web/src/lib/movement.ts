// The example movement of an exercise, from web/src/movements.json.
import { BONES } from "./skeleton.ts";

/** x, y, x, y... of each point. A point the camera does not see is null. */
export type Pose = readonly (number | null)[];

export interface Movements {
  /** Landmark index of each point of a pose. */
  points: readonly number[];
  /** Half a rep by exercise, from the rest to the turn. */
  moves: Readonly<Record<string, readonly Pose[]>>;
}

/** The pose at a moment of the half rep: 0 is the rest and 1 the turn. */
export function poseAt(poses: readonly Pose[], moment: number): Pose {
  const at = Math.min(1, Math.max(0, moment)) * (poses.length - 1);
  const from = poses[Math.floor(at)]!;
  const to = poses[Math.ceil(at)]!;
  const part = at - Math.floor(at);
  return from.map((v, i) => {
    const next = to[i];
    return v === null || next == null ? null : v + (next - v) * part;
  });
}

// Units of the drawing for the height of the image.
const SCALE = 200;

/** The bones of a pose as the `d` of an SVG path. */
export function bonesPath(points: readonly number[], pose: Pose): string {
  const at = (landmark: number): string | null => {
    const i = points.indexOf(landmark) * 2;
    const [x, y] = [pose[i], pose[i + 1]];
    return x == null || y == null
      ? null
      : `${(x * SCALE).toFixed(1)} ${(y * SCALE).toFixed(1)}`;
  };
  return BONES.map(([a, b]) => {
    const [from, to] = [at(a), at(b)];
    return from && to ? `M${from}L${to}` : "";
  }).join("");
}

/** The `viewBox` that holds the whole movement. */
export function viewBox(poses: readonly Pose[], margin = 4): string {
  const along = (axis: 0 | 1): [number, number] => {
    const all = poses.flatMap((p) =>
      p.filter((v, i): v is number => v !== null && i % 2 === axis),
    );
    const start = Math.min(...all) * SCALE - margin;
    return [start, Math.max(...all) * SCALE + margin - start];
  };
  const [x, width] = along(0);
  const [y, height] = along(1);
  return [x, y, width, height].map((n) => n.toFixed(1)).join(" ");
}
