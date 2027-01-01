import {
  ApiError,
  acceptTerms,
  deleteAccount,
  exportAccount,
  getProfile,
  getRanks,
  logout,
  saveProfile,
} from "../lib/api";
import {
  farLabel,
  formatDecimal,
  missingLabel,
  parseMeasure,
  rankLabel,
  rose,
  seasonEnd,
} from "../lib/ranks";
import type { Profile, Ranks } from "../lib/types";
import { $, busy, el, emblem, messageOf, notice } from "./dom";
import { rankBar } from "./rank-bar";
import {
  forgetSession,
  loadSession,
  session,
  showSession,
  signIns,
} from "./shell";

function signedOut(text?: string): void {
  $("profile").hidden = true;
  $("signed-out").hidden = false;
  if (!text) return;
  $("signed-out-text").textContent = text;
  const again = $<HTMLAnchorElement>("signed-out-action");
  again.href = "/perfil";
  again.textContent = "Reintentar";
}

const ended = (error: unknown) =>
  error instanceof ApiError && error.status === 401;

function fail(error: unknown, where = "account-error"): void {
  if (ended(error)) {
    forgetSession();
    showSession(null);
    return signedOut();
  }
  notice($(where), messageOf(error));
}

// ---- ranks ----

const NEEDED: Record<keyof Profile, string> = {
  weight_kg: "tu peso",
  height_cm: "tu altura",
  birth_year: "tu año de nacimiento",
  sex: "con qué tabla compararte",
};

function lift({ name, current, best }: Ranks["lifts"][number]): HTMLElement {
  const missing = current ? missingLabel(current) : "";
  const far = current ? farLabel(current) : "";
  return el(
    "li",
    {},
    current ? emblem(current.id) : el("span", { className: "emblem" }),
    el(
      "div",
      { className: "lift__name" },
      el("h3", {}, name),
      el(
        "p",
        { className: "title" },
        current ? rankLabel(current) : "Sin rango",
      ),
    ),
    el(
      "div",
      { className: "lift__progress small" },
      current ? rankBar(current) : null,
      (missing || far) &&
        el(
          "div",
          { className: "lift__kilos" },
          missing && el("p", {}, missing),
          far && el("p", { className: "muted lift__far" }, far),
        ),
      best && rose(current, best)
        ? el(
            "p",
            { className: "muted" },
            `Mejor de siempre: ${rankLabel(best)}`,
          )
        : null,
      !current && el("a", { href: "/" }, "Analizar una serie"),
    ),
  );
}

/** The overall rank has no kilos: its bar only shows between which names it sits. */
function standing(overall: Ranks["overall"], ranks: number): Node[] {
  if (!overall)
    return [
      el("p", { className: "heading" }, "Sin rango general"),
      el(
        "p",
        { className: "small muted" },
        "Aparece con un rango en los tres ejercicios.",
      ),
    ];
  const { name, division, position, next_rank } = overall;
  const nodes = [
    emblem(overall.id),
    el("p", { className: "display-2" }, rankLabel(overall)),
    el("p", { className: "muted" }, `${position} de ${ranks}, rango general`),
    rankBar(overall),
  ];
  if (next_rank) {
    const ends = el(
      "div",
      { className: "overall__ends small muted" },
      el("span", {}, division ? rankLabel({ name, division: 4 }) : ""),
      el("span", {}, next_rank.name),
    );
    // The bar's scale: the ladder below already says it.
    ends.setAttribute("aria-hidden", "true");
    nodes.push(ends);
  }
  return nodes;
}

function paintRanks(ranks: Ranks): void {
  const { ladder, season, missing, adult, lifts, overall } = ranks;
  $("season-name").textContent = season.name;
  $("season-end").textContent = `hasta el ${seasonEnd(season.ends_on)}`;
  $("overall").replaceChildren(...standing(overall, ladder.length));
  $("lifts").replaceChildren(...lifts.map(lift));
  $("kilos-unit").hidden = !lifts.some(
    ({ current }) => current && (missingLabel(current) || farLabel(current)),
  );
  $("ladder").replaceChildren(
    ...ladder.map(({ id, name }, i) => {
      const mine = id === overall?.id;
      const ahead = i >= (overall?.position ?? 0);
      const step = el(
        "li",
        { className: ahead ? "is-ahead" : "" },
        emblem(id),
        el("span", {}, name),
        el(
          "span",
          { className: "visually-hidden" },
          mine ? "tu rango general" : ahead ? "por alcanzar" : "alcanzado",
        ),
      );
      if (mine) step.setAttribute("aria-current", "true");
      return step;
    }),
  );
  const needed = missing.length
    ? `El rango necesita ${new Intl.ListFormat("es-AR").format(missing.map((f) => NEEDED[f]))}.`
    : adult
      ? ""
      : "Los rangos son para mayores de 18 años.";
  $("needed").textContent = needed;
  $("needed").hidden = !needed;
}

// ---- the person's data ----

const form = $<HTMLFormElement>("profile-form");
const accept = $<HTMLInputElement>("accept");
/** The version to accept before saving data, when it was not yet. */
let termsVersion = "";

function askTerms(version: string): void {
  termsVersion = version;
  accept.checked = false;
  $("profile-terms").hidden = false;
}
const NUMBERS = [
  { id: "weight", key: "weight_kg", min: 30, max: 300, whole: false },
  { id: "height", key: "height_cm", min: 100, max: 250, whole: false },
  {
    id: "year",
    key: "birth_year",
    min: 1900,
    max: new Date().getFullYear(),
    whole: true,
  },
] as const;
const sexes = [...form.querySelectorAll<HTMLInputElement>("[name=sex]")];

function clearMessages(): void {
  for (const { id } of NUMBERS) {
    $(id).removeAttribute("aria-invalid");
    notice($(`${id}-error`), "");
  }
  notice($("profile-error"), "");
  notice($("accept-error"), "");
  accept.removeAttribute("aria-invalid");
  $("saved").textContent = "";
}

function fill(profile: Profile): void {
  for (const { id, key } of NUMBERS) {
    const value = profile[key];
    $<HTMLInputElement>(id).value = value === null ? "" : formatDecimal(value);
  }
  for (const radio of sexes) radio.checked = radio.value === profile.sex;
}

/** Null when a field is wrong: it says so, takes the focus and nothing is sent. */
function typed(): Profile | null {
  const profile: Profile = {
    weight_kg: null,
    height_cm: null,
    birth_year: null,
    sex:
      (sexes.find((r) => r.checked)?.value as Profile["sex"] | undefined) ??
      null,
  };
  let wrong: HTMLInputElement | undefined;
  for (const { id, key, min, max, whole } of NUMBERS) {
    const input = $<HTMLInputElement>(id);
    const value = parseMeasure(input.value);
    if (
      value !== null &&
      !(value >= min && value <= max && (!whole || Number.isInteger(value)))
    ) {
      input.setAttribute("aria-invalid", "true");
      notice(
        $(`${id}-error`),
        whole
          ? `Tiene que ser un año de ${min} a ${max}.`
          : `Tiene que ser un número de ${min} a ${max}.`,
      );
      wrong ??= input;
    }
    profile[key] = value;
  }
  wrong?.focus();
  return wrong ? null : profile;
}

async function store(
  profile: Profile,
  done: string,
  accepting: boolean,
): Promise<void> {
  try {
    if (accepting) {
      await acceptTerms(termsVersion);
      $("profile-terms").hidden = true;
    }
    await saveProfile(profile);
    // What the server kept: it rounds.
    fill(await getProfile());
  } catch (error) {
    // The terms changed since this page loaded.
    if (error instanceof ApiError && error.code === "terms")
      await loadSession().then(
        (s) => askTerms(s.terms_version),
        () => {},
      );
    return fail(error, "profile-error");
  }
  $("saved").textContent = done;
  try {
    notice($("ranks-error"), "");
    paintRanks(await getRanks());
  } catch (error) {
    fail(error, "ranks-error");
  }
}

/** Saving and deleting never run at once. */
async function change(
  used: HTMLButtonElement,
  task: () => Promise<void>,
): Promise<void> {
  const both = [$<HTMLButtonElement>("save"), $<HTMLButtonElement>("forget")];
  for (const node of both) node.disabled = true;
  try {
    await task();
  } finally {
    for (const node of both) node.disabled = false;
    // A disabled button drops the focus: give it back.
    if (document.activeElement === document.body) used.focus();
  }
}

form.onsubmit = (event) => {
  event.preventDefault();
  clearMessages();
  const profile = typed();
  if (!profile) return;
  const accepting = !$("profile-terms").hidden;
  if (accepting && !accept.checked) {
    accept.setAttribute("aria-invalid", "true");
    notice($("accept-error"), "Falta aceptar los términos.");
    return accept.focus();
  }
  void change($<HTMLButtonElement>("save"), () =>
    store(profile, "Guardado.", accepting),
  );
};
form.oninput = () => ($("saved").textContent = "");
$("forget").onclick = () => {
  clearMessages();
  void change($<HTMLButtonElement>("forget"), () =>
    store(
      { weight_kg: null, height_cm: null, birth_year: null, sex: null },
      "Datos borrados.",
      false,
    ),
  );
};

// ---- account ----

const leave = (node: HTMLButtonElement, task: () => Promise<void>) =>
  busy(node, async () => {
    try {
      await task();
    } catch (error) {
      return fail(error);
    }
    forgetSession();
    signIns.postMessage("out");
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

// ---- start ----

async function start(): Promise<void> {
  const { user, terms_accepted, terms_version } = await session;
  if (!user) return signedOut();
  if (!terms_accepted) askTerms(terms_version);
  const [ranks, profile] = await Promise.all([getRanks(), getProfile()]);
  $("who").textContent = user.email;
  paintRanks(ranks);
  fill(profile);
  $("profile").hidden = false;
}

start().catch((error) =>
  signedOut(ended(error) ? undefined : messageOf(error)),
);
