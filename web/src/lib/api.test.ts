import assert from "node:assert/strict";
import { test } from "node:test";
import { acceptTerms, ApiError, deleteAccount, getSession } from "./api.ts";

function fake(reply: () => Response) {
  const calls: [string, RequestInit][] = [];
  globalThis.fetch = async (url, init) => {
    calls.push([String(url), init!]);
    return reply();
  };
  return calls;
}

test("sends JSON with credentials, and no content type without a body", async () => {
  const calls = fake(() => new Response(null, { status: 204 }));
  await acceptTerms("1");
  await deleteAccount();
  const [[url, post], [, remove]] = calls as [
    [string, RequestInit],
    [string, RequestInit],
  ];
  assert.equal(url, "/api/terms");
  assert.equal(post.credentials, "include");
  assert.equal(post.body, '{"version":"1"}');
  assert.deepEqual(post.headers, { "Content-Type": "application/json" });
  assert.equal(remove.headers, undefined);
});

test("server error keeps status, code and message", async () => {
  fake(() =>
    Response.json(
      { error: { code: "quota", message: "Sin cupo." } },
      { status: 403 },
    ),
  );
  await assert.rejects(getSession(), {
    status: 403,
    code: "quota",
    message: "Sin cupo.",
  });
});

test("error without our body, and no network", async () => {
  fake(() => new Response("<html>", { status: 502 }));
  await assert.rejects(getSession(), { status: 502, code: "server" });
  fake(() => {
    throw new TypeError("fetch failed");
  });
  await assert.rejects(
    getSession(),
    (e) => e instanceof ApiError && e.code === "network",
  );
});

test("abort stays an AbortError", async () => {
  const controller = new AbortController();
  controller.abort();
  fake(() => {
    throw new DOMException("aborted", "AbortError");
  });
  await assert.rejects(getSession(controller.signal), { name: "AbortError" });
});
