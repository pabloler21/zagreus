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
  /** Reps that count for the rank. Null without ranks, missing in old sets. */
  full_reps?: number | null;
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
  /** Declared by the person, null when they did not say. */
  load_kg: number | null;
  report: Report;
}

export interface Profile {
  weight_kg: number | null;
  height_cm: number | null;
  birth_year: number | null;
  sex: "female" | "male" | null;
}

/** A place in the ladder. The overall one has no kilos. */
export interface Placement {
  id: string;
  name: string;
  /** 1 to 9, lowest first. */
  position: number;
  /** 4 (lowest) to 1, or null in the ranks without divisions. */
  division: number | null;
  strength_kg: number | null;
  reference_kg: number | null;
  next: {
    name: string;
    division: number | null;
    missing_kg: number | null;
  } | null;
}

export interface Ranks {
  ladder: { id: string; name: string }[];
  /** ends_on is its last day, YYYY-MM-DD. */
  season: { name: string; ends_on: string };
  /** Profile fields the rank still needs. */
  missing: (keyof Profile)[];
  /** False too when the birth year is unknown: look at missing first. */
  adult: boolean;
  lifts: {
    exercise: string;
    name: string;
    /** Best of this season. */
    current: Placement | null;
    /** Best ever. */
    best: Placement | null;
  }[];
  overall: Placement | null;
}

/** The lift's place in the season of that set, before and after the change.
 *  Both use the profile of now for that set, so only the kilos make a climb. */
export interface LoadResult {
  season: { name: string; current: boolean };
  before: Placement | null;
  after: Placement | null;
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
