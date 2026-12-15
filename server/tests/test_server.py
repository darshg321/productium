import hashlib
import sys
import time
from pathlib import Path
from types import SimpleNamespace

import httpx
import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from productium_server.app import Settings, create_app  # noqa: E402
from productium_server.backups import BackupStore  # noqa: E402

from conftest import GOOD, upstream  # noqa: E402


G, M, K = "group-abcdefgh", "member-abcdefgh", "memberkey-abcdefgh"
POST = {"name": " Sam "}
PROGRESS = {"share": 135, "done": 60, "level": 7, "minutes": 2480, "streak": 4, "closed": ["2026-12-09", "2026-12-10"]}


def test_backup_proposal_is_separate_from_automatic_uploads(client, tmp_path):
    url = "/v1/backup/proposal"
    headers = {"x-api-key": GOOD}
    owner = hashlib.sha256(GOOD.encode()).hexdigest()
    assert client.get(url).status_code == 401
    assert client.get(url, headers=headers).status_code == 204
    BackupStore(tmp_path / "backups").stage_proposal(owner, b"sealed proposal")
    assert client.put("/v1/backup", headers=headers, content=b"automatic backup").status_code == 200
    assert client.get("/v1/backup", headers=headers).content == b"automatic backup"
    response = client.get(url, headers=headers)
    assert response.content == b"sealed proposal"
    assert client.get(url, params={"after": response.headers["x-backup-at"]}, headers=headers).status_code == 204


def test_leaderboard_rows(client):
    assert client.get(f"/v1/g/{G}").json() == {"members": []}
    assert client.put(f"/v1/g/{G}/m/{M}", json=POST).status_code == 401
    auth = {"Authorization": f"Bearer {K}"}
    assert client.put(f"/v1/g/{G}/m/{M}", json=POST, headers=auth).json() == {"ok": True}
    [m] = client.get(f"/v1/g/{G}").json()["members"]
    assert m == {"id": M, "name": "Sam", "at": m["at"]} and m["at"] > 0
    assert "key_hash" not in m and "keyHash" not in m
    other = {"Authorization": "Bearer someone-elses-key"}
    assert client.put(f"/v1/g/{G}/m/{M}", json=POST, headers=other).status_code == 403
    assert client.delete(f"/v1/g/{G}/m/{M}", headers=other).status_code == 403
    assert client.put(f"/v1/g/{G}/m/{M}", json={"name": "   "}, headers=auth).status_code == 400
    assert client.put(f"/v1/g/{G}/m/{M}", content=b"{", headers=auth).status_code == 400
    assert client.put(f"/v1/g/{G}/m/{M}", content=b"x" * 5000, headers=auth).status_code == 413
    assert client.get("/v1/g/short").status_code == 404
    assert client.delete(f"/v1/g/{G}/m/{M}", headers=auth).json() == {"ok": True}
    assert client.get(f"/v1/g/{G}").json() == {"members": []}


def test_group_activity_is_members_only_and_expires(client, monkeypatch):
    from productium_server import board

    member = f"/v1/g/{G}/m/{M}"
    live = member + "/activity"
    auth = {"Authorization": f"Bearer {K}"}
    viewer = f"/v1/g/{G}/m/member-viewer"
    viewer_auth = {"Authorization": "Bearer viewer-key"}
    now = int(time.time())
    block = {"title": "Editing", "category": "Work", "start": now - 180, "end": now - 60, "note": "private"}
    activity = {"dayStart": now - 240, "dayEnd": now - 240 + 86400, "schedule": [block], "last": block, "planned": [],
                "current": {"title": "Drawing", "category": "Work", "start": now - 60}, "progress": PROGRESS}
    assert client.get(live).status_code == 401
    assert client.put(live, json=activity, headers=auth).status_code == 403
    assert client.put(member, json=POST, headers=auth).status_code == 200
    assert client.put(viewer, json=POST, headers=viewer_auth).status_code == 200
    assert client.get(live, headers=viewer_auth).status_code == 403
    assert client.put(live, json={**activity, "schedule": [block, block]}, headers=auth).status_code == 400
    assert client.put(live, json={**activity, "planned": [block, block]}, headers=auth).status_code == 400
    activity["planned"] = [{**block, "title": "Essay"}]
    assert client.put(live, content=b"x" * (board.Board.MAX_ACTIVITY_BODY + 1), headers=auth).status_code == 413
    assert client.put(live, json=activity, headers=auth).status_code == 200
    assert client.put(live, json=activity, headers=auth).status_code == 429
    members = client.get(viewer + "/activity", headers=viewer_auth).json()["members"]
    saved = next(row["activity"] for row in members if row["id"] == M)
    assert saved["progress"] == PROGRESS and saved["current"]["title"] == "Drawing"
    assert "note" not in saved["schedule"][0] and "note" not in saved["last"]
    assert saved["planned"] == [{"title": "Essay", "category": "Work", "start": block["start"], "end": block["end"]}]
    assert all("activity" not in row for row in client.get(f"/v1/g/{G}").json()["members"])

    monkeypatch.setattr(board, "time", SimpleNamespace(time=lambda: now + 3 * 3600))
    members = client.get(viewer + "/activity", headers=viewer_auth).json()["members"]
    assert next(row["activity"] for row in members if row["id"] == M)["current"] is None
    monkeypatch.setattr(board, "time", SimpleNamespace(time=lambda: activity["dayEnd"] + 1))
    assert all(row["activity"] is None for row in client.get(live, headers=auth).json()["members"])

    monkeypatch.setattr(board, "time", time)
    assert client.put(live, json=activity, headers=auth).status_code == 200
    assert client.delete(member, headers=auth).status_code == 200
    assert client.get(live, headers=auth).status_code == 403
    assert client.put(member, json=POST, headers=auth).status_code == 200
    assert all(row["activity"] is None for row in client.get(live, headers=auth).json()["members"])


def test_group_activity_keeps_past_days(client, monkeypatch):
    from productium_server import board

    member = f"/v1/g/{G}/m/{M}"
    live = member + "/activity"
    auth = {"Authorization": f"Bearer {K}"}
    assert client.put(member, json=POST, headers=auth).status_code == 200
    now = int(time.time())
    def day(start: int, title: str) -> dict:
        block = {"title": title, "category": "Work", "start": start + 60, "end": start + 120}
        return {"dayStart": start, "dayEnd": start + 86400, "schedule": [block], "last": block, "planned": [],
                "current": {"title": "Drawing", "category": "Work", "start": start + 130}, "progress": PROGRESS}

    yesterday = now - 86400 - 300
    from productium_server import app as server_app
    monkeypatch.setattr(board, "time", SimpleNamespace(time=lambda: yesterday + 200))
    monkeypatch.setattr(server_app.time, "time", lambda: yesterday + 200)
    assert client.put(live, json=day(yesterday, "Monday work"), headers=auth).status_code == 200
    monkeypatch.undo()
    monkeypatch.setattr(board, "time", SimpleNamespace(time=lambda: now))
    assert client.put(live, json=day(now - 300, "Tuesday work"), headers=auth).status_code == 200

    def at(t: int) -> dict | None:
        rows = client.get(f"{live}?at={t}", headers=auth).json()["members"]
        return next(row["activity"] for row in rows if row["id"] == M)

    assert at(yesterday + 1000)["last"]["title"] == "Monday work"
    assert at(yesterday + 1000)["current"] is None, "a finished day has nothing running"
    assert at(now)["last"]["title"] == "Tuesday work"
    assert at(yesterday - 86400) is None
    assert client.get(f"{live}?at=soon", headers=auth).status_code == 400
    monkeypatch.setattr(board, "time", SimpleNamespace(time=lambda: yesterday + 86400 * (board.Board.HISTORY_DAYS + 1) + 10))
    assert at(yesterday + 1000) is None, "kept two weeks"


def test_group_full(client):
    from productium_server.board import Board
    Board.MAX_MEMBERS, old = 1, Board.MAX_MEMBERS
    try:
        assert client.put(f"/v1/g/{G}/m/{M}", json=POST, headers={"Authorization": f"Bearer {K}"}).status_code == 200
        r = client.put(f"/v1/g/{G}/m/member-2bcdefgh", json=POST, headers={"Authorization": "Bearer key-2bcdefgh"})
        assert r.status_code == 409
    finally:
        Board.MAX_MEMBERS = old


def test_backups(client):
    h = {"x-api-key": GOOD}
    assert client.get("/v1/backup", headers=h).status_code == 404
    assert client.put("/v1/backup", content=b"sealed", headers={"x-api-key": "cs_bad"}).status_code == 401
    assert client.put("/v1/backup", content=b"sealed").status_code == 401
    assert client.put("/v1/backup", content=b"x" * 1001, headers=h).status_code == 413
    assert client.put("/v1/backup", content=b"", headers=h).status_code == 400
    ats = [client.put("/v1/backup", content=f"v{i}".encode(), headers=h).json()["at"] for i in range(3)]
    assert ats == sorted(ats) and len(set(ats)) == 3
    r = client.get("/v1/backup", headers=h)
    assert r.content == b"v2" and r.headers["x-backup-at"] == str(ats[2])
    assert [b["at"] for b in client.get("/v1/backup/list", headers=h).json()["backups"]] == [ats[2], ats[1]]


def test_health(client):
    assert client.get("/health").json() == {"ok": True}


def test_group_picks_are_binding_and_one_a_day(client):
    me, friend = f"/v1/g/{G}/m/{M}", f"/v1/g/{G}/m/member-friend"
    auth, friend_auth = {"Authorization": f"Bearer {K}"}, {"Authorization": "Bearer friend-key"}
    assert client.put(me, json=POST, headers=auth).status_code == 200
    assert client.put(friend, json={**POST, "name": "Fish"}, headers=friend_auth).status_code == 200
    pick = {"member": M, "day": "2026-12-10", "title": "Essay outline"}
    assert client.put(me + "/pick", json={**pick}, headers=auth).status_code == 400, "not for yourself"
    assert client.put(friend + "/pick", json=pick, headers=auth).status_code == 403
    assert client.put(friend + "/pick", json=pick, headers=friend_auth).status_code == 200
    assert client.put(friend + "/pick", json={**pick, "title": "Math"}, headers=friend_auth).status_code == 200
    rows = client.get(me + "/activity", headers=auth).json()["members"]
    mine = next(r for r in rows if r["id"] == M)
    assert mine["picks"] == [{"day": "2026-12-10", "by": "member-friend", "byName": "Fish", "title": "Math", "done": False}]
    assert client.post(me + "/pick", json={"day": "2026-12-10"}, headers=auth).status_code == 200
    assert client.put(friend + "/pick", json=pick, headers=friend_auth).status_code == 409, "done is final"
    rows = client.get(me + "/activity", headers=auth).json()["members"]
    assert next(r for r in rows if r["id"] == M)["picks"][0]["done"] is True
    assert client.delete(friend, headers=friend_auth).status_code == 200
    rows = client.get(me + "/activity", headers=auth).json()["members"]
    assert next(r for r in rows if r["id"] == M)["picks"] == []


def test_a_nudge_carries_a_message_and_is_limited_per_sender(client):
    from productium_server import board

    me, friend = f"/v1/g/{G}/m/{M}", f"/v1/g/{G}/m/member-friend"
    auth, friend_auth = {"Authorization": f"Bearer {K}"}, {"Authorization": "Bearer friend-key"}
    assert client.put(me, json={"name": "Darsh"}, headers=auth).status_code == 200
    assert client.put(friend, json={**POST, "name": "Fish"}, headers=friend_auth).status_code == 200
    send = {"to": M, "text": "  you   said 7pm for the essay  "}
    assert client.post(friend + "/nudge", json=send, headers=auth).status_code == 403
    assert client.post(friend + "/nudge", json={**send, "to": "member-friend"}, headers=friend_auth).status_code == 400, "not yourself"
    assert client.post(friend + "/nudge", json={**send, "to": "member-nobody"}, headers=friend_auth).status_code == 400
    assert client.post(friend + "/nudge", json={**send, "text": "   "}, headers=friend_auth).status_code == 400
    assert client.post(friend + "/nudge", json=send, headers=friend_auth).json() == {"ok": True}
    assert client.get(me + "/nudges", headers=friend_auth).status_code == 403
    [n] = client.get(me + "/nudges", headers=auth).json()["nudges"]
    assert (n["from"], n["fromName"], n["text"]) == ("member-friend", "Fish", "you said 7pm for the essay")
    assert client.get(me + "/nudges", params={"after": n["at"]}, headers=auth).json() == {"nudges": []}
    assert client.get(me + "/nudges", params={"after": "soon"}, headers=auth).status_code == 400
    long = {"to": M, "text": "x" * 500}
    for _ in range(board.Board.NUDGES_PER_DAY - 1):
        assert client.post(friend + "/nudge", json=long, headers=friend_auth).status_code == 200
    assert client.post(friend + "/nudge", json=send, headers=friend_auth).status_code == 429, "a few a day per sender"
    assert client.post(me + "/nudge", json={"to": "member-friend", "text": "back at you"}, headers=auth).status_code == 200
    assert len(client.get(me + "/nudges", headers=auth).json()["nudges"][-1]["text"]) == board.Board.MAX_NUDGE_CHARS
    assert client.delete(friend, headers=friend_auth).status_code == 200
    assert client.get(me + "/nudges", headers=auth).json() == {"nudges": []}


def test_the_live_day_carries_budget_progress_and_closed_days(client):
    me = f"/v1/g/{G}/m/{M}"
    auth = {"Authorization": f"Bearer {K}"}
    assert client.put(me, json=POST, headers=auth).status_code == 200
    now = int(time.time())
    day = {"dayStart": now - 240, "dayEnd": now - 240 + 86400, "schedule": [], "planned": []}
    assert client.put(me + "/activity", json=day, headers=auth).status_code == 400, "progress is part of the day"
    assert client.put(me + "/activity", json={**day, "progress": {**PROGRESS, "closed": ["tuesday"]}}, headers=auth).status_code == 400
    sent = {**PROGRESS, "closed": ["2026-12-10", "2026-12-09", "2026-12-10"]}
    assert client.put(me + "/activity", json={**day, "progress": sent}, headers=auth).status_code == 200
    [row] = client.get(me + "/activity", headers=auth).json()["members"]
    assert row["activity"]["progress"] == PROGRESS


def test_a_failed_write_leaves_nothing_behind(tmp_path):
    store = BackupStore(tmp_path, keep=2)
    owner = hashlib.sha256(b"k").hexdigest()
    folder = tmp_path / owner
    folder.mkdir()
    (folder / ".123.tmp").write_bytes(b"half a backup")
    store.put(owner, b"sealed")
    assert [p.name for p in folder.iterdir() if p.name.endswith(".tmp")] == []
    assert store.newest(owner)[1] == b"sealed"


def test_every_group_route_reads_the_key_the_same_way(client):
    from productium_server.app import bearer
    from starlette.requests import Request

    def req(auth: str) -> Request:
        return Request({"type": "http", "headers": [(b"authorization", auth.encode())]})

    assert bearer(req(f"Bearer {K}")) == bearer(req(f"bearer  {K} ")) == bearer(req(K)) == K
    assert bearer(req("")) is None and bearer(req("Bearer ")) is None
    assert client.put(f"/v1/g/{G}/m/{M}", json=POST, headers={"Authorization": f"bearer {K}"}).status_code == 200
    for path in ("", "/activity", "/pick"):
        url = f"/v1/g/{G}/m/{M}{path}"
        assert client.put(url, json={}).json() == {"error": "missing key"}
        assert client.put(url, json={}, headers={"Authorization": "Bearer no"}).status_code == 401, "not a valid id"
        assert client.put(f"/v1/g/short/m/{M}{path}", json={}, headers={"Authorization": K}).status_code == 404
    assert client.get(f"/v1/g/{G}/m/{M}/activity", headers={"Authorization": K}).status_code == 200


def test_bodies_are_capped_and_parsed_in_one_place(client):
    from productium_server.board import Board
    auth = {"Authorization": f"Bearer {K}"}
    pick = f"/v1/g/{G}/m/{M}/pick"
    big = b"x" * (Board.MAX_PICK_BODY + 1)
    assert client.put(pick, content=big, headers=auth).json() == {"error": "too big"}
    assert client.put(pick, content=b"{", headers=auth).json() == {"error": "bad json"}
    assert client.put(f"/v1/g/{G}/m/{M}/activity", content=b"{", headers=auth).status_code == 403, "members first"
    assert client.put("/v1/backup", content=b"x" * 1001, headers={"x-api-key": GOOD}).json() == {"error": "too big"}
    assert client.get("/v1/backup/list").json() == {"error": "invalid or missing API key"}


def test_caddy_limits_never_undercut_the_server():
    from productium_server import defaults
    from productium_server.whiteboard import Whiteboard
    upstream, backup, wb = defaults.site("PRODUCTIUM_SERVER_PORT=8791\n# PRODUCTIUM_SERVER_MAX_BACKUP=1\n")
    assert (upstream, backup) == ("127.0.0.1:8787", "40MiB")
    assert wb == "12MiB" and max(Whiteboard.MAX_FILE_BYTES, Whiteboard.MAX_PUSH_BYTES) == 12 << 20
    assert defaults.site("PRODUCTIUM_SERVER_MAX_BACKUP=1000")[1] == "1000"


def render_site(target: str) -> str:
    """deploy/site.caddy filled the way install.sh fills it."""
    import subprocess
    other = "preview" if target == "prod" else "prod"
    script = ["s|@HOSTS@|example.test|", "s|@LOG@|test|", "s|@PORT@|8790|", "s|@UPSTREAM@|127.0.0.1:8787|",
              "s|@MAX_BACKUP@|40MiB|", "s|@MAX_WB@|12MiB|", f"/^@{other}\\b/d", f"s|^@{target}||"]
    site = Path(__file__).resolve().parents[1] / "deploy" / "site.caddy"
    args = [a for e in script for a in ("-e", e)]
    return subprocess.run(["sed", *args, str(site)], check=True, capture_output=True, text=True).stdout


@pytest.mark.parametrize("target", ["prod", "preview"])
def test_caddy_logs_never_keep_keys(target):
    import shutil
    import subprocess
    caddyfile = render_site(target)
    start = caddyfile.index("\tlog {")
    log = caddyfile[start:caddyfile.index("\n\t}\n", start)]
    assert "format filter {" in log and "wrap json" in log
    for header in ("X-Api-Key", "Authorization", "Cookie"):
        assert f"request>headers>{header} delete" in log
    assert "request>uri query {" in log
    if shutil.which("caddy"):
        adapted = subprocess.run(["caddy", "adapt", "--adapter", "caddyfile", "--config", "/dev/stdin"],
                                 input=caddyfile, capture_output=True, text=True)
        assert adapted.returncode == 0, adapted.stderr


def test_the_live_day_carries_the_v21_game_when_sent(client):
    me = f"/v1/g/{G}/m/{M}"
    auth = {"Authorization": f"Bearer {K}"}
    assert client.put(me, json=POST, headers=auth).status_code == 200
    now = int(time.time())
    day = {"dayStart": now - 240, "dayEnd": now - 240 + 86400, "schedule": [], "planned": []}
    game = {"working": True, "weekMinutes": 300, "sleepStreak": 3, "seasonXP": 1200, "lastSeasonXP": "lots",
            "commitments": [{"text": "  2 h of Chem  by Thursday", "due": "2026-12-17", "kept": True}, {"text": "x", "due": "soon"}]}
    assert client.put(me + "/activity", json={**day, "progress": {**PROGRESS, **game}}, headers=auth).status_code == 200
    [row] = client.get(me + "/activity", headers=auth).json()["members"]
    assert row["activity"]["progress"] == {**PROGRESS, "working": True, "weekMinutes": 300, "sleepStreak": 3, "seasonXP": 1200,
                                           "commitments": [{"text": "2 h of Chem by Thursday", "due": "2026-12-17", "kept": True}]}
