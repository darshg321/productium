import assert from "node:assert/strict";
import { test } from "node:test";
import { freeSpot, inkGroups, notesOf, outcomeLine, outcomes, wrapped } from "../src/notes.js";

const text = (id, t, at, more = {}) => ({ id, type: "text", text: t, customData: { at }, ...more });
const stroke = (id, x, y = 0) => ({ id, type: "freedraw", x, y, width: 10, height: 10 });

test("the list is text and pictures, newest first, by when they were written", () => {
  const list = notesOf([
    text("a", "first", 1, { updated: 99 }), text("b", "wrapped\nhere", 2, { originalText: "wrapped here" }), text("gone", "x", 3, { isDeleted: true }),
    text("blank", "  ", 4), { id: "p", type: "image", fileId: "file-1", updated: 5 }, { id: "r", type: "rectangle", updated: 6 },
  ]);
  assert.deepEqual(list.map((n) => [n.id, n.text]), [["p", ""], ["b", "wrapped here"], ["a", "first"]]);
});

test("a note shows what its newest operation did", () => {
  const by = outcomes([
    { id: "2", kind: "note", elementIds: ["a"], submittedAt: 2, status: "applied", result: { title: "Added Bio quiz" } },
    { id: "1", kind: "note", elementIds: ["a"], submittedAt: 1, status: "applied", result: {} },
    { id: "3", kind: "note", elementIds: ["b"], submittedAt: 3, status: "pending" },
  ]);
  assert.deepEqual(outcomeLine(by.a), { kind: "applied", text: "Added Bio quiz" });
  assert.equal(outcomeLine(by.b).kind, "pending");
  assert.equal(outcomeLine({ kind: "note", status: "applied", result: { title: "" } }).text, "Kept here");
  assert.equal(outcomeLine(undefined), null);
});

test("a long note wraps on the canvas without losing words", () => {
  const long = "read chapter four of the chemistry book and write down every definition that looks like it could be on the test";
  assert.ok(wrapped(long).split("\n").every((l) => l.length <= 52));
  assert.equal(wrapped(long).replaceAll("\n", " "), long);
  assert.equal(wrapped("a\n\nb"), "a\n\nb");
});

test("a new note never covers another", () => {
  assert.deepEqual(freeSpot([[0, 0, 100, 40], [0, 50, 100, 90]], 0, 0, 80, 30, 10), { x: 0, y: 100 });
  assert.deepEqual(freeSpot([], 5, 6, 80, 30, 10), { x: 5, y: 6 });
});

test("handwriting goes in groups, with the older ink beside it for reading", () => {
  const groups = inkGroups([stroke("a", 0), stroke("b", 50), stroke("far", 900), { ...stroke("del", 0), isDeleted: true }], ["a"]);
  assert.deepEqual(groups.map((g) => [g.ids, g.strokes.map((s) => s.id)]), [[["b"], ["a", "b"]], [["far"], ["far"]]]);
  assert.deepEqual(inkGroups([stroke("a", 0)], ["a"]), []);
});
