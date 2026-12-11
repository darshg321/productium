"""Productium server: the app's one address on the internet (productium.darsh.app; preview.productium.darsh.app).

Caddy sends these paths here (127.0.0.1:8790, preview 8791); every other /v1/* and /health goes to claude-server
(127.0.0.1:8787), which stays bound to localhost.

  GET    /v1/g/:group                       the group's members (leaderboard)
  PUT    /v1/g/:group/m/:member             your row; `Authorization: Bearer <member key>` (the first write claims it)
  DELETE /v1/g/:group/m/:member             leave the group
  GET|PUT /v1/g/:group/m/:member/activity   members' live days / your day (members only)
  PUT|POST /v1/g/:group/m/:member/pick      pick another member's task for a day / mark your pick done
  PUT    /v1/backup                         an encrypted backup (the app encrypts; the server never sees the data)
  GET    /v1/backup                         the newest one
  GET    /v1/backup/list                    [{at, bytes}], newest first (also for reading a backup by hand)
  GET    /v1/backup/proposal?after=         a backup staged for the phone to offer (204: none newer)
  /v1/wb/pair, /session(s), /scene, /view/:client, /files/:id, /ops[/:id]   Whiteboard (`whiteboard.py`)
  GET    /, /whiteboard, /whiteboard/assets/*                              the Whiteboard page (built from web/)
  GET    /health                            liveness (only reachable on the Pi)

Backups and the phone's Whiteboard calls are keyed by the device's claude-server key (`x-api-key`), checked against
claude-server's /v1/usage; browsers use a Whiteboard session token instead.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
import time
from dataclasses import dataclass, field
from pathlib import Path

import httpx
from fastapi import FastAPI, Header, Request, Response
from fastapi.responses import FileResponse, JSONResponse

from .backups import BackupStore
from .board import DAY, Board, clean, clean_activity, ID
from .whiteboard import FILE_ID, MIME, OP_ID, Whiteboard, clean_element, clean_op

WEB = Path(__file__).resolve().parent / "web"


def _env(name: str, default: str) -> str:
    return os.environ.get(name, default)


@dataclass
class Settings:
    data_dir: Path = field(default_factory=lambda: Path(_env("PRODUCTIUM_SERVER_DATA", "/var/lib/productium-server")))
    upstream: str = field(default_factory=lambda: _env("PRODUCTIUM_SERVER_UPSTREAM", "http://127.0.0.1:8787"))
    max_backup_bytes: int = field(default_factory=lambda: int(_env("PRODUCTIUM_SERVER_MAX_BACKUP", str(40 << 20))))
    backups_kept: int = field(default_factory=lambda: int(_env("PRODUCTIUM_SERVER_BACKUPS_KEPT", "6")))


def json_response(body, status: int = 200) -> JSONResponse:
    return JSONResponse(body, status_code=status, headers={"cache-control": "no-store"})


# SQLite and file writes block; they run in worker threads so one slow write (a 40 MB backup) doesn't stall the rest.
run = asyncio.to_thread


def bearer(request: Request) -> str | None:
    """The member key from `Authorization: Bearer <key>` (any case) or a bare key, when it's a valid id."""
    auth = request.headers.get("authorization", "").strip()
    if auth.lower().startswith("bearer "):
        auth = auth[7:].strip()
    return auth if ID.fullmatch(auth) else None


async def read_body(request: Request, limit: int) -> bytes:
    """The request body, or OverflowError past `limit` bytes (checked as it streams, not after)."""
    raw = bytearray()
    async for chunk in request.stream():
        raw.extend(chunk)
        if len(raw) > limit:
            raise OverflowError
    return bytes(raw)


def create_app(settings: Settings | None = None, transport: httpx.AsyncBaseTransport | None = None) -> FastAPI:
    s = settings or Settings()
    s.data_dir.mkdir(parents=True, exist_ok=True)
    board = Board(s.data_dir / "board.db")
    backups = BackupStore(s.data_dir / "backups", keep=s.backups_kept)
    wb = Whiteboard(s.data_dir)
    upstream = httpx.AsyncClient(base_url=s.upstream, transport=transport, timeout=10)
    valid: dict[str, float] = {}

    app = FastAPI(title="productium-server", docs_url=None, redoc_url=None, openapi_url=None)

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
    async def member(group: str, member: str, request: Request):
        if not ID.fullmatch(group) or not ID.fullmatch(member):
            return json_response({"error": "not found"}, 404)
        key = bearer(request)
        if not key:
            return json_response({"error": "missing key"}, 401)
        digest = hashlib.sha256(key.encode()).hexdigest()
        if request.method == "DELETE":
            status = await run(board.delete, group, member, digest)
            return json_response({"ok": True} if status == 200 else {"error": "not your row"}, status)
        if request.method != "PUT":
            return json_response({"error": "method"}, 405)
        try:
            post = clean(json.loads(await read_body(request, Board.MAX_BODY)))
        except OverflowError:
            return json_response({"error": "too big"}, 413)
        except ValueError:
            return json_response({"error": "bad json"}, 400)
        if not post:
            return json_response({"error": "bad post"}, 400)
        status = await run(board.put, group, member, digest, post)
        errors = {403: "not your row", 409: "group full"}
        return json_response({"ok": True} if status == 200 else {"error": errors[status]}, status)

    @app.api_route("/v1/g/{group}/m/{member}/activity", methods=["GET", "PUT"])
    async def activity(group: str, member: str, request: Request):
        if not ID.fullmatch(group) or not ID.fullmatch(member):
            return json_response({"error": "not found"}, 404)
        key = bearer(request)
        if not key:
            return json_response({"error": "missing key"}, 401)
        digest = hashlib.sha256(key.encode()).hexdigest()
        if not await run(board.is_member, group, member, digest):
            return json_response({"error": "not a member"}, 403)
        if request.method == "GET":
            at = request.query_params.get("at")
            if at is not None and not (at.isdigit() and len(at) <= 11):
                return json_response({"error": "bad at"}, 400)
            return json_response({"members": await run(board.activity_members, group, int(at) if at else None)})
        try:
            post = clean_activity(json.loads(await read_body(request, Board.MAX_ACTIVITY_BODY)), time.time())
        except OverflowError:
            return json_response({"error": "too big"}, 413)
        except (ValueError, RecursionError):
            post = None
        if not post:
            return json_response({"error": "bad activity"}, 400)
        status = await run(board.put_activity, group, member, digest, post)
        return json_response({"ok": status == 200}, status)

    @app.api_route("/v1/g/{group}/m/{member}/pick", methods=["PUT", "POST"])
    async def pick(group: str, member: str, request: Request):
        """PUT picks another member's task for a day; POST marks your own pick done (or not)."""
        if not ID.fullmatch(group) or not ID.fullmatch(member):
            return json_response({"error": "not found"}, 404)
        key = bearer(request)
        if not key:
            return json_response({"error": "missing key"}, 401)
        digest = hashlib.sha256(key.encode()).hexdigest()
        try:
            body = json.loads(await read_body(request, 2048))
        except OverflowError:
            return json_response({"error": "too big"}, 413)
        except ValueError:
            return json_response({"error": "bad json"}, 400)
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

    @app.put("/v1/backup")
    async def put_backup(request: Request, x_api_key: str | None = Header(default=None)):
        owner = await device(x_api_key)
        if not owner:
            return json_response({"error": "invalid or missing API key"}, 401)
        declared = int(request.headers.get("content-length") or 0)
        if declared > s.max_backup_bytes:
            return json_response({"error": "too big"}, 413)
        try:
            data = await read_body(request, s.max_backup_bytes)
        except OverflowError:
            return json_response({"error": "too big"}, 413)
        if not data:
            return json_response({"error": "empty"}, 400)
        at = await run(backups.put, owner, data)
        return json_response({"ok": True, "at": at, "bytes": len(data)})

    @app.get("/v1/backup")
    async def get_backup(x_api_key: str | None = Header(default=None)):
        owner = await device(x_api_key)
        if not owner:
            return json_response({"error": "invalid or missing API key"}, 401)
        newest = await run(backups.newest, owner)
        if not newest:
            return json_response({"error": "no backup"}, 404)
        at, data = newest
        return Response(data, media_type="application/octet-stream",
                        headers={"x-backup-at": str(at), "cache-control": "no-store"})

    @app.get("/v1/backup/list")
    async def list_backups(x_api_key: str | None = Header(default=None)):
        owner = await device(x_api_key)
        if not owner:
            return json_response({"error": "invalid or missing API key"}, 401)
        return json_response({"backups": await run(backups.list, owner)})

    @app.get("/v1/backup/proposal")
    async def backup_proposal(after: int = 0, x_api_key: str | None = Header(default=None)):
        owner = await device(x_api_key)
        if not owner:
            return json_response({"error": "invalid or missing API key"}, 401)
        proposal = await run(backups.proposal, owner, after)
        headers = {"cache-control": "no-store"}
        if not proposal:
            return Response(status_code=204, headers=headers)
        at, data = proposal
        return Response(data, media_type="application/octet-stream", headers={**headers, "x-backup-at": str(at)})

    # ----- whiteboard (v1.8) -----

    async def wb_owner(request: Request) -> str | None:
        """The board's owner: a browser or web view's session token, or the phone's own API key."""
        auth = request.headers.get("authorization", "")
        if auth.lower().startswith("bearer "):
            return await run(wb.owner_of, auth[7:].strip())
        return await device(request.headers.get("x-api-key"))

    async def body_json(request: Request, limit: int):
        return json.loads(await read_body(request, limit))

    def denied():
        return json_response({"error": "not signed in"}, 401)

    @app.post("/v1/wb/pair")
    async def wb_pair(x_api_key: str | None = Header(default=None)):
        owner = await device(x_api_key)
        if not owner:
            return json_response({"error": "invalid or missing API key"}, 401)
        return json_response({"code": await run(wb.pair, owner), "expiresIn": Whiteboard.PAIRING_SECONDS})

    @app.post("/v1/wb/session")
    async def wb_session(request: Request, x_api_key: str | None = Header(default=None)):
        try:
            body = await body_json(request, 1024)
        except (ValueError, OverflowError):
            body = {}
        label = str(body.get("label") or "Browser") if isinstance(body, dict) else "Browser"
        if x_api_key:
            owner = await device(x_api_key)
            if not owner:
                return json_response({"error": "invalid or missing API key"}, 401)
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
    async def wb_sessions(request: Request):
        owner = await wb_owner(request)
        return json_response({"sessions": await run(wb.sessions, owner)}) if owner else denied()

    @app.delete("/v1/wb/sessions/{sid}")
    async def wb_revoke(sid: str, request: Request):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        return json_response({"ok": await run(wb.revoke, owner, sid)})

    @app.get("/v1/wb/scene")
    async def wb_pull(request: Request, since: int = 0):
        owner = await wb_owner(request)
        return json_response(await run(wb.pull, owner, max(0, since))) if owner else denied()

    @app.post("/v1/wb/scene")
    async def wb_push(request: Request):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        try:
            body = await body_json(request, 8 << 20)
        except OverflowError:
            return json_response({"error": "too big"}, 413)
        except ValueError:
            return json_response({"error": "bad json"}, 400)
        op = body.get("op") if isinstance(body, dict) else None
        raw = body.get("elements") if isinstance(body, dict) else None
        if not isinstance(op, str) or not OP_ID.match(op) or not isinstance(raw, list) or len(raw) > Whiteboard.MAX_ELEMENTS_PER_PUSH:
            return json_response({"error": "bad push"}, 400)
        elements = [clean_element(e) for e in raw]
        if any(e is None for e in elements):
            return json_response({"error": "bad element"}, 400)
        seen = body.get("seen") if isinstance(body.get("seen"), dict) else {}
        seen = {k: v for k, v in seen.items() if isinstance(k, str) and isinstance(v, int)}
        return json_response(await run(wb.push, owner, op, elements, seen))

    @app.api_route("/v1/wb/view/{client}", methods=["GET", "PUT"])
    async def wb_view(client: str, request: Request):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        if not OP_ID.match(client):
            return json_response({"error": "bad client"}, 400)
        if request.method == "GET":
            return json_response({"view": await run(wb.view, owner, client)})
        try:
            view = await body_json(request, 4096)
        except (ValueError, OverflowError):
            return json_response({"error": "bad view"}, 400)
        if not isinstance(view, dict):
            return json_response({"error": "bad view"}, 400)
        await run(wb.set_view, owner, client, view)
        return json_response({"ok": True})

    @app.api_route("/v1/wb/files/{fid}", methods=["GET", "PUT"])
    async def wb_file(fid: str, request: Request):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        if not FILE_ID.match(fid):
            return json_response({"error": "bad file id"}, 400)
        if request.method == "GET":
            try:
                got = await run(wb.get_file, owner, fid)
            except OSError:
                return json_response({"error": "damaged"}, 500)
            if not got:
                return json_response({"error": "not found"}, 404)
            return Response(got[1], media_type=got[0], headers={"cache-control": "no-store"})
        mime = request.headers.get("content-type", "").split(";")[0].strip()
        if not MIME.match(mime):
            return json_response({"error": "images only"}, 415)
        try:
            data = await read_body(request, Whiteboard.MAX_FILE_BYTES)
        except OverflowError:
            return json_response({"error": "too big"}, 413)
        if not data:
            return json_response({"error": "empty"}, 400)
        result = await run(wb.put_file, owner, fid, mime, data)
        if result == "different":
            return json_response({"error": "that id has different bytes"}, 409)
        return json_response({"ok": True, "stored": result == "stored"})

    @app.api_route("/v1/wb/ops", methods=["GET", "POST"])
    async def wb_ops(request: Request, status: str | None = None):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        if request.method == "GET":
            return json_response({"ops": await run(wb.ops, owner, status if status in ("pending", "applied", "failed") else None)})
        try:
            op = clean_op(await body_json(request, 64 << 10))
        except (ValueError, OverflowError):
            op = None
        if not op:
            return json_response({"error": "bad op"}, 400)
        saved = await run(wb.add_op, owner, op)
        return json_response(saved) if saved else json_response({"error": "save the selected text or images first"}, 409)

    @app.post("/v1/wb/ops/{oid}")
    async def wb_answer(oid: str, request: Request, x_api_key: str | None = Header(default=None)):
        owner = await device(x_api_key)
        if not owner:
            return denied()
        if not OP_ID.fullmatch(oid):
            return json_response({"error": "bad op id"}, 400)
        try:
            body = await body_json(request, 4096)
        except (ValueError, OverflowError):
            body = None
        if not isinstance(body, dict) or body.get("status") not in ("applied", "failed"):
            return json_response({"error": "bad answer"}, 400)
        result = {k: str(body[k])[:200] for k in ("taskId", "title", "taskStatus", "error") if k in body}
        return json_response({"ok": await run(wb.answer_op, owner, oid, body["status"], result)})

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
                port=int(_env("PRODUCTIUM_SERVER_PORT", "8790")), proxy_headers=True, log_level="warning")
