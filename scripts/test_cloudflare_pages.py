"""Tests for cloudflare_pages.py against a fake API; nothing is sent to Cloudflare.

Run with:
    uv run pytest scripts/test_cloudflare_pages.py
"""

from __future__ import annotations

import io
import json
import urllib.error
from pathlib import Path
from typing import Any

import cloudflare_pages
import pytest


@pytest.fixture(autouse=True)
def _no_waiting(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(cloudflare_pages.time, "sleep", lambda _seconds: None)


def _project(live: str | None, branch: str = "main") -> dict[str, Any]:
    deployment = None if live is None else {"id": live}
    return {
        "production_branch": branch,
        "subdomain": "playwarmer-x1y.pages.dev",
        "canonical_deployment": deployment,
    }


def _serve(
    monkeypatch: pytest.MonkeyPatch, project: dict[str, Any] | None
) -> list[tuple[str, str]]:
    """Fake the API around one project; return the list of calls made to it."""
    calls: list[tuple[str, str]] = []

    def api(method: str, path: str, body: dict[str, str] | None = None) -> Any:
        calls.append((method, path))
        return _project(None) if body else project

    monkeypatch.setattr(cloudflare_pages, "api", api)
    return calls


def test_a_missing_project_is_created(monkeypatch: pytest.MonkeyPatch) -> None:
    calls = _serve(monkeypatch, None)
    assert cloudflare_pages.project_outputs() == {
        "address": "https://playwarmer-x1y.pages.dev",
        "previous": "",
    }
    assert calls == [("GET", "/playwarmer"), ("POST", "")]


def test_another_production_branch_is_refused(monkeypatch: pytest.MonkeyPatch) -> None:
    _serve(monkeypatch, _project("a", branch="master"))
    with pytest.raises(SystemExit, match="production branch"):
        cloudflare_pages.project_outputs()


@pytest.mark.parametrize(
    ("previous", "live", "said", "posted"),
    [
        ("old", "new", "Rolled production back", True),
        ("old", "old", "nothing to roll back", False),
        ("", "new", "no previous production deployment", False),
    ],
)
def test_rollback(
    monkeypatch: pytest.MonkeyPatch, previous: str, live: str, said: str, posted: bool
) -> None:
    calls = _serve(monkeypatch, _project(live))
    assert said in cloudflare_pages.rollback(previous)
    assert (("POST", "/playwarmer/deployments/old/rollback") in calls) is posted


def test_a_reply_that_is_not_json_is_retried(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("CLOUDFLARE_ACCOUNT_ID", "account")
    monkeypatch.setenv("CLOUDFLARE_API_TOKEN", "token")
    replies = iter([b"<html>busy</html>", b'{"result": "done"}'])
    monkeypatch.setattr(
        cloudflare_pages.urllib.request, "urlopen", lambda *_a, **_k: io.BytesIO(next(replies))
    )
    assert cloudflare_pages.api("GET", "/x") == "done"


@pytest.mark.parametrize(("codes", "tries"), [([503, 503], 3), ([503] * 3, 3), ([403], 1)])
def test_outages_are_retried_and_refusals_are_not(
    monkeypatch: pytest.MonkeyPatch, codes: list[int], tries: int
) -> None:
    monkeypatch.setenv("CLOUDFLARE_ACCOUNT_ID", "account")
    monkeypatch.setenv("CLOUDFLARE_API_TOKEN", "hidden\n-token\n")
    seen: list[str] = []

    def urlopen(request: Any, timeout: int) -> io.BytesIO:
        seen.append(request.get_header("Authorization"))
        if len(seen) <= len(codes):
            raise urllib.error.HTTPError("", codes[len(seen) - 1], "", None, io.BytesIO(b"why"))  # type: ignore[arg-type]
        return io.BytesIO(b'{"result": "done"}')

    monkeypatch.setattr(cloudflare_pages.urllib.request, "urlopen", urlopen)
    if len(codes) == 2:
        assert cloudflare_pages.api("POST", "/x/rollback") == "done"
    else:
        with pytest.raises(SystemExit, match=f"answered {codes[0]}: why") as stopped:
            cloudflare_pages.api("POST", "/x/rollback")
        assert "hidden-token" not in str(stopped.value)
    assert seen == ["Bearer hidden-token"] * tries


def test_a_deploy_that_goes_live_late_is_rolled_back(monkeypatch: pytest.MonkeyPatch) -> None:
    live = iter([_project("old"), _project("new")])
    posted: list[str] = []

    def api(method: str, path: str, body: dict[str, str] | None = None) -> Any:
        return next(live) if method == "GET" else posted.append(path)

    monkeypatch.setattr(cloudflare_pages, "api", api)
    assert "Rolled production back" in cloudflare_pages.rollback("old")
    assert posted == ["/playwarmer/deployments/old/rollback"]


def test_url_comes_from_wranglers_output(tmp_path: Path) -> None:
    out = tmp_path / "out.ndjson"
    entries = [
        {"type": "wrangler-session"},
        {"type": "pages-deploy-detailed", "url": "https://abc.playwarmer.pages.dev"},
    ]
    out.write_text("".join(json.dumps(e) + "\n" for e in entries), encoding="utf-8")
    assert cloudflare_pages.deployed_url(out) == "https://abc.playwarmer.pages.dev"
    out.write_text(json.dumps(entries[0]) + "\n", encoding="utf-8")
    with pytest.raises(SystemExit):
        cloudflare_pages.deployed_url(out)
