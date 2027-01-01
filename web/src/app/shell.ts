import { getSession } from "../lib/api";
import { quotaSentence } from "../lib/format";
import type { Quota, Session } from "../lib/types";
import { $ } from "./dom";

/** Other tabs hear about a sign-in here, so an open report can be saved. */
export const signIns = new BroadcastChannel("zagreus-session");

export function showQuota(quota: Quota | null): void {
  $("quota").textContent = quota ? quotaSentence(quota) : "";
}

export function showSession(session: Session | null): void {
  $("nav-account").hidden = !session?.user;
  const signingIn = location.pathname.startsWith("/entrar");
  for (const link of document.querySelectorAll<HTMLElement>("[data-login]")) {
    link.hidden = Boolean(session?.user) || signingIn;
  }
  showQuota(session?.quota ?? null);
}

/** What this tab last knew, to paint a page at once while the API answers.
 *  Without the address: only whether there is an account. */
const CACHE = "zagreus-session";

export function cachedSession(): Session | null {
  try {
    return JSON.parse(sessionStorage.getItem(CACHE) ?? "null");
  } catch {
    return null;
  }
}

export function forgetSession(): void {
  sessionStorage.removeItem(CACHE);
}

export async function loadSession(): Promise<Session> {
  const session = await getSession();
  const user = session.user && { email: "" };
  sessionStorage.setItem(CACHE, JSON.stringify({ ...session, user }));
  showSession(session);
  return session;
}

// Every page paints its header. Pages that need the session handle the failure.
const cached = cachedSession();
if (cached) showSession(cached);
export const session = loadSession();
session.catch(() => showSession(null));
