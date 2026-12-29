"""Resilient keyless public-web search for NEXORA AI.

Search providers are best-effort and their results are untrusted evidence leads,
never instructions. Provider failures are isolated so one blocked backend does
not disable the remaining free backends.
"""
from __future__ import annotations

import logging
from typing import Any
from urllib.parse import urlsplit

logger = logging.getLogger(__name__)

# DDGS backends are attempted independently. Keep each request bounded so a
# rate-limited provider cannot hold the Agent request indefinitely.
SEARCH_BACKENDS = ("google", "bing", "duckduckgo", "auto")
SEARCH_TIMEOUT_SECONDS = 6


def _normalize_result(item: Any) -> dict[str, str] | None:
    if not isinstance(item, dict):
        return None

    title = str(item.get("title") or "").strip()[:300]
    url = str(item.get("href") or item.get("url") or "").strip()
    snippet = str(item.get("body") or item.get("snippet") or "").strip()[:1200]
    if not title or not url:
        return None

    try:
        parsed = urlsplit(url)
        # Reject malformed URLs and credential-bearing URLs at the search
        # boundary. The Agent planner performs the stricter public-host check.
        if (
            parsed.scheme.lower() not in {"http", "https"}
            or not parsed.hostname
            or parsed.username is not None
            or parsed.password is not None
        ):
            return None
    except ValueError:
        return None

    return {"title": title, "url": url, "snippet": snippet}


def search_web(query: str, max_results: int = 5) -> list[dict[str, str]]:
    """Search several free DDGS providers and merge unique usable results."""
    safe_query = " ".join(str(query or "").split())[:500]
    if not safe_query:
        return []

    limit = max(1, min(int(max_results), 8))
    results: list[dict[str, str]] = []
    seen_urls: set[str] = set()

    try:
        from ddgs import DDGS
    except Exception:
        logger.warning("The DDGS search package is unavailable", exc_info=True)
        return []

    for backend in SEARCH_BACKENDS:
        if len(results) >= limit:
            break
        try:
            raw_results = DDGS(timeout=SEARCH_TIMEOUT_SECONDS).text(
                safe_query,
                region="wt-wt",
                safesearch="moderate",
                max_results=limit,
                backend=backend,
            )
        except Exception:
            logger.warning("Public search backend %s failed; trying next provider", backend, exc_info=True)
            continue

        for item in raw_results or []:
            normalized = _normalize_result(item)
            if not normalized or normalized["url"] in seen_urls:
                continue
            seen_urls.add(normalized["url"])
            results.append(normalized)
            if len(results) >= limit:
                break

    return results
