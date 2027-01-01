import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import {
  RANK_IDS,
  barSteps,
  farLabel,
  formatDecimal,
  missingLabel,
  parseMeasure,
  rankLabel,
  rose,
  seasonEnd,
} from "./ranks.ts";
import type { Placement } from "./types.ts";

const at = (
  position: number,
  division: number | null,
  next: Placement["next"] = null,
): Placement => ({
  id: "gold",
  name: "Oro",
  position,
  division,
  strength_kg: 100,
  reference_kg: 110,
  progress: 0.5,
  next,
  next_rank: null,
});

test("reads a comma or a point, and empty is null, not zero", () => {
  assert.equal(parseMeasure("78,5"), 78.5);
  assert.equal(parseMeasure(" 78.5 "), 78.5);
  assert.equal(parseMeasure(""), null);
  assert.equal(parseMeasure("  "), null);
  for (const bad of ["abc", "1.000,5", "-5", "1e3", "5,", ",5", "Infinity"])
    assert.ok(Number.isNaN(parseMeasure(bad)), bad);
});

test("writes kilos with a decimal comma and no trailing zero", () => {
  assert.equal(formatDecimal(21), "21");
  assert.equal(formatDecimal(6.5), "6,5");
  assert.equal(formatDecimal(78.5), "78,5");
});

test("names the rank with its division", () => {
  assert.equal(rankLabel({ name: "Oro", division: 2 }), "Oro II");
  assert.equal(rankLabel({ name: "Oro", division: 4 }), "Oro IV");
  assert.equal(rankLabel({ name: "Ceraunia", division: null }), "Ceraunia");
});

test("says what is missing, agreeing with the number", () => {
  const next = (name: string, division: number | null, missing_kg: number) =>
    at(4, 1, { name, division, missing_kg });
  assert.equal(missingLabel(next("Ícor", null, 21)), "Faltan 21 kg para Ícor");
  assert.equal(missingLabel(next("Oro", 4, 6.5)), "Faltan 6,5 kg para Oro IV");
  assert.equal(missingLabel(next("Oro", 4, 1)), "Falta 1 kg para Oro IV");
  assert.equal(missingLabel(next("Oro", 4, 0.5)), "Faltan 0,5 kg para Oro IV");
  assert.equal(missingLabel(at(9, null)), "");
  assert.equal(
    missingLabel(at(4, 1, { name: "Ámbar", division: 4, missing_kg: null })),
    "",
  );
});

test("names how far the rank above is, unless it is already the next step", () => {
  const far = (next: string, missing_kg: number | null): Placement => ({
    ...at(3, 2, { name: next, division: 1, missing_kg: 1.5 }),
    next_rank: { name: "Oro", missing_kg },
  });
  assert.equal(farLabel(far("Plata", 6)), "Oro a 6 kg");
  assert.equal(farLabel(far("Plata", 6.5)), "Oro a 6,5 kg");
  assert.equal(farLabel(far("Oro", 6)), "");
  assert.equal(farLabel(far("Plata", null)), "");
  assert.equal(farLabel(at(9, null)), "");
});

test("fills one step per division, and one when there are none", () => {
  const steps = (division: number | null, progress: number) =>
    barSteps({ ...at(3, division), progress });
  assert.deepEqual(steps(2, 0.6875), [1, 1, 0.75, 0]);
  assert.deepEqual(steps(4, 0), [0, 0, 0, 0]);
  assert.deepEqual(steps(3, 0.25), [1, 0, 0, 0]);
  // A hair under the next rank: the last step is not full yet.
  assert.ok(steps(1, 1 - 5e-8)[3] < 1);
  assert.deepEqual(steps(null, 0.5), [0.5]);
  assert.deepEqual(steps(null, 1), [1]);
});

test("rose only when the rank or the division went up", () => {
  assert.equal(rose(null, at(4, 2)), true);
  assert.equal(rose(at(4, 2), at(4, 1)), true);
  assert.equal(rose(at(4, 1), at(5, 4)), true);
  assert.equal(rose(at(7, null), at(8, null)), true);
  assert.equal(rose(at(4, 2), at(4, 2)), false);
  assert.equal(rose(at(8, null), at(8, null)), false);
  assert.equal(rose(at(4, 1), at(4, 2)), false);
  assert.equal(rose(at(5, 4), at(4, 1)), false);
  assert.equal(rose(at(4, 1), null), false);
  assert.equal(rose(null, null), false);
});

test("the season's last day does not move with the time zone", () => {
  assert.equal(seasonEnd("2027-04-30"), "30 de abril");
});

test("one emblem per rank of the scale, in its order", () => {
  const url = new URL("../../../rules/strength.yaml", import.meta.url);
  const ids = readFileSync(url, "utf8").matchAll(/\{id: (\w+), name:/g);
  assert.deepEqual(
    RANK_IDS,
    [...ids].map((match) => match[1]),
  );
});
