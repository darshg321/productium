import sys
from pathlib import Path

import httpx
import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from productium_server.app import Settings, create_app  # noqa: E402

GOOD = "cs_good-key"
PHONE = {"x-api-key": GOOD}


def upstream(request: httpx.Request) -> httpx.Response:
    """claude-server's /v1/usage: only GOOD is a valid device key."""
    assert request.url.path == "/v1/usage"
    return httpx.Response(200 if request.headers.get("x-api-key") == GOOD else 401, json={})


@pytest.fixture()
def settings(tmp_path):
    return Settings(data_dir=tmp_path, max_backup_bytes=1000, backups_kept=2)


@pytest.fixture()
def client(settings):
    with TestClient(create_app(settings, transport=httpx.MockTransport(upstream))) as c:
        yield c
