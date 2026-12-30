from __future__ import annotations

"""
Embedding computation with persistent file-based cache.

Cache key = SHA-1 of (model name, vocab list IN ORDER), stored as:
  .model-cache/{lang}-{cache_key}.npy   (float32 matrix, shape [N, D])

The model name and pinned HF revision are part of the key so that swapping MODELS[lang] to a
different checkpoint can never silently reuse a previous model's cached
vectors for the same vocab.

The key MUST be order-sensitive: row i of the cached matrix is
model.encode(vocab)[i], i.e. positionally tied to vocab[i] at write time.
A key built from a sorted/order-independent vocab would let two callers
who pass the same word SET in a different ORDER collide on the same cache
file and silently receive rows aligned to the wrong words. This has
already happened once in production history (see commit 78df6f2: a
same-set reorder of vocab/en.txt collided with a stale cache entry and
corrupted EN-mode rank computation, dim1_en Spearman 0.837 -> 0.165,
until the stale file was found and deleted by hand) -- do not reintroduce
order-independence here.

On cache hit the model is never loaded, so repeated builds are fast.
On cache miss the model is loaded once, vocab is embedded in batches,
vectors are L2-normalised, and the matrix is persisted.
"""

import hashlib
import logging
from importlib.metadata import version

import numpy as np
from numpy.typing import NDArray

from config import CACHE_DIR, MODEL_REVISIONS, MODELS
from vocab import load_answer_meanings

logger = logging.getLogger(__name__)

# CPU only: a GPU returns slightly different vectors, which can swap near-tied words.
EMBED_DEVICE = "cpu"
_EMBED_LIBRARIES = ("sentence-transformers", "transformers", "torch")

# Similarities are computed on integers. Float dot products depend on the CPU, the BLAS library and
# its thread count in the last bits, which is enough to swap close words between two builds.
_FIXED_POINT_BITS = 20


def _cache_key(vocab: list[str], model_name: str, revision: str) -> str:
    """Stable SHA-1 of (model name, revision, vocab list in order) for cache keying.

    The HF revision is part of the key so repinning a model can never reuse
    vectors computed by a different checkpoint.

    Order-sensitive by design: the cached matrix's rows are positionally
    tied to `vocab`'s order at embedding time, so the key must change
    whenever that order changes, even if the word SET is identical.

    Device and library versions are included too: either can change the vectors.
    """
    runtime = " ".join([EMBED_DEVICE, *(f"{lib}={version(lib)}" for lib in _EMBED_LIBRARIES)])
    joined = "\n".join([model_name, revision, runtime, *vocab])
    return hashlib.sha1(joined.encode()).hexdigest()  # noqa: S324


def embed_vocab(
    vocab: list[str],
    lang: str,
    batch_size: int = 512,
    show_progress: bool = True,
) -> NDArray[np.float32]:
    """
    Embed `vocab` with the model for `lang`, return L2-normalised float32 matrix.

    Shape: (len(vocab), embedding_dim)

    Results are cached to CACHE_DIR under a content-hash key so subsequent
    calls with the same vocab skip model loading entirely.
    """
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    model_name = MODELS[lang]
    revision = MODEL_REVISIONS[lang]
    key = _cache_key(vocab, model_name, revision)
    cache_path = CACHE_DIR / f"{lang}-{key}.npy"

    if cache_path.exists():
        logger.info("embedding cache hit: %s", cache_path.name)
        matrix: NDArray[np.float32] = np.load(str(cache_path))
        return matrix

    logger.info("loading model %s for lang=%s", model_name, lang)

    import os

    from sentence_transformers import SentenceTransformer

    # Explicit token pass-through rather than relying on huggingface_hub's
    # implicit env-var detection: MODELS["hi-en"] can point at a PRIVATE HF
    # Hub repo (the fine-tuned checkpoint) once shipped, and this makes the
    # auth path visible/greppable here instead of magic. token=None for a
    # public repo (the off-the-shelf models) is a no-op, same as before.
    model = SentenceTransformer(
        model_name, revision=revision, token=os.environ.get("HF_TOKEN"), device=EMBED_DEVICE
    )

    logger.info("embedding %d words (batch_size=%d)", len(vocab), batch_size)
    raw: NDArray[np.float32] = model.encode(
        vocab,
        batch_size=batch_size,
        show_progress_bar=show_progress,
        convert_to_numpy=True,
        normalize_embeddings=True,  # L2-normalize within sentence-transformers
    )

    matrix = raw.astype(np.float32)

    # Belt-and-suspenders: re-normalise in case the model doesn't guarantee unit norm
    norms = np.linalg.norm(matrix, axis=1, keepdims=True)
    # Avoid division by zero for zero vectors (shouldn't happen with SBERT)
    norms = np.where(norms == 0, 1.0, norms)
    matrix = (matrix / norms).astype(np.float32)

    np.save(str(cache_path), matrix)
    logger.info("saved embedding cache: %s", cache_path.name)
    return matrix


def answer_vectors(lang: str, packs: bool = False) -> dict[str, NDArray[np.float32]]:
    """
    {answer: vector of its English meaning}, for answers whose meaning is listed.

    The model reads romanized Hindi partly by spelling ("chawal" lands next to "chashma" and
    "chadar"), so Hinglish days are ranked against the answer's English meaning instead.
    """
    meanings = load_answer_meanings(lang, packs)
    if not meanings:
        return {}
    vectors = embed_vocab(list(meanings.values()), lang, show_progress=False)
    return dict(zip(meanings, vectors, strict=True))


def cosine_similarities(
    matrix: NDArray[np.float32],
    query_vec: NDArray[np.float32],
) -> NDArray[np.float64]:
    """
    Compute cosine similarities between every row in `matrix` and `query_vec`.

    Both inputs are assumed to be L2-normalised (unit vectors), so cosine sim
    reduces to the dot product — O(N·D) with no sqrt overhead.

    Exact: components are rounded to integers first, so the same matrix gives the same result on
    every machine. Unit vectors keep each sum below 2**41, well inside int64 and float64.

    Returns shape (N,) float64.
    """
    scale = 1 << _FIXED_POINT_BITS
    rows = np.rint(matrix.astype(np.float64) * scale).astype(np.int64)
    query = np.rint(query_vec.astype(np.float64) * scale).astype(np.int64)
    return (rows @ query) / float(scale * scale)
