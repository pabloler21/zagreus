import { ApiError, verifyEmail } from "../lib/api";
import { $, busy, messageOf } from "./dom";
import { loadSession, signIns } from "./shell";

// The token travels after the #, so it never reaches a server log.
const token = new URLSearchParams(location.hash.slice(1)).get("token");
history.replaceState(null, "", location.pathname);

const enter = $<HTMLButtonElement>("enter");

function fail(text: string): void {
  $("title").textContent = "El enlace no sirve";
  $("text").textContent = text;
  enter.hidden = true;
  const next = $<HTMLAnchorElement>("next");
  next.href = "/entrar";
  next.textContent = "Pedir otro enlace";
  next.hidden = false;
}

if (!token)
  fail(
    "Falta una parte de la dirección. Abrilo de nuevo desde el correo o pedí otro.",
  );

enter.onclick = () =>
  void busy(enter, async () => {
    try {
      await verifyEmail(token!);
    } catch (error) {
      // Only a used or expired link is final. Anything else can be tried again.
      if (error instanceof ApiError && error.code === "token") {
        return fail(error.message);
      }
      $("text").textContent = messageOf(error);
      return;
    }
    signIns.postMessage("in");
    const user = await loadSession().then(
      (session) => session.user,
      () => null,
    );
    $("title").textContent = "Ya entraste";
    $("text").textContent =
      `${user ? `Es la cuenta de ${user.email}. ` : ""}Las series que analices quedan en su historial.`;
    enter.hidden = true;
    $("next").hidden = false;
    $("next").focus();
  });
