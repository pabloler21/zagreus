import {
  ApiError,
  deleteAccount,
  deleteHistory,
  exportAccount,
  getHistory,
  logout,
} from "../lib/api";
import { formatDate, formatScore } from "../lib/format";
import type { HistoryItem } from "../lib/types";
import { $, busy, el, icon, messageOf, notice } from "./dom";
import { findingsList, flagCards, repsLabel } from "./report";
import { session } from "./shell";

const list = $("history");
const fail = (error: unknown) => notice($("account-error"), messageOf(error));

function signedOut(text?: string): void {
  $("account").hidden = true;
  $("signed-out").hidden = false;
  if (text) $("signed-out-text").textContent = text;
}

function row({ id, created_at, report }: HistoryItem): HTMLLIElement {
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
          `${repsLabel(report)} · ${formatDate(created_at)}`,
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
        return fail(error);
      }
      item.remove();
      $("history-empty").hidden = list.childElementCount > 0;
    });
  return item;
}

async function start(): Promise<void> {
  const { user } = await session;
  if (!user) return signedOut();
  const entries = await getHistory();
  $("who").textContent = user.email;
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

const leave = (node: HTMLButtonElement, task: () => Promise<void>) =>
  busy(node, async () => {
    try {
      await task();
    } catch (error) {
      return fail(error);
    }
    location.assign("/");
  });

$("export").onclick = () =>
  void busy($<HTMLButtonElement>("export"), async () => {
    try {
      const url = URL.createObjectURL(await exportAccount());
      el("a", { href: url, download: "zagreus-mis-datos.json" }).click();
      setTimeout(() => URL.revokeObjectURL(url), 10_000);
    } catch (error) {
      fail(error);
    }
  });
$("logout").onclick = () => void leave($<HTMLButtonElement>("logout"), logout);
const dialog = $<HTMLDialogElement>("confirm-remove");
$("remove").onclick = () => {
  dialog.returnValue = "";
  dialog.showModal();
};
dialog.onclose = () => {
  if (dialog.returnValue === "remove")
    void leave($<HTMLButtonElement>("remove"), deleteAccount);
};
