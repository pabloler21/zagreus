import {
  drawSkeleton,
  fitBox,
  frameAt,
  limitPoint,
  turnShown,
  type Box,
  type XY,
} from "../lib/skeleton";
import { formatMeasure } from "../lib/format";
import type { JointName, PoseFrame, Points, Report } from "../lib/types";
import { $ } from "./dom";

const clock = (s: number) =>
  `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}`;

// The left side's points in a, b, c order; the right one is each plus one.
const ANGLE: Record<JointName, [number, number, number]> = {
  elbow: [11, 13, 15],
  knee: [23, 25, 27],
  hip: [11, 23, 25],
  armpit: [13, 11, 23],
};

/** As the server writes them: comma, and no ",0". */
const degrees = (value: number) => `${formatMeasure(value).replace(",0", "")}°`;

/** Where the limit would have put that rep around its turn, and its angle there. */
function drawAngle(
  ctx: CanvasRenderingContext2D,
  style: CSSStyleDeclaration,
  report: Report,
  { t_ms, landmarks }: PoseFrame,
  box: Box,
): void {
  const { angle, joint } = report.main ?? {};
  if (!angle || !joint || !landmarks) return;
  const rep = report.reps.find(
    (r) => angle.values[r.n] !== undefined && turnShown(t_ms, r.turn_ms),
  );
  if (!rep) return;
  const offset = report.side === "right" ? 1 : 0;
  const points = ANGLE[joint].map((i): XY | null => {
    const p = landmarks[i + offset];
    return p && p[3] >= 0.5
      ? [box.x + box.width * p[0], box.y + box.height * p[1]]
      : null;
  });
  const [a, b, c] = points;
  if (!a || !b || !c) return;
  // In a leg raise the legs move, not the trunk: the limit turns c.
  const legs = report.exercise === "leg_raise";
  const end = limitPoint(joint, legs ? c : a, b, legs ? a : c, angle.limit_deg);

  const bone = style.getPropertyValue("--overlay-bone");
  ctx.save();
  ctx.strokeStyle = bone;
  ctx.lineWidth = 2;
  ctx.setLineDash([5, 6]);
  ctx.beginPath();
  ctx.moveTo(...b);
  ctx.lineTo(...end);
  ctx.stroke();

  const mono = style.getPropertyValue("--font-mono");
  ctx.textBaseline = "middle";
  /** Text on a scrim, kept inside the video. */
  const tag = (text: string, x: number, y: number, size: number) => {
    ctx.font = `500 ${size}px ${mono}`;
    const w = ctx.measureText(text).width + 12;
    const h = size + 8;
    const left = Math.max(box.x, Math.min(x, box.x + box.width - w));
    const top = Math.max(box.y, Math.min(y - h / 2, box.y + box.height - h));
    ctx.fillStyle = style.getPropertyValue("--overlay-scrim");
    ctx.fillRect(left, top, w, h);
    ctx.fillStyle = bone;
    ctx.fillText(text, left + 6, top + h / 2);
  };
  // Measured on this frame only: a few away it is already several degrees off.
  if (t_ms === rep.turn_ms)
    tag(degrees(angle.values[rep.n]!), b[0] + 12, b[1], 20);
  tag(degrees(angle.limit_deg), end[0], end[1], 14);
  ctx.restore();
}

/** Plays a measured set: skeleton over the video and its reps on the same clock. */
export class Player {
  private points: Points | null = null;
  private report: Report | null = null;
  private frame = 0;
  private canvas = $<HTMLCanvasElement>("overlay");
  private scrub = $<HTMLInputElement>("scrub");
  private strip: HTMLElement | null = null;
  private video: HTMLVideoElement;

  constructor(video: HTMLVideoElement) {
    this.video = video;
    $("play").onclick = () => this.toggle();
    this.scrub.oninput = () => this.seek(this.scrub.valueAsNumber);
    $("slow").onclick = () => {
      const slow = video.playbackRate === 1;
      video.playbackRate = slow ? 0.5 : 1;
      $("slow").ariaPressed = String(slow);
    };
    video.onplay = video.onpause = () => this.paintButton();
    new ResizeObserver(() => this.paint()).observe(this.canvas);
  }

  open(points: Points, report: Report | null, strip: HTMLElement | null): void {
    // The question about the exercise shows the same points, still without reps.
    const same = this.points === points && this.report !== null;
    this.points = points;
    this.report = report;
    this.strip = strip;
    this.scrub.max = String(points.duration_ms);
    this.canvas.hidden = $("player").hidden = false;
    this.paintButton();
    if (!same) {
      const n = report?.main?.worst ?? report?.reps[0]?.n;
      if (n === undefined) this.seek(0);
      else this.showRep(n);
    }
    cancelAnimationFrame(this.frame);
    const loop = () => {
      this.paint();
      this.frame = requestAnimationFrame(loop);
    };
    loop();
  }

  close(): void {
    cancelAnimationFrame(this.frame);
    this.points = this.report = this.strip = null;
    this.canvas.hidden = $("player").hidden = true;
    this.video.playbackRate = 1;
    $("slow").ariaPressed = "false";
  }

  /** Stops on a rep: at its turn when that is what shows the fault. */
  showRep(n: number): void {
    const rep = this.report?.reps.find((r) => r.n === n);
    if (!rep) return;
    const main = this.report?.main;
    this.video.pause();
    this.seek(
      main?.pause_at_turn && main.reps.includes(n) ? rep.turn_ms : rep.start_ms,
    );
  }

  private toggle(): void {
    if (this.video.paused) void this.video.play();
    else this.video.pause();
  }

  private seek(ms: number): void {
    this.video.currentTime = ms / 1000;
  }

  private paintButton(): void {
    const paused = this.video.paused;
    $("play").ariaLabel = paused ? "Reproducir" : "Pausar";
    $("play").querySelector<HTMLElement>('[data-icon="play"]')!.hidden =
      !paused;
    $("play").querySelector<HTMLElement>('[data-icon="pause"]')!.hidden =
      paused;
  }

  private paint(): void {
    const { points, report, video, canvas } = this;
    const ctx = canvas.getContext("2d");
    if (!points || !ctx) return;
    const ms = video.currentTime * 1000;
    const scale = devicePixelRatio;
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    if (
      canvas.width !== Math.round(width * scale) ||
      canvas.height !== Math.round(height * scale)
    ) {
      canvas.width = Math.round(width * scale);
      canvas.height = Math.round(height * scale);
    }
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    ctx.clearRect(0, 0, width, height);
    const shown = frameAt(points.frames, ms);
    if (shown?.landmarks) {
      const style = getComputedStyle(canvas);
      // A fault that is not of a joint, as the torso's, highlights none.
      const joint = report?.main ? report.main.joint : report?.joint;
      const box = fitBox(points.width, points.height, width, height);
      drawSkeleton(ctx, shown.landmarks, box, {
        color: style.getPropertyValue("--overlay-bone"),
        highlight: joint ? { joint, side: report!.side } : undefined,
      });
      if (report) drawAngle(ctx, style, report, shown, box);
    }
    if (document.activeElement !== this.scrub || !video.paused)
      this.scrub.value = String(ms);
    const time = `${clock(video.currentTime)} / ${clock(points.duration_ms / 1000)}`;
    $("time").textContent = time;
    if (this.scrub.ariaValueText !== time) this.scrub.ariaValueText = time;
    // The last one that has started: a seek can land a hair before its start.
    const now = report?.reps.findLast((r) => ms >= r.start_ms - 1);
    const current = now && ms < now.end_ms ? now.n : null;
    Array.from(this.strip?.children ?? []).forEach((button, i) => {
      const value = String(report?.reps[i]?.n === current);
      if (button.ariaCurrent !== value) button.ariaCurrent = value;
    });
  }
}
