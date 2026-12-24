"""productium-server: the leaderboard, sealed backups and the Whiteboard, behind Caddy (deploy/site.caddy).

Caddy sends these paths here; every other /v1/* and /health goes to claude-server (`defaults.UPSTREAM`), which stays
on localhost. Hosts and ports: deploy/install.sh and `defaults.py`.

  GET     /v1/g/:group                       the group's members (leaderboard)
  PUT     /v1/g/:group/m/:member             your row; `Authorization: Bearer <member key>` (the first write claims it)
  DELETE  /v1/g/:group/m/:member             leave the group
  GET|PUT /v1/g/:group/m/:member/activity    members' live days (`?at=` a past one) / your day (members only)
  PUT|POST /v1/g/:group/m/:member/pick       pick another member's task for a day / mark your pick done
  POST    /v1/g/:group/m/:member/nudge       send another member a line (`{to, text}`; a few a day per sender)
  GET     /v1/g/:group/m/:member/nudges      the lines sent to you (`?after=` epoch seconds)
  PUT     /v1/backup                         an encrypted backup (the app encrypts; the server never sees the data)
  GET     /v1/backup                         the newest one
  GET     /v1/backup/list                    [{at, bytes}], newest first (also for reading a backup by hand)
  GET     /v1/backup/proposal?after=         a backup staged for the phone to offer (204: none newer)
  /v1/wb/pair, /session(s)[/:id], /scene, /view/:client, /files/:id, /ops[/:id]   Whiteboard (`whiteboard.py`)
  GET     /v1/wb/ops?notes=1[&inked=1]       with what was written on the board, for the phone to take in by itself
  POST    /v1/wb/notes/:element              a finished note, queued for the phone without waiting for it to settle
  POST    /v1/desk/cards                     the laptop's tracked stretches (`desk.py`; a Whiteboard session or the phone)
  GET     /v1/desk/cards?after=              those stretches, for the phone (`{cards, cursor}`)
  PUT|GET /v1/desk/day                       today's context: the phone posts it, the laptop and the Board read it
  POST    /v1/desk/details                   task details answered on the Board; GET ?after= for the phone
  GET     /whiteboard/manifest.webmanifest, /sw.js, /icon-*.png              the Board as an installable web app
  GET     /whiteboard/desk.sh, /productium_desk.py, /productium-desk.service   the laptop agent and its one-line setup
  GET     /, /whiteboard, /whiteboard/assets/*                             the Whiteboard page (built from web/)
  GET     /health                            liveness (only reachable on the Pi)

Backups and the phone's Whiteboard calls are keyed by the device's claude-server key (`x-api-key`), checked against
claude-server's /v1/usage; browsers use a Whiteboard session token instead.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
import re
import time
from dataclasses import dataclass, field
from pathlib import Path

import httpx
from fastapi import Depends, FastAPI, Header, Request, Response
from fastapi.responses import FileResponse, JSONResponse

from . import defaults
from .backups import BackupStore
from .board import DAY, Board, clean, clean_activity, clean_nudge, ID
from .desk import Desk, clean_card, clean_details
from .whiteboard import ELEMENT_ID, FILE_ID, MIME, OP_ID, Whiteboard, clean_op, element_problem

WEB = Path(__file__).resolve().parent / "web"


def _env(name: str, default: str) -> str:
    return os.environ.get(name, default)


@dataclass
class Settings:
    data_dir: Path = field(default_factory=lambda: Path(_env("PRODUCTIUM_SERVER_DATA", "/var/lib/productium-server")))
    upstream: str = field(default_factory=lambda: _env("PRODUCTIUM_SERVER_UPSTREAM", defaults.UPSTREAM))
    max_backup_bytes: int = field(default_factory=lambda: int(_env("PRODUCTIUM_SERVER_MAX_BACKUP",
                                                                   str(defaults.MAX_BACKUP_BYTES))))
    backups_kept: int = field(default_factory=lambda: int(_env("PRODUCTIUM_SERVER_BACKUPS_KEPT", "6")))


def json_response(body, status: int = 200) -> JSONResponse:
    return JSONResponse(body, status_code=status, headers={"cache-control": "no-store"})


class Refused(Exception):
    """Ends a request with `{"error": error}` and `status`; raised by the auth dependencies and body readers."""

    def __init__(self, status: int, error: str):
        super().__init__(error)
        self.status, self.error = status, error


# SQLite and file writes block; they run in worker threads so one slow write (a 40 MB backup) doesn't stall the rest.
run = asyncio.to_thread


def bearer(request: Request) -> str | None:
    """The token from `Authorization: Bearer <token>` (any case) or a bare token; None when there's none."""
    auth = request.headers.get("authorization", "").strip()
    scheme, _, token = auth.partition(" ")
    return (token.strip() if scheme.lower() == "bearer" else auth) or None


async def read_body(request: Request, limit: int) -> bytes:
    """The request body; 413 past `limit` bytes (checked as it streams, not after)."""
    declared = request.headers.get("content-length", "")
    if declared.isdigit() and int(declared) > limit:
        raise Refused(413, "too big")
    raw = bytearray()
    async for chunk in request.stream():
        raw.extend(chunk)
        if len(raw) > limit:
            raise Refused(413, "too big")
    return bytes(raw)


async def read_json(request: Request, limit: int, bad: str = "bad json"):
    """The body parsed as JSON; 413 past `limit`, 400 `bad` when it isn't JSON."""
    try:
        return json.loads(await read_body(request, limit))
    except (ValueError, RecursionError):
        raise Refused(400, bad) from None


async def member_key(group: str, member: str, request: Request) -> str:
    """sha256 of the member key for a valid group and member: 404 bad ids, 401 no key."""
    if not ID.fullmatch(group) or not ID.fullmatch(member):
        raise Refused(404, "not found")
    key = bearer(request)
    if not key or not ID.fullmatch(key):
        raise Refused(401, "missing key")
    return hashlib.sha256(key.encode()).hexdigest()


def create_app(settings: Settings | None = None, transport: httpx.AsyncBaseTransport | None = None) -> FastAPI:
    s = settings or Settings()
    s.data_dir.mkdir(parents=True, exist_ok=True)
    board = Board(s.data_dir / "board.db")
    backups = BackupStore(s.data_dir / "backups", keep=s.backups_kept)
    wb = Whiteboard(s.data_dir)
    desk = Desk(s.data_dir)
    upstream = httpx.AsyncClient(base_url=s.upstream, transport=transport, timeout=10)
    valid: dict[str, float] = {}

    app = FastAPI(title="productium-server", docs_url=None, redoc_url=None, openapi_url=None)

    @app.exception_handler(Refused)
    async def refused(_: Request, e: Refused):
        return json_response({"error": e.error}, e.status)

    @app.get("/health")
    async def health():
        return {"ok": True}

    # ----- leaderboard -----

    @app.get("/v1/g/{group}")
    async def group(group: str):
        if not ID.fullmatch(group):
            return json_response({"error": "not found"}, 404)
        return json_response({"members": await run(board.members, group)})

    @app.api_route("/v1/g/{group}/m/{member}", methods=["PUT", "DELETE", "GET", "POST"])
    async def member(group: str, member: str, request: Request, digest: str = Depends(member_key)):
        if request.method == "DELETE":
            status = await run(board.delete, group, member, digest)
            return json_response({"ok": True} if status == 200 else {"error": "not your row"}, status)
        if request.method != "PUT":
            return json_response({"error": "method"}, 405)
        post = clean(await read_json(request, Board.MAX_BODY))
        if not post:
            return json_response({"error": "bad post"}, 400)
        status = await run(board.put, group, member, digest, post)
        errors = {403: "not your row", 409: "group full"}
        return json_response({"ok": True} if status == 200 else {"error": errors[status]}, status)

    @app.api_route("/v1/g/{group}/m/{member}/activity", methods=["GET", "PUT"])
    async def activity(group: str, member: str, request: Request, digest: str = Depends(member_key)):
        if not await run(board.is_member, group, member, digest):
            return json_response({"error": "not a member"}, 403)
        if request.method == "GET":
            at = request.query_params.get("at")
            if at is not None and not (at.isdigit() and len(at) <= 11):
                return json_response({"error": "bad at"}, 400)
            return json_response({"members": await run(board.activity_members, group, int(at) if at else None)})
        post = clean_activity(await read_json(request, Board.MAX_ACTIVITY_BODY, "bad activity"), time.time())
        if not post:
            return json_response({"error": "bad activity"}, 400)
        status = await run(board.put_activity, group, member, digest, post)
        return json_response({"ok": status == 200}, status)

    @app.api_route("/v1/g/{group}/m/{member}/pick", methods=["PUT", "POST"])
    async def pick(group: str, member: str, request: Request, digest: str = Depends(member_key)):
        """PUT picks another member's task for a day; POST marks your own pick done (or not)."""
        body = await read_json(request, Board.MAX_PICK_BODY)
        day = body.get("day") if isinstance(body, dict) else None
        if not isinstance(day, str) or not DAY.fullmatch(day):
            return json_response({"error": "bad day"}, 400)
        if request.method == "POST":
            status = await run(board.pick_done, group, member, digest, day, bool(body.get("done", True)))
            return json_response({"ok": status == 200}, status)
        target, title = body.get("member"), body.get("title")
        if not isinstance(target, str) or not ID.fullmatch(target) or not isinstance(title, str) or not title.strip():
            return json_response({"error": "bad pick"}, 400)
        status = await run(board.pick, group, member, digest, target, day, title.strip()[:120])
        return json_response({"ok": status == 200}, status)

    @app.post("/v1/g/{group}/m/{member}/nudge")
    async def nudge(group: str, member: str, request: Request, digest: str = Depends(member_key)):
        body = await read_json(request, Board.MAX_NUDGE_BODY)
        target = body.get("to") if isinstance(body, dict) else None
        text = clean_nudge(body.get("text")) if isinstance(body, dict) else None
        if not isinstance(target, str) or not ID.fullmatch(target) or not text:
            return json_response({"error": "bad nudge"}, 400)
        status = await run(board.nudge, group, member, digest, target, text)
        errors = {400: "bad nudge", 403: "not your row", 429: "that's today's nudges"}
        return json_response({"ok": True} if status == 200 else {"error": errors[status]}, status)

    @app.get("/v1/g/{group}/m/{member}/nudges")
    async def nudges(group: str, member: str, request: Request, digest: str = Depends(member_key)):
        after = request.query_params.get("after", "0")
        try:
            since = float(after)
        except ValueError:
            return json_response({"error": "bad after"}, 400)
        if since != since or since < 0 or since > 1e11:
            return json_response({"error": "bad after"}, 400)
        rows = await run(board.nudges, group, member, digest, since)
        if rows is None:
            return json_response({"error": "not your row"}, 403)
        return json_response({"nudges": rows})

    # ----- backups -----

    async def device(key: str | None) -> str | None:
        """sha256 of a claude-server key that claude-server accepts (cached 10 min)."""
        if not key or len(key) > 200:
            return None
        digest = hashlib.sha256(key.encode()).hexdigest()
        if valid.get(digest, 0) > time.time():
            return digest
        try:
            r = await upstream.get("/v1/usage", headers={"x-api-key": key})
        except httpx.HTTPError:
            return None
        if r.status_code != 200:
            return None
        valid[digest] = time.time() + 600
        return digest

    async def phone(x_api_key: str | None = Header(default=None)) -> str:
        """The device behind `x-api-key`: 401 when claude-server doesn't accept it."""
        owner = await device(x_api_key)
        if not owner:
            raise Refused(401, "invalid or missing API key")
        return owner

    @app.put("/v1/backup")
    async def put_backup(request: Request, owner: str = Depends(phone)):
        data = await read_body(request, s.max_backup_bytes)
        if not data:
            return json_response({"error": "empty"}, 400)
        at = await run(backups.put, owner, data)
        return json_response({"ok": True, "at": at, "bytes": len(data)})

    @app.get("/v1/backup")
    async def get_backup(owner: str = Depends(phone)):
        newest = await run(backups.newest, owner)
        if not newest:
            return json_response({"error": "no backup"}, 404)
        at, data = newest
        return Response(data, media_type="application/octet-stream",
                        headers={"x-backup-at": str(at), "cache-control": "no-store"})

    @app.get("/v1/backup/list")
    async def list_backups(owner: str = Depends(phone)):
        return json_response({"backups": await run(backups.list, owner)})

    @app.get("/v1/backup/proposal")
    async def backup_proposal(after: int = 0, owner: str = Depends(phone)):
        proposal = await run(backups.proposal, owner, after)
        headers = {"cache-control": "no-store"}
        if not proposal:
            return Response(status_code=204, headers=headers)
        at, data = proposal
        return Response(data, media_type="application/octet-stream", headers={**headers, "x-backup-at": str(at)})

    # ----- whiteboard -----

    async def wb_user(request: Request) -> str:
        """The board's owner: a browser or web view's session token, or the phone's own API key; 401 otherwise."""
        token = bearer(request)
        owner = await run(wb.owner_of, token) if token else await device(request.headers.get("x-api-key"))
        if not owner:
            raise Refused(401, "not signed in")
        return owner

    @app.post("/v1/wb/pair")
    async def wb_pair(owner: str = Depends(wb_user)):
        return json_response({"code": await run(wb.pair, owner), "expiresIn": Whiteboard.PAIRING_SECONDS})

    @app.post("/v1/wb/session")
    async def wb_session(request: Request, x_api_key: str | None = Header(default=None)):
        try:
            body = await read_json(request, Whiteboard.MAX_SESSION_BODY)
        except Refused:
            body = {}
        label = str(body.get("label") or "Browser") if isinstance(body, dict) else "Browser"
        if x_api_key:
            owner = await phone(x_api_key)
            token, sid = await run(wb.session_for, owner, label)
        else:
            got = await run(wb.redeem, str(body.get("code", "")) if isinstance(body, dict) else "", label)
            if not got:
                return json_response({"error": "that code is wrong or used"}, 403)
            token, sid = got
            owner = await run(wb.owner_of, token)
        scope = hashlib.sha256(f"whiteboard-cache:{owner}".encode()).hexdigest()
        return json_response({"token": token, "id": sid, "scope": scope})

    @app.get("/v1/wb/sessions")
    async def wb_sessions(owner: str = Depends(wb_user)):
        return json_response({"sessions": await run(wb.sessions, owner)})

    @app.delete("/v1/wb/sessions/{sid}")
    async def wb_revoke(sid: str, owner: str = Depends(wb_user)):
        return json_response({"ok": await run(wb.revoke, owner, sid)})

    limits = {"element": Whiteboard.MAX_ELEMENT_BYTES, "push": Whiteboard.MAX_PUSH_BYTES,
              "elements": Whiteboard.MAX_ELEMENTS_PER_PUSH}

    @app.get("/v1/wb/scene")
    async def wb_pull(since: int = 0, owner: str = Depends(wb_user)):
        return json_response({**await run(wb.pull, owner, max(0, since)), "limits": limits})

    @app.post("/v1/wb/scene")
    async def wb_push(request: Request, owner: str = Depends(wb_user)):
        """Merges the valid elements; the rest come back in `refused` ({id, reason}) so one can't hold up the others."""
        body = await read_json(request, Whiteboard.MAX_PUSH_BYTES)
        op = body.get("op") if isinstance(body, dict) else None
        raw = body.get("elements") if isinstance(body, dict) else None
        if not isinstance(op, str) or not OP_ID.match(op) or not isinstance(raw, list):
            return json_response({"error": "bad push"}, 400)
        if len(raw) > Whiteboard.MAX_ELEMENTS_PER_PUSH:
            return json_response({"error": "too many elements", "limits": limits}, 400)
        elements, refused = [], []
        for e in raw:
            problem = element_problem(e)
            if problem:
                eid = e.get("id") if isinstance(e, dict) and isinstance(e.get("id"), str) else None
                refused.append({"id": eid[:64] if eid else None, "reason": problem})
            else:
                elements.append(e)
        seen = body.get("seen") if isinstance(body.get("seen"), dict) else {}
        seen = {k: v for k, v in seen.items() if isinstance(k, str) and isinstance(v, int)}
        return json_response({**await run(wb.push, owner, op, elements, seen), "refused": refused})

    @app.api_route("/v1/wb/view/{client}", methods=["GET", "PUT"])
    async def wb_view(client: str, request: Request, owner: str = Depends(wb_user)):
        if not OP_ID.match(client):
            return json_response({"error": "bad client"}, 400)
        if request.method == "GET":
            return json_response({"view": await run(wb.view, owner, client)})
        view = await read_json(request, Whiteboard.MAX_SMALL_BODY, "bad view")
        if not isinstance(view, dict):
            return json_response({"error": "bad view"}, 400)
        await run(wb.set_view, owner, client, view)
        return json_response({"ok": True})

    @app.api_route("/v1/wb/files/{fid}", methods=["GET", "PUT"])
    async def wb_file(fid: str, request: Request, owner: str = Depends(wb_user)):
        if not FILE_ID.match(fid):
            return json_response({"error": "bad file id"}, 400)
        if request.method == "GET":
            info = await run(wb.file_info, owner, fid)
            if not info:
                return json_response({"error": "not found"}, 404)
            # An id always holds the same bytes (a different upload is refused), so browsers may keep it for good.
            headers = {"etag": f'"{info[1]}"', "cache-control": "private, max-age=31536000, immutable",
                       "vary": "Authorization, X-Api-Key", "x-content-type-options": "nosniff"}
            if info[0] == "image/svg+xml":
                headers["content-security-policy"] = "sandbox"
            asked = {t.strip().removeprefix("W/") for t in request.headers.get("if-none-match", "").split(",")}
            if headers["etag"] in asked or "*" in asked:
                return Response(status_code=304, headers=headers)
            try:
                got = await run(wb.get_file, owner, fid)
            except OSError:
                return json_response({"error": "damaged"}, 500)
            if not got:
                return json_response({"error": "not found"}, 404)
            return Response(got[1], media_type=got[0], headers=headers)
        mime = request.headers.get("content-type", "").split(";")[0].strip()
        if not MIME.match(mime):
            return json_response({"error": "images only"}, 415)
        data = await read_body(request, Whiteboard.MAX_FILE_BYTES)
        if not data:
            return json_response({"error": "empty"}, 400)
        result = await run(wb.put_file, owner, fid, mime, data)
        if result == "different":
            return json_response({"error": "that id has different bytes"}, 409)
        return json_response({"ok": True, "stored": result == "stored"})

    @app.api_route("/v1/wb/ops", methods=["GET", "POST"])
    async def wb_ops(request: Request, status: str | None = None, notes: bool = False, inked: bool = False, owner: str = Depends(wb_user)):
        if request.method == "GET":
            found = await run(wb.ops, owner, status if status in ("pending", "applied", "failed") else None, notes)
            return json_response({"ops": found} | ({"inked": await run(wb.inked, owner)} if inked else {}))
        op = clean_op(await read_json(request, Whiteboard.MAX_OP_BODY, "bad op"))
        if not op:
            return json_response({"error": "bad op"}, 400)
        saved = await run(wb.add_op, owner, op)
        return json_response(saved) if saved else json_response({"error": "save the selected text or images first"}, 409)

    @app.post("/v1/wb/notes/{eid}")
    async def wb_note(eid: str, owner: str = Depends(wb_user)):
        if not ELEMENT_ID.fullmatch(eid):
            return json_response({"error": "bad element id"}, 400)
        return json_response({"queued": await run(wb.send_now, owner, eid)})

    @app.post("/v1/wb/ops/{oid}")
    async def wb_answer(oid: str, request: Request, owner: str = Depends(phone)):
        if not OP_ID.fullmatch(oid):
            return json_response({"error": "bad op id"}, 400)
        body = await read_json(request, Whiteboard.MAX_SMALL_BODY, "bad answer")
        if not isinstance(body, dict) or body.get("status") not in ("applied", "failed"):
            return json_response({"error": "bad answer"}, 400)
        result = {k: str(body[k])[:200] for k in ("taskId", "title", "taskStatus", "error") if k in body}
        return json_response({"ok": await run(wb.answer_op, owner, oid, body["status"], result)})

    # ----- the laptop (v2.1 §3) -----

    @app.post("/v1/desk/cards")
    async def desk_post(request: Request, owner: str = Depends(wb_user)):
        body = await read_json(request, Desk.MAX_CARDS_BODY)
        raw = body.get("cards") if isinstance(body, dict) else None
        if not isinstance(raw, list) or len(raw) > Desk.MAX_CARDS:
            return json_response({"error": f"cards must be a list of at most {Desk.MAX_CARDS}"}, 400)
        cards = [c for c in map(clean_card, raw) if c]
        stored = await run(desk.add, owner, cards)
        return json_response({"stored": stored, "refused": len(raw) - len(cards)})

    @app.get("/v1/desk/cards")
    async def desk_pull(after: int = 0, owner: str = Depends(phone)):
        cards, cursor = await run(desk.since, owner, after)
        return json_response({"cards": cards, "cursor": cursor})

    @app.api_route("/v1/desk/day", methods=["GET", "PUT"])
    async def desk_day(request: Request, owner: str = Depends(wb_user)):
        if request.method == "PUT":
            if not request.headers.get("x-api-key"):
                return json_response({"error": "only the phone posts the day"}, 403)
            body = await read_json(request, Desk.MAX_DAY_BODY)
            if not isinstance(body, dict):
                return json_response({"error": "bad day"}, 400)
            await run(desk.put_day, owner, body)
            return json_response({"ok": True})
        day = await run(desk.day, owner)
        return json_response(day) if day else json_response({"error": "no day yet"}, 404)

    @app.api_route("/v1/desk/details", methods=["GET", "POST"])
    async def desk_details(request: Request, after: int = 0, owner: str = Depends(wb_user)):
        if request.method == "POST":
            answer = clean_details(await read_json(request, Desk.MAX_DAY_BODY))
            if not answer:
                return json_response({"error": "bad details"}, 400)
            await run(desk.add_details, owner, answer)
            return json_response({"ok": True})
        answers, cursor = await run(desk.details_since, owner, after)
        return json_response({"answers": answers, "cursor": cursor})

    PUBLIC = {"manifest.webmanifest": "application/manifest+json", "sw.js": "text/javascript", "icon-180.png": "image/png",
              "icon-512.png": "image/png", "desk.sh": "text/x-shellscript", "productium_desk.py": "text/x-python",
              "productium-desk.service": "text/plain"}

    @app.get("/whiteboard/{name}")
    async def whiteboard_public(name: str, request: Request):
        path = WEB / name
        if name not in PUBLIC or not path.is_file():
            return json_response({"error": "not found"}, 404)
        headers = {"cache-control": "no-cache"} | ({"service-worker-allowed": "/"} if name == "sw.js" else {})
        if name == "desk.sh":
            # The laptop pairs with, and updates from, the server its setup line named (production or preview).
            host = request.headers.get("host", "")
            if not re.fullmatch(r"[A-Za-z0-9.-]+(:\d+)?", host):
                return json_response({"error": "bad host"}, 400)
            scheme = "http" if host.split(":")[0] in ("127.0.0.1", "localhost") else "https"
            return Response(path.read_text().replace("@SERVER@", f"{scheme}://{host}"), media_type=PUBLIC[name], headers=headers)
        return FileResponse(path, media_type=PUBLIC[name], headers=headers)

    @app.get("/")
    @app.get("/whiteboard")
    async def whiteboard_page():
        page = WEB / "index.html"
        if not page.is_file():
            return json_response({"error": "the whiteboard page isn't built (server/web)"}, 503)
        return FileResponse(page, headers={"cache-control": "no-cache"})

    @app.get("/whiteboard/assets/{name:path}")
    async def whiteboard_asset(name: str):
        path = (WEB / "assets" / name).resolve()
        if not path.is_file() or (WEB / "assets").resolve() not in path.parents:
            return json_response({"error": "not found"}, 404)
        return FileResponse(path, headers={"cache-control": "public, max-age=31536000, immutable"})

    return app


def main() -> None:
    import uvicorn
    uvicorn.run(create_app(), host=_env("PRODUCTIUM_SERVER_HOST", "127.0.0.1"),
                port=int(_env("PRODUCTIUM_SERVER_PORT", str(defaults.PORT))), proxy_headers=True, log_level="warning")
