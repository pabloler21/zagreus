import { extractPoints } from "../lib/analyze";
import {
  ApiError,
  acceptTerms,
  createAnalysis,
  getExercises,
} from "../lib/api";
import {
  closeCamera,
  listCameras,
  openCamera,
  startRecording,
  watchCamera,
  type Recording,
} from "../lib/camera";
import { VideoError } from "../lib/frames";
import type { Analysis, Exercise, Points, Session } from "../lib/types";
import { $, busy, button, el, icon, messageOf, notice } from "./dom";
import { Player } from "./player";
import { preview } from "./preview";
import { rankBlock } from "./rank";
import { repStrip, reportView } from "./report";
import {
  cachedSession,
  loadSession,
  session as firstSession,
  showSession,
  signIns,
} from "./shell";

type View =
  "setup" | "live" | "countdown" | "recording" | "file" | "working" | "done";

const video = $<HTMLVideoElement>("video");
const other = $("panel-other");
const player = new Player(video);

let session: Session;
let sessionEnded = false;
let exercises: Exercise[] = [];
let chosen: string | null = null;
let view: View = "setup";

let camera: { stream: MediaStream; unwatch: () => void } | null = null;
let recording: Recording | null = null;
/** Bumped by whatever makes a pending camera or recording result stale. */
let cameraTurn = 0;
let take = 0;
let ticking: ReturnType<typeof setInterval> | undefined;

/** The set on screen: its video, and its points once they are measured. */
let set: {
  blob: Blob;
  url: string;
  /** From the camera: it exists nowhere else. */
  filmed: boolean;
  points?: Points;
  /** What was last asked about these points, once the user answered a question. */
  exercise?: string | null;
  analysis?: Analysis;
} | null = null;

// ---- what is visible ----

function show(next: View): void {
  view = next;
  const is = (...views: View[]) => views.includes(next);
  $("empty").hidden = !is("setup");
  video.hidden = is("setup");
  video.classList.toggle("is-mirrored", is("live", "countdown", "recording"));
  $("live-controls").hidden = !is("live");
  $("countdown").hidden = !is("countdown");
  $("clock").hidden = !is("recording");
  $("recording-controls").hidden = !is("countdown", "recording");
  $<HTMLButtonElement>("finish").disabled = is("countdown");
  $("file-controls").hidden = !is("file");
  $("film-again").hidden = !set?.filmed;
  $<HTMLButtonElement>("analyze").disabled = false;
  other.hidden = !is("working", "done");
  $("list").hidden = true;
  paintChosen();
  if (is("setup", "file", "working")) player.close();
}

/** Back to the first screen, without what was on it. */
function restart(): void {
  dropSet();
  show("setup");
  $("use-camera").focus({ preventScroll: true });
}

/** Replaces the rail's content. Focus follows when the user has to read it. */
function rail(...nodes: Node[]): void {
  other.replaceChildren(...nodes);
}

function railAndFocus(...nodes: (Node | false)[]): void {
  rail(...nodes.filter((n) => n !== false));
  other.hidden = false;
  paintChosen();
  other.focus({ preventScroll: true });
}

const chosenExercise = () => exercises.find((e) => e.id === chosen);

// ---- exercises ----

const ALL = "Todos";
let filter = ALL;

// While filming or measuring, the exercise stays as it was chosen.
const choosing = () => other.hidden && ["setup", "live", "file"].includes(view);

/** What was chosen and where the camera goes, below the video. */
function paintChosen(): void {
  const e = chosenExercise();
  const open = choosing();
  $("chosen").hidden = !other.hidden;
  $("chosen").classList.toggle("is-open", open);
  $("chosen-name").textContent =
    e?.name ?? (open ? "Elegí el ejercicio" : "Ejercicio sin elegir");
  $("guide").replaceChildren(
    ...(e
      ? [el("strong", {}, `${e.view}. `), e.guide]
      : view === "setup" || view === "file"
        ? ["O lo reconocemos en el video."]
        : [
            "Dejá la cámara fija y que se vea el cuerpo entero, de la cabeza a los pies.",
          ]),
  );
  $("open-list").hidden = !open || !$("list").hidden;
  $("open-list-text").textContent = e
    ? "Cambiar"
    : `Ver los ${exercises.length}`;
  $("open-list").ariaLabel = e
    ? "Cambiar el ejercicio"
    : `Ver los ${exercises.length} ejercicios`;
}

function openList(): void {
  if (!choosing() || !$("list").hidden) return;
  filter = ALL;
  paintExercises();
  $("list").hidden = false;
  paintChosen();
  const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
  $("list").scrollIntoView({ behavior: still ? "auto" : "smooth" });
  $("list").focus({ preventScroll: true });
}

function closeList(): void {
  $("list").hidden = true;
  paintChosen();
  scrollTo(0, 0);
  $("open-list").focus({ preventScroll: true });
}

function setExercise(id: string): void {
  chosen = id || null;
  paintChosen();
}

function pick(id: string): void {
  setExercise(id);
  closeList();
}

function paintExercises(): void {
  const groups = [ALL, ...new Set(exercises.map((e) => e.group))];
  const inGroup = (group: string) =>
    exercises.filter((e) => group === ALL || e.group === group);
  $("filters").replaceChildren(
    ...groups.map((group) => {
      const chip = el(
        "button",
        {
          type: "button",
          className: "filter",
          onclick: () => {
            filter = group;
            for (const other of $("filters").children)
              other.ariaPressed = String(other === chip);
            paintOptions();
          },
        },
        group,
        el("span", {}, String(inGroup(group).length)),
      );
      chip.ariaPressed = String(group === filter);
      return chip;
    }),
  );

  const option = (id: string, name: string, view: string) =>
    el(
      "label",
      {
        // A click chooses and closes. The arrow keys only move the choice.
        onclick: (event) => {
          if (event.target instanceof HTMLInputElement) return;
          event.preventDefault();
          pick(id);
        },
      },
      el("input", {
        type: "radio",
        name: "exercise",
        value: id,
        checked: (chosen ?? "") === id,
        onchange: () => setExercise(id),
        onkeydown: (event) => {
          if (event.key !== "Enter") return;
          event.preventDefault(); // or it presses the button that gets the focus
          pick(id);
        },
      }),
      el("span", {}, name, view && el("small", {}, view)),
    );
  const card = (e: Exercise) => {
    const play = el(
      "button",
      {
        type: "button",
        className: "see",
        ariaLabel: `Ver el movimiento: ${e.name}`,
        onclick: () => void preview(e, () => pick(e.id)),
      },
      icon("play"),
    );
    return el("div", {}, option(e.id, e.name, e.view), play);
  };
  const paintOptions = () =>
    $("exercises").replaceChildren(
      ...(filter === ALL
        ? [el("div", {}, option("", "Reconocerlo en el video", ""))]
        : []),
      ...inGroup(filter).map(card),
    );
  paintOptions();
}

// ---- quota ----

/** True when there is a use left. Otherwise explains it, before filming anything.
 *  Asks again each time: another tab may have used it, or a new day started. */
async function hasQuota(): Promise<boolean> {
  session = await loadSession();
  if (session.quota.remaining > 0) return true;
  show("setup");
  showNoQuota();
  return false;
}

function showNoQuota(): void {
  const { limit, kind, resets_at } = session.quota;
  if (kind === "account") {
    railAndFocus(
      el("h2", { className: "heading" }, `Usaste tus ${limit} análisis de hoy`),
      el(
        "p",
        { className: "muted" },
        "A la medianoche de Argentina volvés a tener el cupo completo.",
      ),
      el(
        "a",
        { className: "ic-btn ic-btn--secondary", href: "/cuenta" },
        "Ver el historial",
      ),
    );
  } else {
    railAndFocus(
      el(
        "h2",
        { className: "heading" },
        // With a reset time it is the network's limit, not this person's.
        resets_at
          ? "Tu conexión llegó al límite de hoy"
          : `Usaste tus ${limit} análisis sin cuenta`,
      ),
      el(
        "p",
        { className: "muted" },
        "Con una cuenta gratuita tenés 3 por día y se guarda el resumen de cada serie.",
      ),
      el(
        "a",
        { className: "ic-btn ic-btn--primary", href: "/entrar" },
        "Crear cuenta",
      ),
    );
  }
}

// ---- camera ----

async function startCamera(deviceId?: string): Promise<void> {
  const previous = camera?.stream.getVideoTracks()[0]?.getSettings().deviceId;
  stopCamera();
  const turn = cameraTurn;
  const record = $<HTMLButtonElement>("record");
  record.disabled = true;
  try {
    if (!(await hasQuota()) || turn !== cameraTurn) return;
    const stream = await openCamera(deviceId);
    if (turn !== cameraTurn) return closeCamera(stream);
    camera = {
      stream,
      unwatch: watchCamera(stream, (error) => {
        cancelRecording();
        stopCamera();
        showProblem(error);
      }),
    };
    dropSet();
    video.controls = false;
    video.srcObject = stream;
    await video.play();
    const cameras = await listCameras();
    if (turn !== cameraTurn) return;
    const active = stream.getVideoTracks()[0]?.getSettings().deviceId;
    $("cameras").replaceChildren(
      ...cameras.map((c) =>
        el("option", { value: c.id, selected: c.id === active }, c.label),
      ),
    );
    $("camera-choice").hidden = cameras.length < 2;
    show("live");
    record.disabled = false;
    record.focus();
  } catch (error) {
    if (turn !== cameraTurn) return;
    // The one just chosen does not open: keep the one that was working.
    if (previous && previous !== deviceId) return startCamera(previous);
    stopCamera();
    showProblem(error);
  }
}

function stopCamera(): void {
  cameraTurn++;
  camera?.unwatch();
  if (camera) closeCamera(camera.stream);
  camera = null;
  video.srcObject = null;
}

function cancelRecording(): void {
  take++;
  clearInterval(ticking);
  recording?.cancel();
  recording = null;
}

// Time to walk from the keyboard to the exercise. It also lets the camera settle:
// a cold one leaves a gap in the recording.
function countDown(): void {
  if (!camera) return;
  let left = 10;
  const paint = () => ($("countdown").textContent = String(left));
  paint();
  show("countdown");
  $("discard").focus();
  ticking = setInterval(() => {
    if (--left > 0) return paint();
    clearInterval(ticking);
    record();
  }, 1000);
}

function record(): void {
  if (!camera) return;
  const current = ++take;
  try {
    recording = startRecording(camera.stream, {
      onAutoStop: (blob) => recorded(blob, current),
    });
  } catch (error) {
    stopCamera();
    return showProblem(error);
  }
  const start = performance.now();
  const paint = () => {
    const s = Math.min(60, Math.floor((performance.now() - start) / 1000));
    $("clock").textContent = `0:${String(s).padStart(2, "0")} / 1:00`.replace(
      "0:60",
      "1:00",
    );
  };
  paint();
  ticking = setInterval(paint, 250);
  show("recording");
  $("finish").focus();
}

function finish(): void {
  const current = take;
  recording?.stop().then(
    (blob) => recorded(blob, current),
    (error) => {
      if (current !== take) return;
      cancelRecording();
      stopCamera();
      showProblem(error);
    },
  );
}

/** Once per take: a second click, the 60 s limit or a discard must not repeat it. */
function recorded(blob: Blob, current: number): void {
  if (current !== take) return;
  take++;
  clearInterval(ticking);
  recording = null;
  stopCamera();
  openSet(blob, true);
  void measure();
}

// ---- file ----

function openSet(blob: Blob, filmed = false): void {
  dropSet();
  set = { blob, filmed, url: URL.createObjectURL(blob) };
  video.srcObject = null;
  video.src = set.url;
}

function dropSet(): void {
  player.close();
  if (!set) return;
  video.removeAttribute("src");
  video.load();
  URL.revokeObjectURL(set.url);
  set = null;
  keepReportOpen(false);
}

async function chooseFile(): Promise<void> {
  // Without waiting when it can: the browser only opens the picker on a click.
  if (session.quota.remaining > 0) return $("file").click();
  try {
    if (await hasQuota()) show("setup");
  } catch (error) {
    showProblem(error);
  }
}

async function openFile(file: File | undefined): Promise<void> {
  if (!file) return;
  stopCamera();
  const turn = cameraTurn;
  // Until the new one is in place, this would analyse the old one. show() enables it.
  $<HTMLButtonElement>("analyze").disabled = true;
  try {
    if (!(await hasQuota()) || turn !== cameraTurn) return;
  } catch (error) {
    return showProblem(error);
  }
  openSet(file);
  video.controls = true;
  show("file");
  $("analyze").focus();
}

/** Signing in from the header must not close a report that is not saved. */
function keepReportOpen(keep: boolean): void {
  for (const link of document.querySelectorAll<HTMLAnchorElement>(
    "[data-login]",
  )) {
    link.target = keep ? "_blank" : "";
  }
}

// ---- analysis ----

async function measure(): Promise<void> {
  if (!set) return;
  const current = set;
  const abort = new AbortController();
  video.controls = false;
  video.pause();
  show("working");
  const meter = el("span");
  const left = el(
    "p",
    { className: "muted", role: "status" },
    "Preparando el análisis",
  );
  railAndFocus(
    el("h2", { className: "heading" }, "Analizando la serie"),
    el("div", { className: "meter" }, meter),
    left,
    button("Cancelar", "ghost", () => {
      abort.abort();
      show("file");
      video.controls = true;
      $("analyze").focus();
    }),
  );
  try {
    current.points ??= await extractPoints(current.blob, {
      signal: abort.signal,
      onProgress: ({ fraction, secondsLeft }) => {
        meter.style.setProperty("--p", String(fraction));
        left.textContent =
          secondsLeft === null
            ? "Siguiendo el movimiento"
            : `Quedan unos ${Math.max(1, secondsLeft)} s`;
      },
    });
    meter.style.setProperty("--p", "1");
    left.textContent = "Calculando el informe";
    await ask(
      current.points,
      current.exercise === undefined ? chosen : current.exercise,
      abort.signal,
    );
  } catch (error) {
    if (abort.signal.aborted) return;
    showFailure(error);
  }
}

async function ask(
  points: Points,
  exercise: string | null,
  signal?: AbortSignal,
): Promise<void> {
  const analysis = await createAnalysis(points, exercise, signal);
  if (!set || set.points !== points) return;
  set.analysis = analysis;
  // The session ended meanwhile and this counted as a visitor's.
  sessionEnded = session.user !== null && analysis.quota.kind === "anonymous";
  if (sessionEnded) session = { ...session, user: null };
  session = { ...session, quota: analysis.quota };
  showSession(session);
  show("done");
  if (analysis.report) return showReport();
  player.open(points, null, null);
  if (analysis.candidates.length) showCandidates(analysis);
  else showUnrecognised(analysis);
}

/** Retries or answers a question with the points already measured. */
async function askAgain(exercise: string | null): Promise<void> {
  if (!set?.points) return;
  const current = set;
  current.exercise = exercise;
  const buttons = other.querySelectorAll("button");
  buttons.forEach((b) => (b.disabled = true));
  try {
    await ask(set.points, exercise);
  } catch (error) {
    if (set === current) showFailure(error);
  }
}

const another = (kind: "primary" | "secondary" = "secondary") =>
  button("Analizar otra serie", kind, restart);

function showCandidates(analysis: Analysis): void {
  railAndFocus(
    el(
      "h2",
      { className: "heading" },
      analysis.status === "mismatch"
        ? "Parece otro ejercicio"
        : "¿Qué ejercicio hiciste?",
    ),
    el("p", { className: "muted" }, analysis.message),
    ...analysis.candidates.map((c) =>
      button(c.name, "secondary", () => void askAgain(c.id)),
    ),
    button("Ninguno de estos", "ghost", restart),
  );
}

function showUnrecognised(analysis: Analysis): void {
  railAndFocus(
    el("h2", { className: "heading" }, "No pudimos medir esta serie"),
    el("p", {}, analysis.message),
    el("p", { className: "muted" }, "Este intento no descuenta de tu cupo."),
    another("primary"),
  );
}

function showReport(): void {
  const report = set?.analysis?.report;
  if (!set?.points || !report) return;
  const strip = repStrip(report, (n) => player.showRep(n));
  player.open(set.points, report, strip);
  keepReportOpen(!session.user);
  const save = el("div", { className: "panel" });
  const note = el("p", { className: "notice", hidden: true });
  if (session.user && !report.id) {
    const keep = button(
      "Guardar en mi historial",
      "secondary",
      () =>
        void busy(keep, async () => {
          try {
            await ask(set!.points!, report.exercise);
          } catch (error) {
            if (error instanceof ApiError && error.code === "terms")
              return showFailure(error);
            notice(note, messageOf(error));
          }
        }),
    );
    save.append(keep, note);
  } else if (session.user) {
    save.append(
      el(
        "p",
        { className: "small muted" },
        "Guardado en tu historial, sin el video.",
      ),
    );
  } else {
    // A new tab, so this report stays open and can be saved afterwards.
    save.append(
      el(
        "p",
        { className: "small muted" },
        sessionEnded
          ? "Tu sesión terminó y este informe no se guardó."
          : "Este informe se pierde al cerrar la página.",
      ),
      el(
        "a",
        {
          className: "ic-btn ic-btn--secondary",
          href: "/entrar",
          target: "_blank",
        },
        sessionEnded ? "Entrar y guardarlo" : "Crear cuenta y guardarlo",
      ),
    );
  }
  const rank =
    session.user &&
    rankBlock(
      report,
      () => set?.analysis?.report === report,
      // Only the header and what is known: repainting would drop the message.
      () =>
        void loadSession().then(
          (s) => (session = s),
          () => {},
        ),
    );
  railAndFocus(
    ...reportView(report, strip, rank),
    save,
    button("Grabar otra serie", "primary", restart),
    el(
      "p",
      { className: "small muted" },
      "Esto es feedback de técnica, no consejo médico.",
    ),
  );
}

// ---- failures ----

function showProblem(error: unknown): void {
  const text = el("p", { className: "notice" });
  text.append(icon("alert"), el("span", {}, messageOf(error)));
  show("setup");
  railAndFocus(
    el("h2", { className: "heading" }, "No pudimos usar el video"),
    text,
    button("Volver a empezar", "secondary", restart),
  );
}

/** The set is kept: whatever failed can be tried again without filming. */
function showFailure(error: unknown): void {
  if (error instanceof ApiError && error.code === "terms") return void boot();
  if (!set) return showProblem(error);
  const text = el("p", { className: "notice" });
  text.append(icon("alert"), el("span", {}, messageOf(error)));
  show("done");
  video.controls = $("player").hidden === true; // the player has its own
  if (error instanceof VideoError && error.code !== "read_failed") {
    return railAndFocus(
      el("h2", { className: "heading" }, "No pudimos usar ese video"),
      text,
      button("Elegir otro video", "primary", () => void chooseFile()),
      another(),
    );
  }
  if (error instanceof ApiError && error.code === "quota") {
    // Used up meanwhile, in another tab or from the same network.
    void loadSession().then(
      (s) => (session = s),
      () => {},
    );
    keepReportOpen(true);
    return railAndFocus(
      el("h2", { className: "heading" }, "No quedan análisis"),
      text,
      !session.user &&
        el(
          "a",
          {
            className: "ic-btn ic-btn--primary",
            href: "/entrar",
            target: "_blank",
          },
          "Crear cuenta",
        ),
      el("p", { className: "muted" }, "La serie sigue acá."),
      button("Reintentar", "secondary", () => void measure()),
    );
  }
  railAndFocus(
    el("h2", { className: "heading" }, "El análisis no terminó"),
    text,
    el(
      "p",
      { className: "muted" },
      "El video sigue acá y este intento no descuenta de tu cupo.",
    ),
    button("Reintentar", "primary", () => void measure()),
    another(),
  );
}

// ---- start ----

$("chosen").onclick = openList;
$("close-list").onclick = closeList;
$("use-camera").onclick = () =>
  void busy($<HTMLButtonElement>("use-camera"), () => startCamera());
$("cameras").onchange = (e) =>
  void startCamera((e.target as HTMLSelectElement).value);
$("close-camera").onclick = () => {
  stopCamera();
  restart();
};
$("film-again").onclick = () =>
  void busy($<HTMLButtonElement>("film-again"), () => startCamera());
$("record").onclick = countDown;
$("finish").onclick = finish;
$("discard").onclick = () => {
  cancelRecording();
  show("live");
  $("record").focus();
};
$("use-file").onclick = () => void chooseFile();
$("other-file").onclick = () => void chooseFile();
$("file").onchange = () => {
  const input = $<HTMLInputElement>("file");
  void openFile(input.files?.[0]);
  input.value = "";
};
$("analyze").onclick = () => void measure();

const frame = $("frame");
const droppable = () => view === "setup" || view === "file";
frame.ondragover = (event) => {
  if (!droppable()) return;
  event.preventDefault();
  frame.classList.add("is-over");
};
frame.ondragleave = () => frame.classList.remove("is-over");
frame.ondrop = (event) => {
  event.preventDefault();
  frame.classList.remove("is-over");
  if (droppable()) void openFile(event.dataTransfer?.files[0]);
};

signIns.onmessage = async () => {
  const before = session?.user?.email;
  session = await loadSession();
  if (session.user?.email === before) return;
  sessionEnded = false;
  if (view === "done" && set?.analysis?.report) showReport();
  else if (view === "setup") show("setup");
};

/** Whether leaving now loses work that exists only on this page. */
function unsaved(): boolean {
  if (view === "recording" || view === "working") return true;
  if (!set) return false;
  const { filmed, analysis } = set;
  if (analysis?.report) return analysis.report.id === null;
  return filmed && (!analysis || analysis.candidates.length > 0);
}

addEventListener("beforeunload", (event) => {
  if (unsaved()) event.preventDefault();
});

// Already on this page: start again in place, without the blink of a reload.
// With something to lose it stays a normal link, so the browser asks first.
document.querySelector<HTMLAnchorElement>(".bar__brand")!.onclick = (event) => {
  if (event.ctrlKey || event.metaKey || event.shiftKey) return;
  if ($("work").hidden || unsaved()) return;
  event.preventDefault();
  cancelRecording();
  stopCamera();
  restart();
  scrollTo(0, 0);
};

$("terms-form").onsubmit = (event) => {
  event.preventDefault();
  const submit = $("terms-form").querySelector("button")!;
  void busy(submit, async () => {
    try {
      await acceptTerms(session.terms_version);
      session.terms_accepted = true;
      enter();
    } catch (error) {
      notice($("terms-error"), messageOf(error));
    }
  });
};

function enter(): void {
  $("offline").hidden = true;
  $("terms").hidden = session.terms_accepted;
  $("work").hidden = !session.terms_accepted;
  if (!session.terms_accepted) return;
  if (!set) return show("setup");
  // The terms changed during an analysis: its video and points are still here.
  video.controls = true;
  show("file");
}

const CATALOG = "zagreus-exercises";

/** Paints with what this tab already knew. True when it was enough. */
function bootFromCache(): boolean {
  const known = cachedSession();
  const catalog = sessionStorage.getItem(CATALOG);
  if (!known?.terms_accepted || !catalog) return false;
  session = known;
  exercises = JSON.parse(catalog);
  enter();
  return true;
}

async function boot(first?: Promise<Session>): Promise<void> {
  const painted = first !== undefined && bootFromCache();
  try {
    [session, exercises] = await Promise.all([
      first ?? loadSession(),
      getExercises(),
    ]);
    sessionStorage.setItem(CATALOG, JSON.stringify(exercises));
  } catch (error) {
    // Whatever was started meanwhile explains its own failures.
    if (painted && view !== "setup") return;
    $("work").hidden = $("terms").hidden = true;
    $("offline-text").textContent = messageOf(error);
    $("offline").hidden = false;
    return;
  }
  if (session.user) signIns.postMessage("in"); // Google lands here after signing in
  if (painted && session.terms_accepted) return;
  enter();
}

$("retry").onclick = () =>
  void busy($<HTMLButtonElement>("retry"), () => boot());
void boot(firstSession);
