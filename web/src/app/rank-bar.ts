// The climb inside a rank, one step per division. Decorative: its text sits beside it.
import { barSteps } from "../lib/ranks";
import type { Placement } from "../lib/types";
import { el } from "./dom";

export function rankBar(p: Placement): HTMLElement {
  const bar = el(
    "div",
    { className: "rankbar" },
    ...barSteps(p).map((part) => {
      const fill = el("i");
      fill.style.width = `${part * 100}%`;
      return el("span", {}, fill);
    }),
  );
  bar.setAttribute("aria-hidden", "true");
  return bar;
}
