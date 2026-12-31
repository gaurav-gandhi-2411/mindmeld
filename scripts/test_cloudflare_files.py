"""app/cloudflare/ must tell Cloudflare Pages what app/web/vercel.json tells Vercel.

Run with:
    uv run pytest scripts/test_cloudflare_files.py
"""

from __future__ import annotations

import json
from pathlib import Path

_ROOT = Path(__file__).resolve().parent.parent
_VERCEL = json.loads((_ROOT / "app/web/vercel.json").read_text(encoding="utf-8"))
_CLOUDFLARE = _ROOT / "app/cloudflare"


def _lines(name: str) -> list[str]:
    """The lines of a Pages config file that are not blank or comments."""
    text = (_CLOUDFLARE / name).read_text(encoding="utf-8")
    return [line for line in text.splitlines() if line.strip() and not line.startswith("#")]


def _source(vercel_source: str) -> str:
    """A vercel.json source pattern, written the Pages way."""
    return vercel_source.replace("(.*)", "*")


def test_headers_match() -> None:
    expected: list[str] = []
    for rule in _VERCEL["headers"]:
        expected.append(_source(rule["source"]))
        expected += [f"  {h['key']}: {h['value']}" for h in rule["headers"]]
    assert _lines("_headers") == expected


def test_rewrites_match() -> None:
    # Pages redirects /index.html to /, so the rewrite target is written "/".
    expected = [
        f"{_source(r['source'])} {r['destination'].removesuffix('index.html')} 200"
        for r in _VERCEL["rewrites"]
    ]
    assert _lines("_redirects") == expected


def test_vercel_json_has_nothing_else() -> None:
    # A new kind of setting there needs its Pages equivalent here.
    assert set(_VERCEL) == {"$schema", "rewrites", "headers"}


def test_unknown_paths_are_not_the_game() -> None:
    # Without a 404.html, Pages answers every unknown path with index.html and 200.
    assert (_CLOUDFLARE / "404.html").is_file()
