// The rank inside a report: the kilos of a saved set, its place, and the climb.
import { ApiError, saveLoad } from "../lib/api";
import {
  RANK_IDS,
  farLabel,
  formatDecimal,
  missingLabel,
  parseMeasure,
  rankLabel,
  rose,
} from "../lib/ranks";
import type { Id, LoadResult, Placement, Report } from "../lib/types";
import { $, busy, el, emblem, icon, messageOf, notice } from "./dom";
import { rankBar } from "./rank-bar";
import { signIns } from "./shell";

/** One per report, so a repaint keeps what was typed and answered. */
const blocks = new WeakMap<Report, HTMLElement>();

const position = (p: Placement) => `${p.position} de ${RANK_IDS.length}`;

function placement({ season, after: p }: LoadResult): Node[] {
  const head = el(
    "p",
    { className: "small muted" },
    `Tu rango en la ${season.name}`,
  );
  if (!p) return [head, el("p", { className: "heading" }, "Sin rango")];
  const far = farLabel(p);
  const missing = missingLabel(p).replace(
    " kg para ",
    " kg de máximo estimado para ",
  );
  return [
    head,
    el(
      "div",
      { className: "standing" },
      emblem(p.id),
      el(
        "div",
        {},
        el(
          "div",
          { className: "standing__name" },
          el("p", { className: "heading" }, rankLabel(p)),
          far && el("p", { className: "small muted" }, far),
        ),
        rankBar(p),
        missing && el("p", { className: "small" }, missing),
      ),
    ),
  ];
}

function celebrate(
  exercise: string,
  before: Placement | null,
  after: Placement,
  back: HTMLElement,
): void {
  $("rank-up-emblem").replaceChildren(emblem(after.id));
  $("rank-up-exercise").textContent = exercise;
  $("rank-up-title").textContent = rankLabel(after);
  $("rank-up-position").textContent = position(after);
  const step = (id: string, ...lines: HTMLElement[]) =>
    el("li", {}, emblem(id), el("div", {}, ...lines));
  const quiet = (text: string) => el("p", { className: "small muted" }, text);
  const { next } = after;
  // `position` counts from 1, so it is also the index of the rank above.
  const above = next?.name === after.name ? after.id : RANK_IDS[after.position];
  $("rank-up-steps").replaceChildren(
    ...(before
      ? [
          step(
            before.id,
            quiet("Rango anterior"),
            el("p", {}, rankLabel(before)),
          ),
        ]
      : []),
    ...(next
      ? [
          step(
            above,
            el("p", {}, missingLabel(after)),
            quiet("de máximo estimado"),
          ),
        ]
      : []),
  );
  const dialog = $<HTMLDialogElement>("rank-up");
  dialog.onclose = () => back.focus();
  dialog.showModal();
}

function loadForm(
  id: Id,
  report: Report,
  current: () => boolean,
  ended: () => void,
): HTMLElement {
  const input = el("input", {
    id: "load",
    type: "text",
    inputMode: "decimal",
    autocomplete: "off",
  });
  input.setAttribute("aria-describedby", "load-unit load-error");
  const label = el("label", { htmlFor: "load" }, "¿Cuánto levantaste?");
  const submit = el(
    "button",
    { className: "ic-btn ic-btn--secondary" },
    "Ver mi rango",
  );
  const error = el("p", {
    id: "load-error",
    className: "notice",
    hidden: true,
  });
  error.setAttribute("role", "alert");
  const result = el("div", { className: "placed" });
  result.setAttribute("aria-live", "polite");
  /** The server has kilos for this set, so an empty field takes them back. */
  let saved = false;

  const invalid = (text: string) => {
    input.setAttribute("aria-invalid", "true");
    notice(error, text);
    input.focus();
  };
  const link = (text: string, href: string) => {
    error.replaceChildren(
      icon("alert"),
      el("a", { href, target: "_blank" }, text),
    );
    error.hidden = false;
  };

  async function send(load: number | null): Promise<void> {
    let answer;
    try {
      answer = await saveLoad(id, load);
    } catch (failure) {
      if (!current()) return;
      const code = failure instanceof ApiError ? failure.code : "";
      if (failure instanceof ApiError && failure.status === 401) {
        link("Tu sesión terminó. Entrar", "/entrar");
        // Signing in from the other tab makes the message old.
        signIns.addEventListener("message", () => notice(error, ""), {
          once: true,
        });
        return ended();
      }
      if (code === "rank_profile")
        return link("Completá tu perfil para ver tu rango", "/perfil");
      if (code === "load") return invalid(messageOf(failure));
      return notice(error, messageOf(failure));
    }
    if (!current()) return;
    saved = load !== null;
    result.replaceChildren(...placement(answer));
    // A set from a season that already ended does not celebrate.
    const { season, before, after } = answer;
    if (season.current && after && rose(before, after))
      celebrate(report.exercise_name, before, after, submit);
  }

  const form = el(
    "form",
    {
      noValidate: true,
      onsubmit: (event: Event) => {
        event.preventDefault();
        if (submit.disabled) return;
        input.removeAttribute("aria-invalid");
        notice(error, "");
        const load = parseMeasure(input.value);
        if (load === null ? !saved : !(load > 0 && load <= 600))
          return invalid("Tiene que ser un número mayor que 0, hasta 600.");
        if (load !== null) input.value = formatDecimal(load);
        void busy(submit, () => send(load)).then(() => {
          // A disabled button drops the focus: give it back.
          if (document.activeElement === document.body) submit.focus();
        });
      },
    },
    el(
      "div",
      { className: "ic-field" },
      label,
      el("span", { className: "ic-field__input" }, input),
      el(
        "span",
        { id: "load-unit", className: "ic-field__help" },
        "kg en total, con la barra",
      ),
      error,
    ),
    submit,
  );
  return el("div", { className: "panel rank" }, form, result);
}

/** For a saved set of an exercise with ranks.
 *  `current` says whether the report is still the one on screen. */
export function rankBlock(
  report: Report,
  current: () => boolean,
  ended: () => void,
): HTMLElement | null {
  const { id, full_reps } = report;
  if (id === null || full_reps === null || full_reps === undefined) return null;
  if (full_reps === 0)
    return el(
      "p",
      { className: "muted" },
      "Ninguna repetición completa: esta serie no suma para tu rango.",
    );
  let block = blocks.get(report);
  if (!block) {
    block = loadForm(id, report, current, ended);
    blocks.set(report, block);
  }
  return block;
}
