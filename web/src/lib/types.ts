// The API contract (server side) and the keypoints sent to it.

export type Id = number | string;

export interface Quota {
  remaining: number;
  limit: number;
  resets_at: string | null;
  kind: "anonymous" | "account";
}

export interface Session {
  user: { email: string } | null;
  quota: Quota;
  terms_version: string;
  terms_accepted: boolean;
  google: boolean;
}

export interface Exercise {
  id: string;
  name: string;
  group: string;
  view: string;
  guide: string;
  measures: string;
}

export type Side = "left" | "right" | "both";
export type JointName = "elbow" | "knee" | "hip" | "armpit";

export interface Rep {
  n: number;
  start_ms: number;
  turn_ms: number;
  end_ms: number;
  score: number | null;
  flagged: boolean;
  lifting_ms: number | null;
  lowering_ms: number | null;
  range_deg: number | null;
}

export interface Report {
  id: Id | null;
  exercise: string;
  exercise_name: string;
  noun: string;
  /** What the score measures, when it needs saying (lying presses). */
  note: string | null;
  score: number | null;
  assessed: number;
  total: number;
  joint: JointName;
  side: Side;
  phases: { lifting: string; lowering: string };
  reps: Rep[];
  flags: { title: string; reps: number[]; excess_deg: number; cue: string }[];
  findings: { title: string; body: string }[];
}

export interface Analysis {
  status:
    | "recognized"
    | "confirm"
    | "mismatch"
    | "unknown"
    | "unsupported_view"
    | "no_pose";
  message: string;
  candidates: { id: string; name: string }[];
  report: Report | null;
  quota: Quota;
}

export interface HistoryItem {
  id: Id;
  created_at: string;
  report: Report;
}

/** x and y normalised to the frame, z, visibility. */
export type Landmark = [number, number, number, number];

export interface PoseFrame {
  t_ms: number;
  /** 33 MediaPipe landmarks, or null when no person was detected. */
  landmarks: Landmark[] | null;
}

/** Keypoints schema 1, as analysis/pose.py saves them. */
export interface Points {
  schema: 1;
  video: string;
  width: number;
  height: number;
  duration_ms: number;
  frames: PoseFrame[];
}
