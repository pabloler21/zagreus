type Child = Node | string | null | undefined | false;

/** The element with this id. A missing one is a bug in the page, not a state. */
export function $<T extends HTMLElement = HTMLElement>(id: string): T {
  const found = document.getElementById(id);
  if (!found) throw new Error(`missing element #${id}`);
  return found as T;
}

export function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  props: Partial<Omit<HTMLElementTagNameMap[K], "style">> = {},
  ...children: Child[]
): HTMLElementTagNameMap[K] {
  const node = Object.assign(document.createElement(tag), props);
  node.append(...children.filter((c): c is Node | string => Boolean(c)));
  return node;
}

/** Copies an icon the page keeps in a <template>, so scripts never build SVG. */
export function icon(name: string): Node {
  return $<HTMLTemplateElement>(`icon-${name}`).content.cloneNode(true);
}

export const emblem = (id: string): HTMLSpanElement =>
  el("span", { className: "emblem" }, icon(`rank-${id}`));

/** A failure: warning icon and sentence. Empty text hides it. */
export function notice(node: HTMLElement, text: string): void {
  node.replaceChildren(...(text ? [icon("alert"), el("span", {}, text)] : []));
  node.hidden = !text;
}

export function button(
  text: string,
  kind: "primary" | "secondary" | "ghost",
  onclick: () => void,
): HTMLButtonElement {
  return el(
    "button",
    { type: "button", className: `ic-btn ic-btn--${kind}`, onclick },
    text,
  );
}

/** Runs one task at a time from a button, which stays disabled meanwhile. */
export async function busy(
  node: HTMLButtonElement,
  task: () => Promise<void>,
): Promise<void> {
  node.disabled = true;
  try {
    await task();
  } finally {
    node.disabled = false;
  }
}

export const messageOf = (error: unknown): string =>
  error instanceof Error ? error.message : "Algo falló. Probá de nuevo.";
