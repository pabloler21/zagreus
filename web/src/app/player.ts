import { drawSkeleton, fitBox, frameAt } from "../lib/skeleton";
import { formatRep, formatScore } from "../lib/format";
import type { Points, Report } from "../lib/types";
import { $, el } from "./dom";

const clock = (s: number) =>
  `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}`;

/** Plays a measured set: skeleton over the video and its reps on the same clock. */
export class Player {
  private points: Points | null = null;
  private report: Report | null = null;
  private frame = 0;
  private canvas = $<HTMLCanvasElement>("overlay");
  private scrub = $<HTMLInputElement>("scrub");
  private head = el("span", { className: "timeline__head" });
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

  open(points: Points, report: Report | null): void {
    // The question about the exercise shows the same points, still without reps.
    const same = this.points === points && this.report !== null;
    this.points = points;
    this.report = report;
    this.scrub.max = String(points.duration_ms);
    this.canvas.hidden = $("player").hidden = false;
    $("timeline").hidden = !report;
    this.paintTimeline();
    this.paintButton();
    if (!same) this.seek(report?.reps[0]?.start_ms ?? 0);
    cancelAnimationFrame(this.frame);
    const loop = () => {
      this.paint();
      this.frame = requestAnimationFrame(loop);
    };
    loop();
  }

  close(): void {
    cancelAnimationFrame(this.frame);
    this.points = this.report = null;
    this.canvas.hidden = $("player").hidden = true;
    this.video.playbackRate = 1;
    $("slow").ariaPressed = "false";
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

  private paintTimeline(): void {
    const total = this.points!.duration_ms;
    const bars = (this.report?.reps ?? []).map((rep) => {
      const bar = el(
        "button",
        {
          type: "button",
          className: rep.flagged ? "is-flagged" : "",
          ariaLabel: `Repetición ${rep.n}, nota ${formatScore(rep.score)}${rep.flagged ? ", con una marca" : ""}`,
          onclick: () => this.seek(rep.start_ms),
        },
        el("span"),
        el("b", {}, formatRep(rep.n)),
      );
      bar.style.left = `${(rep.start_ms / total) * 100}%`;
      bar.style.width = `${((rep.end_ms - rep.start_ms) / total) * 100}%`;
      bar.style.setProperty("--h", `${Math.max(10, (rep.score ?? 5) * 10)}%`);
      return bar;
    });
    $("timeline").replaceChildren(...bars, this.head);
  }

  private paint(): void {
    const { points, video, canvas } = this;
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
    const landmarks = frameAt(points.frames, ms)?.landmarks;
    if (landmarks) {
      const style = getComputedStyle(canvas);
      drawSkeleton(
        ctx,
        landmarks,
        fitBox(points.width, points.height, width, height),
        {
          color: style.getPropertyValue("--overlay-bone"),
          highlight: this.report ?? undefined,
        },
      );
    }
    if (document.activeElement !== this.scrub || !video.paused)
      this.scrub.value = String(ms);
    const time = `${clock(video.currentTime)} / ${clock(points.duration_ms / 1000)}`;
    $("time").textContent = time;
    if (this.scrub.ariaValueText !== time) this.scrub.ariaValueText = time;
    this.head.style.left = `${Math.min(100, (ms / points.duration_ms) * 100)}%`;
    const reps = this.report?.reps ?? [];
    const now = reps.findIndex((r) => ms >= r.start_ms - 1 && ms < r.end_ms);
    [...$("timeline").querySelectorAll("button")].forEach((bar, i) => {
      bar.ariaCurrent = String(i === now);
    });
  }
}
