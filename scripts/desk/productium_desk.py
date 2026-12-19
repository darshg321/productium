#!/usr/bin/env python3
"""productium-desk: the laptop as one of Productium's sensors (plan v2.1 §3).

Every 5 minutes it works out what the last 5 minutes were from the windows in front (sampled every 5 s, with idle
time; idle while audio plays counts as watching the window in front), Firefox history since the last poll, your rules, and, for what rules can't label, Claude (text only; a
screenshot only when the text is ambiguous). Polls that agree are one stretch; each stretch is sent to the Productium
server as a card the phone applies as sensor time. Only what was tracked leaves this machine for the phone: never a
screenshot, a window title or a URL (those go to Claude only, and screenshots stay here 7 days).

  productium-desk pair CODE [--server URL]   sign in with a pairing code from the phone (Use on Another Device)
  productium-desk run                        the loop (the systemd user service runs this)
  productium-desk status                     paused or not, the current stretch, what's queued
  productium-desk pause 30m|1h|tomorrow      stop tracking for a while; resume ends it
  productium-desk test                       one 30-second poll, printed; nothing is sent

Config: ~/.config/productium-desk/config.json {server, token, claude_key?, claude_url?, model?, rules?: [{match, activity,
category, focus?}], screenshots?: true}. Without claude_key, what rules can't label is sent as the app's name, a draft.
"""
from __future__ import annotations

import base64
import ctypes
import glob
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

POLL = 300
SAMPLE = 5
IDLE_AFTER = 60
SHOTS_KEPT = 7 * 86400
DRIFT_NOTICE = 10 * 60
MODEL = "claude-opus-5-5"
CONFIG = Path.home() / ".config/productium-desk/config.json"
STATE = Path.home() / ".local/state/productium-desk/state.json"
SHOTS = Path.home() / ".cache/productium-desk/shots"
FIREFOX = [Path.home() / ".config/mozilla/firefox", Path.home() / ".mozilla/firefox"]

SYSTEM = """You label what a student was doing on their laptop for the last few minutes, for their time tracker.
You get the windows that were in front (app, title, seconds), pages they visited, idle seconds, their category list,
their open tasks and what the previous stretch was. Answer with one JSON object and nothing else:
{"activity": short name like "Chem lab report" or "YouTube", "category": one entry of the category list,
"task": the id of an open task the windows clearly name, else null, "focus": "focused" (working on one thing),
"drifting" (switching to distractions) or "passive" (watching, little input), "confidence": 0 to 1,
"ambiguous": true when the text can't tell (a full-screen app, a PDF viewer, a generic page, a game)}.
Keep the previous stretch's activity when it's the same thing, so stretches merge."""


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


def load(p: Path, default):
    try:
        return json.loads(p.read_text())
    except (OSError, ValueError):
        return default


def save(p: Path, value) -> None:
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_suffix(".tmp")
    tmp.write_text(json.dumps(value, indent=1))
    tmp.replace(p)


# ----- the server -----

def call(cfg: dict, method: str, path: str, body=None):
    req = urllib.request.Request(cfg["server"].rstrip("/") + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={"content-type": "application/json", "user-agent": "productium-desk",
                                          **({"authorization": f"Bearer {cfg['token']}"} if cfg.get("token") else {})})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read() or b"null")


def pair(code: str, server: str) -> None:
    cfg = load(CONFIG, {})
    cfg["server"] = server
    got = call(cfg, "POST", "/v1/wb/session", {"code": code.strip(), "label": f"Laptop ({os.uname().nodename})"})
    cfg["token"] = got["token"]
    save(CONFIG, cfg)
    CONFIG.chmod(0o600)
    print("Paired. Start it with: systemctl --user enable --now productium-desk")


# ----- what's on screen -----

class Idle:
    """Seconds since the last input, from the X screensaver extension (0 when it can't be read)."""

    class Info(ctypes.Structure):
        _fields_ = [("window", ctypes.c_ulong), ("state", ctypes.c_int), ("kind", ctypes.c_int),
                    ("since", ctypes.c_ulong), ("idle", ctypes.c_ulong), ("event_mask", ctypes.c_ulong)]

    def __init__(self):
        try:
            self.x11 = ctypes.cdll.LoadLibrary("libX11.so.6")
            self.xss = ctypes.cdll.LoadLibrary("libXss.so.1")
            self.x11.XOpenDisplay.restype = ctypes.c_void_p
            self.x11.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
            self.x11.XDefaultRootWindow.restype = ctypes.c_ulong
            self.xss.XScreenSaverAllocInfo.restype = ctypes.POINTER(self.Info)
            self.xss.XScreenSaverQueryInfo.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(self.Info)]
            self.display = self.x11.XOpenDisplay(None)
            self.info = self.xss.XScreenSaverAllocInfo()
        except OSError:
            self.display = None

    def seconds(self) -> float:
        if not self.display:
            return 0
        self.xss.XScreenSaverQueryInfo(self.display, self.x11.XDefaultRootWindow(self.display), self.info)
        return self.info.contents.idle / 1000


def active_window() -> tuple[str, str] | None:
    """(app, title) of the window in front, read with xprop (read-only)."""
    try:
        root = subprocess.run(["xprop", "-root", "_NET_ACTIVE_WINDOW"], capture_output=True, text=True, timeout=3).stdout
        wid = re.search(r"0x[0-9a-f]+", root)
        if not wid or wid.group(0) == "0x0":
            return None
        out = subprocess.run(["xprop", "-id", wid.group(0), "WM_CLASS", "_NET_WM_NAME"], capture_output=True, text=True,
                             timeout=3).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    cls = re.findall(r'"([^"]*)"', next((l for l in out.splitlines() if l.startswith("WM_CLASS")), ""))
    name = re.search(r'_NET_WM_NAME\(UTF8_STRING\) = "(.*)"', out)
    return (cls[-1] if cls else "?"), (name.group(1) if name else "")


def media_playing() -> bool:
    """Whether some app is playing audio (an uncorked PulseAudio/PipeWire stream), so no input isn't being away."""
    try:
        out = subprocess.run(["pactl", "list", "sink-inputs"], capture_output=True, text=True, timeout=3).stdout
    except (OSError, subprocess.SubprocessError):
        return False
    for block in out.split("Sink Input #")[1:]:
        app = re.search(r'application\.name = "([^"]*)"', block)
        if "Corked: no" in block and not (app and app.group(1).startswith("speech-dispatcher")):
            return True
    return False


def firefox_visits(since_us: int) -> tuple[list[dict], int]:
    """Pages visited since `since_us` (microseconds) in every Firefox profile, read from a copy of its history."""
    visits, newest = [], since_us
    for base in FIREFOX:
        for db in glob.glob(str(base / "*" / "places.sqlite")):
            with tempfile.TemporaryDirectory() as tmp:
                for suffix in ("", "-wal"):
                    if os.path.exists(db + suffix):
                        shutil.copy(db + suffix, os.path.join(tmp, "p.sqlite" + suffix))
                try:
                    con = sqlite3.connect(os.path.join(tmp, "p.sqlite"))
                    rows = con.execute("SELECT p.url, p.title, v.visit_date FROM moz_historyvisits v JOIN moz_places p "
                                       "ON p.id = v.place_id WHERE v.visit_date > ? ORDER BY v.visit_date", (since_us,)).fetchall()
                    con.close()
                except sqlite3.Error:
                    continue
            for url, title, at in rows:
                host = re.sub(r"^www\.", "", (re.match(r"https?://([^/]+)", url or "") or [None, ""])[1])
                if host:
                    visits.append({"host": host, "title": (title or "")[:140]})
                newest = max(newest, at)
    return visits[-40:], newest


def screenshot() -> str | None:
    """The screen, downscaled to ~1280 px, as base64 PNG; kept in the cache for 7 days so a label can be checked."""
    SHOTS.mkdir(parents=True, exist_ok=True)
    for old in SHOTS.glob("*.png"):
        if time.time() - old.stat().st_mtime > SHOTS_KEPT:
            old.unlink(missing_ok=True)
    path = SHOTS / time.strftime("%Y-%m-%d_%H-%M-%S.png")
    cmd = ["spectacle", "-b", "-n", "-f", "-o", str(path)] if shutil.which("spectacle") else ["import", "-window", "root", str(path)]
    try:
        subprocess.run(cmd, timeout=20, capture_output=True)
        if shutil.which("convert"):
            subprocess.run(["convert", str(path), "-resize", "1280x1280>", str(path)], timeout=20, capture_output=True)
        return base64.standard_b64encode(path.read_bytes()).decode()
    except (OSError, subprocess.SubprocessError):
        return None


# ----- labelling -----

def by_rule(cfg: dict, windows: list[dict], visits: list[dict]) -> dict | None:
    """Your rules first (regex on app, title or host): the same thing is labelled the same way, with no model."""
    front = windows[0] if windows else {"app": "", "title": ""}
    text = " | ".join([front["app"], front["title"]] + [v["host"] for v in visits[-3:]])
    for r in cfg.get("rules", []):
        if re.search(r["match"], text, re.I):
            return {"activity": r["activity"], "category": r.get("category", ""), "focus": r.get("focus", "focused"),
                    "confidence": 0.9, "task": None}
    return None


def by_claude(cfg: dict, poll: dict, image: str | None = None) -> dict | None:
    import anthropic

    client = anthropic.Anthropic(api_key=cfg["claude_key"], base_url=cfg.get("claude_url") or cfg["server"])
    content = ([{"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": image}}] if image else []) \
        + [{"type": "text", "text": json.dumps(poll)}]
    try:
        r = client.messages.create(model=cfg.get("model", MODEL), max_tokens=4000, system=SYSTEM,
                                   output_config={"effort": "low"}, messages=[{"role": "user", "content": content}])
    except anthropic.RateLimitError:
        log("Claude: rate limited")
        return None
    except anthropic.APIStatusError as e:
        log(f"Claude: {e.status_code} {e.message}")
        return None
    except anthropic.APIConnectionError:
        log("Claude: unreachable")
        return None
    if r.stop_reason == "refusal":
        return None
    text = "".join(b.text for b in r.content if b.type == "text")
    m = re.search(r"\{.*\}", text, re.S)
    try:
        got = json.loads(m.group(0)) if m else None
    except ValueError:
        return None
    if not isinstance(got, dict) or not isinstance(got.get("activity"), str):
        return None
    return got


def label(cfg: dict, poll: dict) -> dict:
    windows, visits = poll["windows"], poll["visits"]
    got = by_rule(cfg, windows, visits)
    if got is None and cfg.get("claude_key"):
        got = by_claude(cfg, poll)
        if got and (got.get("ambiguous") or float(got.get("confidence") or 0) < 0.5) and cfg.get("screenshots", True):
            shot = screenshot()
            got = (by_claude(cfg, poll, shot) if shot else None) or got
    if got is None:
        app = windows[0]["app"] if windows else "Laptop"
        got = {"activity": app, "category": "", "focus": "focused", "confidence": 0.5, "task": None}
    if poll["idle"] > POLL * 0.8:
        got["focus"] = "passive"
    return got


# ----- the loop -----

def day_kind(day: dict | None, now: float) -> str | None:
    for b in (day or {}).get("blocks", []):
        if b["start"] <= now < b["end"]:
            return b["kind"]
    return None


def poll_once(cfg: dict, state: dict, seen: dict[tuple[str, str], float], idle: float, start: float, end: float,
              day: dict | None) -> dict | None:
    windows = [{"app": a, "title": t[:140], "seconds": round(s)} for (a, t), s in sorted(seen.items(), key=lambda x: -x[1])[:8]]
    if not windows or sum(w["seconds"] for w in windows) < min(30, (end - start) / 2):
        return None
    visits, newest = firefox_visits(state.get("history", int(start * 1e6)))
    state["history"] = newest
    prev = state.get("stretch")
    poll = {"from": time.strftime("%H:%M", time.localtime(start)), "to": time.strftime("%H:%M", time.localtime(end)),
            "windows": windows, "visits": visits, "idleSeconds": round(idle),
            "categories": (day or {}).get("categories", [])[:200], "openTasks": (day or {}).get("tasks", [])[:60],
            "previous": {k: prev[k] for k in ("activity", "category")} if prev else None,
            "running": (day or {}).get("running"), "inClass": day_kind(day, end) == "class"}
    poll["idle"] = idle
    got = label(cfg, poll)
    stretch = {"activity": got["activity"].strip()[:120], "category": str(got.get("category") or "")[:120],
               "focus": got.get("focus") if got.get("focus") in ("focused", "drifting", "passive") else "focused",
               "confidence": max(0.0, min(1.0, float(got.get("confidence") or 0.5)))}
    if isinstance(got.get("task"), str) and re.fullmatch(r"[0-9A-Fa-f-]{36}", got["task"]):
        stretch["task"] = got["task"]
    if prev and prev["activity"].lower() == stretch["activity"].lower() and start - prev["end"] <= 2 * POLL + 30:
        prev.update(end=end, confidence=max(prev["confidence"], stretch["confidence"]), focus=stretch["focus"])
        return prev
    stretch.update(id=f"{os.uname().nodename}-{int(start)}", start=start, end=end)
    return stretch


def notify_drift(state: dict, stretch: dict, day: dict | None) -> None:
    running = (day or {}).get("running")
    if not running or not running.get("isWork") or stretch["focus"] == "focused" or state.get("driftNoticed") == stretch["id"]:
        return
    if stretch["end"] - stretch["start"] >= DRIFT_NOTICE and shutil.which("notify-send"):
        minutes = int((stretch["end"] - stretch["start"]) / 60)
        subprocess.run(["notify-send", "Productium", f"You've drifted: {minutes} min of {stretch['activity']} in {running['title']}"])
        state["driftNoticed"] = stretch["id"]


def send(cfg: dict, state: dict) -> None:
    queue = state.get("queue", [])
    if not queue:
        return
    try:
        call(cfg, "POST", "/v1/desk/cards", {"cards": queue[-200:]})
        state["queue"] = []
    except (urllib.error.URLError, OSError) as e:
        log(f"server unreachable, {len(queue)} queued: {e}")


def paused(state: dict) -> bool:
    return time.time() < state.get("pausedUntil", 0)


def run(test: bool = False) -> None:
    cfg = load(CONFIG, {})
    if not test and not cfg.get("token"):
        sys.exit("Not paired: productium-desk pair CODE")
    state = load(STATE, {})
    idle_reader = Idle()
    period = 30 if test else POLL
    while True:
        start, seen, idle_total, no_window = time.time(), {}, 0.0, 0
        while time.time() - start < period:
            idle = idle_reader.seconds()
            if idle >= IDLE_AFTER:
                idle_total += SAMPLE
            if idle < IDLE_AFTER or media_playing():
                if (w := active_window()):
                    seen[w] = seen.get(w, 0) + SAMPLE
                else:
                    no_window += 1
            time.sleep(SAMPLE)
        state = load(STATE, {}) | {k: state[k] for k in ("stretch", "queue", "history") if k in state}
        if paused(state):
            log("paused")
            continue
        day = None
        if cfg.get("token"):
            try:
                day = call(cfg, "GET", "/v1/desk/day")
            except (urllib.error.URLError, OSError):
                day = None
        if day_kind(day, time.time()) == "sleep":
            log("asleep (the phone's day)")
            continue
        stretch = poll_once(cfg, state, seen, idle_total, start, time.time(), day)
        if test:
            print(json.dumps(stretch, indent=1) if stretch else
                  f"nothing to send: idle {idle_total:.0f}s, window {sum(seen.values()):.0f}s, no window {no_window}x")
            return
        if not stretch:
            log(f"nothing to send: idle {idle_total:.0f}s, window {sum(seen.values()):.0f}s, no window {no_window} samples")
        if stretch:
            state["stretch"] = stretch
            state["queue"] = [c for c in state.get("queue", []) if c["id"] != stretch["id"]] + [dict(stretch)]
            notify_drift(state, stretch, day)
            log(f"{stretch['activity']} ({stretch['focus']}, {stretch['confidence']:.2f}) "
                f"{time.strftime('%H:%M', time.localtime(stretch['start']))}-{time.strftime('%H:%M', time.localtime(stretch['end']))}")
        send(cfg, state)
        save(STATE, state)


def pause(arg: str) -> None:
    state = load(STATE, {})
    now = time.time()
    if arg == "tomorrow":
        t = time.localtime(now + 86400)
        until = time.mktime((t.tm_year, t.tm_mon, t.tm_mday, 4, 0, 0, 0, 0, -1))
    else:
        m = re.fullmatch(r"(\d+)([mh])", arg)
        if not m:
            sys.exit("pause 30m | 1h | tomorrow")
        until = now + int(m.group(1)) * (60 if m.group(2) == "m" else 3600)
    state["pausedUntil"] = until
    save(STATE, state)
    print("Paused until", time.strftime("%a %H:%M", time.localtime(until)))


def status() -> None:
    cfg, state = load(CONFIG, {}), load(STATE, {})
    print("server:", cfg.get("server", "not paired"), "· paired" if cfg.get("token") else "· not paired")
    print("Claude:", "on (" + cfg.get("model", MODEL) + ")" if cfg.get("claude_key") else "off (rules only)")
    print("paused until", time.strftime("%a %H:%M", time.localtime(state["pausedUntil"]))) if paused(state) else print("tracking")
    if s := state.get("stretch"):
        print(f"stretch: {s['activity']} · {s['focus']} · {time.strftime('%H:%M', time.localtime(s['start']))}-"
              f"{time.strftime('%H:%M', time.localtime(s['end']))}")
    print("queued:", len(state.get("queue", [])))


def main(argv: list[str]) -> None:
    cmd = argv[1] if len(argv) > 1 else "help"
    if cmd == "pair" and len(argv) >= 3:
        server = argv[argv.index("--server") + 1] if "--server" in argv else "https://productium.darsh.app"
        pair(argv[2], server)
    elif cmd == "run":
        run()
    elif cmd == "test":
        run(test=True)
    elif cmd == "status":
        status()
    elif cmd == "pause" and len(argv) >= 3:
        pause(argv[2])
    elif cmd == "resume":
        state = load(STATE, {})
        state.pop("pausedUntil", None)
        save(STATE, state)
        print("Tracking again.")
    else:
        print(__doc__)


if __name__ == "__main__":
    main(sys.argv)
