#!/usr/bin/env bash
# Is URL serving the build in BUILD_DIR, and can it be played in both languages?
# usage: cloudflare_smoke.sh URL BUILD_DIR    (run from the repo root; needs puppeteer-core)
set -euo pipefail
url=${1%/}
build=$2
tmp=$(mktemp -d)

# A new address can take a moment. The service worker carries a hash of the whole build.
for attempt in $(seq 30); do
  if curl -fsS -o "$tmp/sw.js" "$url/flutter_service_worker.js" &&
    cmp -s "$tmp/sw.js" "$build/flutter_service_worker.js"; then
    break
  fi
  if [ "$attempt" = 30 ]; then
    echo "$url does not serve this build"
    exit 1
  fi
  sleep 10
done

# A join link gets the game, a missing file gets 404. Over HTTP only: opening a join link in a
# browser signs a new anonymous user in to Firebase.
curl -fsS -o "$tmp/home" "$url/"
curl -fsS -o "$tmp/join" "$url/join/SMOKE"
cmp "$tmp/home" "$tmp/join"
status=$(curl -s -o /dev/null -w '%{http_code}' "$url/no-such-file.js")
if [ "$status" != 404 ]; then
  echo "A missing file answered $status, not 404"
  exit 1
fi

for lang in en hi-en; do
  node firebase-tests/play_check.js "$url/" "$lang"
done
