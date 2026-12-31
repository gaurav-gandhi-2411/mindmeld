"""The loading screen in app/web/index.html must stay free of requests and match the app's look.

Also the page as search engines see it: one address everywhere, and nothing blocked by mistake.

Run with:
    uv run pytest scripts/test_loading_screen.py
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest

_ROOT = Path(__file__).resolve().parent.parent
_INDEX = (_ROOT / "app/web/index.html").read_text(encoding="utf-8")
_TOKENS = (_ROOT / "app/lib/core/design_tokens.dart").read_text(encoding="utf-8")
_BLOCK = _INDEX.split("<!-- loading-screen:start -->")[1].split("<!-- loading-screen:end -->")[0]


def _token(theme: str, name: str) -> str:
    """The "#RRGGBB" of one WarmerTokens colour; "ring-cold" means the base of the cold band."""
    body = _TOKENS.split(f"static const WarmerTokens {theme} = WarmerTokens(")[1].split("\n  );")[0]
    if name.startswith("ring-"):
        pattern = rf"\b{name[5:]}: HeatSpec\(\s*base: Color\(0xFF([0-9A-F]{{6}})\)"
    else:
        head, *tail = name.split("-")
        pattern = rf"\b{head}{''.join(t.title() for t in tail)}: Color\(0xFF([0-9A-F]{{6}})\)"
    match = re.search(pattern, body)
    assert match, f"no {name} in WarmerTokens.{theme}"
    return f"#{match.group(1)}"


def _declared(css: str) -> dict[str, str]:
    return dict(re.findall(r"--wl-([a-z0-9-]+): (#[0-9A-Fa-f]{6});", css))


def test_makes_no_request() -> None:
    for pattern in (r"\bsrc\s*=", r"\bhref\s*=", r"url\(", r"@import", r"https?:", r"\bfetch\("):
        assert not re.search(pattern, _BLOCK), pattern


def test_stops_moving_for_reduced_motion() -> None:
    rule = _BLOCK.split("@media (prefers-reduced-motion: reduce) {")[1].split("</style>")[0]
    assert ".wl-bar { display: none; }" in rule
    assert ">Loading</p>" in _BLOCK


def test_goes_at_once() -> None:
    """A fade, or waiting for another frame, delays the guess box for every player."""
    assert "transition" not in _BLOCK
    script = _BLOCK.split("function remove() {")[1].split("function offerReload")[0]
    assert "el.remove();" in script
    assert "setTimeout" not in script
    assert "requestAnimationFrame" not in script


def test_a_bootstrap_that_fails_to_load_is_reported() -> None:
    """Inside an onerror attribute a bare dispatchEvent is the script element's, not window's."""
    tag = re.search(r'<script src="flutter_bootstrap\.js"[^>]*>', _INDEX)
    assert tag
    assert "window.dispatchEvent(new Event('warmer-failed'))" in tag.group(0)


def test_colours_are_the_design_tokens() -> None:
    light_css, dark_css = _BLOCK.split("@media (prefers-color-scheme: dark)")
    light = _declared(light_css)
    dark = _declared(dark_css.split("#warmer-loading [hidden]")[0])
    assert light, "no light colours found"
    assert {n for n in light if not n.startswith("ring-")} == set(dark)
    for theme, colours in (("light", light), ("dark", dark)):
        for name, value in colours.items():
            assert value == _token(theme, name), f"{theme} {name}"


def test_no_colour_outside_the_declarations() -> None:
    """Every rule must go through a variable, or the check above would not see it."""
    rest = re.sub(r"--wl-[a-z0-9-]+: #[0-9A-Fa-f]{6};", "", _BLOCK)
    assert not re.search(r"#[0-9A-Fa-f]{6}\b|\brgba?\(|\bhsla?\(", rest)


def test_page_waits_for_the_events_that_are_sent() -> None:
    page = _INDEX
    ready = (_ROOT / "app/lib/core/ready_web.dart").read_text(encoding="utf-8")
    bootstrap = (_ROOT / "app/web/flutter_bootstrap.js").read_text(encoding="utf-8")
    assert "addEventListener('warmer-ready', remove" in page
    assert "web.Event('warmer-ready')" in ready
    assert "addEventListener('warmer-failed'" in page
    assert "new Event('warmer-failed')" in bootstrap


def test_search_engines_are_told_one_address() -> None:
    canonical = re.findall(r'<link rel="canonical" href="([^"]+)">', _INDEX)
    shared = re.findall(r'property="og:url" content="([^"]+)"', _INDEX)
    listed = re.findall(
        r"<loc>([^<]+)</loc>", (_ROOT / "app/web/sitemap.xml").read_text(encoding="utf-8")
    )
    assert len(canonical) == 1
    assert canonical == shared == listed
    robots = (_ROOT / "app/web/robots.txt").read_text(encoding="utf-8")
    assert f"Sitemap: {canonical[0]}sitemap.xml" in robots


def test_nothing_is_disallowed() -> None:
    # Disallowing /join/ would also stop X from showing a preview of an invite link.
    assert "disallow" not in (_ROOT / "app/web/robots.txt").read_text(encoding="utf-8").lower()


if __name__ == "__main__":
    raise SystemExit(pytest.main([__file__, "-v"]))
