import type { Placement } from "./types.ts";

/** The ladder, lowest first: one emblem each. */
export const RANK_IDS = [
  "iron",
  "bronze",
  "silver",
  "gold",
  "amber",
  "orichalcum",
  "adamant",
  "ceraunia",
  "ichor",
];

/** What someone typed: null when empty, NaN when it is not a plain number. */
export function parseMeasure(text: string): number | null {
  const typed = text.trim();
  if (!typed) return null;
  return /^\d+([.,]\d+)?$/.test(typed) ? Number(typed.replace(",", ".")) : NaN;
}

/** "78,5", and "21" without decimals to spare. */
export const formatDecimal = (value: number) => String(value).replace(".", ",");

export const rankLabel = ({
  name,
  division,
}: Pick<Placement, "name" | "division">) =>
  division ? `${name} ${["I", "II", "III", "IV"][division - 1]}` : name;

/** Empty at the top of the ladder and in the overall rank, which has no kilos. */
export function missingLabel({ next }: Placement): string {
  if (!next || next.missing_kg === null) return "";
  const verb = next.missing_kg === 1 ? "Falta" : "Faltan";
  return `${verb} ${formatDecimal(next.missing_kg)} kg para ${rankLabel(next)}`;
}

/** Empty when the next step already is that rank, and without kilos. */
export function farLabel({ next, next_rank }: Placement): string {
  if (!next_rank || next_rank.missing_kg === null) return "";
  if (next?.name === next_rank.name) return "";
  return `${next_rank.name} a ${formatDecimal(next_rank.missing_kg)} kg`;
}

/** How full each step of the bar is: one per division, or the whole rank. */
export function barSteps({ division, progress }: Placement): number[] {
  if (division === null) return [progress];
  return [0, 1, 2, 3].map((step) => {
    if (step < 4 - division) return 1;
    if (step > 4 - division) return 0;
    // Rounding cleans the float noise without filling a step early.
    const part = Math.round((progress * 4 - step) * 1e9) / 1e9;
    return Math.min(Math.max(part, 0), 1);
  });
}

/** Whether `after` is higher in the ladder. Division 1 is the top of a rank. */
export function rose(
  before: Placement | null,
  after: Placement | null,
): boolean {
  if (!after) return false;
  if (!before) return true;
  if (after.position !== before.position)
    return after.position > before.position;
  return (after.division ?? 0) < (before.division ?? 0);
}

/** "30 de abril" from a plain date. Read and written in UTC, so no zone shifts it. */
export const seasonEnd = (date: string) =>
  new Intl.DateTimeFormat("es-AR", {
    day: "numeric",
    month: "long",
    timeZone: "UTC",
  }).format(new Date(date));
