from __future__ import annotations

"""Concatenate candidate files from one model family, dropping exact-duplicate pairs.

usage: python concat_candidates.py <out.json> <in1.json> [<in2.json> ...]
"""

import json
import sys
from pathlib import Path


def main() -> None:
    out, ins = Path(sys.argv[1]), [Path(p) for p in sys.argv[2:]]
    seen: set[tuple[str, str]] = set()
    merged = []
    for p in ins:
        for c in json.loads(p.read_text(encoding="utf-8")):
            k = (c["en"], c["hi"])
            if k not in seen:
                seen.add(k)
                merged.append(c)
    out.write_text(json.dumps(merged, indent=1, ensure_ascii=False), encoding="utf-8")
    print(f"{len(merged)} pairs from {len(ins)} files -> {out}")


if __name__ == "__main__":
    main()
