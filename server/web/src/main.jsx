// v1.8 Whiteboard: the one Productium canvas, the same page in a browser and in the app's web view.
// Sign-in is a revocable session token (a one-use code from the phone, or handed over by the app); never the API key.
// Edits and pasted images wait in IndexedDB until the server has them, so nothing is lost offline or on reload.
import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { CaptureUpdateAction, Excalidraw, MainMenu, WelcomeScreen, hashElementsVersion, reconcileElements } from "@excalidraw/excalidraw";
import "@excalidraw/excalidraw/index.css";
import "./style.css";
import { createStore, del, get, keys, set, update } from "idb-keyval";

window.EXCALIDRAW_ASSET_PATH = "/whiteboard/assets/";
const native = window.__PRODUCTIUM__ || null;
const AUTH_KEY = "productium.whiteboard.session";
const notifyPhone = (event) => window.webkit?.messageHandlers?.whiteboard?.postMessage(event);
const CLIENT_KEY = "productium.whiteboard.client";
const THEME_KEY = "productium.whiteboard.theme";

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
    // 409 (already there) and 413 / 415 (an image the server won't keep) are answers the caller handles.
    if (!r.ok && ![409, 413, 415].includes(r.status)) throw new Error(`${path} answered ${r.status}`);
    return r;
  };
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
        body: JSON.stringify({ code, label: navigator.userAgent.includes("Mac") ? "Mac browser" : "Browser" }),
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
      <p>On your phone, open Productium → Tasks → Whiteboard → Use on Another Device, then type the code here.</p>
      <input value={code} onChange={(e) => setCode(e.target.value)} placeholder="ABCD EFGH" autoFocus autoCapitalize="characters" />
      <button type="submit" disabled={code.replace(/\W/g, "").length < 8}>Connect</button>
      {error && <p className="error">{error}</p>}
    </form>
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
  const [theme, setTheme] = useState(() => localStorage.getItem(THEME_KEY) || "light");
  const initialData = useMemo(() => ({ appState: { theme }, libraryItems: get("library", store).then((items) => items || []) }), [store]);
  const rev = useRef(0);
  const sent = useRef(new Map());      // element id → version the server has
  const uploaded = useRef(new Set());  // file ids the server has
  const pushing = useRef(null);
  const ready = useRef(false);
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

  const flush = useCallback(() => {
    if (pushing.current) return pushing.current;
    if (!ready.current) return Promise.resolve(false);
    const work = async () => {
      const queued = (await get("pending", store)) || {};
      const files = (await get("pendingFiles", store)) || {};
      let batch = await get("batch", store);
      const waiting = Object.keys(queued).length + Object.keys(files).length;
      if (waiting || batch) setStatus({ kind: "saving", waiting });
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
      const elements = Object.values(queued);
      if (!batch && elements.length) {
        batch = { op: randomId("push"), elements, seen: Object.fromEntries(elements.map((e) => [e.id, sent.current.get(e.id) ?? 0])) };
        await set("batch", batch, store);
      }
      if (batch) {
        const response = await call("/v1/wb/scene", {
          method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(batch),
        });
        if (!response.ok) throw new Error("The board changes could not be synced.");
        const r = await response.json();
        if (r.rejected?.length || r.repeat || r.rev - rev.current > r.accepted.length) await pull();
        else rev.current = Math.max(rev.current, r.rev);
        for (const e of batch.elements) sent.current.set(e.id, Math.max(sent.current.get(e.id) ?? 0, e.version));
        await update("pending", (current = {}) => {
          for (const e of batch.elements) {
            if (current[e.id]?.version === e.version && current[e.id]?.versionNonce === e.versionNonce) delete current[e.id];
          }
          return current;
        }, store);
        await del("batch", store);
      }
      const stillWaiting = Object.keys((await get("pending", store)) || {}).length + Object.keys((await get("pendingFiles", store)) || {}).length;
      setStatus(stillWaiting ? { kind: "saving", waiting: stillWaiting } : { kind: "synced" });
      return !stillWaiting;
    };
    pushing.current = work().catch((e) => { fail(e); return false; }).finally(() => { pushing.current = null; });
    return pushing.current;
  }, [call, fail, pull, store]);

  // Polls only what's waiting; the full list when something left it (answered) or on first load. Selection keys of
  // ops that are no longer waiting are dropped so the store doesn't grow.
  const waitingOps = useRef(null);
  const refreshOps = useCallback(async (full) => {
    const pending = (await (await call("/v1/wb/ops?status=pending")).json()).ops;
    const ids = pending.map((o) => o.id).sort().join(",");
    if (!full && ids === waitingOps.current) return;
    const changedSet = waitingOps.current !== null;
    waitingOps.current = ids;
    setOps(full || changedSet ? (await (await call("/v1/wb/ops")).json()).ops : pending);
    const live = new Set(pending.map((o) => o.id));
    for (const k of await keys(store)) {
      if (String(k).startsWith("selection:") && !live.has(await get(k, store))) await del(k, store);
    }
  }, [call, store]);

  // First load: the whole scene, the files it uses, where you left the view; then what's still queued.
  useEffect(() => {
    if (!excalidraw) return;
    (async () => {
      try {
        const scene = await (await call("/v1/wb/scene?since=0")).json();
        for (const e of scene.elements) sent.current.set(e.id, e.version);
        const queued = Object.values((await get("pending", store)) || {});
        const elements = reconcileElements(scene.elements, queued, excalidraw.getAppState());
        const view = (await (await call(`/v1/wb/view/${client}`)).json()).view;
        excalidraw.updateScene({ elements, appState: view || {}, captureUpdate: CaptureUpdateAction.NEVER });
        rev.current = scene.rev;
        await loadFiles(excalidraw, elements);
        const pendingFiles = (await get("pendingFiles", store)) || {};
        if (Object.keys(pendingFiles).length) excalidraw.addFiles(Object.entries(pendingFiles).map(([id, f]) => ({ id, ...f })));
        ready.current = true;
        await flush();
        await refreshOps(true);
      } catch (e) {
        fail(e);
      }
    })();
  }, [excalidraw]);

  useEffect(() => {
    if (!excalidraw) return;
    const tick = setInterval(async () => {
      try {
        await flush();
        if (ready.current) await pull();
        await refreshOps(false);
      } catch (e) { fail(e); }
    }, 5000);
    const online = () => flush();
    window.addEventListener("online", online);
    return () => { clearInterval(tick); window.removeEventListener("online", online); };
  }, [excalidraw, flush, pull]);

  const queue = useCallback(async (elements, files) => {
    await update("pending", (current = {}) => {
      for (const e of elements) if ((sent.current.get(e.id) ?? -1) < e.version) current[e.id] = e;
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
  useEffect(() => localStorage.setItem(THEME_KEY, theme), [theme]);
  const onChange = useCallback((elements, appState, files) => {
    setTheme(appState.theme);
    const selected = Object.keys(appState.selectedElementIds || {}).filter((id) => appState.selectedElementIds[id]);
    // onChange fires on every Excalidraw render, so only real changes may set state or save.
    setSelection((current) => (current.length === selected.length && current.every((id, i) => id === selected[i]) ? current : selected));
    const mark = [hashElementsVersion(elements), Object.keys(files).length, appState.scrollX, appState.scrollY, appState.zoom.value].join(":");
    if (mark === seen.current) return;
    seen.current = mark;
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
  }, [flush, call, client, fail, queue]);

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
      const response = await call("/v1/wb/ops", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ ...op, id }) });
      if (!response.ok) throw new Error("Select synced text or images, then try again.");
      const r = await response.json();
      if (r.status !== "pending") await del(key, store);
      setOps((list) => [...list.filter((o) => o.id !== r.id), r]);
      if (native && r.status === "pending") notifyPhone("review");
    } catch (e) { fail(e); }
  };

  const label = { loading: "Loading…", synced: "Synced", saving: `Saving ${status.waiting || ""}`.trim(),
                  offline: "Offline · saved on this device", failed: `Not synced: ${status.message || ""}` }[status.kind];
  const pending = ops.filter((o) => o.status === "pending");
  const recent = ops.filter((o) => o.status !== "pending").slice(-3);

  return (
    <div className="board">
      <Excalidraw
        excalidrawAPI={setExcalidraw}
        initialData={initialData}
        onChange={onChange}
        onLibraryChange={(items) => set("library", items, store)}
        viewModeEnabled={!ready.current}
        UIOptions={{ canvasActions: { loadScene: false, saveToActiveFile: false, export: { saveFileToDisk: true } } }}
        renderTopRightUI={() => (
          <div className={`status ${status.kind}`} role="status" aria-live="polite">{label}{dropped ? ` · ${dropped}` : ""}</div>
        )}
      >
        <MainMenu>
          <MainMenu.DefaultItems.SaveAsImage />
          <MainMenu.DefaultItems.Export />
          <MainMenu.DefaultItems.SearchMenu />
          <MainMenu.DefaultItems.Help />
          <MainMenu.DefaultItems.ClearCanvas />
          {!native && <MainMenu.Item onSelect={onSignedOut}>Disconnect This Browser</MainMenu.Item>}
          <MainMenu.Separator />
          <MainMenu.DefaultItems.ToggleTheme />
          <MainMenu.DefaultItems.ChangeCanvasBackground />
        </MainMenu>
        <WelcomeScreen>
          <WelcomeScreen.Hints.MenuHint />
          <WelcomeScreen.Hints.ToolbarHint />
          <WelcomeScreen.Hints.HelpHint />
        </WelcomeScreen>
      </Excalidraw>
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

createRoot(document.getElementById("root")).render(<App />);
