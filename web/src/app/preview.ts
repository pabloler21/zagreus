// The window that shows how an exercise moves.
import { bonesPath, poseAt, viewBox, type Movements } from "../lib/movement";
import type { Exercise } from "../lib/types";
import { $, el } from "./dom";

const REP_MS = 2600;
const dialog = $<HTMLDialogElement>("preview");
const figure = $("preview-figure");
const [drawing, rest, body] = ["svg", ".is-rest", ".is-body"].map((s) =>
  figure.querySelector<SVGElement>(s)!,
) as [SVGElement, SVGElement, SVGElement];

let loading: Promise<Movements> | undefined;
let frame = 0;
let choose = (): void => {};

const load = (): Promise<Movements> =>
  (loading ??= import("../movements.json").then((m) => m.default));

export async function preview(
  exercise: Exercise,
  onChoose: () => void,
): Promise<void> {
  choose = onChoose;
  $("preview-title").textContent = exercise.name;
  $("preview-guide").replaceChildren(
    el("strong", {}, `${exercise.view}. `),
    exercise.guide,
  );
  figure.hidden = false;
  for (const path of [rest, body]) path.removeAttribute("d");
  dialog.showModal();
  try {
    const { points, moves } = await load();
    const poses = moves[exercise.id];
    // Closed meanwhile, or opened for another one.
    if (!dialog.open || choose !== onChoose) return;
    figure.hidden = !poses;
    if (!poses) return;
    drawing.setAttribute("viewBox", viewBox(poses));
    rest.setAttribute("d", bonesPath(points, poseAt(poses, 0)));
    const draw = (moment: number): void =>
      body.setAttribute("d", bonesPath(points, poseAt(poses, moment)));
    draw(1);
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const start = performance.now();
    const step = (now: number): void => {
      const turn = (Math.max(0, now - start) / REP_MS) * 2 * Math.PI;
      draw((1 - Math.cos(turn)) / 2);
      frame = requestAnimationFrame(step);
    };
    cancelAnimationFrame(frame);
    frame = requestAnimationFrame(step);
  } catch {
    // The guide and the button work without the figure. The next one tries again.
    loading = undefined;
    if (choose === onChoose) figure.hidden = true;
  }
}

dialog.onclose = () => cancelAnimationFrame(frame);
dialog.onclick = (event) => {
  if (event.target === dialog) dialog.close(); // the backdrop
};
$("preview-close").onclick = () => dialog.close();
$("preview-choose").onclick = () => {
  dialog.close();
  choose();
};
