import type { Quota } from "./types.ts";

export const formatRep = (n: number) => String(n).padStart(2, "0");

export const formatReps = (ns: number[]) => ns.map(formatRep).join(" · ");

export const formatScore = (score: number | null) =>
  score === null ? "–" : score.toFixed(1);

/** Measurements use the comma of the report's texts. Only the score uses a point. */
export const formatMeasure = (value: number) =>
  value.toFixed(1).replace(".", ",");

export const formatSeconds = (ms: number | null) =>
  ms === null ? "–" : `${formatMeasure(ms / 1000)} s`;

/** "1 de enero a las 14:05" (the joiner depends on the browser), in the browser's time zone unless one is given. */
export function formatDate(iso: string, timeZone?: string): string {
  return new Intl.DateTimeFormat("es-AR", {
    day: "numeric",
    month: "long",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
    timeZone,
  }).format(new Date(iso));
}

export function quotaSentence(
  { remaining, limit, resets_at, kind }: Quota,
  timeZone?: string,
) {
  const period = kind === "account" ? "hoy" : "de prueba";
  if (remaining > 0) {
    const verb = remaining === 1 ? "Te queda" : "Te quedan";
    return `${verb} ${remaining} de ${limit} análisis ${period}.`;
  }
  if (kind === "anonymous" && resets_at)
    return "Tu conexión llegó al límite de hoy. Entrá con tu cuenta para seguir.";
  const used = `Usaste los ${limit} análisis ${kind === "account" ? "de hoy" : "de prueba"}.`;
  if (kind === "anonymous") return `${used} Creá una cuenta para seguir.`;
  return resets_at
    ? `${used} Se renuevan el ${formatDate(resets_at, timeZone)}.`
    : used;
}
