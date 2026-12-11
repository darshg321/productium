"""The leaderboard's rows (one SQLite table). Same rules as the Cloudflare Worker it replaces: a group is a random
id anyone with the invite can read; each member writes only their own row (the first write sets its key, stored as
SHA-256); rows expire 60 days after their last write."""
from __future__ import annotations

import json
import re
import sqlite3
import threading
import time
from pathlib import Path

ID = re.compile(r"^[A-Za-z0-9_-]{8,64}$")
DAY = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def _int(v, lo: int, hi: int) -> int | None:
    if isinstance(v, bool) or not isinstance(v, (int, float)) or v != v or v in (float("inf"), float("-inf")):
        return None
    return max(lo, min(hi, round(v)))


def clean(p) -> dict | None:
    """Only known fields, clamped; None when the body isn't a valid post."""
    if not isinstance(p, dict) or not isinstance(p.get("name"), str) or not isinstance(p.get("days"), list):
        return None
    name = p["name"].strip()[:40]
    if not name:
        return None
    days = []
    for d in p["days"][-Board.MAX_DAYS:]:
        if not isinstance(d, dict) or not isinstance(d.get("d"), str) or not DAY.match(d["d"]):
            return None
        row = {"d": d["d"], "score": _int(d.get("score"), 0, 100), "tracked": _int(d.get("tracked"), 0, 100),
               "work": _int(d.get("work"), 0, 1440), "met": _int(d.get("met"), 0, 50),
               "missed": _int(d.get("missed"), 0, 50), "scroll": _int(d.get("scroll"), 0, 1440)}
        if any(v is None for v in row.values()):
            return None
        days.append(row)
    usual = None if p.get("usual") is None else _int(p.get("usual"), 0, 100)
    return {"name": name, "usual": usual, "days": days}


def clean_activity(p, now: float) -> dict | None:
    if not isinstance(p, dict):
        return None
    start = _int(p.get("dayStart"), 0, 10**10)
    end = _int(p.get("dayEnd"), 0, 10**10)
    if start is None or end is None or not (22 * 3600 <= end - start <= 26 * 3600 and start <= now < end):
        return None

    def activity(item, timed: bool):
        if not isinstance(item, dict):
            return None
        title, category = item.get("title"), item.get("category")
        since = item.get("start")
        until = item.get("end") if timed else None
        if not isinstance(title, str) or not title.strip() or not isinstance(category, str):
            return None
        if type(since) is not int or not start <= since < end:
            return None
        if timed and (type(until) is not int or not since < until <= end):
            return None
        title = title.strip()[:120].encode("utf-8", errors="replace").decode()
        category = category.strip()[:80].encode("utf-8", errors="replace").decode()
        row = {"title": title, "category": category, "start": since}
        return {**row, "end": until} if timed else row

    rows, rings = p.get("schedule"), p.get("rings")
    if not isinstance(rows, list) or len(rows) > Board.MAX_SLICES or not isinstance(rings, dict):
        return None
    schedule = [activity(row, True) for row in rows]
    if any(row is None for row in schedule):
        return None
    if any(a["end"] > b["start"] for a, b in zip(schedule, schedule[1:])):
        return None
    planned_rows = p.get("planned") or []
    if not isinstance(planned_rows, list) or len(planned_rows) > Board.MAX_SLICES:
        return None
    planned = [activity(row, True) for row in planned_rows]
    if any(row is None for row in planned) or any(a["end"] > b["start"] for a, b in zip(planned, planned[1:])):
        return None
    fields = ("workMinutes", "workGoal", "wakingMinutes", "trackedMinutes", "gaps", "limitMinutes", "limitGoal")
    ring = {k: _int(rings.get(k), 0, 26 * 60) for k in fields}
    if any(v is None for v in ring.values()) or ring["trackedMinutes"] > ring["wakingMinutes"]:
        return None
    running = activity(p.get("current"), False)
    last = activity(p.get("last"), True)
    if (p.get("current") is not None and running is None) or (p.get("last") is not None and last is None):
        return None
    if (running is not None and running["start"] > now + 60) or (last is not None and last["end"] > now + 60):
        return None
    return {"dayStart": start, "dayEnd": end, "current": running, "last": last, "schedule": schedule, "rings": ring,
            "planned": planned}


class Board:
    MAX_DAYS, MAX_MEMBERS, MAX_BODY, TTL = 8, 50, 4096, 60 * 86400
    MAX_SLICES, MAX_ACTIVITY_BODY, ACTIVITY_INTERVAL = 120, 160 * 1024, 30
    HISTORY_DAYS = 14

    def __init__(self, path: Path):
        # The app runs these in worker threads (`asyncio.to_thread`): one connection, one lock.
        self._lock = threading.RLock()
        self._db = sqlite3.connect(str(path), check_same_thread=False)
        self._db.execute("PRAGMA journal_mode=WAL")
        self._db.execute("""CREATE TABLE IF NOT EXISTS members (
            grp TEXT NOT NULL, member TEXT NOT NULL, key_hash TEXT NOT NULL, row TEXT NOT NULL,
            expires REAL NOT NULL, PRIMARY KEY (grp, member))""")
        self._db.execute("""CREATE TABLE IF NOT EXISTS group_activity (
            grp TEXT NOT NULL, member TEXT NOT NULL, row TEXT NOT NULL, updated REAL NOT NULL,
            expires REAL NOT NULL, PRIMARY KEY (grp, member))""")
        # Each member's last post of each day, kept HISTORY_DAYS so the group can swipe back through past days.
        self._db.execute("""CREATE TABLE IF NOT EXISTS group_activity_days (
            grp TEXT NOT NULL, member TEXT NOT NULL, day_start INTEGER NOT NULL, day_end INTEGER NOT NULL,
            row TEXT NOT NULL, updated REAL NOT NULL, expires REAL NOT NULL, PRIMARY KEY (grp, member, day_start))""")
        # v1.8: one task a day another member picks for you; binding for the group's shared quest.
        self._db.execute("""CREATE TABLE IF NOT EXISTS group_picks (
            grp TEXT NOT NULL, member TEXT NOT NULL, day TEXT NOT NULL, by_member TEXT NOT NULL, title TEXT NOT NULL,
            done INTEGER NOT NULL DEFAULT 0, at REAL NOT NULL, PRIMARY KEY (grp, member, day))""")
        self._db.commit()

    def _prune(self) -> None:
        now = time.time()
        self._db.execute("DELETE FROM members WHERE expires < ?", (now,))
        self._db.execute("DELETE FROM group_activity WHERE expires <= ?", (now,))
        self._db.execute("DELETE FROM group_activity_days WHERE expires <= ?", (now,))
        self._db.execute("DELETE FROM group_picks WHERE at < ?", (now - self.HISTORY_DAYS * 86400,))

    def members(self, group: str) -> list[dict]:
        with self._lock, self._db:
            self._prune()
            rows = self._db.execute("SELECT member, row FROM members WHERE grp=? ORDER BY member LIMIT ?",
                                    (group, self.MAX_MEMBERS)).fetchall()
        return [{"id": m, **json.loads(r)} for m, r in rows]

    def owner(self, group: str, member: str) -> str | None:
        with self._lock, self._db:
            self._prune()
            row = self._db.execute("SELECT key_hash FROM members WHERE grp=? AND member=?", (group, member)).fetchone()
        return row[0] if row else None

    def put(self, group: str, member: str, key_hash: str, post: dict) -> int:
        """Your row: the first write claims it with your key. The check and the write are one transaction."""
        row = {**post, "at": int(time.time() * 1000)}
        with self._lock, self._db:
            self._prune()
            owner = self._db.execute("SELECT key_hash FROM members WHERE grp=? AND member=?", (group, member)).fetchone()
            if owner and owner[0] != key_hash:
                return 403
            if not owner and self._db.execute("SELECT COUNT(*) FROM members WHERE grp=?", (group,)).fetchone()[0] >= self.MAX_MEMBERS:
                return 409
            self._db.execute("INSERT OR REPLACE INTO members VALUES (?,?,?,?,?)",
                             (group, member, key_hash, json.dumps(row), time.time() + self.TTL))
        return 200

    def is_member(self, group: str, member: str, key_hash: str) -> bool:
        with self._lock, self._db:
            self._prune()
            row = self._db.execute("SELECT key_hash FROM members WHERE grp=? AND member=?", (group, member)).fetchone()
        return bool(row) and row[0] == key_hash

    def activity_members(self, group: str, at: int | None = None) -> list[dict]:
        """Each member's live day, or with `at` (epoch seconds) the day of theirs that contains it."""
        with self._lock, self._db:
            self._prune()
            if at is None:
                rows = self._db.execute("""SELECT m.member, m.row, a.row, a.updated FROM members m
                    LEFT JOIN group_activity a ON a.grp=m.grp AND a.member=m.member WHERE m.grp=?
                    ORDER BY m.member LIMIT ?""", (group, self.MAX_MEMBERS)).fetchall()
            else:
                rows = self._db.execute("""SELECT m.member, m.row, a.row, a.updated FROM members m
                    LEFT JOIN group_activity_days a ON a.grp=m.grp AND a.member=m.member AND a.day_start <= ? AND ? < a.day_end
                    WHERE m.grp=? ORDER BY m.member LIMIT ?""", (at, at, group, self.MAX_MEMBERS)).fetchall()
            picks = self._db.execute("SELECT member, day, by_member, title, done FROM group_picks WHERE grp=? ORDER BY day",
                                     (group,)).fetchall()
            names = dict(self._db.execute("SELECT member, row FROM members WHERE grp=?", (group,)).fetchall())
        by_target: dict[str, list[dict]] = {}
        for target, day, by, title, done in picks:
            by_name = json.loads(names[by])["name"] if by in names else "A former member"
            by_target.setdefault(target, []).append({"day": day, "by": by, "byName": by_name, "title": title, "done": bool(done)})
        now = time.time()
        out = []
        for member, public, private, updated in rows:
            live = json.loads(private) if private else None
            if live:
                live["updatedAt"] = int(updated)
                if now - updated > 2 * 3600 or live["dayEnd"] <= now:
                    live["current"] = None
            out.append({"id": member, "name": json.loads(public)["name"], "activity": live, "picks": by_target.get(member, [])})
        return out

    def pick(self, group: str, by: str, key_hash: str, target: str, day: str, title: str) -> int:
        """`by` picks `target`'s task for `day`. The first pick stands; its picker can change it until it's done."""
        with self._lock, self._db:
            self._prune()
            owner = self._db.execute("SELECT key_hash FROM members WHERE grp=? AND member=?", (group, by)).fetchone()
            if not owner or owner[0] != key_hash:
                return 403
            if by == target or not self._db.execute("SELECT 1 FROM members WHERE grp=? AND member=?", (group, target)).fetchone():
                return 400
            old = self._db.execute("SELECT by_member, done FROM group_picks WHERE grp=? AND member=? AND day=?",
                                   (group, target, day)).fetchone()
            if old and (old[0] != by or old[1]):
                return 409
            self._db.execute("INSERT OR REPLACE INTO group_picks VALUES (?,?,?,?,?,0,?)", (group, target, day, by, title, time.time()))
        return 200

    def pick_done(self, group: str, member: str, key_hash: str, day: str, done: bool) -> int:
        with self._lock, self._db:
            owner = self._db.execute("SELECT key_hash FROM members WHERE grp=? AND member=?", (group, member)).fetchone()
            if not owner or owner[0] != key_hash:
                return 403
            cur = self._db.execute("UPDATE group_picks SET done=? WHERE grp=? AND member=? AND day=?",
                                   (1 if done else 0, group, member, day))
            return 200 if cur.rowcount else 404

    def put_activity(self, group: str, member: str, key_hash: str, post: dict) -> int:
        with self._lock, self._db:
            self._prune()
            now = time.time()
            owner = self._db.execute("SELECT key_hash FROM members WHERE grp=? AND member=?", (group, member)).fetchone()
            if not owner or owner[0] != key_hash:
                return 403
            recent = self._db.execute("SELECT updated FROM group_activity WHERE grp=? AND member=?", (group, member)).fetchone()
            if recent and now - recent[0] < self.ACTIVITY_INTERVAL:
                return 429
            row = json.dumps(post, ensure_ascii=False)
            self._db.execute("INSERT OR REPLACE INTO group_activity VALUES (?,?,?,?,?)",
                             (group, member, row, now, post["dayEnd"]))
            self._db.execute("DELETE FROM group_activity_days WHERE grp=? AND member=? AND day_start < ? AND ? < day_end",
                             (group, member, post["dayEnd"], post["dayStart"]))
            self._db.execute("INSERT INTO group_activity_days VALUES (?,?,?,?,?,?,?)",
                             (group, member, post["dayStart"], post["dayEnd"], row, now,
                              post["dayEnd"] + self.HISTORY_DAYS * 86400))
        return 200

    def delete(self, group: str, member: str, key_hash: str) -> int:
        with self._lock, self._db:
            owner = self._db.execute("SELECT key_hash FROM members WHERE grp=? AND member=?", (group, member)).fetchone()
            if owner and owner[0] != key_hash:
                return 403
            self._db.execute("DELETE FROM members WHERE grp=? AND member=?", (group, member))
            self._db.execute("DELETE FROM group_activity WHERE grp=? AND member=?", (group, member))
            self._db.execute("DELETE FROM group_activity_days WHERE grp=? AND member=?", (group, member))
            self._db.execute("DELETE FROM group_picks WHERE grp=? AND (member=? OR by_member=?)", (group, member, member))
        return 200
