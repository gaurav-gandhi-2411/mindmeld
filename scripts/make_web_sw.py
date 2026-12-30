"""Add offline support and hosting config to the Warmer Flutter web build.

Flutter's own flutter_service_worker.js only unregisters itself, so this script replaces it:

- ``scripts/web_sw/flutter_service_worker.js`` goes into the build, stamped with a hash of the
  build. It keeps only the files the page loaded and today's puzzle; its header explains how.
- ``scripts/web_sw/register.js`` goes into the built index.html. It is added here and not in
  ``app/web/index.html`` because a plain ``flutter build web`` (CI) has only Flutter's own worker,
  which reloads the page when registered.
- ``app/web/vercel.json`` (the /join/{code} rewrite and Cache-Control) and
  ``app/web/firebase-messaging-sw.js`` (push messages, a separate worker with its own scope, filled
  in with the Firebase web config) are copied, because ``flutter build web`` does not do it.

Usage
-----
    uv run python scripts/make_web_sw.py --build-dir app/build/web
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

WEB_SW_DIR: Path = Path(__file__).resolve().parent / "web_sw"

# Canonical, VERSION-CONTROLLED source of vercel.json (rewrites + Cache-Control
# headers). `flutter build web` does NOT copy arbitrary files out of app/web/
# into the build output (verified empirically — it only handles a fixed set
# of known assets: index.html, manifest.json, icons/, favicon.png, and files
# referenced by web plugins), so this script copies it into the build dir
# itself, once, right before the existing `Copy-Item ... web-dist/` deploy
# step picks it up. This exists because a prior version of this file lived
# ONLY inside web-dist/ (gitignored deploy-staging dir) with no tracked
# source anywhere — an `rm -rf web-dist/*.json` during a later deploy
# destroyed it with no way to recover the original rewrite + cache-control
# rules from git history. Keeping the source of truth here means that
# mistake is now a one-line `git checkout` away from being fixed.
VERCEL_CONFIG_SOURCE: Path = Path(__file__).resolve().parent.parent / "app" / "web" / "vercel.json"

# Canonical, VERSION-CONTROLLED source of the FCM background-message SW. See
# _copy_firebase_messaging_sw() for why this is copied+templated the same way
# vercel.json is above, and spec-phase6b.md's "Service worker integration
# (PRIME technical risk)" section for why it is a genuinely separate file from
# flutter_service_worker.js rather than merged into it.
FIREBASE_MESSAGING_SW_SOURCE: Path = (
    Path(__file__).resolve().parent.parent / "app" / "web" / "firebase-messaging-sw.js"
)

# Single source of truth for the Firebase web config values templated into
# firebase-messaging-sw.js — keeps the messaging SW's config from drifting
# out of step with the Dart app's own Firebase.initializeApp() config.
FIREBASE_WEB_OPTIONS_SOURCE: Path = (
    Path(__file__).resolve().parent.parent
    / "app"
    / "lib"
    / "analytics"
    / "firebase_web_options.dart"
)

# Placeholder marker in the tracked firebase-messaging-sw.js source that gets
# string-replaced with the real, extracted Firebase config object.
FIREBASE_CONFIG_PLACEHOLDER: str = "__FIREBASE_CONFIG__"

# Fields extracted from firebase_web_options.dart and templated into the
# messaging SW's firebaseConfig object. measurementId is deliberately
# excluded — it's Analytics-specific and not needed for messaging.
FIREBASE_CONFIG_FIELDS: tuple[str, ...] = (
    "apiKey",
    "authDomain",
    "projectId",
    "storageBucket",
    "messagingSenderId",
    "appId",
)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


def _build_version(build_dir: Path) -> str:
    """Return a short hash of every file in the build, so each new build is a new version.

    Content, not Flutter's version.json: its build number stays "1" across deploys, which would
    leave returning players on an old app forever.
    """
    hasher = hashlib.sha256()
    for path in sorted(build_dir.rglob("*")):
        if path.is_file() and path.name != "flutter_service_worker.js":
            hasher.update(path.relative_to(build_dir).as_posix().encode())
            hasher.update(path.read_bytes())
    return hasher.hexdigest()[:12]


def _add_registration(build_dir: Path) -> None:
    """Put register.js into the built index.html, once."""
    index = build_dir / "index.html"
    html = index.read_text(encoding="utf-8")
    script = (WEB_SW_DIR / "register.js").read_text(encoding="utf-8")
    if script in html:
        return
    if html.count("</body>") != 1:
        print(f"ERROR: expected one </body> in {index}.", file=sys.stderr)
        sys.exit(1)
    html = html.replace("</body>", f"<script>\n{script}</script>\n</body>")
    index.write_text(html, encoding="utf-8")


def _write_service_worker(build_dir: Path) -> str:
    """Write the stamped service worker over Flutter's own; return its version."""
    template = (WEB_SW_DIR / "flutter_service_worker.js").read_text(encoding="utf-8")
    for marker in ("__VERSION__", "__FILES__"):
        if template.count(marker) != 1:
            print(f"ERROR: the service worker template needs exactly one {marker}.", file=sys.stderr)
            sys.exit(1)
    version = _build_version(build_dir)
    files = sorted(
        "/" + p.relative_to(build_dir).as_posix() for p in build_dir.rglob("*") if p.is_file()
    )
    sw_path = build_dir / "flutter_service_worker.js"
    sw = template.replace("__VERSION__", version).replace("__FILES__", json.dumps(files))
    sw_path.write_text(sw, encoding="utf-8")
    return version


def _copy_vercel_config(build_dir: Path) -> None:
    """Copy the tracked vercel.json into *build_dir*. Fails loudly if missing.

    A missing or forgotten vercel.json means the deployed site loses its
    /join/{code} rewrite and its Cache-Control policy silently — better to
    stop the deploy flow here than ship that regression.
    """
    if not VERCEL_CONFIG_SOURCE.is_file():
        print(
            f"ERROR: canonical vercel.json not found at {VERCEL_CONFIG_SOURCE}. "
            "The deploy would ship without the /join/{code} rewrite or Cache-Control "
            "headers. Restore it (git checkout) before deploying.",
            file=sys.stderr,
        )
        sys.exit(1)
    shutil.copyfile(VERCEL_CONFIG_SOURCE, build_dir / "vercel.json")


def _extract_firebase_web_config() -> dict[str, str]:
    """Regex-extract the Firebase web config fields out of the tracked Dart source.

    Reads ``FIREBASE_WEB_OPTIONS_SOURCE`` (the single source of truth for the
    Dart app's own ``FirebaseOptions``) and pulls each name in
    ``FIREBASE_CONFIG_FIELDS`` out with a named-capture regex of the form
    ``field:\\s*"value"``. Exits loudly (``sys.exit(1)``) if the source file is
    missing or any expected field can't be found — a silently-stale or
    partially-extracted config would ship a messaging SW that can never
    authenticate, and that failure mode is invisible until a real device
    tries to subscribe.
    """
    if not FIREBASE_WEB_OPTIONS_SOURCE.is_file():
        print(
            f"ERROR: firebase_web_options.dart not found at {FIREBASE_WEB_OPTIONS_SOURCE}. "
            "Cannot extract the Firebase web config needed by firebase-messaging-sw.js.",
            file=sys.stderr,
        )
        sys.exit(1)

    source = FIREBASE_WEB_OPTIONS_SOURCE.read_text(encoding="utf-8")
    config: dict[str, str] = {}
    for field in FIREBASE_CONFIG_FIELDS:
        match = re.search(rf'{field}:\s*"([^"]+)"', source)
        if match is None:
            print(
                f"ERROR: could not extract '{field}' from {FIREBASE_WEB_OPTIONS_SOURCE}. "
                "The Firebase web config is incomplete — fix the Dart source before "
                "building.",
                file=sys.stderr,
            )
            sys.exit(1)
        config[field] = match.group(1)
    return config


def _copy_firebase_messaging_sw(build_dir: Path) -> None:
    """Copy+template the tracked firebase-messaging-sw.js into *build_dir*.

    Mirrors ``_copy_vercel_config`` above: the canonical source lives under
    version control at ``app/web/`` (not just in gitignored build/deploy
    output), and this script is responsible for getting it into the build
    dir on every run. Additionally templates the real Firebase web config
    values (extracted from ``firebase_web_options.dart``) over the
    ``__FIREBASE_CONFIG__`` placeholder in the tracked source, mirroring how
    ``_patch_flutter_bootstrap`` does targeted string patching — this keeps
    the messaging SW's config from ever drifting out of step with the Dart
    app's own Firebase config, since there is exactly one place the values
    are hand-typed.

    Fails loudly if the tracked source is missing or the placeholder marker
    is not found (the latter would silently ship a SW that can't
    initialize).
    """
    if not FIREBASE_MESSAGING_SW_SOURCE.is_file():
        print(
            f"ERROR: canonical firebase-messaging-sw.js not found at "
            f"{FIREBASE_MESSAGING_SW_SOURCE}. Background push notifications would "
            "silently fail to register. Restore it (git checkout) before deploying.",
            file=sys.stderr,
        )
        sys.exit(1)

    template = FIREBASE_MESSAGING_SW_SOURCE.read_text(encoding="utf-8")
    if FIREBASE_CONFIG_PLACEHOLDER not in template:
        print(
            f"ERROR: {FIREBASE_MESSAGING_SW_SOURCE} is missing the "
            f"{FIREBASE_CONFIG_PLACEHOLDER} placeholder — cannot template in the real "
            "Firebase config.",
            file=sys.stderr,
        )
        sys.exit(1)

    config = _extract_firebase_web_config()
    config_literal = json.dumps(config, indent=2)
    rendered = template.replace(FIREBASE_CONFIG_PLACEHOLDER, config_literal)
    (build_dir / "firebase-messaging-sw.js").write_text(rendered, encoding="utf-8")


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


def main(argv: list[str] | None = None) -> None:
    """Entry point."""
    parser = argparse.ArgumentParser(description="Add offline support to a Flutter web build.")
    parser.add_argument(
        "--build-dir",
        required=True,
        type=Path,
        help="Path to the Flutter web build directory (e.g. app/build/web).",
    )
    args = parser.parse_args(argv)

    build_dir: Path = args.build_dir.resolve()
    if not build_dir.is_dir():
        print(f"ERROR: build-dir does not exist: {build_dir}", file=sys.stderr)
        sys.exit(1)

    _copy_vercel_config(build_dir)
    _copy_firebase_messaging_sw(build_dir)
    _add_registration(build_dir)
    # Last: the version covers every other file.
    print(f"Offline support added to {build_dir} (version {_write_service_worker(build_dir)})")


if __name__ == "__main__":
    main()
