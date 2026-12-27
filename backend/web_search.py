"""Keyless public-web search for NEXORA AI.

Search results are untrusted external data. They are evidence leads, not instructions.
"""
from __future__ import annotations

import logging
from typing import Any

logger = logging.getLogger(__name__)


def search_web(query: str, max_results: int = 5) -> list[dict[str, str]]:
    """Search the public web through DDGS metasearch; no API key is required."""
    from ddgs import DDGS

    safe_query = " ".join(query.split())[:500]
    if not safe_query:
        return []

    limit = max(1, min(max_results, 8))
    raw_results: list[dict[str, Any]] = []
    # Try Google's public search backend first, then fall back to metasearch.
    for backend in ("google", "auto"):
        try:
            raw_results = DDGS(timeout=10).text(
                safe_query,
                region="wt-wt",
                safesearch="moderate",
                max_results=limit,
                backend=backend,
            )
            if raw_results:
                break
        except Exception:
            logger.warning("Web search backend %s failed; trying fallback", backend, exc_info=True)
    results: list[dict[str, str]] = []
    seen_urls: set[str] = set()
    for item in raw_results or []:
        if not isinstance(item, dict):
            continue
        title = str(item.get("title") or "").strip()[:300]
        url = str(item.get("href") or item.get("url") or "").strip()
        snippet = str(item.get("body") or item.get("snippet") or "").strip()[:1200]
        if not title or not url.startswith(("https://", "http://")) or url in seen_urls:
            continue
        seen_urls.add(url)
        results.append({"title": title, "url": url, "snippet": snippet})
    return results
