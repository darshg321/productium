"""Productium server: the app's one address on the internet (https://productium.darsh.app).

Caddy on the Pi sends these paths here (127.0.0.1:8790) and every other /v1/* and /health to claude-server
(127.0.0.1:8787), which stays bound to localhost:

  GET    /v1/g/:group                 the group's members (leaderboard, same API as the old Cloudflare Worker)
  PUT    /v1/g/:group/m/:member       your row; `Authorization: Bearer <member key>` (the first write sets it)
  DELETE /v1/g/:group/m/:member       leave the group
  PUT    /v1/backup                   an encrypted backup (the app encrypts; the server never sees the data)
  GET    /v1/backup                   the newest one
  GET    /v1/backup/list              [{at, bytes}], newest first
  GET    /health                      liveness (only reachable on the Pi)
  /v1/wb/*, /whiteboard                v1.8 Whiteboard: one synced Excalidraw canvas per device (`whiteboard.py`)

Backups are keyed by the device's claude-server key (`x-api-key`), checked against claude-server's /v1/usage.
"""
from __future__ import annotations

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
        if not ID.match(group):
            return json_response({"error": "not found"}, 404)
        return json_response({"members": board.members(group)})

    @app.api_route("/v1/g/{group}/m/{member}", methods=["PUT", "DELETE", "GET", "POST"])
    async def member(group: str, member: str, request: Request):
        if not ID.match(group) or not ID.match(member):
            return json_response({"error": "not found"}, 404)
        auth = request.headers.get("authorization", "")
        auth = auth[7:].strip() if auth.lower().startswith("bearer ") else auth.strip()
        if not ID.match(auth):
            return json_response({"error": "missing key"}, 401)
        digest = hashlib.sha256(auth.encode()).hexdigest()
        owner = board.owner(group, member)
        if owner and owner != digest:
            return json_response({"error": "not your row"}, 403)
        if request.method == "DELETE":
            board.delete(group, member)
            return json_response({"ok": True})
        if request.method != "PUT":
            return json_response({"error": "method"}, 405)
        raw = await request.body()
        if len(raw) > Board.MAX_BODY:
            return json_response({"error": "too big"}, 413)
        try:
            post = clean(json.loads(raw))
        except ValueError:
            return json_response({"error": "bad json"}, 400)
        if not post:
            return json_response({"error": "bad post"}, 400)
        if not owner and board.count(group) >= Board.MAX_MEMBERS:
            return json_response({"error": "group full"}, 409)
        board.put(group, member, digest, post)
        return json_response({"ok": True})

    @app.api_route("/v1/g/{group}/m/{member}/activity", methods=["GET", "PUT"])
    async def activity(group: str, member: str, request: Request):
        if not ID.fullmatch(group) or not ID.fullmatch(member):
            return json_response({"error": "not found"}, 404)
        auth = request.headers.get("authorization", "").removeprefix("Bearer ")
        if not ID.fullmatch(auth):
            return json_response({"error": "missing key"}, 401)
        digest = hashlib.sha256(auth.encode()).hexdigest()
        if board.owner(group, member) != digest:
            return json_response({"error": "not a member"}, 403)
        if request.method == "GET":
            at = request.query_params.get("at")
            if at is not None and not (at.isdigit() and len(at) <= 11):
                return json_response({"error": "bad at"}, 400)
            return json_response({"members": board.activity_members(group, int(at) if at else None)})
        raw = bytearray()
        async for chunk in request.stream():
            if len(raw) + len(chunk) > Board.MAX_ACTIVITY_BODY:
                return json_response({"error": "too big"}, 413)
            raw.extend(chunk)
        try:
            post = clean_activity(json.loads(raw), time.time())
        except (ValueError, RecursionError):
            post = None
        if not post:
            return json_response({"error": "bad activity"}, 400)
        status = board.put_activity(group, member, digest, post)
        return json_response({"ok": status == 200}, status)

    @app.api_route("/v1/g/{group}/m/{member}/pick", methods=["PUT", "POST"])
    async def pick(group: str, member: str, request: Request):
        """PUT picks another member's task for a day; POST marks your own pick done (or not)."""
        if not ID.fullmatch(group) or not ID.fullmatch(member):
            return json_response({"error": "not found"}, 404)
        auth = request.headers.get("authorization", "").removeprefix("Bearer ")
        if not ID.fullmatch(auth):
            return json_response({"error": "missing key"}, 401)
        digest = hashlib.sha256(auth.encode()).hexdigest()
        raw = await request.body()
        if len(raw) > 2048:
            return json_response({"error": "too big"}, 413)
        try:
            body = json.loads(raw)
        except ValueError:
            return json_response({"error": "bad json"}, 400)
        day = body.get("day") if isinstance(body, dict) else None
        if not isinstance(day, str) or not DAY.fullmatch(day):
            return json_response({"error": "bad day"}, 400)
        if request.method == "POST":
            status = board.pick_done(group, member, digest, day, bool(body.get("done", True)))
            return json_response({"ok": status == 200}, status)
        target, title = body.get("member"), body.get("title")
        if not isinstance(target, str) or not ID.fullmatch(target) or not isinstance(title, str) or not title.strip():
            return json_response({"error": "bad pick"}, 400)
        status = board.pick(group, member, digest, target, day, title.strip()[:120])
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
        data = bytearray()
        async for chunk in request.stream():
            data += chunk
            if len(data) > s.max_backup_bytes:
                return json_response({"error": "too big"}, 413)
        if not data:
            return json_response({"error": "empty"}, 400)
        at = backups.put(owner, bytes(data))
        return json_response({"ok": True, "at": at, "bytes": len(data)})

    @app.get("/v1/backup")
    async def get_backup(x_api_key: str | None = Header(default=None)):
        owner = await device(x_api_key)
        if not owner:
            return json_response({"error": "invalid or missing API key"}, 401)
        newest = backups.newest(owner)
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
        return json_response({"backups": backups.list(owner)})

    @app.get("/v1/backup/proposal")
    async def backup_proposal(after: int = 0, x_api_key: str | None = Header(default=None)):
        owner = await device(x_api_key)
        if not owner:
            return json_response({"error": "invalid or missing API key"}, 401)
        proposal = backups.proposal(owner, after)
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
            return wb.owner_of(auth[7:].strip())
        return await device(request.headers.get("x-api-key"))

    async def body_json(request: Request, limit: int):
        raw = bytearray()
        async for chunk in request.stream():
            raw.extend(chunk)
            if len(raw) > limit:
                raise OverflowError
        return json.loads(raw)

    def denied():
        return json_response({"error": "not signed in"}, 401)

    @app.post("/v1/wb/pair")
    async def wb_pair(x_api_key: str | None = Header(default=None)):
        owner = await device(x_api_key)
        if not owner:
            return json_response({"error": "invalid or missing API key"}, 401)
        return json_response({"code": wb.pair(owner), "expiresIn": Whiteboard.PAIRING_SECONDS})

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
            token, sid = wb.session_for(owner, label)
        else:
            got = wb.redeem(str(body.get("code", "")) if isinstance(body, dict) else "", label)
            if not got:
                return json_response({"error": "that code is wrong or used"}, 403)
            token, sid = got
            owner = wb.owner_of(token)
        scope = hashlib.sha256(f"whiteboard-cache:{owner}".encode()).hexdigest()
        return json_response({"token": token, "id": sid, "scope": scope})

    @app.get("/v1/wb/sessions")
    async def wb_sessions(request: Request):
        owner = await wb_owner(request)
        return json_response({"sessions": wb.sessions(owner)}) if owner else denied()

    @app.delete("/v1/wb/sessions/{sid}")
    async def wb_revoke(sid: str, request: Request):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        return json_response({"ok": wb.revoke(owner, sid)})

    @app.get("/v1/wb/scene")
    async def wb_pull(request: Request, since: int = 0):
        owner = await wb_owner(request)
        return json_response(wb.pull(owner, max(0, since))) if owner else denied()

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
        return json_response(wb.push(owner, op, elements, seen))

    @app.get("/v1/wb/conflicts")
    async def wb_conflicts(request: Request):
        owner = await wb_owner(request)
        return json_response({"conflicts": wb.conflicts(owner)}) if owner else denied()

    @app.get("/v1/wb/search")
    async def wb_search(request: Request, q: str = ""):
        owner = await wb_owner(request)
        return json_response({"hits": wb.search(owner, q[:200])}) if owner else denied()

    @app.api_route("/v1/wb/view/{client}", methods=["GET", "PUT"])
    async def wb_view(client: str, request: Request):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        if not OP_ID.match(client):
            return json_response({"error": "bad client"}, 400)
        if request.method == "GET":
            return json_response({"view": wb.view(owner, client)})
        try:
            view = await body_json(request, 4096)
        except (ValueError, OverflowError):
            return json_response({"error": "bad view"}, 400)
        if not isinstance(view, dict):
            return json_response({"error": "bad view"}, 400)
        wb.set_view(owner, client, view)
        return json_response({"ok": True})

    @app.get("/v1/wb/files")
    async def wb_files(request: Request):
        owner = await wb_owner(request)
        return json_response({"files": wb.file_list(owner)}) if owner else denied()

    @app.api_route("/v1/wb/files/{fid}", methods=["GET", "PUT"])
    async def wb_file(fid: str, request: Request):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        if not FILE_ID.match(fid):
            return json_response({"error": "bad file id"}, 400)
        if request.method == "GET":
            try:
                got = wb.get_file(owner, fid)
            except OSError:
                return json_response({"error": "damaged"}, 500)
            if not got:
                return json_response({"error": "not found"}, 404)
            return Response(got[1], media_type=got[0], headers={"cache-control": "no-store"})
        mime = request.headers.get("content-type", "").split(";")[0].strip()
        if not MIME.match(mime):
            return json_response({"error": "images only"}, 415)
        data = bytearray()
        async for chunk in request.stream():
            data += chunk
            if len(data) > Whiteboard.MAX_FILE_BYTES:
                return json_response({"error": "too big"}, 413)
        if not data:
            return json_response({"error": "empty"}, 400)
        result = wb.put_file(owner, fid, mime, bytes(data))
        if result == "different":
            return json_response({"error": "that id has different bytes"}, 409)
        return json_response({"ok": True, "stored": result == "stored"})

    @app.post("/v1/wb/checkpoint")
    async def wb_checkpoint(request: Request):
        owner = await wb_owner(request)
        return json_response({"rev": wb.checkpoint(owner)}) if owner else denied()

    @app.get("/v1/wb/checkpoints")
    async def wb_checkpoints(request: Request):
        owner = await wb_owner(request)
        return json_response({"checkpoints": wb.checkpoints(owner)}) if owner else denied()

    @app.get("/v1/wb/export")
    async def wb_export(request: Request):
        owner = await wb_owner(request)
        return json_response(wb.export(owner)) if owner else denied()

    @app.delete("/v1/wb")
    async def wb_delete(request: Request, confirm: str = ""):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        if confirm != "delete-everything":
            return json_response({"error": "pass confirm=delete-everything"}, 400)
        wb.delete(owner)
        return json_response({"ok": True})

    @app.api_route("/v1/wb/ops", methods=["GET", "POST"])
    async def wb_ops(request: Request, status: str | None = None):
        owner = await wb_owner(request)
        if not owner:
            return denied()
        if request.method == "GET":
            return json_response({"ops": wb.ops(owner, status if status in ("pending", "applied", "failed") else None)})
        try:
            op = clean_op(await body_json(request, 64 << 10))
        except (ValueError, OverflowError):
            op = None
        if not op:
            return json_response({"error": "bad op"}, 400)
        saved = wb.add_op(owner, op)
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
        return json_response({"ok": wb.answer_op(owner, oid, body["status"], result)})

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
