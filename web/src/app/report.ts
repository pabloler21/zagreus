import { formatReps, formatScore } from "../lib/format";
import type { Report } from "../lib/types";
import { el } from "./dom";

export const repsLabel = (r: Report): string =>
  r.total === 1 ? "1 repetición" : `${r.total} repeticiones`;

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
          ? `Rep ${formatReps(reps)} · Δ ${excess_deg.toFixed(1)}°`
          : `Reps ${formatReps(reps)} · Δ hasta ${excess_deg.toFixed(1)}°`,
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

const seconds = (ms: number | null) =>
  ms === null ? "–" : `${(ms / 1000).toFixed(1)} s`;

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
            seconds(r.lifting_ms),
            seconds(r.lowering_ms),
            r.range_deg === null ? "–" : `${Math.round(r.range_deg)}°`,
            formatScore(r.score),
          ]),
        ),
      ),
    ),
  );
}

/** Everything the rail says about a finished set, without the actions. */
export function reportView(report: Report): HTMLElement[] {
  const flagged = report.flags.length > 0 || report.reps.some((r) => r.flagged);
  const shown = report.findings.slice(0, 3);
  const rest = report.findings.slice(3);
  const quiet =
    report.score === null
      ? "No hubo mediciones suficientes para calcular una nota."
      : !flagged && "Ninguna repetición superó el límite de esta nota.";
  return [
    el("h2", { className: "heading" }, report.exercise_name),
    el(
      "div",
      { className: "result" },
      el("span", { className: "score-xl" }, formatScore(report.score)),
      el(
        "dl",
        {},
        el("dt", {}, "Nota sobre 10, experimental"),
        el("dd", {}, repsLabel(report)),
        report.assessed < report.total &&
          el("dd", {}, `${report.assessed} con nota`),
      ),
    ),
    ...flagCards(report.flags),
    ...(quiet ? [el("p", { className: "muted" }, quiet)] : []),
    ...[findingsList(shown)].filter((n): n is HTMLElement => n !== null),
    ...(rest.length
      ? [el("details", {}, el("summary", {}, "Ver más"), findingsList(rest))]
      : []),
    el("details", {}, el("summary", {}, "Cada repetición"), repsTable(report)),
    el(
      "details",
      {},
      el("summary", {}, "Qué mide esta nota"),
      el(
        "p",
        { className: "small muted" },
        report.note ??
          `Mide ${report.noun} con una sola cámara. No evalúa toda la técnica.`,
      ),
    ),
  ];
}
