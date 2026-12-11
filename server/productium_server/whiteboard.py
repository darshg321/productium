"""v1.8 Whiteboard: one persistent Excalidraw canvas per device key, synced between the web page and the phone.

Elements merge one by one the way Excalidraw reconciles them (higher `version` wins, ties go to the lower
`versionNonce`); a losing edit to an element that changed since the client last saw it is kept in `conflicts`, never
dropped. Every accepted change bumps the board's revision, so clients pull only what changed (`since`). Pasted images
are stored by Excalidraw file id with their SHA-256; the same id with different bytes is refused. Checkpoints keep whole
scenes; nothing expires on its own. Task approvals are queued operations the phone applies and answers.

Browsers never hold the API key: the phone asks for a one-use pairing code, the browser trades it for a session
token (stored as SHA-256, revocable).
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
    MAX_ELEMENTS_PER_PUSH = 2000
    MAX_ELEMENT_BYTES = 64 << 10
    MAX_FILE_BYTES = 12 << 20
    PAIRING_SECONDS = 600

    def __init__(self, root: Path):
        self.files = root / "whiteboard-files"
        self.files.mkdir(parents=True, exist_ok=True, mode=0o700)
        self._lock = threading.Lock()
        self.db = sqlite3.connect(root / "whiteboard.db", check_same_thread=False)
        self.db.executescript("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS boards (owner TEXT PRIMARY KEY, rev INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS elements (owner TEXT, id TEXT, rev INTEGER, body TEXT, PRIMARY KEY (owner, id));
            CREATE TABLE IF NOT EXISTS conflicts (owner TEXT, id TEXT, at REAL, body TEXT);
            CREATE TABLE IF NOT EXISTS pushes (owner TEXT, op TEXT, rev INTEGER, PRIMARY KEY (owner, op));
            CREATE TABLE IF NOT EXISTS files (owner TEXT, id TEXT, mime TEXT, sha256 TEXT, bytes INTEGER, at REAL,
                                              PRIMARY KEY (owner, id));
            CREATE TABLE IF NOT EXISTS checkpoints (owner TEXT, rev INTEGER, at REAL, body TEXT);
            CREATE TABLE IF NOT EXISTS views (owner TEXT, client TEXT, body TEXT, PRIMARY KEY (owner, client));
            CREATE TABLE IF NOT EXISTS pairing (code TEXT PRIMARY KEY, owner TEXT, expires REAL);
            CREATE TABLE IF NOT EXISTS sessions (token TEXT PRIMARY KEY, id TEXT, owner TEXT, label TEXT, at REAL,
                                                 seen REAL, revoked INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS ops (owner TEXT, id TEXT, at REAL, body TEXT, status TEXT, result TEXT,
                                            PRIMARY KEY (owner, id));
        """)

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
        token, sid = secrets.token_urlsafe(32), secrets.token_hex(8)
        self.db.execute("INSERT INTO sessions (token, id, owner, label, at, seen) VALUES (?, ?, ?, ?, ?, ?)",
                        (_hash(token), sid, owner, label[:60], time.time(), time.time()))
        return token, sid

    def owner_of(self, token: str) -> str | None:
        if not token or len(token) > 200:
            return None
        with self._lock, self.db:
            row = self.db.execute("SELECT owner FROM sessions WHERE token = ? AND revoked = 0", (_hash(token),)).fetchone()
            if row:
                self.db.execute("UPDATE sessions SET seen = ? WHERE token = ?", (time.time(), _hash(token)))
        return row[0] if row else None

    def sessions(self, owner: str) -> list[dict]:
        rows = self.db.execute("SELECT id, label, at, seen FROM sessions WHERE owner = ? AND revoked = 0 ORDER BY at",
                               (owner,)).fetchall()
        return [{"id": r[0], "label": r[1], "at": r[2], "seen": r[3]} for r in rows]

    def revoke(self, owner: str, sid: str) -> bool:
        with self._lock, self.db:
            return self.db.execute("UPDATE sessions SET revoked = 1 WHERE owner = ? AND id = ?", (owner, sid)).rowcount > 0

    # ----- the scene -----

    def rev(self, owner: str) -> int:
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
        return {"rev": rev, "accepted": accepted, "rejected": rejected}

    def pull(self, owner: str, since: int) -> dict:
        rows = self.db.execute("SELECT body FROM elements WHERE owner = ? AND rev > ? ORDER BY rev", (owner, since)).fetchall()
        return {"rev": self.rev(owner), "elements": [json.loads(r[0]) for r in rows]}

    def conflicts(self, owner: str) -> list[dict]:
        rows = self.db.execute("SELECT id, at, body FROM conflicts WHERE owner = ? ORDER BY at", (owner,)).fetchall()
        return [{"id": r[0], "at": r[1], "element": json.loads(r[2])} for r in rows]

    def search(self, owner: str, q: str) -> list[dict]:
        """Elements whose text (or linked task's title) contains every word."""
        words = [w for w in q.lower().split() if w]
        out = []
        for (body,) in self.db.execute("SELECT body FROM elements WHERE owner = ?", (owner,)):
            e = json.loads(body)
            if e.get("isDeleted"):
                continue
            hay = " ".join(str(x) for x in [e.get("text", ""), (e.get("customData") or {}).get("taskTitle", "")]).lower()
            if words and all(w in hay for w in words):
                out.append({"id": e["id"], "text": e.get("text", ""), "x": e.get("x", 0), "y": e.get("y", 0)})
        return out[:50]

    def set_view(self, owner: str, client: str, view: dict) -> None:
        with self._lock, self.db:
            self.db.execute("INSERT OR REPLACE INTO views VALUES (?, ?, ?)", (owner, client[:64], json.dumps(view)[:4096]))

    def view(self, owner: str, client: str) -> dict | None:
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

    def get_file(self, owner: str, fid: str) -> tuple[str, bytes] | None:
        row = self.db.execute("SELECT mime, sha256 FROM files WHERE owner = ? AND id = ?", (owner, fid)).fetchone()
        if not row:
            return None
        data = self._file_path(owner, fid).read_bytes()
        if hashlib.sha256(data).hexdigest() != row[1]:
            raise OSError(f"file {fid} failed its integrity check")
        return row[0], data

    def file_list(self, owner: str) -> list[dict]:
        rows = self.db.execute("SELECT id, mime, sha256, bytes, at FROM files WHERE owner = ? ORDER BY at", (owner,)).fetchall()
        return [{"id": r[0], "mimeType": r[1], "sha256": r[2], "bytes": r[3], "at": r[4]} for r in rows]

    # ----- checkpoints, export, delete -----

    def checkpoint(self, owner: str) -> int:
        scene = self.export(owner)
        with self._lock, self.db:
            self.db.execute("INSERT INTO checkpoints VALUES (?, ?, ?, ?)", (owner, scene["rev"], time.time(), json.dumps(scene)))
        return scene["rev"]

    def checkpoints(self, owner: str) -> list[dict]:
        rows = self.db.execute("SELECT rev, at FROM checkpoints WHERE owner = ? ORDER BY at DESC", (owner,)).fetchall()
        return [{"rev": r[0], "at": r[1]} for r in rows]

    def export(self, owner: str) -> dict:
        rows = self.db.execute("SELECT body FROM elements WHERE owner = ? ORDER BY rev", (owner,)).fetchall()
        return {"type": "excalidraw", "version": 2, "source": "productium", "rev": self.rev(owner),
                "elements": [json.loads(r[0]) for r in rows], "files": self.file_list(owner)}

    def delete(self, owner: str) -> None:
        with self._lock, self.db:
            for table in ("boards", "elements", "conflicts", "pushes", "files", "checkpoints", "views", "ops"):
                self.db.execute(f"DELETE FROM {table} WHERE owner = ?", (owner,))
            folder = self.files / owner
            if folder.is_dir():
                for p in folder.iterdir():
                    p.unlink()
                folder.rmdir()

    # ----- task approvals (web or phone → the phone's planner → back) -----

    def add_op(self, owner: str, op: dict) -> dict | None:
        with self._lock, self.db:
            row = self.db.execute("SELECT body, status, result FROM ops WHERE owner = ? AND id = ?", (owner, op["id"])).fetchone()
            if row:
                return {**json.loads(row[0]), "status": row[1], "result": json.loads(row[2]) if row[2] else None}
            elements = []
            versions = op.pop("versions", {})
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
            files = list(dict.fromkeys(e["fileId"] for e in elements if e.get("type") == "image"
                                       and isinstance(e.get("fileId"), str) and FILE_ID.fullmatch(e["fileId"])))[:20]
            if any(not self.db.execute("SELECT 1 FROM files WHERE owner = ? AND id = ?", (owner, f)).fetchone() for f in files):
                return None
            if not text.strip() and not files:
                return None
            at = time.time()
            op = {**op, "text": text[:20000], "fileIds": files, "submittedAt": at}
            self.db.execute("INSERT INTO ops VALUES (?, ?, ?, ?, 'pending', NULL)", (owner, op["id"], at, json.dumps(op)))
        return {**op, "status": "pending", "result": None}

    def ops(self, owner: str, status: str | None) -> list[dict]:
        q = "SELECT body, status, result FROM ops WHERE owner = ?" + (" AND status = ?" if status else "") + " ORDER BY at"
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


def clean_element(e) -> dict | None:
    if not isinstance(e, dict) or not isinstance(e.get("id"), str) or not ELEMENT_ID.match(e["id"]):
        return None
    if not isinstance(e.get("version", 0), int) or not isinstance(e.get("versionNonce", 0), int):
        return None
    if len(json.dumps(e)) > Whiteboard.MAX_ELEMENT_BYTES:
        return None
    return e


def clean_op(o) -> dict | None:
    """A task approval: create a task from the selection, or attach it to one."""
    if not isinstance(o, dict) or not isinstance(o.get("id"), str) or not OP_ID.match(o["id"]):
        return None
    if o.get("kind") not in ("create_task", "attach", "refine"):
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
    return out
