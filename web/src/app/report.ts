import {
  formatMeasure,
  formatRep,
  formatReps,
  formatScore,
  formatSeconds,
} from "../lib/format";
import type { Report } from "../lib/types";
import { el } from "./dom";

/** One card per error, with every rep it happened on. The first, the main one, is inverted. */
export function flagCards(flags: Report["flags"]): HTMLElement[] {
  const byTitle = new Map<string, Report["flags"][number]>();
  for (const flag of flags) {
    const seen = byTitle.get(flag.title);
    byTitle.set(flag.title, {
      ...flag,
      reps: [...(seen?.reps ?? []), ...flag.reps].sort((a, b) => a - b),
      excess_deg: Math.max(seen?.excess_deg ?? 0, flag.excess_deg),
    });
  }
  return [...byTitle.values()].map(({ title, reps, excess_deg, cue }, i) =>
    el(
      "div",
      { className: i ? "ic-flag ic-flag--quiet" : "ic-flag" },
      el("span", { className: "ic-flag__title" }, title),
      el(
        "span",
        { className: "ic-flag__reps" },
        reps.length === 1
          ? `Rep ${formatReps(reps)} · Δ ${formatMeasure(excess_deg)}°`
          : `Reps ${formatReps(reps)} · Δ hasta ${formatMeasure(excess_deg)}°`,
      ),
      cue && el("span", { className: "ic-flag__body" }, cue),
    ),
  );
}

export function findingsList(findings: Report["findings"]): HTMLElement | null {
  if (!findings.length) return null;
  return el(
    "ul",
    { className: "findings" },
    ...findings.map((f) =>
      el(
        "li",
        {},
        el("h3", { className: "title" }, f.title),
        el("p", { className: "small" }, f.body),
      ),
    ),
  );
}

function repsTable(report: Report): HTMLElement {
  const cells = (tag: "th" | "td", texts: string[]) =>
    texts.map((t) => el(tag, {}, t));
  return el(
    "table",
    { className: "reps" },
    el(
      "thead",
      {},
      el(
        "tr",
        {},
        ...cells("th", [
          "Rep",
          report.phases.lifting,
          report.phases.lowering,
          "Recorrido",
          "Nota",
        ]),
      ),
    ),
    el(
      "tbody",
      {},
      ...report.reps.map((r) =>
        el(
          "tr",
          {},
          ...cells("td", [
            formatReps([r.n]),
            formatSeconds(r.lifting_ms),
            formatSeconds(r.lowering_ms),
            r.range_deg === null ? "–" : `${Math.round(r.range_deg)}°`,
            formatScore(r.score),
          ]),
        ),
      ),
    ),
  );
}

/** One button per rep. Marked ones are those the headline talks about. */
export function repStrip(
  report: Report,
  onRep: (n: number) => void,
): HTMLElement {
  return el(
    "div",
    { className: "strip", role: "group", ariaLabel: "Repeticiones" },
    ...report.reps.map((rep) => {
      const marked = report.main?.reps.includes(rep.n) ?? rep.flagged;
      const score =
        rep.score === null ? "sin nota" : `nota ${formatScore(rep.score)}`;
      return el(
        "button",
        {
          type: "button",
          className: marked ? "is-marked" : "",
          ariaLabel: `Repetición ${rep.n}, ${score}${marked ? ", con una marca" : ""}`,
          onclick: () => onRep(rep.n),
        },
        formatRep(rep.n),
      );
    }),
  );
}

function headline(report: Report): string {
  const { main, score, flags, reps } = report;
  if (main) return `${main.title} ${main.where}`.trim();
  if (score === null)
    return "No hubo mediciones suficientes para calcular una nota.";
  // A set saved before `main` existed can still carry marks.
  return flags.length || reps.some((r) => r.flagged)
    ? report.exercise_name
    : "Ninguna repetición superó el límite de esta nota.";
}

const fold = (title: string, ...body: (Node | null)[]): HTMLElement =>
  el(
    "details",
    { className: "report-fold" },
    el("summary", {}, title),
    el("div", {}, ...body),
  );

/** Everything the rail says about a finished set, without the actions. */
export function reportView(
  report: Report,
  strip: HTMLElement,
  rank: HTMLElement | null,
): HTMLElement[] {
  const { main, total } = report;
  // The main fault's advice, unless a card or a finding already gives it.
  const cue =
    main?.cue &&
    !report.flags.some((f) => f.cue === main.cue) &&
    !report.findings.some((f) => f.body.includes(main.cue))
      ? el("p", {}, main.cue)
      : null;
  const notes = [
    cue,
    ...flagCards(report.flags),
    findingsList(report.findings),
  ].filter((n) => n !== null);
  return [
    el(
      "p",
      { className: "muted" },
      `${report.exercise_name}, ${total} ${total === 1 ? "rep" : "reps"}`,
    ),
    el("h2", { className: "display-2 report-title" }, headline(report)),
    ...(main ? [el("p", {}, main.detail)] : []),
    strip,
    ...(rank ? [el("div", { className: "report-rank" }, rank)] : []),
    ...(report.score === null
      ? []
      : [
          el(
            "p",
            { className: "report-score" },
            el("span", {}, "Nota experimental"),
            report.assessed < total &&
              el(
                "span",
                { className: "small muted" },
                `${report.assessed} con nota`,
              ),
            el("b", {}, formatScore(report.score)),
          ),
        ]),
    el(
      "div",
      {},
      ...(notes.length ? [fold("Todas las observaciones", ...notes)] : []),
      fold("Cada repetición", repsTable(report)),
      fold(
        "Qué mide esta nota",
        el(
          "p",
          { className: "small muted" },
          report.note ??
            `Mide ${report.noun} con una sola cámara. No evalúa toda la técnica.`,
        ),
      ),
    ),
  ];
}
