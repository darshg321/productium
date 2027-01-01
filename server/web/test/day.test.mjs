import assert from "node:assert/strict";
import { test } from "node:test";
import { budgetOf, clock, isToday, minutesLabel, totalOf } from "../src/day.js";

test("durations read as they do in the app", () => {
  assert.deepEqual([0, 25, 120, 145].map(minutesLabel), ["0 min", "25 min", "2 hr", "2 hr 25 min"]);
});

test("the budget shows what's left and never goes past full", () => {
  assert.deepEqual(budgetOf({ share: 90, done: 45 }), { progress: 0.5, title: "45 min left" });
  assert.deepEqual(budgetOf({ share: 60, done: 80 }), { progress: 1, title: "0 min left" });
  assert.deepEqual(budgetOf({ share: 0, done: 0 }), { progress: 0, title: "Nothing required today" });
});

test("yesterday's numbers aren't today's", () => {
  const now = new Date(2026, 10, 16, 0, 30);
  assert.equal(isToday({ at: now / 1000 - 60 }, now), true);
  assert.equal(isToday({ at: now / 1000 - 3600 }, now), false);
});

test("tracked time adds up", () => assert.equal(totalOf([{ minutes: 90 }, { minutes: 30 }]), 120));

test("times read as they do in the app", () => assert.equal(clock(new Date(2026, 10, 16, 9, 5) / 1000), "9:05"));
