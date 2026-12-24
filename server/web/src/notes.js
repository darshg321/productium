// The Board as a braindump: a plain list over the same elements the canvas shows. Text and pictures are notes; the
// server hands each to the phone once (whiteboard.py `collect`). Handwriting is sent by the tablet's page as a picture.

export const NOTE_WIDTH = 480;  // px a note takes on the canvas before it wraps
const WRAP = 52;                // about that many letters at Excalidraw's default size

const at = (e) => e.customData?.at ?? e.updated ?? 0;
export const words = (e) => (e.originalText || e.text || "").trim();

/** What the list shows, newest first. */
export function notesOf(elements) {
  return elements
    .filter((e) => !e.isDeleted && ((e.type === "text" && words(e)) || (e.type === "image" && e.fileId)))
    .map((e) => ({ id: e.id, at: at(e), text: e.type === "text" ? words(e) : "", fileId: e.type === "image" ? e.fileId : null }))
    .sort((a, b) => b.at - a.at);
}

/** What became of each element, by id: the newest operation that names it. */
export function outcomes(ops) {
  const out = {};
  for (const o of [...ops].sort((a, b) => (a.submittedAt || 0) - (b.submittedAt || 0))) for (const id of o.elementIds || []) out[id] = o;
  return out;
}

/** The line under a note: null when there's nothing to say yet. */
export function outcomeLine(op) {
  if (!op) return null;
  if (op.status === "pending") return { kind: "pending", text: op.kind === "note" ? "Goes in when your phone checks" : "Waiting for your phone" };
  if (op.status === "failed") return { kind: "failed", text: op.result?.error || "Couldn't add this" };
  return op.result?.title ? { kind: "applied", text: op.result.title } : { kind: "kept", text: "Kept here" };
}

/** A long note wrapped for the canvas; its words stay whole in `originalText`. */
export function wrapped(text) {
  return text.split("\n").map((line) => {
    const lines = [""];
    for (const word of line.split(" ")) {
      const last = lines[lines.length - 1];
      if (last && last.length + word.length + 1 > WRAP) lines.push(word);
      else lines[lines.length - 1] = last ? `${last} ${word}` : word;
    }
    return lines.join("\n");
  }).join("\n");
}

/** Where a w × h note fits at or below (x, y) without covering any of `boxes` ([x1, y1, x2, y2]). */
export function freeSpot(boxes, x, y, w, h, gap) {
  for (let moved = true, i = 0; moved && i < 1000; i++) {
    moved = false;
    for (const [x1, y1, x2, y2] of boxes) {
      if (x1 < x + w && x < x2 && y1 < y + h && y < y2) { y = y2 + gap; moved = true; }
    }
  }
  return { x, y };
}

/** Handwriting not sent yet, as groups of strokes near each other: `ids` are the new ones, `strokes` also has the older
 *  ink beside them, so a word finished later is read whole. */
export function inkGroups(elements, sent, near = 60) {
  const done = new Set(sent);
  const ink = elements.filter((e) => !e.isDeleted && e.type === "freedraw");
  const left = new Set(ink);
  const touches = (a, b) => a.x < b.x + b.width + near && b.x < a.x + a.width + near && a.y < b.y + b.height + near && b.y < a.y + a.height + near;
  const groups = [];
  for (const first of ink) {
    if (!left.delete(first)) continue;
    const group = [first];
    for (let i = 0; i < group.length; i++) for (const e of left) if (touches(group[i], e)) { left.delete(e); group.push(e); }
    const ids = group.filter((e) => !done.has(e.id)).map((e) => e.id);
    if (ids.length) groups.push({ ids: ids.slice(0, 500), strokes: group });
  }
  return groups;
}
