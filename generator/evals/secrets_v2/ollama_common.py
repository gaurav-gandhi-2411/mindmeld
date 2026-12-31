from __future__ import annotations

"""Shared helpers for the secrets-v2 pipeline's local-model (Ollama) steps.

The local judge/generator is qwen2.5:7b on the workstation GPU via Ollama's HTTP API: $0,
deterministic (seed 42, temperature 0 for rating), and a different model family from the
Claude generator/rater, which is the point of the two-family consensus.
"""

import json
import subprocess
import time
import urllib.request

OLLAMA_URL = "http://localhost:11434/api/generate"
MODEL = "qwen2.5:7b"
SEED = 42
GPU_TEMP_PAUSE_C = 80  # thermal guard: pause when the laptop GPU runs hot
GPU_TEMP_RESUME_C = 70


def gpu_temp_c() -> int | None:
    try:
        out = subprocess.run(
            ["nvidia-smi", "--query-gpu=temperature.gpu", "--format=csv,noheader,nounits"],
            capture_output=True, text=True, timeout=10,
        )
        return int(out.stdout.strip().splitlines()[0])
    except (OSError, ValueError, IndexError, subprocess.SubprocessError):
        return None


def thermal_pause() -> None:
    """Block while the GPU is above the pause threshold (checked every 30 s)."""
    t = gpu_temp_c()
    if t is None or t < GPU_TEMP_PAUSE_C:
        return
    print(f"thermal pause: GPU {t}C", flush=True)
    while (t := gpu_temp_c()) is not None and t > GPU_TEMP_RESUME_C:
        time.sleep(30)
    print(f"resumed at {t}C", flush=True)


def generate(
    prompt: str, *, temperature: float, num_ctx: int = 8192, fmt: str = "json", seed: int = SEED
) -> str:
    body = {
        "model": MODEL,
        "prompt": prompt,
        "stream": False,
        "format": fmt,
        # num_predict caps a runaway JSON generation; one uncapped batch ran for minutes.
        "options": {
            "temperature": temperature, "seed": seed, "num_ctx": num_ctx, "num_predict": 2048,
        },
    }
    req = urllib.request.Request(
        OLLAMA_URL, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=600) as resp:  # noqa: S310 -- localhost only
        return json.loads(resp.read())["response"]
