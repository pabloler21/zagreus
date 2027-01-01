import { ApiError, deleteHistory, getHistory } from "../lib/api";
import { formatDate, formatScore } from "../lib/format";
import { formatDecimal } from "../lib/ranks";
import type { HistoryItem } from "../lib/types";
import { $, busy, el, icon, messageOf, notice } from "./dom";
import { findingsList, flagCards, repsLabel } from "./report";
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
  const kilos = load_kg === null ? "" : `${formatDecimal(load_kg)} kg · `;
  const remove = el("button", {
    className: "icon-btn icon-btn--quiet",
    ariaLabel: `Borrar ${report.exercise_name} del ${formatDate(created_at)}`,
  });
  remove.append(icon("trash"));
  const detail = [
    ...flagCards(report.flags),
    findingsList(report.findings),
  ].filter((n): n is HTMLElement => n !== null);
  const item = el(
    "li",
    {},
    el(
      "div",
      { className: "sets__line" },
      el("span", { className: "sets__score" }, formatScore(report.score)),
      el(
        "div",
        {},
        el("h2", { className: "title" }, report.exercise_name),
        el(
          "p",
          { className: "small muted" },
          `${repsLabel(report)} · ${kilos}${formatDate(created_at)}`,
        ),
      ),
      remove,
    ),
    detail.length > 0 &&
      el("details", {}, el("summary", {}, "Ver qué corregir"), ...detail),
  );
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
