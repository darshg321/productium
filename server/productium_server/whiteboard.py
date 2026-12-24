"""v1.8 Whiteboard: one persistent Excalidraw canvas per device key, synced between the web page and the phone.

Elements merge one by one the way Excalidraw reconciles them (higher `version` wins, ties go to the lower
`versionNonce`); a losing edit to an element that changed since the client last saw it is kept in `conflicts`, never
dropped (it stays in the database for repair by hand). Every accepted change bumps the board's revision, so clients
pull only what changed (`since`). Pasted images are stored by Excalidraw file id with their SHA-256; the same id with
different bytes is refused. Task approvals are queued operations the phone applies and answers. Old push receipts, answered approvals and kept
conflicts are pruned (`prune`); the scene and its images never expire.

The board is a braindump: text and pictures left alone for `NOTE_SETTLES` seconds become `note` operations by themselves
(`collect`), which the phone reads into the app without asking. `noted` remembers what each element said when it was
sent, for good, so nothing is sent twice and an edit goes with what it said before. The page sends handwriting itself.

Browsers never hold the API key: the phone asks for a one-use pairing code, the browser trades it for a session
token (stored as SHA-256, revocable; it lapses after `defaults.WB_SESSION_IDLE_DAYS` unseen).
"""
from __future__ import annotations

import hashlib
import json
import re
import secrets
import sqlite3
import threading
import time
from pathlib import Path

from . import defaults

FILE_ID = re.compile(r"^[A-Za-z0-9_-]{8,128}$")
OP_ID = re.compile(r"^[A-Za-z0-9_-]{8,64}$")
ELEMENT_ID = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
MIME = re.compile(r"^image/(png|jpeg|gif|webp|svg\+xml)$")
CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"


def _hash(s: str) -> str:
    return hashlib.sha256(s.encode()).hexdigest()


def _wins(new: dict, old: dict) -> bool:
    """Excalidraw's rule: the higher version, then the lower versionNonce."""
    nv, ov = int(new.get("version", 0)), int(old.get("version", 0))
    if nv != ov:
        return nv > ov
    return int(new.get("versionNonce", 0)) < int(old.get("versionNonce", 0))


class Whiteboard:
    MAX_ELEMENTS_PER_PUSH, MAX_ELEMENT_BYTES = defaults.WB_ELEMENTS_PER_PUSH, defaults.WB_ELEMENT_BYTES
    MAX_FILE_BYTES, MAX_PUSH_BYTES = defaults.WB_FILE_BYTES, defaults.WB_PUSH_BYTES
    MAX_OP_BODY, MAX_SMALL_BODY, MAX_SESSION_BODY = 64 << 10, 4096, 1024
    PAIRING_SECONDS = 600
    SEEN_EVERY = 300
    KEEP_PUSHES = 1000
    KEEP_SETTLED_DAYS = 30
    SESSION_IDLE_SECONDS = defaults.WB_SESSION_IDLE_DAYS * 86400
    NOTE_SETTLES = 20
    NOTES_AT_ONCE = 50

    def __init__(self, root: Path):
        self.files = root / "whiteboard-files"
        self.files.mkdir(parents=True, exist_ok=True, mode=0o700)
        # The app runs these in worker threads (`asyncio.to_thread`): one connection, one lock, reads included.
        self._lock = threading.RLock()
        self.db = sqlite3.connect(root / "whiteboard.db", check_same_thread=False)
        fresh_notes = not self.db.execute("SELECT 1 FROM sqlite_master WHERE name = 'noted'").fetchone()
        self.db.executescript("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS noted (owner TEXT, element TEXT, said TEXT, PRIMARY KEY (owner, element));
            CREATE TABLE IF NOT EXISTS boards (owner TEXT PRIMARY KEY, rev INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS elements (owner TEXT, id TEXT, rev INTEGER, body TEXT, PRIMARY KEY (owner, id));
            CREATE TABLE IF NOT EXISTS conflicts (owner TEXT, id TEXT, at REAL, body TEXT);
            CREATE TABLE IF NOT EXISTS pushes (owner TEXT, op TEXT, rev INTEGER, PRIMARY KEY (owner, op));
            CREATE TABLE IF NOT EXISTS files (owner TEXT, id TEXT, mime TEXT, sha256 TEXT, bytes INTEGER, at REAL,
                                              PRIMARY KEY (owner, id));
            CREATE TABLE IF NOT EXISTS views (owner TEXT, client TEXT, body TEXT, PRIMARY KEY (owner, client));
            CREATE TABLE IF NOT EXISTS pairing (code TEXT PRIMARY KEY, owner TEXT, expires REAL);
            CREATE TABLE IF NOT EXISTS sessions (token TEXT PRIMARY KEY, id TEXT, owner TEXT, label TEXT, at REAL,
                                                 seen REAL, revoked INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS ops (owner TEXT, id TEXT, at REAL, body TEXT, status TEXT, result TEXT,
                                            PRIMARY KEY (owner, id));
        """)
        self._quiet: dict[str, int] = {}  # the revision `collect` last found nothing left to wait for, per owner
        if fresh_notes:
            # What was on a board before notes went to the phone by themselves stays where it is.
            with self.db:
                for owner, eid, body in self.db.execute("SELECT owner, id, body FROM elements").fetchall():
                    self.db.execute("INSERT INTO noted VALUES (?, ?, ?)", (owner, eid, said(json.loads(body))))

    # ----- pairing and sessions -----

    def pair(self, owner: str) -> str:
        code = "".join(secrets.choice(CODE_ALPHABET) for _ in range(8))
        with self._lock, self.db:
            self.db.execute("DELETE FROM pairing WHERE expires < ?", (time.time(),))
            self.db.execute("INSERT INTO pairing VALUES (?, ?, ?)", (_hash(code), owner, time.time() + self.PAIRING_SECONDS))
        return code

    def redeem(self, code: str, label: str) -> tuple[str, str] | None:
        """A one-use code for a session token (returned once) and its id."""
        code = re.sub(r"[^A-Z0-9]", "", code.upper())
        with self._lock, self.db:
            row = self.db.execute("SELECT owner, expires FROM pairing WHERE code = ?", (_hash(code),)).fetchone()
            self.db.execute("DELETE FROM pairing WHERE code = ?", (_hash(code),))
            if not row or row[1] < time.time():
                return None
            return self._session(row[0], label)

    def session_for(self, owner: str, label: str) -> tuple[str, str]:
        with self._lock, self.db:
            return self._session(owner, label)

    def _session(self, owner: str, label: str) -> tuple[str, str]:
        self.db.execute("DELETE FROM sessions WHERE revoked = 1 OR seen < ?", (time.time() - self.SESSION_IDLE_SECONDS,))
        token, sid = secrets.token_urlsafe(32), secrets.token_hex(8)
        self.db.execute("INSERT INTO sessions (token, id, owner, label, at, seen) VALUES (?, ?, ?, ?, ?, ?)",
                        (_hash(token), sid, owner, label[:60], time.time(), time.time()))
        return token, sid

    def owner_of(self, token: str) -> str | None:
        if not token or len(token) > 200:
            return None
        with self._lock, self.db:
            row = self.db.execute("SELECT owner, seen FROM sessions WHERE token = ? AND revoked = 0 AND seen >= ?",
                                  (_hash(token), time.time() - self.SESSION_IDLE_SECONDS)).fetchone()
            # Every request asks; writing `seen` each time would wear the Pi's SD card, so at most every SEEN_EVERY.
            if row and time.time() - (row[1] or 0) > self.SEEN_EVERY:
                self.db.execute("UPDATE sessions SET seen = ? WHERE token = ?", (time.time(), _hash(token)))
        return row[0] if row else None

    def sessions(self, owner: str) -> list[dict]:
        with self._lock:
            rows = self.db.execute("SELECT id, label, at, seen FROM sessions WHERE owner = ? AND revoked = 0 AND seen >= ? "
                                   "ORDER BY at", (owner, time.time() - self.SESSION_IDLE_SECONDS)).fetchall()
        return [{"id": r[0], "label": r[1], "at": r[2], "seen": r[3]} for r in rows]

    def revoke(self, owner: str, sid: str) -> bool:
        with self._lock, self.db:
            return self.db.execute("UPDATE sessions SET revoked = 1 WHERE owner = ? AND id = ?", (owner, sid)).rowcount > 0

    # ----- the scene -----

    def rev(self, owner: str) -> int:
        with self._lock:
            row = self.db.execute("SELECT rev FROM boards WHERE owner = ?", (owner,)).fetchone()
        return row[0] if row else 0

    def push(self, owner: str, op: str, elements: list[dict], seen: dict[str, int]) -> dict:
        """Merges `elements`. `seen` is each element's version when the client last pulled it: a losing edit made on
        top of an older version is a real conflict and is kept. Retrying the same `op` returns the same result."""
        with self._lock, self.db:
            done = self.db.execute("SELECT rev FROM pushes WHERE owner = ? AND op = ?", (owner, op)).fetchone()
            if done:
                return {"rev": done[0], "accepted": [], "rejected": [], "repeat": True}
            rev = self.rev(owner)
            accepted, rejected = [], []
            for e in elements:
                eid = e["id"]
                row = self.db.execute("SELECT body FROM elements WHERE owner = ? AND id = ?", (owner, eid)).fetchone()
                old = json.loads(row[0]) if row else None
                if old is None or _wins(e, old):
                    rev += 1
                    self.db.execute("INSERT OR REPLACE INTO elements VALUES (?, ?, ?, ?)", (owner, eid, rev, json.dumps(e)))
                    accepted.append(eid)
                else:
                    if e != old and int(seen.get(eid, old.get("version", 0))) < int(old.get("version", 0)):
                        self.db.execute("INSERT INTO conflicts VALUES (?, ?, ?, ?)", (owner, eid, time.time(), json.dumps(e)))
                    rejected.append(eid)
            self.db.execute("INSERT INTO boards VALUES (?, ?) ON CONFLICT(owner) DO UPDATE SET rev = excluded.rev", (owner, rev))
            self.db.execute("INSERT INTO pushes VALUES (?, ?, ?)", (owner, op, rev))
            self._prune(owner)
        return {"rev": rev, "accepted": accepted, "rejected": rejected}

    def _prune(self, owner: str) -> None:
        """Push receipts only guard retries of recent pushes; answered approvals and kept conflicts age out."""
        self.db.execute("""DELETE FROM pushes WHERE owner = ? AND rev < (SELECT MIN(rev) FROM
                           (SELECT rev FROM pushes WHERE owner = ? ORDER BY rev DESC LIMIT ?))""", (owner, owner, self.KEEP_PUSHES))
        cutoff = time.time() - self.KEEP_SETTLED_DAYS * 86400
        self.db.execute("DELETE FROM ops WHERE owner = ? AND status != 'pending' AND at < ?", (owner, cutoff))
        self.db.execute("DELETE FROM conflicts WHERE owner = ? AND at < ?", (owner, cutoff))

    def pull(self, owner: str, since: int) -> dict:
        with self._lock:
            rows = self.db.execute("SELECT body FROM elements WHERE owner = ? AND rev > ? ORDER BY rev", (owner, since)).fetchall()
            return {"rev": self.rev(owner), "elements": [json.loads(r[0]) for r in rows]}

    def set_view(self, owner: str, client: str, view: dict) -> None:
        with self._lock, self.db:
            self.db.execute("INSERT OR REPLACE INTO views VALUES (?, ?, ?)", (owner, client[:64], json.dumps(view)[:4096]))

    def view(self, owner: str, client: str) -> dict | None:
        with self._lock:
            row = self.db.execute("SELECT body FROM views WHERE owner = ? AND client = ?", (owner, client[:64])).fetchone()
        return json.loads(row[0]) if row else None

    # ----- pasted images -----

    def _file_path(self, owner: str, fid: str) -> Path:
        return self.files / owner / fid

    def put_file(self, owner: str, fid: str, mime: str, data: bytes) -> str:
        """'stored', 'same' (already there) or 'different' (the id is taken by other bytes)."""
        digest = hashlib.sha256(data).hexdigest()
        with self._lock, self.db:
            row = self.db.execute("SELECT sha256 FROM files WHERE owner = ? AND id = ?", (owner, fid)).fetchone()
            if row:
                return "same" if row[0] == digest else "different"
            path = self._file_path(owner, fid)
            path.parent.mkdir(exist_ok=True, mode=0o700)
            tmp = path.with_suffix(".tmp")
            tmp.write_bytes(data)
            tmp.replace(path)
            self.db.execute("INSERT INTO files VALUES (?, ?, ?, ?, ?, ?)", (owner, fid, mime, digest, len(data), time.time()))
        return "stored"

    def file_info(self, owner: str, fid: str) -> tuple[str, str] | None:
        """(mime, sha256) of a stored image, without reading it."""
        with self._lock:
            return self.db.execute("SELECT mime, sha256 FROM files WHERE owner = ? AND id = ?", (owner, fid)).fetchone()

    def get_file(self, owner: str, fid: str) -> tuple[str, bytes] | None:
        row = self.file_info(owner, fid)
        if not row:
            return None
        data = self._file_path(owner, fid).read_bytes()
        if hashlib.sha256(data).hexdigest() != row[1]:
            raise OSError(f"file {fid} failed its integrity check")
        return row[0], data

    # ----- task approvals (web or phone → the phone's planner → back) -----

    def collect(self, owner: str, now: float | None = None) -> None:
        """Queues what's new on the board: a note per text or picture that's settled and says something it didn't when
        it was last sent. A waiting note follows its element: edited, it's replaced; deleted, it's dropped."""
        now = now or time.time()
        with self._lock, self.db:
            rev = self.rev(owner)
            if self._quiet.get(owner) == rev:
                return
            sent = dict(self.db.execute("SELECT element, said FROM noted WHERE owner = ?", (owner,)).fetchall())
            waiting = {json.loads(b)["elementIds"][0]: (i, json.loads(b)) for i, b in self.db.execute(
                "SELECT id, body FROM ops WHERE owner = ? AND status = 'pending' AND json_extract(body, '$.kind') = 'note' "
                "AND json_array_length(body, '$.elementIds') = 1", (owner,)).fetchall()}
            made, later = 0, False
            for (body,) in self.db.execute("SELECT body FROM elements WHERE owner = ? ORDER BY rev", (owner,)).fetchall():
                e = json.loads(body)
                eid, words = e["id"], said(e)
                if e.get("isDeleted"):
                    if eid in waiting:
                        self.db.execute("DELETE FROM ops WHERE owner = ? AND id = ?", (owner, waiting[eid][0]))
                        self.db.execute("DELETE FROM noted WHERE owner = ? AND element = ?", (owner, eid))
                    continue
                if e.get("type") not in ("text", "image") or not words or sent.get(eid) == words:
                    continue
                if e["type"] == "image" and not self.file_info(owner, words):
                    later = True
                    continue
                touched = e.get("updated")
                if made >= self.NOTES_AT_ONCE or (type(touched) in (int, float) and 0 <= now - touched / 1000 < self.NOTE_SETTLES):
                    later = True
                    continue
                self._note(owner, eid, e, sent.get(eid), waiting.get(eid), now)
                made += 1
            if not later:
                self._quiet[owner] = rev

    def _note(self, owner: str, eid: str, e: dict, before: str | None, waiting: tuple[str, dict] | None, now: float) -> dict:
        words = said(e)
        op = {"id": "note-" + _hash(f"{eid}:{words}:{now}")[:40], "kind": "note", "elementIds": [eid],
              "text": words[:20000] if e["type"] == "text" else "", "fileIds": [words] if e["type"] == "image" else [], "submittedAt": now}
        if waiting:
            # Never read by the phone, so what it said before that is still what the phone knows.
            self.db.execute("DELETE FROM ops WHERE owner = ? AND id = ?", (owner, waiting[0]))
            before = waiting[1].get("was")
        if before and e["type"] == "text":
            op["was"] = before[:20000]
        self.db.execute("INSERT OR REPLACE INTO ops VALUES (?, ?, ?, ?, 'pending', NULL)", (owner, op["id"], now, json.dumps(op)))
        self.db.execute("INSERT OR REPLACE INTO noted VALUES (?, ?, ?)", (owner, eid, words))
        return op

    def send_now(self, owner: str, eid: str) -> bool:
        """A note you finished (Return, not a pause in typing): queued at once. False when there's nothing new to send."""
        with self._lock, self.db:
            row = self.db.execute("SELECT body FROM elements WHERE owner = ? AND id = ?", (owner, eid)).fetchone()
            e = json.loads(row[0]) if row else {}
            words = said(e) if e.get("type") in ("text", "image") and not e.get("isDeleted") else ""
            before = self.db.execute("SELECT said FROM noted WHERE owner = ? AND element = ?", (owner, eid)).fetchone()
            if not words or (before and before[0] == words) or (e["type"] == "image" and not self.file_info(owner, words)):
                return False
            waiting = self.db.execute("SELECT id, body FROM ops WHERE owner = ? AND status = 'pending' AND json_extract(body, '$.kind') = 'note' "
                                      "AND json_extract(body, '$.elementIds[0]') = ?", (owner, eid)).fetchone()
            self._note(owner, eid, e, before[0] if before else None, (waiting[0], json.loads(waiting[1])) if waiting else None, time.time())
            return True

    def inked(self, owner: str) -> list[str]:
        """Handwriting and drawings already sent (or older than notes): the page sends the rest."""
        with self._lock:
            return [r[0] for r in self.db.execute("SELECT element FROM noted WHERE owner = ? AND said = ?", (owner, INK)).fetchall()]

    def add_op(self, owner: str, op: dict) -> dict | None:
        with self._lock, self.db:
            row = self.db.execute("SELECT body, status, result FROM ops WHERE owner = ? AND id = ?", (owner, op["id"])).fetchone()
            if row and row[1] == "failed":
                # Sending a failed approval again is a retry, not a repeat of the answer.
                self.db.execute("DELETE FROM ops WHERE owner = ? AND id = ?", (owner, op["id"]))
            elif row:
                return {**json.loads(row[0]), "status": row[1], "result": json.loads(row[2]) if row[2] else None}
            elements = []
            versions = op.pop("versions", {})
            ink = op.pop("inkFileIds", [])
            for eid in op["elementIds"]:
                found = self.db.execute("SELECT body FROM elements WHERE owner = ? AND id = ?", (owner, eid)).fetchone()
                if not found:
                    return None
                element = json.loads(found[0])
                version = [element.get("version"), element.get("versionNonce")]
                if element.get("isDeleted") or (versions and versions.get(eid) != version):
                    return None
                elements.append(element)
            text = "\n".join(e.get("text", "") for e in elements if e.get("type") == "text" and isinstance(e.get("text"), str))
            files = list(dict.fromkeys([e["fileId"] for e in elements if e.get("type") == "image"
                                        and isinstance(e.get("fileId"), str) and FILE_ID.fullmatch(e["fileId"])] + ink))[:20]
            if any(not self.db.execute("SELECT 1 FROM files WHERE owner = ? AND id = ?", (owner, f)).fetchone() for f in files):
                return None
            if not text.strip() and not files:
                return None
            at = time.time()
            op = {**op, "text": text[:20000], "fileIds": files, "submittedAt": at}
            self.db.execute("INSERT INTO ops VALUES (?, ?, ?, ?, 'pending', NULL)", (owner, op["id"], at, json.dumps(op)))
            # Sent by hand (a task, a note of handwriting): it doesn't go again by itself.
            self.db.executemany("INSERT OR REPLACE INTO noted VALUES (?, ?, ?)", [(owner, e["id"], said(e)) for e in elements])
        return {**op, "status": "pending", "result": None}

    def ops(self, owner: str, status: str | None, notes: bool = False) -> list[dict]:
        """`notes`: with the board's notes, for an app or page that knows them (older ones would fail on the kind)."""
        if notes:
            self.collect(owner)
        q = ("SELECT body, status, result FROM ops WHERE owner = ?" + (" AND status = ?" if status else "")
             + ("" if notes else " AND json_extract(body, '$.kind') != 'note'") + " ORDER BY at")
        with self._lock:
            rows = self.db.execute(q, (owner, status) if status else (owner,)).fetchall()
        return [{**json.loads(b), "status": s, "result": json.loads(r) if r else None} for b, s, r in rows]

    def answer_op(self, owner: str, oid: str, status: str, result: dict) -> bool:
        with self._lock, self.db:
            row = self.db.execute("SELECT status, result FROM ops WHERE owner = ? AND id = ?", (owner, oid)).fetchone()
            if not row:
                return False
            if row[0] != "pending":
                return row[0] == status and row[1] is not None and json.loads(row[1]) == result
            self.db.execute("UPDATE ops SET status = ?, result = ? WHERE owner = ? AND id = ?",
                            (status, json.dumps(result), owner, oid))
            return True


INK = "ink"


def said(e: dict) -> str:
    """What an element says, to tell an edit from a move: its words, its picture's id, or `INK` for anything drawn."""
    if e.get("type") == "text":
        words = e.get("originalText") or e.get("text")  # `text` has the line breaks wrapping put in
        return words.strip() if isinstance(words, str) else ""
    if e.get("type") == "image":
        return e["fileId"] if isinstance(e.get("fileId"), str) and FILE_ID.fullmatch(e["fileId"]) else ""
    return INK


def element_bytes(e: dict) -> int:
    """An element's size as the page measures it: compact UTF-8 JSON."""
    return len(json.dumps(e, ensure_ascii=False, separators=(",", ":")).encode())


def element_problem(e) -> str | None:
    """Why a pushed element can't be kept ("bad element", "too big"), or None when it can."""
    if not isinstance(e, dict) or not isinstance(e.get("id"), str) or not ELEMENT_ID.match(e["id"]):
        return "bad element"
    if not isinstance(e.get("version", 0), int) or not isinstance(e.get("versionNonce", 0), int):
        return "bad element"
    if element_bytes(e) > Whiteboard.MAX_ELEMENT_BYTES:
        return "too big"
    return None


def clean_op(o) -> dict | None:
    """A task approval (create a task from the selection, or attach it to one), or handwriting as a note."""
    if not isinstance(o, dict) or not isinstance(o.get("id"), str) or not OP_ID.match(o["id"]):
        return None
    if o.get("kind") not in ("create_task", "attach", "refine", "note"):
        return None
    ids = o.get("elementIds")
    if not isinstance(ids, list) or not ids or len(ids) > 500 or not all(isinstance(i, str) and ELEMENT_ID.match(i) for i in ids):
        return None
    out = {"id": o["id"], "kind": o["kind"], "elementIds": list(dict.fromkeys(ids))}
    versions = o.get("versions")
    if versions is not None:
        if not isinstance(versions, dict) or set(versions) != set(ids) or not all(
            isinstance(v, list) and len(v) == 2 and all(type(n) is int for n in v) for v in versions.values()
        ):
            return None
        out["versions"] = versions
    if o["kind"] == "attach":
        target = {k: o[k] for k in ("taskId", "taskName") if isinstance(o.get(k), str) and 0 < len(o[k]) <= 200}
        out.update(target)
    # v2.1 §13 Q2: handwriting in the selection, drawn as a picture by the page and uploaded first.
    ink = o.get("inkFileIds")
    if ink is not None:
        if not isinstance(ink, list) or len(ink) > 4 or not all(isinstance(f, str) and FILE_ID.fullmatch(f) for f in ink):
            return None
        out["inkFileIds"] = list(dict.fromkeys(ink))
    return out
