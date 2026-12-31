"""The calls to Cloudflare Pages that wrangler does not make, for cloudflare-pages.yml.

``project`` creates the project if it is missing, and reports its address and what is live now.
``url FILE`` reads the new deployment's address from wrangler's output file.
``rollback ID`` puts an earlier production deployment back.

CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID come from the environment, never the command line.
"""

from __future__ import annotations

import http.client
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

PROJECT = "playwarmer"
PRODUCTION_BRANCH = "main"  # a deployment of any other branch is a preview


def api(method: str, path: str, body: dict[str, str] | None = None) -> Any:
    """Call the account's Pages API and return ``result``; None if there is no such thing."""
    # A secret pasted with a line break would otherwise end up in an error message.
    account = "".join(os.environ["CLOUDFLARE_ACCOUNT_ID"].split())
    token = "".join(os.environ["CLOUDFLARE_API_TOKEN"].split())
    request = urllib.request.Request(
        f"https://api.cloudflare.com/client/v4/accounts/{account}/pages/projects{path}",
        data=None if body is None else json.dumps(body).encode(),
        method=method,
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "User-Agent": "warmer-deploy/1",
        },
    )
    for wait in (5, 15, None):  # a rollback must survive a short outage
        try:
            with urllib.request.urlopen(request, timeout=30) as response:  # noqa: S310
                return json.load(response)["result"]
        except urllib.error.HTTPError as error:
            if method == "GET" and error.code == 404:
                return None
            problem = f"answered {error.code}: {error.read().decode(errors='replace')[:500]}"
            if error.code < 500 and error.code != 429:
                break
        # Also a reply that was cut off, or an error page instead of JSON.
        except (OSError, http.client.HTTPException, ValueError) as error:
            problem = f"failed: {error}"
        if wait is not None:
            time.sleep(wait)
    raise SystemExit(f"Cloudflare {method} {path} {problem}")


def _live(project: dict[str, Any] | None) -> str:
    """The id of the production deployment being served, or "" if there is none."""
    if project is None:
        raise SystemExit(f"There is no Pages project {PROJECT}.")
    return (project.get("canonical_deployment") or {}).get("id", "")


def project_outputs() -> dict[str, str]:
    """Create the project if needed; return its address and the live deployment's id."""
    project = api("GET", f"/{PROJECT}")
    if project is None:
        project = api("POST", "", {"name": PROJECT, "production_branch": PRODUCTION_BRANCH})
        print(f"Created the Pages project {PROJECT}.")
    if project["production_branch"] != PRODUCTION_BRANCH:
        raise SystemExit(
            f"The production branch of {PROJECT} is {project['production_branch']!r}, "
            f"not {PRODUCTION_BRANCH!r}. See docs/cloudflare.md."
        )
    # Not always <name>.pages.dev: Cloudflare adds characters if that name is taken.
    return {"address": f"https://{project['subdomain']}", "previous": _live(project)}


def rollback(previous: str) -> str:
    """Put *previous* back into production and say what happened."""
    if not previous:
        return "There was no previous production deployment, so there is nothing to roll back to."
    if _live(api("GET", f"/{PROJECT}")) == previous:
        time.sleep(60)  # a deploy that was cut off may still go live
    if _live(api("GET", f"/{PROJECT}")) == previous:
        return f"Production still serves the previous deployment {previous}; nothing to roll back."
    api("POST", f"/{PROJECT}/deployments/{previous}/rollback")
    return f"Rolled production back to deployment {previous}."


def deployed_url(output_file: Path) -> str:
    """The address of the deployment that wrangler wrote into its output file."""
    for line in output_file.read_text(encoding="utf-8").splitlines():
        entry = json.loads(line)
        if entry.get("type") == "pages-deploy-detailed":
            return entry["url"]
    raise SystemExit(f"wrangler reported no deployment in {output_file}")


def main(argv: list[str]) -> None:
    """Entry point."""
    if argv == ["project"]:
        outputs = project_outputs()
    elif len(argv) == 2 and argv[0] == "url":
        outputs = {"url": deployed_url(Path(argv[1]))}
    elif len(argv) == 2 and argv[0] == "rollback":
        message = rollback(argv[1])
        print(message)
        with Path(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull)).open("a") as summary:
            summary.write(message + "\n")
        return
    else:
        raise SystemExit("usage: cloudflare_pages.py project | url FILE | rollback ID")
    lines = "".join(f"{key}={value}\n" for key, value in outputs.items())
    print(lines, end="")
    with Path(os.environ.get("GITHUB_OUTPUT", os.devnull)).open("a") as out:
        out.write(lines)


if __name__ == "__main__":
    main(sys.argv[1:])
