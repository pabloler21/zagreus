import assert from "node:assert/strict";
import { test } from "node:test";
import {
  formatDate,
  formatRep,
  formatReps,
  formatScore,
  formatSeconds,
  quotaSentence,
} from "./format.ts";

const zone = "America/Argentina/Buenos_Aires";

test("numbers", () => {
  assert.equal(formatRep(7), "07");
  assert.equal(formatRep(12), "12");
  assert.equal(formatReps([1, 3]), "01 · 03");
  assert.equal(formatScore(10), "10.0");
  assert.equal(formatScore(7.84), "7.8");
  assert.equal(formatScore(null), "–");
  assert.equal(formatSeconds(1240), "1,2 s");
});

test("date in Spanish", () => {
  assert.match(
    formatDate("2027-01-02T03:00:00Z", zone),
    /^2 de enero(,| a las) 00:00$/,
  );
});

test("quota sentence", () => {
  const quota = {
    remaining: 2,
    limit: 3,
    resets_at: null,
    kind: "anonymous" as const,
  };
  assert.equal(quotaSentence(quota), "Te quedan 2 de 3 análisis de prueba.");
  assert.equal(
    quotaSentence({ ...quota, remaining: 1, kind: "account" }),
    "Te queda 1 de 3 análisis hoy.",
  );
  assert.equal(
    quotaSentence({ ...quota, remaining: 0 }),
    "Usaste los 3 análisis de prueba. Creá una cuenta para seguir.",
  );
  const resets_at = "2027-01-02T03:00:00Z";
  assert.match(
    quotaSentence({ ...quota, remaining: 0, resets_at }),
    /^Tu conexión llegó al límite de hoy\./,
  );
  assert.match(
    quotaSentence({ remaining: 0, limit: 3, resets_at, kind: "account" }, zone),
    /^Usaste los 3 análisis de hoy\. Se renuevan el 2 de enero(,| a las) 00:00\.$/,
  );
});
