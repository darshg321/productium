"""Defaults the server and its deploy share: install.sh fills the Caddy site from these (`python -m` this module)."""
from __future__ import annotations

import sys
from pathlib import Path

PORT = 8790  # production; install.sh puts preview on PORT + 1
UPSTREAM = "http://127.0.0.1:8787"  # claude-server
MAX_BACKUP_BYTES = 40 << 20
WB_PUSH_BYTES = 8 << 20
WB_FILE_BYTES = 12 << 20
WB_ELEMENT_BYTES = 512 << 10  # one element; a bigger one is refused on its own, the rest of its push still lands
WB_ELEMENTS_PER_PUSH = 2000
WB_SESSION_IDLE_DAYS = 90  # a Whiteboard session not seen this long stops working


def caddy_size(n: int) -> str:
    return f"{n >> 20}MiB" if n % (1 << 20) == 0 else str(n)


def site(env_text: str) -> list[str]:
    """Caddy's values for a server env file: claude-server's address, the backup and Whiteboard body limits."""
    env = dict(line.split("=", 1) for line in env_text.splitlines() if "=" in line and not line.lstrip().startswith("#"))
    upstream = (env.get("PRODUCTIUM_SERVER_UPSTREAM") or UPSTREAM).split("://", 1)[-1].rstrip("/")
    backup = int(env.get("PRODUCTIUM_SERVER_MAX_BACKUP") or MAX_BACKUP_BYTES)
    return [upstream, caddy_size(backup), caddy_size(max(WB_PUSH_BYTES, WB_FILE_BYTES))]


if __name__ == "__main__":
    print(*site(Path(sys.argv[1]).read_text()) if len(sys.argv) > 1 else [PORT])
