"""v2.1 §3: the laptop's cards and the phone's day."""
from conftest import PHONE


def laptop(client) -> dict:
    code = client.post("/v1/wb/pair", headers=PHONE).json()["code"]
    token = client.post("/v1/wb/session", json={"code": code, "label": "Laptop"}).json()["token"]
    return {"authorization": f"Bearer {token}"}


CARD = {"id": "s1", "start": 1_800_000_000, "end": 1_800_000_900, "activity": "Chem lab report", "category": "Work › Studying",
        "focus": "focused", "confidence": 0.9}


def test_cards_keep_only_what_was_tracked(client):
    h = laptop(client)
    raw = {**CARD, "screenshot": "iVBORw0KGgo=", "title": "Google Docs – Chem lab", "url": "https://docs.google.com/x"}
    r = client.post("/v1/desk/cards", headers=h, json={"cards": [raw, {"id": "bad", "start": 5, "end": 1}]})
    assert r.json() == {"stored": 1, "refused": 1}
    got = client.get("/v1/desk/cards", headers=PHONE).json()
    assert got["cards"] == [CARD]
    assert not {"screenshot", "title", "url"} & set(got["cards"][0])


def test_a_stretch_sent_again_is_pulled_again(client):
    h = laptop(client)
    client.post("/v1/desk/cards", headers=h, json={"cards": [CARD]})
    cursor = client.get("/v1/desk/cards", headers=PHONE).json()["cursor"]
    assert client.get(f"/v1/desk/cards?after={cursor}", headers=PHONE).json()["cards"] == []
    client.post("/v1/desk/cards", headers=h, json={"cards": [{**CARD, "end": 1_800_001_800}]})
    again = client.get(f"/v1/desk/cards?after={cursor}", headers=PHONE).json()["cards"]
    assert [c["end"] for c in again] == [1_800_001_800]


def test_only_the_phone_posts_the_day_and_only_the_phone_pulls_cards(client):
    h = laptop(client)
    assert client.get("/v1/desk/day", headers=h).status_code == 404
    assert client.put("/v1/desk/day", headers=h, json={"blocks": []}).status_code == 403
    assert client.put("/v1/desk/day", headers=PHONE, json={"blocks": [{"kind": "free"}]}).json() == {"ok": True}
    day = client.get("/v1/desk/day", headers=h).json()
    assert day["blocks"] == [{"kind": "free"}] and "postedAt" in day
    assert client.get("/v1/desk/cards", headers=h).status_code == 401
    assert client.post("/v1/desk/cards", json={"cards": []}).status_code == 401


TASK = "6F9619FF-8B86-D011-B42D-00C04FC964FF"


def test_details_answered_on_the_board_reach_the_phone_checked(client):
    h = laptop(client)
    good = {"taskId": TASK, "details": {"kind": "written", "units": 4, "final": True, "sources": 0, "covers": " units 3-4 ", "x": 1}}
    assert client.post("/v1/desk/details", headers=h, json=good).json() == {"ok": True}
    assert client.post("/v1/desk/details", headers=h, json={"taskId": "nope", "details": {"kind": "written"}}).status_code == 400
    assert client.post("/v1/desk/details", headers=h, json={"taskId": TASK, "details": {"kind": "poem"}}).status_code == 400
    got = client.get("/v1/desk/details", headers=PHONE).json()
    assert got["answers"] == [{"taskId": TASK, "details": {"kind": "written", "units": 4, "final": True, "covers": "units 3-4"}}]
    assert client.get(f"/v1/desk/details?after={got['cursor']}", headers=PHONE).json()["answers"] == []


def test_a_signed_in_browser_can_pair_another_device(client):
    h = laptop(client)
    code = client.post("/v1/wb/pair", headers=h).json()["code"]
    assert client.post("/v1/wb/session", json={"code": code, "label": "iPad"}).status_code == 200
