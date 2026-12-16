// v2.1 §13 Q2: the notebook's pen gestures, as plain geometry on scene points ([x, y]): scribble to erase, hold at the
// end of a stroke for a line or shape, and what a lasso loop encloses.

const dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
export const bounds = (pts) => {
  let x1 = Infinity, y1 = Infinity, x2 = -Infinity, y2 = -Infinity;
  for (const [x, y] of pts) { x1 = Math.min(x1, x); y1 = Math.min(y1, y); x2 = Math.max(x2, x); y2 = Math.max(y2, y); }
  return [x1, y1, x2, y2];
};
const length = (pts) => pts.reduce((sum, p, i) => (i ? sum + dist(pts[i - 1], p) : 0), 0);
const toSegment = (p, a, b) => {
  const l2 = (b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2;
  if (!l2) return dist(p, a);
  const t = Math.max(0, Math.min(1, ((p[0] - a[0]) * (b[0] - a[0]) + (p[1] - a[1]) * (b[1] - a[1])) / l2));
  return dist(p, [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]);
};

// Evenly spaced points along the stroke, so turns are measured the same at any drawing speed.
const resample = (pts, step) => {
  const out = [pts[0]];
  let carry = 0;
  for (let i = 1; i < pts.length; i++) {
    let a = pts[i - 1];
    const b = pts[i];
    let d = dist(a, b);
    while (carry + d >= step) {
      const t = (step - carry) / d;
      a = [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])];
      out.push(a);
      d = dist(a, b);
      carry = 0;
    }
    carry += d;
  }
  return out;
};

const simplify = (pts, epsilon) => {
  if (pts.length < 3) return pts;
  let index = 0, far = 0;
  for (let i = 1; i < pts.length - 1; i++) {
    const d = toSegment(pts[i], pts[0], pts[pts.length - 1]);
    if (d > far) { far = d; index = i; }
  }
  if (far <= epsilon) return [pts[0], pts[pts.length - 1]];
  return [...simplify(pts.slice(0, index + 1), epsilon).slice(0, -1), ...simplify(pts.slice(index), epsilon)];
};

export const inside = ([x, y], poly) => {
  let hit = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const [xi, yi] = poly[i], [xj, yj] = poly[j];
    if ((yi > y) !== (yj > y) && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) hit = !hit;
  }
  return hit;
};

const hull = (pts) => {
  const p = [...pts].sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  const cross = (o, a, b) => (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
  const lower = [], upper = [];
  for (const q of p) { while (lower.length >= 2 && cross(lower[lower.length - 2], lower[lower.length - 1], q) <= 0) lower.pop(); lower.push(q); }
  for (const q of p.reverse()) { while (upper.length >= 2 && cross(upper[upper.length - 2], upper[upper.length - 1], q) <= 0) upper.pop(); upper.push(q); }
  return [...lower.slice(0, -1), ...upper.slice(0, -1)];
};

// An element's points in the scene: a stroke's or line's own points, else its box's centre and corners.
export const samples = (e) => {
  if (Array.isArray(e.points) && e.points.length) {
    const every = Math.max(1, Math.floor(e.points.length / 60));
    return e.points.filter((_, i) => i % every === 0).map(([px, py]) => [e.x + px, e.y + py]);
  }
  return [[e.x + e.width / 2, e.y + e.height / 2], [e.x, e.y], [e.x + e.width, e.y], [e.x, e.y + e.height], [e.x + e.width, e.y + e.height]];
};

// Mostly inside the loop: most of a stroke's points, or a box's centre and at least half its corners.
export const enclosed = (e, poly) => {
  const pts = samples(e);
  if (Array.isArray(e.points) && e.points.length) return pts.filter((p) => inside(p, poly)).length >= 0.6 * pts.length;
  return inside(pts[0], poly) && pts.slice(1).filter((p) => inside(p, poly)).length >= 2;
};

// A scribble: a compact stroke that doubles back on itself again and again (GoodNotes' scribble to erase).
export const isScribble = (pts) => {
  const [x1, y1, x2, y2] = bounds(pts);
  const diag = Math.hypot(x2 - x1, y2 - y1);
  if (diag < 12 || length(pts) < 3.5 * diag) return false;
  const r = resample(pts, Math.max(2, diag / 25));
  let turns = 0;
  for (let i = 2; i < r.length; i++) {
    const v1 = [r[i - 1][0] - r[i - 2][0], r[i - 1][1] - r[i - 2][1]], v2 = [r[i][0] - r[i - 1][0], r[i][1] - r[i - 1][1]];
    const cos = (v1[0] * v2[0] + v1[1] * v2[1]) / (Math.hypot(...v1) * Math.hypot(...v2) || 1);
    if (cos < -0.3) { turns++; i++; }
  }
  return turns >= 4;
};

// What a scribble covers: strokes mostly under it, and anything else whose centre it covers and that isn't much
// bigger than it (scribbling inside a big box erases what's in it, not the box).
export const scribbled = (pts, elements) => {
  const area = hull(pts);
  if (area.length < 3) return [];
  const [x1, y1, x2, y2] = bounds(area);
  const size = (x2 - x1) * (y2 - y1);
  return elements.filter((e) => {
    const s = samples(e);
    if (Array.isArray(e.points) && e.points.length) return s.filter((p) => inside(p, area)).length >= 0.5 * s.length;
    return inside(s[0], area) && e.width * e.height <= 1.5 * size;
  });
};

// Hold at the end of a stroke: a straight line, a triangle, a rectangle, an ellipse or a few straight segments, as
// Excalidraw element skeletons; null keeps the ink.
export const shapeOf = (pts) => {
  const [x1, y1, x2, y2] = bounds(pts);
  const w = x2 - x1, h = y2 - y1, diag = Math.hypot(w, h);
  if (diag < 10) return null;
  const a = pts[0], b = pts[pts.length - 1], chord = dist(a, b);
  const line = (points) => ({ type: "line", x: points[0][0], y: points[0][1], points: points.map(([x, y]) => [x - points[0][0], y - points[0][1]]) });
  if (chord > 0.6 * diag && Math.max(...pts.map((p) => toSegment(p, a, b))) < Math.max(4, 0.06 * chord)) return line([a, b]);
  if (chord > 0.25 * diag) {
    const simple = simplify(pts, 0.05 * diag);
    return simple.length <= 6 ? line(simple) : null;
  }
  const cx = (x1 + x2) / 2, cy = (y1 + y2) / 2;
  const off = pts.reduce((sum, [x, y]) => sum + Math.abs(((x - cx) / (w / 2 || 1)) ** 2 + ((y - cy) / (h / 2 || 1)) ** 2 - 1), 0) / pts.length;
  if (off < 0.18) return { type: "ellipse", x: x1, y: y1, width: w, height: h };
  let corners = simplify([...pts, a], 0.08 * diag).slice(0, -1);
  if (corners.length > 2) {
    const [p, q, n] = [corners[corners.length - 1], corners[0], corners[1]];
    const v1 = [q[0] - p[0], q[1] - p[1]], v2 = [n[0] - q[0], n[1] - q[1]];
    if ((v1[0] * v2[0] + v1[1] * v2[1]) / (Math.hypot(...v1) * Math.hypot(...v2) || 1) > 0.9) corners = corners.slice(1);
  }
  if (corners.length === 4) {
    const square = corners.every((p, i) => {
      const q = corners[(i + 1) % 4], angle = Math.abs(Math.atan2(q[1] - p[1], q[0] - p[0])) % (Math.PI / 2);
      return Math.min(angle, Math.PI / 2 - angle) < 0.26;
    });
    return square ? { type: "rectangle", x: x1, y: y1, width: w, height: h } : line([...corners, corners[0]]);
  }
  if (corners.length === 3) return line([...corners, corners[0]]);
  return off < 0.35 ? { type: "ellipse", x: x1, y: y1, width: w, height: h } : null;
};
