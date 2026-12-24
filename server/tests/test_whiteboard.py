import json
import sqlite3
import time

import httpx
import pytest

from conftest import GOOD, PHONE


@pytest.fixture()
def settings(tmp_path):
    from productium_server.app import Settings
    return Settings(data_dir=tmp_path)


def browser(client) -> dict:
    code = client.post("/v1/wb/pair", headers=PHONE).json()["code"]
    token = client.post("/v1/wb/session", json={"code": code, "label": "Laptop"}).json()["token"]
    return {"Authorization": f"Bearer {token}"}


def el(i, version=1, nonce=5, **kw):
    return {"id": i, "type": "text", "version": version, "versionNonce": nonce, "text": kw.pop("text", ""), **kw}


def test_pairing_is_one_use_and_never_the_api_key(client):
    assert client.post("/v1/wb/pair").status_code == 401
    code = client.post("/v1/wb/pair", headers=PHONE).json()["code"]
    first = client.post("/v1/wb/session", json={"code": code.lower()})
    assert first.status_code == 200 and GOOD not in first.text
    assert client.post("/v1/wb/session", json={"code": code}).status_code == 403
    auth = {"Authorization": f"Bearer {first.json()['token']}"}
    assert client.get("/v1/wb/scene", headers=auth).status_code == 200
    assert client.delete(f"/v1/wb/sessions/{first.json()['id']}", headers=PHONE).json() == {"ok": True}
    assert client.get("/v1/wb/scene", headers=auth).status_code == 401


def test_edits_merge_and_retries_dont_duplicate(client):
    web = browser(client)
    r = client.post("/v1/wb/scene", headers=web, json={"op": "push-00000001", "elements": [el("a", text="rubric"), el("b")]}).json()
    assert r["accepted"] == ["a", "b"] and r["rev"] == 2
    again = client.post("/v1/wb/scene", headers=web, json={"op": "push-00000001", "elements": [el("a", text="rubric")]}).json()
    assert again["repeat"] and again["rev"] == 2
    # The phone edits b while the browser edits a: both survive.
    client.post("/v1/wb/scene", headers=PHONE, json={"op": "push-00000002", "elements": [el("b", 2, text="phone")], "seen": {"b": 1}})
    client.post("/v1/wb/scene", headers=web, json={"op": "push-00000003", "elements": [el("a", 2, text="web")], "seen": {"a": 1}})
    scene = {e["id"]: e["text"] for e in client.get("/v1/wb/scene", headers=PHONE).json()["elements"]}
    assert scene == {"a": "web", "b": "phone"}
    assert [e["id"] for e in client.get("/v1/wb/scene?since=3", headers=web).json()["elements"]] == ["a"]


def test_a_losing_concurrent_edit_is_kept_as_a_conflict(client, settings):
    web = browser(client)
    client.post("/v1/wb/scene", headers=web, json={"op": "push-00000001", "elements": [el("a", text="v1")]})
    client.post("/v1/wb/scene", headers=PHONE, json={"op": "push-00000002", "elements": [el("a", 3, text="phone")], "seen": {"a": 1}})
    r = client.post("/v1/wb/scene", headers=web, json={"op": "push-00000003", "elements": [el("a", 2, text="web")], "seen": {"a": 1}}).json()
    assert r["rejected"] == ["a"]
    [(body,)] = sqlite3.connect(settings.data_dir / "whiteboard.db").execute("SELECT body FROM conflicts").fetchall()
    assert json.loads(body)["text"] == "web"


def test_pasted_images_keep_their_bytes(client):
    web = browser(client)
    png = b"\x89PNG fake image"
    url = "/v1/wb/files/file-abcdefgh"
    assert client.put(url, headers={**web, "content-type": "text/plain"}, content=png).status_code == 415
    assert client.put(url, headers={**web, "content-type": "image/png"}, content=png).json() == {"ok": True, "stored": True}
    assert client.put(url, headers={**web, "content-type": "image/png"}, content=png).json() == {"ok": True, "stored": False}
    assert client.put(url, headers={**web, "content-type": "image/png"}, content=b"other").status_code == 409
    got = client.get(url, headers=PHONE)
    assert got.content == png and got.headers["content-type"] == "image/png"
    assert client.put(url, headers={**web, "content-type": "image/bmp"}, content=png).status_code == 415, "the page drops it"
    big = b"\0" * ((12 << 20) + 1)
    assert client.put("/v1/wb/files/file-bigbigbig", headers={**web, "content-type": "image/png"}, content=big).status_code == 413


def test_task_approval_round_trip(client):
    web = browser(client)
    op = {"id": "op-abcdefgh", "kind": "create_task", "elementIds": ["note"],
          "versions": {"note": [1, 5]}, "text": "untrusted payload", "fileIds": ["file-made-up"]}
    assert client.post("/v1/wb/ops", headers=web, json=op).status_code == 409
    client.post("/v1/wb/scene", headers=web, json={"op": "push-00000001", "elements": [el("note", text="Essay due Friday")]})
    assert client.post("/v1/wb/ops", headers=web, json={**op, "versions": {"note": [2, 5]}}).status_code == 409
    assert client.post("/v1/wb/ops", headers=web, json=op).json()["status"] == "pending"
    client.post("/v1/wb/scene", headers=web, json={"op": "push-00000002", "seen": {"note": 1},
                                                  "elements": [el("note", 2, text="Essay due Saturday")]})
    retried = client.post("/v1/wb/ops", headers=web, json=op).json()
    [pending] = client.get("/v1/wb/ops?status=pending", headers=PHONE).json()["ops"]
    assert retried == pending and pending["text"] == "Essay due Friday" and pending["fileIds"] == []
    answer = {"status": "applied", "taskId": "t1a2b3", "title": "Essay"}
    path = "/v1/wb/ops/op-abcdefgh"
    assert client.post(path, headers=web, json=answer).status_code == 401
    assert client.post(path, headers=PHONE, json=answer).json()["ok"]
    assert client.post(path, headers=PHONE, json=answer).json()["ok"]
    assert not client.post(path, headers=PHONE, json={"status": "failed"}).json()["ok"]
    [done] = client.get("/v1/wb/ops", headers=web).json()["ops"]
    assert done["status"] == "applied" and done["result"]["taskId"] == "t1a2b3"
    assert client.post("/v1/wb/ops", headers=web, json={**op, "id": "op-zzzzzzzz", "kind": "delete"}).status_code == 400
    attach = {**op, "id": "op-attach01", "kind": "attach", "versions": {"note": [2, 5]}}
    assert client.post("/v1/wb/ops", headers=web, json=attach).json()["status"] == "pending"


def test_handwriting_goes_as_its_picture(client):
    web = browser(client)
    stroke = {"id": "stroke", "type": "freedraw", "version": 1, "versionNonce": 5, "points": [[0, 0], [4, 2]]}
    client.post("/v1/wb/scene", headers=web, json={"op": "push-00000001", "elements": [stroke]})
    op = {"id": "op-inkink01", "kind": "create_task", "elementIds": ["stroke"], "versions": {"stroke": [1, 5]}}
    assert client.post("/v1/wb/ops", headers=web, json=op).status_code == 409, "ink alone has nothing to read"
    assert client.post("/v1/wb/ops", headers=web, json={**op, "inkFileIds": ["ink-00000001"]}).status_code == 409, "not uploaded"
    assert client.post("/v1/wb/ops", headers=web, json={**op, "inkFileIds": ["../x"]}).status_code == 400
    client.put("/v1/wb/files/ink-00000001", headers={**web, "content-type": "image/png"}, content=b"\x89PNG ink")
    sent = client.post("/v1/wb/ops", headers=web, json={**op, "inkFileIds": ["ink-00000001"]}).json()
    assert sent["status"] == "pending" and sent["fileIds"] == ["ink-00000001"] and "inkFileIds" not in sent


def test_each_device_keeps_its_own_view(client):
    web = browser(client)
    assert client.get("/v1/wb/view/web-abcdefgh", headers=web).json() == {"view": None}
    assert client.put("/v1/wb/view/web-abcdefgh", headers=web, json={"scrollX": 10, "zoom": {"value": 2}}).json() == {"ok": True}
    assert client.get("/v1/wb/view/web-abcdefgh", headers=PHONE).json()["view"]["scrollX"] == 10
    assert client.get("/v1/wb/view/bad id", headers=web).status_code in (400, 404)
    assert client.put("/v1/wb/view/web-abcdefgh", headers=web, content=b"[1]").status_code == 400


def test_a_failed_approval_can_be_sent_again(client):
    web = browser(client)
    client.post("/v1/wb/scene", headers=web, json={"op": "push-00000001", "elements": [el("note", text="Lab report Friday")]})
    op = {"id": "op-retry001", "kind": "create_task", "elementIds": ["note"]}
    assert client.post("/v1/wb/ops", headers=web, json=op).json()["status"] == "pending"
    assert client.post("/v1/wb/ops/op-retry001", headers=PHONE, json={"status": "failed", "error": "offline"}).json()["ok"]
    assert client.post("/v1/wb/ops", headers=web, json=op).json()["status"] == "pending", "not the cached failure"
    assert [o["id"] for o in client.get("/v1/wb/ops?status=pending", headers=PHONE).json()["ops"]] == ["op-retry001"]


def test_every_board_route_needs_a_session_or_the_phone(client):
    for method, url in (("get", "/v1/wb/sessions"), ("get", "/v1/wb/scene"), ("post", "/v1/wb/scene"),
                        ("get", "/v1/wb/view/web-abcdefgh"), ("get", "/v1/wb/files/file-abcdefgh"), ("get", "/v1/wb/ops")):
        r = getattr(client, method)(url, headers={"Authorization": "Bearer revoked-or-made-up"})
        assert (r.status_code, r.json()) == (401, {"error": "not signed in"}), url
    web = browser(client)
    assert client.post("/v1/wb/ops", headers=web, content=b"{").json() == {"error": "bad op"}
    assert client.post("/v1/wb/ops", headers=web, content=b"[" * (65 << 10)).status_code == 413


def test_one_bad_element_doesnt_hold_up_the_push(client):
    from productium_server.whiteboard import Whiteboard
    web = browser(client)
    scene = client.get("/v1/wb/scene", headers=web).json()
    assert scene["limits"] == {"element": Whiteboard.MAX_ELEMENT_BYTES, "push": Whiteboard.MAX_PUSH_BYTES,
                               "elements": Whiteboard.MAX_ELEMENTS_PER_PUSH}
    huge = el("huge", text="x" * Whiteboard.MAX_ELEMENT_BYTES)
    push = {"op": "push-00000001", "elements": [el("a"), huge, {"id": "bad id!"}, "junk", el("b")]}
    r = client.post("/v1/wb/scene", headers=web, json=push).json()
    refused = [{"id": "huge", "reason": "too big"}, {"id": "bad id!", "reason": "bad element"}, {"id": None, "reason": "bad element"}]
    assert r["accepted"] == ["a", "b"] and r["refused"] == refused
    again = client.post("/v1/wb/scene", headers=web, json=push).json()
    assert again["repeat"] and again["refused"] == refused, "a retry learns what was refused too"
    assert [e["id"] for e in client.get("/v1/wb/scene", headers=PHONE).json()["elements"]] == ["a", "b"]
    many = {"op": "push-00000002", "elements": [el(f"e{i}") for i in range(Whiteboard.MAX_ELEMENTS_PER_PUSH + 1)]}
    assert client.post("/v1/wb/scene", headers=web, json=many).json()["error"] == "too many elements"


def test_images_are_cached_by_their_hash(client):
    import hashlib
    web = browser(client)
    svg = b"<svg xmlns='http://www.w3.org/2000/svg'><script>alert(1)</script></svg>"
    url = "/v1/wb/files/file-svgsvgsvg"
    client.put(url, headers={**web, "content-type": "image/svg+xml"}, content=svg)
    got = client.get(url, headers=web)
    etag = f'"{hashlib.sha256(svg).hexdigest()}"'
    assert got.content == svg and got.headers["etag"] == etag
    assert got.headers["cache-control"] == "private, max-age=31536000, immutable"
    assert got.headers["x-content-type-options"] == "nosniff" and got.headers["content-security-policy"] == "sandbox"
    cached = client.get(url, headers={**web, "if-none-match": f'W/"other", {etag}'})
    assert cached.status_code == 304 and not cached.content and cached.headers["etag"] == etag
    assert client.get(url, headers={**web, "if-none-match": '"other"'}).status_code == 200
    client.put("/v1/wb/files/file-pngpngpng", headers={**web, "content-type": "image/png"}, content=b"png")
    assert "content-security-policy" not in client.get("/v1/wb/files/file-pngpngpng", headers=web).headers
    missing = client.get("/v1/wb/files/file-notthere", headers=web)
    assert missing.status_code == 404 and missing.headers["cache-control"] == "no-store"


def test_a_browser_can_disconnect_itself_and_idle_sessions_lapse(client, settings):
    from productium_server import defaults
    code = client.post("/v1/wb/pair", headers=PHONE).json()["code"]
    session = client.post("/v1/wb/session", json={"code": code}).json()
    web = {"Authorization": f"Bearer {session['token']}"}
    assert client.delete(f"/v1/wb/sessions/{session['id']}", headers=web).json() == {"ok": True}
    assert client.get("/v1/wb/scene", headers=web).status_code == 401
    idle = browser(client)
    db = sqlite3.connect(settings.data_dir / "whiteboard.db")
    with db:
        db.execute("UPDATE sessions SET seen = seen - ?", (defaults.WB_SESSION_IDLE_DAYS * 86400 + 60,))
    assert client.get("/v1/wb/scene", headers=idle).status_code == 401
    assert client.get("/v1/wb/sessions", headers=PHONE).json() == {"sessions": []}
    fresh = browser(client)
    assert client.get("/v1/wb/scene", headers=fresh).status_code == 200
    assert db.execute("SELECT COUNT(*) FROM sessions").fetchone()[0] == 1, "lapsed and revoked rows are cleared"


def push(client, web, *elements):
    push.n = getattr(push, "n", 0) + 1
    assert client.post("/v1/wb/scene", headers=web, json={"op": f"push-n{push.n:07}", "elements": list(elements)}).status_code == 200


def notes(client) -> list[dict]:
    return client.get("/v1/wb/ops?status=pending&notes=1", headers=PHONE).json()["ops"]


def answered(client, op, line="Added"):
    assert client.post(f"/v1/wb/ops/{op['id']}", headers=PHONE, json={"status": "applied", "title": line}).json()["ok"]


def test_what_you_write_reaches_the_phone_once_by_itself(client):
    web = browser(client)
    push(client, web, el("a", text="bio quiz thursday", updated=1000), el("shape", type="rectangle"), el("blank", text="  "))
    [op] = notes(client)
    assert (op["kind"], op["text"], op["elementIds"], "was" in op) == ("note", "bio quiz thursday", ["a"], False)
    assert notes(client) == [op]
    answered(client, op, "Added Bio quiz")
    push(client, web, el("a", 2, text="bio quiz thursday", updated=2000, x=50))
    assert notes(client) == [], "moving a note doesn't send it again"
    [seen] = client.get("/v1/wb/ops?notes=1", headers=web).json()["ops"]
    assert seen["result"]["title"] == "Added Bio quiz"


def test_a_note_still_being_typed_waits_unless_its_finished(client):
    web, now = browser(client), time.time() * 1000
    push(client, web, el("a", text="bio qu", updated=now))
    assert notes(client) == []
    assert client.post("/v1/wb/notes/a", headers=web).json() == {"queued": True}
    assert [o["text"] for o in notes(client)] == ["bio qu"]
    assert client.post("/v1/wb/notes/a", headers=web).json() == {"queued": False}
    assert client.post("/v1/wb/notes/nope", headers=web).json() == {"queued": False}


def test_an_edited_note_says_what_it_was(client):
    web = browser(client)
    push(client, web, el("a", text="quiz thu", updated=1))
    first = notes(client)[0]
    push(client, web, el("a", 2, text="bio quiz thu", updated=2))
    [waiting] = notes(client)
    assert waiting["text"] == "bio quiz thu" and waiting["id"] != first["id"] and "was" not in waiting, "the phone never read the first"
    answered(client, waiting)
    push(client, web, el("a", 3, text="bio quiz fri", updated=3))
    [edit] = notes(client)
    assert (edit["was"], edit["text"]) == ("bio quiz thu", "bio quiz fri")
    answered(client, edit)
    push(client, web, el("a", 4, text="bio quiz thu", updated=4))
    assert notes(client)[0]["id"] not in (waiting["id"], edit["id"]), "changed back is news again"


def test_a_note_deleted_before_the_phone_reads_it_is_dropped(client):
    web = browser(client)
    push(client, web, el("a", text="never mind", updated=1))
    assert len(notes(client)) == 1
    push(client, web, el("a", 2, text="never mind", updated=2, isDeleted=True))
    assert notes(client) == []
    push(client, web, el("a", 3, text="never mind", updated=3))
    assert len(notes(client)) == 1, "undoing the delete sends it"


def test_a_picture_is_a_note_once_its_uploaded(client):
    web = browser(client)
    push(client, web, {"id": "pic", "type": "image", "version": 1, "versionNonce": 5, "fileId": "file-00000001", "updated": 1})
    assert notes(client) == []
    client.put("/v1/wb/files/file-00000001", headers={**web, "content-type": "image/png"}, content=b"\x89PNG 1")
    [op] = notes(client)
    assert op["fileIds"] == ["file-00000001"] and op["text"] == ""


def test_handwriting_is_sent_by_the_page_and_remembered(client):
    web = browser(client)
    push(client, web, {"id": "stroke", "type": "freedraw", "version": 1, "versionNonce": 5})
    client.put("/v1/wb/files/ink-00000001", headers={**web, "content-type": "image/png"}, content=b"\x89PNG ink")
    assert client.get("/v1/wb/ops?notes=1&inked=1", headers=web).json() == {"ops": [], "inked": []}
    op = {"id": "ink-note1", "kind": "note", "elementIds": ["stroke"], "inkFileIds": ["ink-00000001"]}
    assert client.post("/v1/wb/ops", headers=web, json=op).json()["status"] == "pending"
    assert client.get("/v1/wb/ops?notes=1&inked=1", headers=web).json()["inked"] == ["stroke"]
    assert [o["id"] for o in notes(client)] == ["ink-note1"]


def test_apps_from_before_notes_dont_see_them(client):
    web = browser(client)
    push(client, web, el("a", text="milk", updated=1))
    assert len(notes(client)) == 1
    assert client.get("/v1/wb/ops?status=pending", headers=PHONE).json()["ops"] == []
    assert client.get("/v1/wb/ops", headers=web).json()["ops"] == []


def test_a_board_from_before_notes_stays_where_it_is(client, settings):
    web = browser(client)
    push(client, web, el("old", text="from November", updated=1))
    db = sqlite3.connect(settings.data_dir / "whiteboard.db")
    db.execute("DROP TABLE noted")
    db.commit()
    from fastapi.testclient import TestClient

    from productium_server.app import create_app
    from conftest import upstream
    with TestClient(create_app(settings, transport=httpx.MockTransport(upstream))) as again:
        assert notes(again) == []
        push(again, web, el("old", 2, text="from November, edited", updated=2))
        assert [o["was"] for o in notes(again)] == ["from November"]


def test_the_laptop_setup_names_the_server_it_came_from(client, monkeypatch, tmp_path):
    import productium_server.app as app
    (tmp_path / "desk.sh").write_text("server=@SERVER@\n")
    monkeypatch.setattr(app, "WEB", tmp_path)
    assert client.get("/whiteboard/desk.sh", headers={"host": "preview.productium.darsh.app"}).text == "server=https://preview.productium.darsh.app\n"
    assert client.get("/whiteboard/desk.sh", headers={"host": "x;rm -rf ~"}).status_code == 400
