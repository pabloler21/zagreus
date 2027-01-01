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

export async function loadSession(): Promise<Session> {
  const session = await getSession();
  showSession(session);
  return session;
}

// Every page paints its header. Pages that need the session handle the failure.
export const session = loadSession();
session.catch(() => showSession(null));
