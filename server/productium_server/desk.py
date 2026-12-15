"""v2.1 §3: the laptop agent's tracked stretches, queued for the phone, and the phone's day for the laptop.

`productium-desk` (scripts/desk) signs in like a Whiteboard browser (a one-use code from the phone, a session token)
and posts cards: what it tracked, never how (no images, window titles or URLs are kept; `clean_card` drops anything
else). The phone pulls them on refresh and applies them as sensor time. The phone posts today's context (its blocks,
the running entry, the categories and open tasks) so the laptop knows when it's in a free block.
"""
from __future__ import annotations

import json
import re
import sqlite3
import threading
import time
from pathlib import Path

FOCUS = {"focused", "drifting", "passive"}
CARD_ID = re.compile(r"^[A-Za-z0-9_.:-]{1,80}$")
UUID = re.compile(r"^[0-9A-Fa-f-]{36}$")


def clean_card(c) -> dict | None:
    """The fields a card may carry, checked; None when it isn't one."""
    if not isinstance(c, dict):
        return None
    cid, start, end = c.get("id"), c.get("start"), c.get("end")
    activity, category = c.get("activity"), c.get("category")
    if not (isinstance(cid, str) and CARD_ID.match(cid)):
        return None
    if not all(isinstance(t, (int, float)) and not isinstance(t, bool) for t in (start, end)) or not 0 < end - start <= 86400:
        return None
    if not (isinstance(activity, str) and 0 < len(activity.strip()) <= 120) or not (isinstance(category, str) and len(category) <= 120):
        return None
    out = {"id": cid, "start": float(start), "end": float(end), "activity": activity.strip(), "category": category}
    focus, conf, task = c.get("focus"), c.get("confidence"), c.get("task")
    if focus in FOCUS:
        out["focus"] = focus
    if isinstance(conf, (int, float)) and not isinstance(conf, bool) and 0 <= conf <= 1:
        out["confidence"] = float(conf)
    if isinstance(task, str) and UUID.match(task):
        out["task"] = task
    return out


DETAIL_KINDS = {"written", "problems", "test", "project", "reading", "other"}


def clean_details(body) -> dict | None:
    """Task details answered on the Board (v2.1 §4.3): `{taskId, details: {kind, units?, …}}`, checked."""
    if not isinstance(body, dict) or not isinstance(body.get("taskId"), str) or not UUID.match(body["taskId"]):
        return None
    d = body.get("details")
    if not isinstance(d, dict) or d.get("kind") not in DETAIL_KINDS:
        return None
    out = {"kind": d["kind"]}
    for k, top in (("units", 10000), ("difficulty", 3), ("readiness", 5), ("sources", 100)):
        v = d.get(k)
        if isinstance(v, int) and not isinstance(v, bool) and 0 < v <= top:
            out[k] = v
    if isinstance(d.get("final"), bool):
        out["final"] = d["final"]
    for k in ("covers", "note"):
        if isinstance(d.get(k), str) and d[k].strip():
            out[k] = d[k].strip()[:300]
    return {"taskId": body["taskId"], "details": out}


class Desk:
    MAX_CARDS_BODY = 256 << 10
    MAX_CARDS = 200
    MAX_DAY_BODY = 256 << 10
    KEEP_SECONDS = 14 * 86400

    def __init__(self, data_dir: Path):
        self.lock = threading.Lock()
        self.db = sqlite3.connect(str(data_dir / "desk.db"), check_same_thread=False, isolation_level=None)
        self.db.executescript("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS cards (seq INTEGER PRIMARY KEY AUTOINCREMENT, owner TEXT, id TEXT, at REAL, body TEXT);
            CREATE UNIQUE INDEX IF NOT EXISTS cards_id ON cards (owner, id);
            CREATE TABLE IF NOT EXISTS days (owner TEXT PRIMARY KEY, at REAL, body TEXT);
            CREATE TABLE IF NOT EXISTS details (seq INTEGER PRIMARY KEY AUTOINCREMENT, owner TEXT, at REAL, body TEXT);
        """)

    def add_details(self, owner: str, answer: dict) -> None:
        with self.lock:
            self.db.execute("DELETE FROM details WHERE at < ?", (time.time() - self.KEEP_SECONDS,))
            self.db.execute("INSERT INTO details (owner, at, body) VALUES (?, ?, ?)", (owner, time.time(), json.dumps(answer)))

    def details_since(self, owner: str, after: int) -> tuple[list[dict], int]:
        with self.lock:
            rows = self.db.execute("SELECT seq, body FROM details WHERE owner = ? AND seq > ? ORDER BY seq LIMIT 200",
                                   (owner, after)).fetchall()
        return [json.loads(b) for _, b in rows], (rows[-1][0] if rows else after)

    def add(self, owner: str, cards: list[dict]) -> int:
        """Stores cleaned cards; a card sent again (a stretch that grew) replaces the old one and is pulled again."""
        now = time.time()
        with self.lock:
            self.db.execute("DELETE FROM cards WHERE at < ?", (now - self.KEEP_SECONDS,))
            for c in cards:
                self.db.execute("DELETE FROM cards WHERE owner = ? AND id = ?", (owner, c["id"]))
                self.db.execute("INSERT INTO cards (owner, id, at, body) VALUES (?, ?, ?, ?)", (owner, c["id"], now, json.dumps(c)))
        return len(cards)

    def since(self, owner: str, after: int) -> tuple[list[dict], int]:
        with self.lock:
            rows = self.db.execute("SELECT seq, body FROM cards WHERE owner = ? AND seq > ? ORDER BY seq LIMIT 500",
                                   (owner, after)).fetchall()
        return [json.loads(b) for _, b in rows], (rows[-1][0] if rows else after)

    def put_day(self, owner: str, day: dict) -> None:
        with self.lock:
            self.db.execute("INSERT OR REPLACE INTO days VALUES (?, ?, ?)", (owner, time.time(), json.dumps(day)))

    def day(self, owner: str) -> dict | None:
        with self.lock:
            row = self.db.execute("SELECT at, body FROM days WHERE owner = ?", (owner,)).fetchone()
        return {**json.loads(row[1]), "postedAt": row[0]} if row else None
