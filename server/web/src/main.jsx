// v1.8 Whiteboard: the one Productium canvas, the same page in a browser and in the app's web view.
// Sign-in is a revocable session token (a one-use code from the phone, or handed over by the app); never the API key.
// Edits and pasted images wait in IndexedDB until the server has them, so nothing is lost offline or on reload.
import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import {
  CaptureUpdateAction, Excalidraw, MainMenu, WelcomeScreen, convertToExcalidrawElements, exportToBlob, getCommonBounds,
  getVisibleSceneBounds, hashElementsVersion, newElementWith, reconcileElements, viewportCoordsToSceneCoords,
} from "@excalidraw/excalidraw";
import { enclosed, isScribble, scribbled, shapeOf } from "./ink";
import { budgetOf, clock, isToday, minutesLabel, totalOf } from "./day";
import { NOTE_WIDTH, freeSpot, inkGroups, notesOf, outcomeLine, outcomes, words, wrapped } from "./notes";
import "@excalidraw/excalidraw/index.css";
import "./style.css";
import { createStore, del, get, keys, set, update } from "idb-keyval";

window.EXCALIDRAW_ASSET_PATH = "/whiteboard/assets/";
const native = window.__PRODUCTIUM__ || null;
const AUTH_KEY = "productium.whiteboard.session";
const notifyPhone = (event) => window.webkit?.messageHandlers?.whiteboard?.postMessage(event);
// Errors go to the app's log (`error:`), and one that takes the page down (`crash:`) to the Board's status too, so a
// failure on the phone is never just an empty, unresponsive page.
const errorText = (what) => String(what?.message || what || "unknown error").slice(0, 300);
let lastError = "";
const reportError = (what, kind = "error") => {
  const text = errorText(what);
  console.error("[board]", what);
  if (kind === "error" && text === lastError) return;
  lastError = text;
  notifyPhone(`${kind}:${text}`);
};
// The first load reads unsent edits from IndexedDB. On a phone that read once never answered, so the page polled
// forever without loading (never "ready"): give it 3 s, then load without them and say so in the app's log.
const LOCAL_WAIT_MS = 3000;
const local = (read) => new Promise((resolve, reject) => {
  const timer = setTimeout(() => { reportError("local storage didn't answer in 3 s"); resolve(undefined); }, LOCAL_WAIT_MS);
  read.then((value) => { clearTimeout(timer); resolve(value); }, (error) => { clearTimeout(timer); reject(error); });
});
window.addEventListener("error", (e) => reportError(e.error || e.message));
window.addEventListener("unhandledrejection", (e) => reportError(e.reason));
const CLIENT_KEY = "productium.whiteboard.client";
const THEME_KEY = "productium.whiteboard.theme";
const POLL_MS = 5000;
const POLL_MAX_MS = 120000;
// Phones get a simpler menu, and a canvas that only moves around: notes are written in the list.
const phone = window.matchMedia("(pointer: coarse)").matches && Math.min(screen.width, screen.height) < 600;
// v2.1 §13 Q2: a tablet is a notebook (GoodNotes): the Pencil writes, fingers scroll and zoom, an ink bar picks the pen.
// iPadOS doesn't report the Pencil as a fine pointer, so any touch screen that isn't a phone counts.
const tablet = !phone && navigator.maxTouchPoints > 1;
const INK_KEY = "productium.whiteboard.ink";
// The Board opens on the braindump list, or on the canvas on a tablet (the Pencil's place); then on what you used last.
const VIEW_KEY = "productium.whiteboard.view";
const DRAFTS_KEY = "productium.whiteboard.drafts";
// Handwriting left alone this long goes to the phone as a picture.
const INK_SETTLES_MS = 120000;
const PICTURE_SIDE = 1600;
const linux = !native && !/Android/.test(navigator.userAgent) && /Linux|X11/.test(navigator.userAgent);
const INK = { pen: ["#1e1e1e", "#1971c2", "#e03131", "#2f9e44"], highlighter: ["#ffd43b", "#69db7c", "#74c0fc", "#f783ac"] };
const WIDTHS = [1, 2, 4];
// The phone's `Palette` names as iOS draws them.
const COLOURS = { red: "#ff3b30", orange: "#ff9500", yellow: "#ffcc00", green: "#34c759", mint: "#00c7be", teal: "#30b0c7", cyan: "#32ade6",
                  blue: "#007aff", indigo: "#5856d6", purple: "#af52de", pink: "#ff2d55", brown: "#a2845e", gray: "#8e8e93" };
const PAPER = "#fdfcf7";
// Hold the pen this still (screen px) for this long (ms) at the end of a stroke and it becomes a line or shape.
const HOLD_SLOP = 6;
const HOLD_MS = 450;
const savedInk = () => {
  try { return { tool: "pen", pen: INK.pen[0], highlighter: INK.highlighter[0], width: 1, ...JSON.parse(localStorage.getItem(INK_KEY)) }; }
  catch { return { tool: "pen", pen: INK.pen[0], highlighter: INK.highlighter[0], width: 1 }; }
};
// The tool the ink bar shows as on, from Excalidraw's own state (its toolbar can change it too). The lasso is
// Excalidraw's selection tool with the page drawing the loop.
const inkTool = (appState, lasso) => {
  const type = appState.activeTool?.type;
  if (type === "freedraw") return appState.currentItemOpacity < 100 ? "highlighter" : "pen";
  if (type === "selection" && lasso) return "lasso";
  return type === "eraser" ? type : null;
};
// In the app the board follows the phone's appearance (the web view reports the app's); a browser keeps the theme you
// picked, else the system's.
const darkQuery = window.matchMedia("(prefers-color-scheme: dark)");
const systemTheme = () => (darkQuery.matches ? "dark" : "light");
const bytesOf = (value) => new TextEncoder().encode(JSON.stringify(value)).length;
const shown = (refused) => Object.values(refused).filter((r) => !r.element.isDeleted).length;

const randomId = (prefix) => `${prefix}-${crypto.getRandomValues(new Uint32Array(2)).join("").slice(0, 16)}`;
const clientId = () => native?.client || localStorage.getItem(CLIENT_KEY) || (() => {
  const id = randomId("web");
  localStorage.setItem(CLIENT_KEY, id);
  return id;
})();

function api(token) {
  return async (path, options = {}) => {
    const r = await fetch(path, { ...options, headers: { ...(options.headers || {}), Authorization: `Bearer ${token}` } });
    if (r.status === 401) throw Object.assign(new Error("signed out"), { signedOut: true });
    // 400 / 413 (a push to split), 409 (already there) and 415 (an image the server won't keep): the caller handles.
    if (!r.ok && ![400, 409, 413, 415].includes(r.status)) throw new Error(`${path} answered ${r.status}`);
    return r;
  };
}

// What the phone's device list calls this session. iPhone and iPad user agents say "like Mac OS X" and iPadOS's
// Safari claims to be a Mac, so the old `includes("Mac")` called every Apple device a "Mac browser".
const standalone = window.matchMedia("(display-mode: standalone)").matches || navigator.standalone === true;
const ios = /iPhone|iPad/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
const deviceLabel = () => {
  const ua = navigator.userAgent;
  const kind = /iPhone/.test(ua) ? "iPhone" : ios ? "iPad" : /Android/.test(ua) ? "Android" : /Macintosh/.test(ua) ? "Mac"
    : /Windows/.test(ua) ? "Windows" : /Linux|X11|CrOS/.test(ua) ? "Linux" : "";
  return kind ? `${kind} ${standalone ? "web app" : "browser"}` : standalone ? "Web app" : "Browser";
};

// A pasted or picked picture as a JPEG or PNG the server keeps (iPhone photos come as HEIC, or far over its size limit).
async function pictureOf(file) {
  const bitmap = await createImageBitmap(file);
  const scale = Math.min(1, PICTURE_SIDE / Math.max(bitmap.width, bitmap.height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.round(bitmap.width * scale);
  canvas.height = Math.round(bitmap.height * scale);
  canvas.getContext("2d").drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  const mimeType = file.type === "image/png" ? "image/png" : "image/jpeg";
  return { dataURL: canvas.toDataURL(mimeType, 0.85), mimeType, width: canvas.width, height: canvas.height };
}

function Pairing({ onSession }) {
  const [code, setCode] = useState("");
  const [error, setError] = useState(null);
  const submit = async (e) => {
    e.preventDefault();
    setError(null);
    try {
      const r = await fetch("/v1/wb/session", {
        method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ code, label: deviceLabel() }),
      });
      if (!r.ok) return setError("That code didn't work. Get a new one on your phone.");
      const session = await r.json();
      localStorage.setItem(AUTH_KEY, JSON.stringify(session));
      onSession(session);
    } catch {
      setError("Couldn't connect to Whiteboard. Try again.");
    }
  };
  return (
    <form className="pair" onSubmit={submit}>
      <h1>Whiteboard</h1>
      <p>On your phone, open Productium → Board → Use on Another Device, then type the code here.</p>
      {ios && !standalone && (
        <p>Using it from the Home Screen? Connect from there: iOS keeps a Home Screen app's sign-in apart from Safari's.</p>
      )}
      <input value={code} onChange={(e) => setCode(e.target.value)} placeholder="ABCD EFGH" autoFocus autoCapitalize="characters" />
      <button type="submit" disabled={code.replace(/\W/g, "").length < 8}>Connect</button>
      {error && <p className="error">{error}</p>}
    </form>
  );
}

// v2.1 §4.2–4.3: the Board as a planning screen: today's queue and streak (read-only), and the tasks waiting for
// details, answered here in 2–4 taps; the phone re-estimates them.
const DETAIL_FIELDS = {
  written: [["units", "Pages", "number"], ["sources", "Sources needed", "number"], ["final", "Final copy (not a draft)", "check"]],
  problems: [["units", "Questions", "number"], ["covers", "Which unit", "text"], ["difficulty", "How hard (1–3)", "scale3"]],
  test: [["covers", "Units covered", "text"], ["readiness", "How ready you feel (1–5)", "scale5"]],
  project: [["units", "Parts", "number"], ["note", "Done when…", "text"]],
  reading: [["units", "Pages", "number"]],
  other: [["note", "What is it?", "text"]],
};
const KIND_TITLES = { written: "Essay / Written", problems: "Problem Set", test: "Test / Quiz", project: "Project", reading: "Reading", other: "Other" };

function DetailsForm({ task, call, onDone }) {
  const [kind, setKind] = useState(task.detailKind || "other");
  const [values, setValues] = useState({});
  const [error, setError] = useState(null);
  const field = ([key, label, type]) => {
    const v = values[key];
    const put = (x) => setValues({ ...values, [key]: x });
    if (type === "check") return <label key={key} className="check"><input type="checkbox" checked={!!v} onChange={(e) => put(e.target.checked)} />{label}</label>;
    if (type.startsWith("scale")) {
      const n = type === "scale3" ? 3 : 5;
      return (
        <div key={key} className="field"><span>{label}</span>
          <div className="scale">{Array.from({ length: n }, (_, i) => i + 1).map((i) => (
            <button type="button" key={i} className={v === i ? "on" : ""} onClick={() => put(i)}>{i}</button>))}</div>
        </div>
      );
    }
    return (
      <label key={key} className="field"><span>{label}</span>
        <input type={type === "number" ? "number" : "text"} inputMode={type === "number" ? "numeric" : "text"} min="1" value={v ?? ""}
               onChange={(e) => put(type === "number" ? (e.target.value ? parseInt(e.target.value, 10) : undefined) : e.target.value)} />
      </label>
    );
  };
  const save = async (e) => {
    e.preventDefault();
    const details = { kind, ...Object.fromEntries(Object.entries(values).filter(([, v]) => v !== undefined && v !== "")) };
    const r = await call("/v1/desk/details", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ taskId: task.id, details }) });
    if (!r.ok) return setError("Couldn't save. Try again.");
    onDone(task.id);
  };
  return (
    <form className="details" onSubmit={save}>
      <h3>{task.title}</h3>
      <div className="kinds">{Object.keys(DETAIL_FIELDS).map((k) => (
        <button type="button" key={k} className={k === kind ? "on" : ""} onClick={() => { setKind(k); setValues({}); }}>{KIND_TITLES[k]}</button>))}</div>
      {DETAIL_FIELDS[kind].map(field)}
      {error && <p className="error">{error}</p>}
      <div className="actions"><button type="button" onClick={() => onDone(null)}>Later</button><button type="submit">Save</button></div>
    </form>
  );
}

function useDay(call, on) {
  const [day, setDay] = useState(null);
  useEffect(() => {
    if (!on) return;
    let live = true;
    const load = async () => {
      if (document.visibilityState === "hidden") return;
      try { const r = await call("/v1/desk/day"); if (live && r.ok) setDay(await r.json()); } catch { /* offline: keep what's shown */ }
    };
    load();
    const t = setInterval(load, 60000);
    document.addEventListener("visibilitychange", load);
    return () => { live = false; clearInterval(t); document.removeEventListener("visibilitychange", load); };
  }, [call, on]);
  return day;
}

function Ring({ progress, children }) {
  return (
    <div className="ring">
      <svg viewBox="0 0 52 52" aria-hidden="true">
        <circle cx="26" cy="26" r="22" />
        {progress > 0 && <circle className="arc" cx="26" cy="26" r="22" pathLength="100" strokeDasharray={`${Math.min(1, progress) * 100} 100`} />}
      </svg>
      {children}
    </div>
  );
}

// Today in the app's cards: the streak and XP, the plan (budget and queue), and what's been tracked.
function DayCards({ day, children }) {
  if (!day || !isToday(day)) return <>{children}<p className="muted">Open Productium on your phone to see today.</p></>;
  const budget = day.budget && budgetOf(day.budget);
  const total = totalOf(day.tracked || []);
  return (
    <>
      <div className="card stat">
        <span className={day.litToday ? "flame" : "flame out"} aria-hidden="true">🔥</span>
        <div><strong className="big">{day.streak} day{day.streak === 1 ? "" : "s"}</strong><small>{day.litToday ? "Lit today" : "Not lit yet"}</small></div>
        <div className={day.xpToday >= day.xpGoal ? "xp met" : "xp"} role="img" aria-label={`${day.xpToday} of ${day.xpGoal} XP`}>
          <Ring progress={day.xpGoal ? day.xpToday / day.xpGoal : 0}><span><b>{day.xpToday}</b>/{day.xpGoal}</span></Ring>
        </div>
      </div>
      {children}
      <h4>Plan</h4>
      <div className="card">
        {budget && (
          <div className="stat">
            <div className="work"><Ring progress={budget.progress} /></div>
            <div><strong>{budget.title}</strong><small className={day.budget.onPace ? "" : "behind"}>{day.budget.line}</small></div>
          </div>
        )}
        {day.queue.map((q, i) => <div key={i} className="row">{q.title}<span>{minutesLabel(q.minutes)}</span></div>)}
        {!budget && day.queue.length === 0 && <p className="muted">Nothing left today.</p>}
        {day.anchors && <small className="anchors">{day.anchors}</small>}
      </div>
      {day.tracked && (
        <>
          <h4>Tracked</h4>
          <div className="card">
            <div className="stat">
              <div>
                <strong className="big">{minutesLabel(total)}</strong>
                {day.running && <small>Now: {day.running.title} since {clock(day.running.start)}</small>}
              </div>
            </div>
            {total > 0 && (
              <div className="bar" aria-hidden="true">
                {day.tracked.map((t) => <i key={t.title} style={{ flexGrow: t.minutes, background: COLOURS[t.colour] || t.colour }} />)}
              </div>
            )}
            {day.tracked.map((t) => (
              <div key={t.title} className="row"><b><i style={{ background: COLOURS[t.colour] || t.colour }} />{t.title}</b><span>{minutesLabel(t.minutes)}</span></div>
            ))}
            {day.untracked > 0 && <div className="row"><b><i className="open" />Untracked</b><span>{minutesLabel(day.untracked)}</span></div>}
          </div>
        </>
      )}
      <small className="muted">From your phone at {clock(day.at)}</small>
    </>
  );
}

function TodayPanel({ day, call, theme, onClose }) {
  const [open, setOpen] = useState(null);
  const [answered, setAnswered] = useState([]);
  const waiting = (day?.needsDetails || []).filter((t) => !answered.includes(t.id));
  return (
    <aside className={`today ${theme}`}>
      <header><strong>Today</strong><button onClick={onClose} aria-label="Close">×</button></header>
      {open ? <DetailsForm task={open} call={call} onDone={(id) => { if (id) setAnswered([...answered, id]); setOpen(null); }} /> : (
        <DayCards day={day}>
          {waiting.length > 0 && <h4>Needs details</h4>}
          {waiting.map((t) => <button key={t.id} className="row" onClick={() => setOpen(t)}>{t.title}<span>{minutesLabel(t.minutes)}</span></button>)}
        </DayCards>
      )}
    </aside>
  );
}

// The braindump: type and press Return, or paste a picture. Everything goes into Productium by itself; the line under
// a note says what it became.
function Notes({ notes, results, files, theme, status, drafts, onAdd, onPicture, onEdit, onDelete, onCanvas, menu, today }) {
  const [text, setText] = useState("");
  const [editing, setEditing] = useState(null);
  const picker = useRef(null);
  const add = () => { if (text.trim()) onAdd(text.trim()); setText(""); };
  const pictures = (list) => [...(list || [])].filter((f) => f.type.startsWith("image/"));
  const take = (e, list) => { const found = pictures(list); if (found.length) { e.preventDefault(); found.forEach(onPicture); } };
  const enter = (e, done) => { if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) { e.preventDefault(); done(); } };
  const save = () => { const { id, value, was } = editing; setEditing(null); if (value.trim() !== was) onEdit(id, value.trim()); };
  return (
    <section className={`notes ${theme}`} onPaste={(e) => take(e, e.clipboardData.files)} onDragOver={(e) => e.preventDefault()}
             onDrop={(e) => { e.preventDefault(); take(e, e.dataTransfer.files); }}>
      <div className="column">
        <header>
          {status}
          <span className="gap" />
          {menu}
          <button className="plain" onClick={onCanvas}>Canvas</button>
        </header>
        <div className="composer">
          <textarea value={text} onChange={(e) => setText(e.target.value)} onKeyDown={(e) => enter(e, add)} autoFocus={!phone} enterKeyHint="done"
                    rows={Math.min(8, Math.max(2, text.split("\n").length))} placeholder="Anything: a quiz, an idea, what you just did" aria-label="New note" />
          <div className="row">
            <button className="plain" onClick={() => picker.current.click()}>Picture</button>
            <input ref={picker} type="file" accept="image/*" multiple hidden onChange={(e) => { pictures(e.target.files).forEach(onPicture); e.target.value = ""; }} />
            <span className="gap" />
            <button className="add" onClick={add} disabled={!text.trim()}>Add</button>
          </div>
        </div>
        {today}
        <ul>
          {drafts.map((d, i) => <li key={`draft-${i}`}><p>{d}</p><small>Saved on this device</small></li>)}
          {notes.map((n) => {
            const line = outcomeLine(results[n.id]);
            return (
              <li key={n.id}>
                {n.fileId ? <img src={files[n.fileId]?.dataURL} alt="" />
                  : editing?.id === n.id ? (
                    <textarea value={editing.value} autoFocus rows={Math.max(2, editing.value.split("\n").length)} aria-label="Edit note"
                              onChange={(e) => setEditing({ ...editing, value: e.target.value })} onBlur={save}
                              onKeyDown={(e) => { if (e.key === "Escape") setEditing(null); else enter(e, () => e.target.blur()); }} />
                  ) : <p role="button" tabIndex={0} onClick={() => setEditing({ id: n.id, value: n.text, was: n.text })}
                         onKeyDown={(e) => enter(e, () => setEditing({ id: n.id, value: n.text, was: n.text }))}>{n.text}</p>}
                {line && <small className={line.kind}>{line.text}</small>}
                <button className="remove" onClick={() => onDelete(n.id)} aria-label="Delete note">×</button>
              </li>
            );
          })}
        </ul>
      </div>
    </section>
  );
}

function Board({ session, onSignedOut }) {
  const call = useMemo(() => api(session.token), [session.token]);
  const store = useMemo(() => createStore(`productium-whiteboard-${session.scope}`, "board"), [session.scope]);
  const [excalidraw, setExcalidraw] = useState(null);
  const [status, setStatus] = useState({ kind: "loading" });
  const [selection, setSelection] = useState([]);
  const [ops, setOps] = useState([]);
  const [dropped, setDropped] = useState(null);
  const [kept, setKept] = useState(0);
  const [loaded, setLoaded] = useState(false);
  const [note, setNote] = useState(null);
  const [theme, setTheme] = useState(() => (native ? systemTheme() : localStorage.getItem(THEME_KEY) || systemTheme()));
  // v2.1 §4.2: on a tablet with a Pencil, the pen draws and fingers pan (Excalidraw also turns this on at the first pen
  // touch).
  const penMode = tablet || (!phone && navigator.maxTouchPoints > 0 && window.matchMedia("(any-pointer: fine)").matches);
  const [ink, setInk] = useState(savedInk);
  const [activeInk, setActiveInk] = useState(null);
  const boardRef = useRef(null);
  const loopRef = useRef(null);
  const lassoOn = useRef(false);
  const initialData = useMemo(() => ({ appState: { theme, penMode }, libraryItems: get("library", store).then((items) => items || []) }), [store]);
  const [panel, setPanel] = useState(false);
  const [view, setView] = useState(() => localStorage.getItem(VIEW_KEY) || (tablet ? "canvas" : "notes"));
  const day = useDay(call, panel || (view === "notes" && !native));
  const show = (next) => { localStorage.setItem(VIEW_KEY, next); setView(next); };
  const [notes, setNotes] = useState([]);
  const [drafts, setDrafts] = useState(() => { try { return JSON.parse(localStorage.getItem(DRAFTS_KEY)) || []; } catch { return []; } });
  const [removed, setRemoved] = useState(null);
  const [laptopCode, setLaptopCode] = useState(null);
  const [offerLaptop, setOfferLaptop] = useState(false);
  useEffect(() => {
    if (!linux) return;
    call("/v1/wb/sessions").then((r) => r.json())
      .then(({ sessions }) => setOfferLaptop(!sessions.some((d) => d.label.startsWith("Laptop (")))).catch(() => {});
  }, [call]);
  const trackLaptop = async () => {
    try { const r = await call("/v1/wb/pair", { method: "POST" }); if (r.ok) setLaptopCode((await r.json()).code); } catch { setPairCode("offline"); }
  };
  const [pairCode, setPairCode] = useState(null);
  const addDevice = async () => {
    try { const r = await call("/v1/wb/pair", { method: "POST" }); if (r.ok) setPairCode((await r.json()).code); } catch { setPairCode("offline"); }
  };
  const rev = useRef(0);
  const sent = useRef(new Map());      // element id → version the server has
  const uploaded = useRef(new Set());  // file ids the server has
  const pushing = useRef(null);
  const ready = useRef(false);
  const limits = useRef({ element: 64 << 10, push: 1 << 20, elements: 200 });  // replaced by the server's on load
  const client = useMemo(clientId, []);

  const fail = useCallback((e) => {
    if (e.signedOut) return onSignedOut();
    setStatus({ kind: navigator.onLine ? "failed" : "offline", message: e.message });
  }, [onSignedOut]);

  const loadFiles = useCallback(async (api, elements) => {
    const known = api.getFiles();
    const wanted = [...new Set(elements.filter((e) => e.type === "image" && e.fileId && !known[e.fileId]).map((e) => e.fileId))];
    const files = [];
    for (const id of wanted) {
      const r = await call(`/v1/wb/files/${id}`);
      if (!r.ok) continue;
      const blob = await r.blob();
      const dataURL = await new Promise((done) => { const f = new FileReader(); f.onload = () => done(f.result); f.readAsDataURL(blob); });
      files.push({ id, dataURL, mimeType: blob.type, created: Date.now() });
      uploaded.current.add(id);
    }
    if (files.length) api.addFiles(files);
  }, [call]);

  const pull = useCallback(async () => {
    if (!excalidraw) return;
    const r = await (await call(`/v1/wb/scene?since=${rev.current}`)).json();
    if (r.elements.length) {
      for (const e of r.elements) sent.current.set(e.id, Math.max(sent.current.get(e.id) ?? 0, e.version));
      const merged = reconcileElements(excalidraw.getSceneElementsIncludingDeleted(), r.elements, excalidraw.getAppState());
      excalidraw.updateScene({ elements: merged, captureUpdate: CaptureUpdateAction.NEVER });
      await loadFiles(excalidraw, r.elements);
    }
    rev.current = r.rev;
  }, [excalidraw, call, loadFiles]);

  // Elements the server won't keep stay on this device ("refused") and aren't sent again until they change.
  const refuse = useCallback(async (list, elements) => {
    const byId = new Map(elements.map((e) => [e.id, e]));
    const gone = list.filter((r) => byId.has(r.id));
    if (!gone.length) return;
    await update("refused", (current = {}) => {
      for (const { id, reason } of gone) current[id] = { element: byId.get(id), reason };
      return current;
    }, store);
    await update("pending", (current = {}) => {
      for (const { id } of gone) {
        if (current[id]?.version === byId.get(id).version && current[id]?.versionNonce === byId.get(id).versionNonce) delete current[id];
      }
      return current;
    }, store);
  }, [store]);

  // The next push from what's queued, under the server's count and byte limits (`scale` shrinks them after a refusal).
  const nextPush = (queued, scale) => {
    const room = Math.max(1, Math.floor(limits.current.elements * scale));
    const budget = limits.current.push * scale * 0.9;
    const elements = [];
    let bytes = 0;
    for (const e of queued) {
      const size = bytesOf(e) + 80;
      if (elements.length && (elements.length >= room || bytes + size > budget)) break;
      elements.push(e);
      bytes += size;
    }
    return elements;
  };

  const flush = useCallback(() => {
    if (pushing.current) return pushing.current;
    if (!ready.current) return Promise.resolve(false);
    const work = async () => {
      const files = (await get("pendingFiles", store)) || {};
      const waiting = Object.keys((await get("pending", store)) || {}).length + Object.keys(files).length;
      if (waiting || (await get("batch", store))) setStatus({ kind: "saving", waiting });
      for (const [id, file] of Object.entries(files)) {
        const blob = await (await fetch(file.dataURL)).blob();
        const response = await call(`/v1/wb/files/${id}`, { method: "PUT", headers: { "content-type": file.mimeType }, body: blob });
        if (response.status === 413 || response.status === 415) {
          // Never accepted, so never retried: it would hold up every later edit from this device.
          setDropped(response.status === 413 ? "An image over 12 MB wasn't saved." : `A ${file.mimeType || "file"} image wasn't saved: use PNG, JPEG, GIF or WebP.`);
          await update("pendingFiles", (current = {}) => { delete current[id]; return current; }, store);
          continue;
        }
        if (!response.ok) throw new Error("A pasted image could not be synced.");
        uploaded.current.add(id);
        await update("pendingFiles", (current = {}) => { delete current[id]; return current; }, store);
      }
      // One push at a time until the queue is empty; a push the server turns away whole is split smaller and resent.
      let scale = 1;
      for (let round = 0; round < 200; round++) {
        let batch = await get("batch", store);
        if (!batch) {
          const queued = Object.values((await get("pending", store)) || {});
          const tooBig = queued.filter((e) => bytesOf(e) > limits.current.element);
          await refuse(tooBig.map((e) => ({ id: e.id, reason: "too big" })), tooBig);
          const elements = nextPush(queued.filter((e) => !tooBig.includes(e)), scale);
          if (!elements.length) break;
          batch = { op: randomId("push"), elements, seen: Object.fromEntries(elements.map((e) => [e.id, sent.current.get(e.id) ?? 0])) };
          await set("batch", batch, store);
        }
        const response = await call("/v1/wb/scene", {
          method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(batch),
        });
        if (response.status === 400 || response.status === 413) {
          await del("batch", store);
          if (batch.elements.length === 1) await refuse([{ id: batch.elements[0].id, reason: "too big" }], batch.elements);
          scale /= 2;
          continue;
        }
        if (!response.ok) throw new Error("The board changes could not be synced.");
        const r = await response.json();
        if (r.rejected?.length || r.repeat || r.rev - rev.current > r.accepted.length) await pull();
        else rev.current = Math.max(rev.current, r.rev);
        const refused = r.refused || [];
        const refusedIds = new Set(refused.map((x) => x.id));
        for (const e of batch.elements) {
          if (!refusedIds.has(e.id)) sent.current.set(e.id, Math.max(sent.current.get(e.id) ?? 0, e.version));
        }
        await refuse(refused, batch.elements);
        if (r.accepted.length) await update("refused", (current = {}) => { for (const id of r.accepted) delete current[id]; return current; }, store);
        await update("pending", (current = {}) => {
          for (const e of batch.elements) {
            if (current[e.id]?.version === e.version && current[e.id]?.versionNonce === e.versionNonce) delete current[e.id];
          }
          return current;
        }, store);
        await del("batch", store);
      }
      setKept(shown((await get("refused", store)) || {}));
      const stillWaiting = Object.keys((await get("pending", store)) || {}).length + Object.keys((await get("pendingFiles", store)) || {}).length;
      setStatus(stillWaiting ? { kind: "saving", waiting: stillWaiting } : { kind: "synced" });
      return !stillWaiting;
    };
    pushing.current = work().finally(() => { pushing.current = null; });
    return pushing.current;
  }, [call, pull, refuse, store]);

  // Polls only what's waiting; the full list when something left it (answered) or on first load. Selection keys of
  // ops that are no longer waiting are dropped so the store doesn't grow.
  const waitingOps = useRef(null);
  const [answered, setAnswered] = useState([]);  // ids answered while this page was open: the canvas shows them briefly
  const refreshOps = useCallback(async (full) => {
    const pending = (await (await call("/v1/wb/ops?status=pending&notes=1")).json()).ops;
    const ids = pending.map((o) => o.id).sort().join(",");
    if (!full && ids === waitingOps.current) return;
    const before = waitingOps.current;
    waitingOps.current = ids;
    setOps(full || before !== null ? (await (await call("/v1/wb/ops?notes=1")).json()).ops : pending);
    const gone = (before || "").split(",").filter((id) => id && !ids.split(",").includes(id));
    if (gone.length) {
      setAnswered((list) => [...list, ...gone]);
      setTimeout(() => setAnswered((list) => list.filter((id) => !gone.includes(id))), 12000);
    }
    const live = new Set(pending.map((o) => o.id));
    for (const k of await keys(store)) {
      if (String(k).startsWith("selection:") && !live.has(await get(k, store))) await del(k, store);
    }
  }, [call, store]);

  // First load: the whole scene, the files it uses, where you left the view; then what's still queued.
  const load = useCallback(async () => {
    const scene = await (await call("/v1/wb/scene?since=0")).json();
    if (scene.limits) limits.current = scene.limits;
    for (const e of scene.elements) sent.current.set(e.id, e.version);
    const refused = (await local(get("refused", store))) || {};
    const mine = new Map();
    for (const e of [...Object.values(refused).map((r) => r.element), ...Object.values((await local(get("pending", store))) || {})]) {
      if ((mine.get(e.id)?.version ?? -1) < e.version) mine.set(e.id, e);
    }
    const elements = reconcileElements(scene.elements, [...mine.values()], excalidraw.getAppState());
    const view = (await (await call(`/v1/wb/view/${client}`)).json()).view;
    excalidraw.updateScene({ elements, appState: view || {}, captureUpdate: CaptureUpdateAction.NEVER });
    rev.current = scene.rev;
    await loadFiles(excalidraw, elements);
    const pendingFiles = (await local(get("pendingFiles", store))) || {};
    if (Object.keys(pendingFiles).length) excalidraw.addFiles(Object.entries(pendingFiles).map(([id, f]) => ({ id, ...f })));
    ready.current = true;
    setLoaded(true);
    setKept(shown(refused));
    await flush();
    await refreshOps(true);
  }, [excalidraw, call, store, client, loadFiles, flush, refreshOps]);

  // Syncs every POLL_MS while the page is visible (at once when it comes back); while the server can't be reached the
  // wait doubles up to POLL_MAX_MS.
  useEffect(() => {
    if (!excalidraw) return;
    let timer = null, running = false, stopped = false, delay = POLL_MS;
    const tick = async () => {
      clearTimeout(timer);
      if (running || stopped) return;
      running = true;
      try {
        if (!ready.current) await load();
        else {
          await flush();
          await pull();
          await refreshOps(false);
        }
        delay = POLL_MS;
      } catch (e) {
        fail(e);
        delay = Math.min(delay * 2, POLL_MAX_MS);
      }
      running = false;
      if (!stopped && document.visibilityState === "visible") timer = setTimeout(tick, delay);
    };
    const wake = () => {
      if (document.visibilityState !== "visible") return clearTimeout(timer);
      delay = POLL_MS;
      tick();
    };
    tick();
    document.addEventListener("visibilitychange", wake);
    window.addEventListener("online", wake);
    return () => {
      stopped = true;
      clearTimeout(timer);
      document.removeEventListener("visibilitychange", wake);
      window.removeEventListener("online", wake);
    };
  }, [excalidraw, load, flush, pull, refreshOps, fail]);

  const pickInk = useCallback((next) => {
    setInk(next);
    localStorage.setItem(INK_KEY, JSON.stringify(next));
    lassoOn.current = next.tool === "lasso";
    if (next.tool === "lasso") return excalidraw.setActiveTool({ type: "selection" });
    if (next.tool === "eraser") return excalidraw.setActiveTool({ type: "eraser" });
    const marker = next.tool === "highlighter";
    excalidraw.updateScene({
      appState: { currentItemStrokeColor: marker ? next.highlighter : next.pen, currentItemStrokeWidth: marker ? 4 : next.width,
                  currentItemOpacity: marker ? 35 : 100, currentItemRoughness: 0 },
      captureUpdate: CaptureUpdateAction.NEVER,
    });
    excalidraw.setActiveTool({ type: "freedraw", locked: true });
  }, [excalidraw]);

  useEffect(() => {
    if (loaded && phone) excalidraw.setActiveTool({ type: "hand" });
    if (loaded && tablet) {
      if (excalidraw.getAppState().viewBackgroundColor === "#ffffff") {
        excalidraw.updateScene({ appState: { viewBackgroundColor: PAPER }, captureUpdate: CaptureUpdateAction.NEVER });
      }
      pickInk(savedInk());
    }
    if (loaded) notifyPhone("ready");
  }, [loaded, excalidraw, pickInk]);

  // v2.1 §13 Q2, the pen's gestures (GoodNotes): scribble over ink to erase it, hold at the end of a stroke for a line
  // or shape, and with the lasso, draw a loop to select (the pen on a selection still moves it). Fingers are untouched.
  useEffect(() => {
    const board = boardRef.current;
    if (!tablet || !loaded || !board) return;
    let stroke = null, loop = null;
    const isPen = (e) => (e.pointerType === "pen" || e.pointerType === "mouse") && e.button <= 0;
    const live = () => excalidraw.getSceneElementsIncludingDeleted();
    const onSelection = (e, appState) => {
      const chosen = excalidraw.getSceneElements().filter((x) => appState.selectedElementIds[x.id]);
      if (!chosen.length) return false;
      const [x1, y1, x2, y2] = getCommonBounds(chosen);
      const { x, y } = viewportCoordsToSceneCoords(e, appState);
      const m = 24 / appState.zoom.value;
      return x > x1 - m && x < x2 + m && y > y1 - m && y < y2 + m;
    };
    const drawLoop = () => {
      const r = board.getBoundingClientRect();
      loopRef.current?.setAttribute("d", loop.length ? `M${loop.map(([x, y]) => `${x - r.left},${y - r.top}`).join("L")}` : "");
    };
    const closeLoop = () => {
      const appState = excalidraw.getAppState();
      const poly = loop.map(([clientX, clientY]) => {
        const p = viewportCoordsToSceneCoords({ clientX, clientY }, appState);
        return [p.x, p.y];
      });
      loop = [];
      drawLoop();
      loop = null;
      const chosen = poly.length < 3 ? [] : excalidraw.getSceneElements().filter((x) => !x.locked && !x.containerId && x.type !== "frame" && enclosed(x, poly));
      excalidraw.updateScene({
        appState: { selectedElementIds: Object.fromEntries(chosen.map((x) => [x.id, true])), selectedGroupIds: {} },
        captureUpdate: CaptureUpdateAction.NEVER,
      });
    };
    // After Excalidraw has finished the stroke: a held stroke becomes its shape, a scribble erases what it covers.
    const finish = (before, held) => {
      const all = live();
      const made = all.find((x) => x.type === "freedraw" && !x.isDeleted && !before.has(x.id));
      if (!made || made.points.length < 3) return;
      const pts = made.points.map(([px, py]) => [made.x + px, made.y + py]);
      let gone = [], added = [];
      if (held) {
        const shape = shapeOf(pts);
        if (!shape) return;
        const marker = made.opacity < 100;
        added = convertToExcalidrawElements([{
          ...shape, strokeColor: made.strokeColor, strokeWidth: made.strokeWidth * (marker ? 4 : 2.5), opacity: made.opacity,
          roughness: 0, backgroundColor: "transparent",
        }]);
        gone = [made];
      } else if (made.opacity === 100 && isScribble(pts)) {
        const under = scribbled(pts, excalidraw.getSceneElements().filter((x) => x.id !== made.id && !x.locked));
        if (!under.length) return;
        const ids = new Set(under.map((x) => x.id));
        gone = [made, ...all.filter((x) => !x.isDeleted && (ids.has(x.id) || ids.has(x.containerId)))];
      } else return;
      const ids = new Set(gone.map((x) => x.id));
      excalidraw.updateScene({
        elements: [...all.map((x) => (ids.has(x.id) ? newElementWith(x, { isDeleted: true }) : x)), ...added],
        captureUpdate: CaptureUpdateAction.IMMEDIATELY,
      });
    };
    const down = (e) => {
      if (!isPen(e) || !e.target.closest?.(".excalidraw")) return;
      const appState = excalidraw.getAppState();
      const tool = appState.activeTool.type;
      if (tool === "selection" && lassoOn.current && !onSelection(e, appState)) {
        e.stopPropagation();
        e.preventDefault();
        loop = [[e.clientX, e.clientY]];
        drawLoop();
      } else if (tool === "freedraw") {
        stroke = { before: new Set(live().map((x) => x.id)), x: e.clientX, y: e.clientY, still: e.timeStamp };
      }
    };
    const move = (e) => {
      if (loop) {
        e.stopPropagation();
        loop.push([e.clientX, e.clientY]);
        drawLoop();
      } else if (stroke && Math.hypot(e.clientX - stroke.x, e.clientY - stroke.y) > HOLD_SLOP) {
        Object.assign(stroke, { x: e.clientX, y: e.clientY, still: e.timeStamp });
      }
    };
    const up = (e) => {
      if (loop) {
        e.stopPropagation();
        closeLoop();
      } else if (stroke) {
        const { before, still } = stroke;
        stroke = null;
        const held = e.type === "pointerup" && e.timeStamp - still >= HOLD_MS;
        setTimeout(() => { try { finish(before, held); } catch (err) { reportError(err); } }, 30);
      }
    };
    board.addEventListener("pointerdown", down, true);
    window.addEventListener("pointermove", move, true);
    window.addEventListener("pointerup", up, true);
    window.addEventListener("pointercancel", up, true);
    return () => {
      board.removeEventListener("pointerdown", down, true);
      window.removeEventListener("pointermove", move, true);
      window.removeEventListener("pointerup", up, true);
      window.removeEventListener("pointercancel", up, true);
    };
  }, [loaded, excalidraw]);

  const queue = useCallback(async (elements, files) => {
    const refused = (await get("refused", store)) || {};
    await update("pending", (current = {}) => {
      for (const e of elements) {
        const held = refused[e.id]?.element;
        if (held && held.version === e.version && held.versionNonce === e.versionNonce) continue;
        if ((sent.current.get(e.id) ?? -1) < e.version) current[e.id] = e;
      }
      return current;
    }, store);
    await update("pendingFiles", (current = {}) => {
      for (const [id, file] of Object.entries(files)) {
        if (!uploaded.current.has(id) && !current[id]) current[id] = { dataURL: file.dataURL, mimeType: file.mimeType };
      }
      return current;
    }, store);
  }, [store]);
  const changed = useRef(null);
  const seen = useRef("");
  const inkTimer = useRef(null);
  const inkMark = useRef("");
  const sendInkRef = useRef(null);
  const inkChanged = useCallback((elements) => {
    if (!tablet) return;
    const mark = elements.filter((e) => e.type === "freedraw").map((e) => `${e.id}${e.isDeleted ? "-" : ""}`).join();
    if (mark === inkMark.current) return;
    inkMark.current = mark;
    clearTimeout(inkTimer.current);
    inkTimer.current = setTimeout(() => sendInkRef.current?.(), INK_SETTLES_MS);
  }, []);
  useEffect(() => { if (!native) localStorage.setItem(THEME_KEY, theme); }, [theme]);
  useEffect(() => {
    if (!native || !excalidraw) return;
    const follow = () => excalidraw.updateScene({ appState: { theme: systemTheme() }, captureUpdate: CaptureUpdateAction.NEVER });
    darkQuery.addEventListener("change", follow);
    return () => darkQuery.removeEventListener("change", follow);
  }, [excalidraw]);
  const onChange = useCallback((elements, appState, files) => {
    setTheme(appState.theme);
    if (tablet) {
      if (appState.activeTool?.type !== "selection") lassoOn.current = false;
      setActiveInk(inkTool(appState, lassoOn.current));
    }
    const selected = Object.keys(appState.selectedElementIds || {}).filter((id) => appState.selectedElementIds[id]);
    // onChange fires on every Excalidraw render, so only real changes may set state or save.
    setSelection((current) => (current.length === selected.length && current.every((id, i) => id === selected[i]) ? current : selected));
    const mark = [hashElementsVersion(elements), Object.keys(files).length, appState.scrollX, appState.scrollY, appState.zoom.value].join(":");
    if (mark === seen.current) return;
    seen.current = mark;
    setNotes((current) => {
      const next = notesOf(elements);
      return JSON.stringify(next) === JSON.stringify(current) ? current : next;
    });
    inkChanged(elements);
    clearTimeout(changed.current);
    changed.current = setTimeout(async () => {
      if (!ready.current) return;
      try {
        await queue(elements, files);
        await flush();
      } catch (e) { fail(e); }
      call(`/v1/wb/view/${client}`, {
        method: "PUT", headers: { "content-type": "application/json" },
        body: JSON.stringify({ scrollX: appState.scrollX, scrollY: appState.scrollY, zoom: appState.zoom }),
      }).catch(() => {});
    }, 700);
  }, [flush, call, client, fail, queue, inkChanged]);

  // A note you finished: synced and handed to the phone now. If that fails it's still queued here, and the server
  // hands it over by itself once it arrives.
  const finish = async (id) => {
    try {
      await queue(excalidraw.getSceneElementsIncludingDeleted(), excalidraw.getFiles());
      if (!(await flush()) && !(await flush())) return;
      await call(`/v1/wb/notes/${id}`, { method: "POST" });
      await refreshOps(false);
      notifyPhone("note");
    } catch (e) { fail(e); }
  };
  const change = (elements) => excalidraw.updateScene({ elements, captureUpdate: CaptureUpdateAction.IMMEDIATELY });
  const everything = () => excalidraw.getSceneElementsIncludingDeleted();
  const place = (made, follow) => {
    const appState = excalidraw.getAppState();
    const [left, top] = getVisibleSceneBounds(appState);
    const gap = 16 / appState.zoom.value;
    const boxes = excalidraw.getSceneElements().map((e) => getCommonBounds([e]));
    const added = { ...made, ...freeSpot(boxes, left + gap, top + gap, made.width, made.height, gap), customData: { at: Date.now() } };
    change([...everything(), added]);
    if (follow) excalidraw.scrollToContent(added, { animate: true });
    finish(added.id);
  };
  const textElement = (text, style = excalidraw.getAppState()) => {
    const fits = wrapped(text);
    const [made] = convertToExcalidrawElements([{
      type: "text", x: 0, y: 0, text: fits, originalText: text, fontSize: style.fontSize ?? style.currentItemFontSize,
      fontFamily: style.fontFamily ?? style.currentItemFontFamily, strokeColor: style.strokeColor ?? style.currentItemStrokeColor,
    }]);
    return fits === text ? made : { ...made, autoResize: false, width: Math.max(NOTE_WIDTH, made.width) };
  };
  const addText = (text, follow = false) => {
    if (loaded) return place(textElement(text), follow);
    setDrafts((list) => { const next = [text, ...list]; localStorage.setItem(DRAFTS_KEY, JSON.stringify(next)); return next; });
  };
  useEffect(() => {
    if (!loaded || !drafts.length) return;
    localStorage.removeItem(DRAFTS_KEY);
    setDrafts([]);
    [...drafts].reverse().forEach((text) => addText(text));
  }, [loaded, drafts]);
  const addPicture = async (file) => {
    if (!loaded) return;
    try {
      const { width, height, ...picture } = await pictureOf(file);
      const id = randomId("file");
      excalidraw.addFiles([{ id, ...picture, created: Date.now() }]);
      const scale = Math.min(1, NOTE_WIDTH / width);
      const [made] = convertToExcalidrawElements([{ type: "image", x: 0, y: 0, width: width * scale, height: height * scale, fileId: id, status: "saved" }]);
      place(made, false);
    } catch (e) {
      reportError(e);
      setDropped("That picture couldn't be read.");
    }
  };
  const editNote = (id, text) => {
    if (!text) return deleteNote(id);
    const old = everything().find((e) => e.id === id);
    if (!old || words(old) === text) return;
    const { text: shown, originalText, width, height, autoResize } = textElement(text, old);
    // Text inside a shape keeps the shape's size.
    const update = old.containerId ? { text, originalText: text } : { text: shown, originalText, width, height, autoResize };
    change(everything().map((e) => (e.id === id ? newElementWith(e, update) : e)));
    finish(id);
  };
  const deleteNote = (id) => {
    change(everything().map((e) => (e.id === id ? newElementWith(e, { isDeleted: true }) : e)));
    setRemoved(id);
  };
  const restoreNote = () => {
    change(everything().map((e) => (e.id === removed ? newElementWith(e, { isDeleted: false }) : e)));
    setRemoved(null);
  };
  useEffect(() => {
    if (!removed) return;
    const timer = setTimeout(() => setRemoved(null), 6000);
    return () => clearTimeout(timer);
  }, [removed]);

  // Handwriting and drawings in a selection go to the phone as one picture of them (§13 Q2), uploaded before the op.
  const inkPicture = async (chosen) => {
    const drawn = chosen.filter((e) => !["text", "image"].includes(e.type) && !e.containerId);
    if (!drawn.length) return null;
    const blob = await exportToBlob({
      elements: drawn, files: excalidraw.getFiles(), mimeType: "image/png", exportPadding: 16,
      appState: { exportBackground: true, viewBackgroundColor: "#ffffff", exportWithDarkMode: false },
      getDimensions: (width, height) => {
        const scale = Math.min(2, 2000 / Math.max(width, height, 1));
        return { width: width * scale, height: height * scale, scale };
      },
    });
    const id = randomId("ink");
    const response = await call(`/v1/wb/files/${id}`, { method: "PUT", headers: { "content-type": "image/png" }, body: blob });
    if (!response.ok) throw new Error("The handwriting couldn't be sent.");
    return id;
  };

  // A tablet's handwriting, once it's been left alone (or the page is put away): each group of strokes is one note.
  const sendInk = async () => {
    try {
      if (!ready.current || !(await flush())) return;
      const { inked } = await (await call("/v1/wb/ops?status=pending&notes=1&inked=1")).json();
      for (const { ids, strokes } of inkGroups(excalidraw.getSceneElements(), inked)) {
        const fresh = strokes.filter((e) => ids.includes(e.id));
        const picture = await inkPicture(strokes);
        const op = { id: randomId("ink"), kind: "note", elementIds: ids, inkFileIds: [picture],
                     versions: Object.fromEntries(fresh.map((e) => [e.id, [e.version, e.versionNonce]])) };
        await call("/v1/wb/ops", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(op) });
      }
      await refreshOps(false);
    } catch (e) { fail(e); }
  };
  sendInkRef.current = sendInk;
  useEffect(() => {
    if (!tablet || !loaded) return;
    const away = () => { if (document.visibilityState === "hidden") sendInkRef.current?.(); };
    document.addEventListener("visibilitychange", away);
    return () => document.removeEventListener("visibilitychange", away);
  }, [loaded]);

  // Refine · Create Task · Attach: only the selection goes; the phone's planner does the rest and answers.
  const approve = async (kind) => {
    const all = excalidraw.getSceneElements();
    const chosen = all.filter((e) => selection.includes(e.id) || selection.includes(e.containerId));
    const ids = chosen.map((e) => e.id);
    const versions = Object.fromEntries(chosen.map((e) => [e.id, [e.version, e.versionNonce]]));
    const op = { kind, elementIds: ids, versions };
    if (kind === "attach" && !native) {
      const name = prompt("Task name (or choose on your phone)");
      if (name === null) return;
      if (name.trim()) op.taskName = name.trim();
    }
    try {
      await queue(excalidraw.getSceneElementsIncludingDeleted(), excalidraw.getFiles());
      if (!(await flush()) && !(await flush())) throw new Error("Sync the selection before sending it to Tasks.");
      // The same selection resends the same op id (a retry after a dropped connection isn't a second task), unless
      // that op failed: then it's a new try.
      const key = `selection:${JSON.stringify(op)}`;
      let id = await get(key, store);
      if (!id || ops.some((o) => o.id === id && o.status === "failed")) { id = randomId("op"); await set(key, id, store); }
      const picture = await inkPicture(chosen);
      const body = { ...op, id, ...(picture ? { inkFileIds: [picture] } : {}) };
      const response = await call("/v1/wb/ops", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
      if (!response.ok) throw new Error("Select synced text, handwriting or images, then try again.");
      const r = await response.json();
      if (r.status !== "pending") await del(key, store);
      setOps((list) => [...list.filter((o) => o.id !== r.id), r]);
      if (native && r.status === "pending") notifyPhone("review");
    } catch (e) { fail(e); }
  };

  // Ends this browser's session on the server too, after saving what's queued.
  const disconnect = async () => {
    try {
      await flush();
      if (!(await (await call(`/v1/wb/sessions/${session.id}`, { method: "DELETE" })).json()).ok) throw new Error("not revoked");
    } catch (e) {
      if (!e.signedOut && !confirm("Couldn't reach Whiteboard to end this session. Disconnect anyway? You can revoke it on your phone under Use on Another Device.")) return;
    }
    onSignedOut();
  };

  // Phone: a note typed in a sheet lands in view, below whatever is already there, so notes never cover each other.
  const addNote = () => {
    const text = note.trim();
    setNote(null);
    if (text) addText(text, true);
  };

  const label = { loading: "Loading…", synced: "Synced", saving: `Saving ${status.waiting || ""}`.trim(),
                  offline: "Offline · saved on this device", failed: `Not synced: ${status.message || ""}` }[status.kind];
  const pending = ops.filter((o) => o.status === "pending" && o.kind !== "note");
  const recent = ops.filter((o) => answered.includes(o.id) && (o.status === "failed" || o.result?.title)).slice(-3);
  const results = useMemo(() => outcomes(ops), [ops]);
  const quiet = ["loading", "synced"].includes(status.kind) && !dropped && !kept;
  const pill = (
    <div className={`status ${status.kind}`} role="status" aria-live="polite">
      {label}{dropped ? ` · ${dropped}` : ""}{kept ? ` · ${kept} too big to sync (kept here)` : ""}
    </div>
  );

  return (
    <div ref={boardRef} className={phone ? "board phone" : tablet ? "board tablet" : "board"}>
      <Excalidraw
        excalidrawAPI={setExcalidraw}
        initialData={initialData}
        onChange={onChange}
        onLibraryChange={(items) => set("library", items, store)}
        viewModeEnabled={!loaded}
        UIOptions={{ canvasActions: { loadScene: false, saveToActiveFile: false, export: { saveFileToDisk: true } } }}
        renderTopRightUI={() => (
          <>
            {!(phone && quiet) && pill}
            <button className="to-notes" onClick={() => show("notes")}>Notes</button>
          </>
        )}
      >
        <MainMenu>
          {!phone && <MainMenu.DefaultItems.SaveAsImage />}
          {!phone && <MainMenu.DefaultItems.Export />}
          <MainMenu.DefaultItems.SearchMenu />
          {!phone && <MainMenu.DefaultItems.Help />}
          {!phone && <MainMenu.DefaultItems.ClearCanvas />}
          {!phone && <MainMenu.Item onSelect={() => setPanel(true)}>Today and Details</MainMenu.Item>}
          {linux && <MainMenu.Item onSelect={trackLaptop}>Track This Laptop</MainMenu.Item>}
          {!native && <MainMenu.Item onSelect={addDevice}>Add Another Device</MainMenu.Item>}
          {!native && <MainMenu.Item onSelect={disconnect}>Disconnect This Browser</MainMenu.Item>}
          <MainMenu.Separator />
          <MainMenu.DefaultItems.ToggleTheme />
          {!phone && <MainMenu.DefaultItems.ChangeCanvasBackground />}
        </MainMenu>
        <WelcomeScreen>
          <WelcomeScreen.Hints.MenuHint />
          <WelcomeScreen.Hints.ToolbarHint />
          <WelcomeScreen.Hints.HelpHint />
        </WelcomeScreen>
      </Excalidraw>
      {view === "notes" && (
        <Notes notes={notes} results={results} files={excalidraw?.getFiles() || {}} theme={theme} drafts={drafts} status={pill}
               onAdd={addText} onPicture={addPicture} onEdit={editNote} onDelete={deleteNote} onCanvas={() => show("canvas")}
               today={!native && <aside className={`today beside-notes ${theme}`} aria-label="Today"><DayCards day={day} /></aside>}
               menu={offerLaptop && <button className="plain" onClick={trackLaptop}>Track This Laptop</button>} />
      )}
      {removed && (
        <div className={`undo ${theme}`} role="status">Note deleted<button onClick={restoreNote}>Undo</button></div>
      )}
      {laptopCode && (
        <LaptopSetup code={laptopCode} theme={theme} onClose={() => setLaptopCode(null)} />
      )}
      {note !== null && (
        <form className={`note ${theme}`} onSubmit={(e) => { e.preventDefault(); addNote(); }}>
          <textarea value={note} onChange={(e) => setNote(e.target.value)} placeholder="Note" autoFocus />
          <div className="actions">
            <button type="button" onClick={() => setNote(null)}>Cancel</button>
            <button type="submit" disabled={!note.trim()}>Add</button>
          </div>
        </form>
      )}
      {phone && loaded && note === null && selection.length === 0 && (
        <button className={`new-note ${theme}`} onClick={() => setNote("")} aria-label="New note">+</button>
      )}
      {panel && <TodayPanel day={day} call={call} theme={theme} onClose={() => setPanel(false)} />}
      {tablet && loaded && <InkBar ink={ink} active={activeInk} theme={theme} beside={panel} onPick={pickInk} />}
      {tablet && <svg className="lasso" aria-hidden="true"><path ref={loopRef} /></svg>}
      {pairCode && (
        <div className={`note ${theme}`} role="dialog">
          <p>{pairCode === "offline" ? "Couldn't get a code. Try again online." : <>On the other device, open this page and type <strong>{pairCode}</strong>. One use, expires soon.</>}</p>
          <div className="actions"><button onClick={() => setPairCode(null)}>Done</button></div>
        </div>
      )}
      <div className={`dock ${theme}`}>
        {selection.length > 0 && (
          <div className="actions">
            <button onClick={() => approve("refine")}>Refine</button>
            <button onClick={() => approve("create_task")}>Create Task</button>
            <button onClick={() => approve("attach")}>Attach to Task</button>
          </div>
        )}
        {pending.length > 0 && <div className="ops">Waiting for your phone: {pending.length}</div>}
        {recent.map((o) => (
          <div key={o.id} className={`ops ${o.status}`}>
            {o.status === "applied" ? `✓ ${o.result?.title || "Task"}${o.result?.taskStatus ? ` · ${o.result.taskStatus}` : ""}` : `Couldn't add: ${o.result?.error || "try again"}`}
          </div>
        ))}
      </div>
    </div>
  );
}

// One line to paste in a terminal: it installs the laptop agent, pairs it and starts it, now and at every login.
function LaptopSetup({ code, theme, onClose }) {
  const [copied, setCopied] = useState(false);
  const line = `curl -fsSL ${location.origin}/whiteboard/desk.sh | bash -s ${code}`;
  return (
    <div className={`note card ${theme}`} role="dialog" aria-label="Track This Laptop">
      <p>Paste this in a terminal once. From then on, what you do on this laptop fills in your day by itself.</p>
      <pre>{line}</pre>
      <div className="actions">
        <button onClick={onClose}>Done</button>
        <button type="submit" onClick={async () => { await navigator.clipboard.writeText(line); setCopied(true); }}>{copied ? "Copied" : "Copy"}</button>
      </div>
    </div>
  );
}

// The notebook's tools beside Excalidraw's own: pen, highlighter, eraser and lasso, then the pen's colours and widths
// (or the highlighter's). It moves left of the Today panel when that's open.
function InkBar({ ink, active, theme, beside, onPick }) {
  const tool = active;
  const tools = [["pen", "Pen"], ["highlighter", "Marker"], ["eraser", "Eraser"], ["lasso", "Lasso"]];
  const colours = tool === "highlighter" ? INK.highlighter : INK.pen;
  return (
    <div className={`ink ${theme}${beside ? " beside" : ""}`} role="toolbar" aria-label="Ink"
         title="Scribble over ink to erase it. Hold the pen still at the end of a stroke for a straight line or shape.">
      {tools.map(([t, name]) => (
        <button key={t} className={tool === t ? "on" : ""} aria-pressed={tool === t} onClick={() => onPick({ ...ink, tool: t })}>{name}</button>
      ))}
      {(tool === "pen" || tool === "highlighter") && <hr />}
      {(tool === "pen" || tool === "highlighter") && colours.map((c) => (
        <button key={c} className={`dot ${ink[tool] === c ? "on" : ""}`} style={{ background: c }} aria-label={`Colour ${c}`}
                onClick={() => onPick({ ...ink, tool, [tool]: c })} />
      ))}
      {tool === "pen" && <hr />}
      {tool === "pen" && WIDTHS.map((w) => (
        <button key={w} className={`width ${ink.width === w ? "on" : ""}`} aria-label={`Width ${w}`} onClick={() => onPick({ ...ink, tool, width: w })}>
          <span style={{ width: 4 + w * 3, height: 4 + w * 3 }} />
        </button>
      ))}
    </div>
  );
}

function App() {
  const [session, setSession] = useState(() => {
    if (native) return native;
    try { return JSON.parse(localStorage.getItem(AUTH_KEY)); } catch { return null; }
  });
  const signOut = useCallback(() => {
    if (native) notifyPhone("signedOut");
    else { localStorage.removeItem(AUTH_KEY); setSession(null); }
  }, []);
  if (!session?.token || !/^[a-f0-9]{64}$/.test(session.scope)) return <Pairing onSession={setSession} />;
  return <Board key={session.token} session={session} onSignedOut={signOut} />;
}

// A render error would otherwise unmount everything and leave a blank page that ignores touches.
class Crash extends React.Component {
  constructor(props) { super(props); this.state = { error: null }; }
  static getDerivedStateFromError(error) { return { error }; }
  componentDidCatch(error) { reportError(error, "crash"); }
  render() {
    if (!this.state.error) return this.props.children;
    return (
      <div className="pair" role="alert">
        <h1>The Board stopped</h1>
        <p>{errorText(this.state.error)}</p>
        <button onClick={() => location.reload()}>Reload</button>
      </div>
    );
  }
}

createRoot(document.getElementById("root")).render(<Crash><App /></Crash>);
if ("serviceWorker" in navigator && !native) navigator.serviceWorker.register("/whiteboard/sw.js", { scope: "/whiteboard" }).catch(() => {});
