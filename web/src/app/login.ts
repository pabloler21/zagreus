import { googleLoginUrl, requestEmailLink } from "../lib/api";
import { $, busy, messageOf, notice } from "./dom";
import { session } from "./shell";

const form = $<HTMLFormElement>("email-form");
const email = $<HTMLInputElement>("email");

session
  .then(({ user, google }) => {
    if (user) return location.replace("/cuenta");
    $<HTMLAnchorElement>("google-link").href = googleLoginUrl();
    $("google").hidden = $("or").hidden = !google;
  })
  .catch((error) => notice($("email-error"), messageOf(error)));

const failures: Record<string, string> = {
  google: "No pudimos entrar con Google. Probá de nuevo o usá tu correo.",
  google_email: "Ya hay una cuenta con ese correo. Pedí un enlace para entrar.",
};
notice(
  $("email-error"),
  failures[new URLSearchParams(location.search).get("error") ?? ""] ?? "",
);

form.onsubmit = (event) => {
  event.preventDefault();
  void busy(form.querySelector("button")!, async () => {
    notice($("email-error"), "");
    try {
      await requestEmailLink(email.value.trim());
    } catch (error) {
      return notice($("email-error"), messageOf(error));
    }
    $("sent-to").textContent = email.value.trim();
    form.hidden = true;
    $("google").hidden = $("or").hidden = true;
    $("sent").hidden = false;
    $("sent").focus();
  });
};

$("again").onclick = () => location.reload();
