import { ApiError, deleteHistory, getHistory, saveLoad } from "../lib/api";
import { formatDate, formatScore } from "../lib/format";
import { formatDecimal } from "../lib/ranks";
import type { HistoryItem } from "../lib/types";
import { $, busy, el, icon, messageOf, notice } from "./dom";
import { findingsList, flagCards } from "./report";
import { session } from "./shell";

const list = $("history");
function fail(error: unknown): void {
  notice($("account-error"), messageOf(error));
  $("account-error").scrollIntoView({ block: "center" }); // under a long history
}

function signedOut(text?: string): void {
  $("account").hidden = true;
  $("signed-out").hidden = false;
  if (!text) return;
  $("signed-out-text").textContent = text;
  const again = $<HTMLAnchorElement>("signed-out-action");
  again.href = "/cuenta";
  again.textContent = "Reintentar";
}

function row({ id, created_at, load_kg, report }: HistoryItem): HTMLLIElement {
  const named = `${report.exercise_name} del ${formatDate(created_at)}`;
  const about = el("p", { className: "small muted" });
  const paint = (kg: number | null) => {
    const reps = report.total === 1 ? "1 rep" : `${report.total} reps`;
    const kilos = kg === null ? "" : ` · ${formatDecimal(kg)} kg`;
    about.textContent = `${formatDate(created_at)} · ${reps}${kilos}`;
  };
  paint(load_kg);
  const unload =
    load_kg !== null &&
    el(
      "button",
      {
        type: "button",
        className: "ic-btn ic-btn--ghost",
        ariaLabel: `Quitar los kilos de ${named}`,
      },
      "Quitar los kilos",
    );
  const remove = el("button", {
    className: "icon-btn icon-btn--quiet",
    ariaLabel: `Borrar ${named}`,
  });
  remove.append(icon("trash"));
  const { main } = report; // absent in sets saved before it existed
  const detail = [
    main && el("p", {}, main.detail),
    // The main fault's advice, unless a card or a finding already gives it.
    main?.cue &&
      !report.flags.some((f) => f.cue === main.cue) &&
      !report.findings.some((f) => f.body.includes(main.cue)) &&
      el("p", {}, main.cue),
    ...flagCards(report.flags),
    findingsList(report.findings),
  ].filter((n): n is HTMLElement => Boolean(n));
  const item = el(
    "li",
    {},
    el(
      "div",
      { className: "sets__line" },
      el(
        "div",
        {},
        el("h2", { className: "title" }, report.exercise_name),
        about,
        main && el("p", {}, `${main.title} ${main.where}`.trim()),
        unload,
      ),
      el("span", { className: "sets__score" }, formatScore(report.score)),
      remove,
    ),
    detail.length > 0 &&
      el("details", {}, el("summary", {}, "Ver qué corregir"), ...detail),
  );
  if (unload)
    unload.onclick = () =>
      void busy(unload, async () => {
        try {
          await saveLoad(id, null);
        } catch (error) {
          return fail(error);
        }
        notice($("account-error"), "");
        paint(null);
        unload.remove();
        remove.focus();
      });
  remove.onclick = () =>
    void busy(remove, async () => {
      try {
        await deleteHistory(id);
      } catch (error) {
        // Already deleted in another tab: the result is the one asked for.
        if (!(error instanceof ApiError && error.status === 404))
          return fail(error);
      }
      const next = item.nextElementSibling ?? item.previousElementSibling;
      item.remove();
      (next?.querySelector("button") ?? $("history-title")).focus();
      $("history-empty").hidden = list.childElementCount > 0;
    });
  return item;
}

async function start(): Promise<void> {
  const { user } = await session;
  if (!user) return signedOut();
  const entries = await getHistory();
  list.replaceChildren(...entries.map(row));
  $("history-empty").hidden = entries.length > 0;
  $("account").hidden = false;
}

start().catch((error) =>
  signedOut(
    error instanceof ApiError && error.status === 401
      ? undefined
      : messageOf(error),
  ),
);
