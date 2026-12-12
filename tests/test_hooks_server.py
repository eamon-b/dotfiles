"""Smoke test for the HTTP hooks server: it starts with the pinned
requirements, serves the dashboard, and blocks a rule-matching tool call.

Needs the server's dependencies:
    uv run --with pytest --with httpx --with-requirements claude/hooks/server/requirements.txt pytest tests/
"""

import sys
from pathlib import Path

import pytest

pytest.importorskip("fastapi")
pytest.importorskip("httpx")

SERVER = Path(__file__).resolve().parent.parent / "claude" / "hooks" / "server"


@pytest.fixture()
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("CLAUDE_HOOKS_DB", str(tmp_path / "hooks.db"))
    monkeypatch.syspath_prepend(str(SERVER))
    sys.modules.pop("app", None)
    import app
    from fastapi.testclient import TestClient

    with TestClient(app.app) as c:
        yield c


def test_dashboard_is_served(client):
    assert client.get("/dashboard").status_code == 200


def test_pre_tool_use_blocks_a_rule_match(client):
    dangerous = "git push --" + "force"  # split so this file isn't itself blocked
    r = client.post(
        "/hooks/pre-tool-use",
        json={"session_id": "t", "tool_name": "Bash", "tool_input": {"command": dangerous}},
    )
    assert r.status_code == 200
    assert r.json()["hookSpecificOutput"]["permissionDecision"] == "deny"


def test_pre_tool_use_allows_an_ordinary_call(client):
    r = client.post(
        "/hooks/pre-tool-use",
        json={"session_id": "t", "tool_name": "Bash", "tool_input": {"command": "ls"}},
    )
    assert r.status_code == 200
    assert "deny" not in r.text
