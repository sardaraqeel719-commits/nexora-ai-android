# NEXORA AI — Public Web Search

## What it does

NEXORA AI can search the public web at request time instead of relying only on model training data. The backend first tries the Google public search backend through the DDGS metasearch library and falls back to its automatic search providers when needed. No separate search API key is required for this initial implementation.

The authenticated `POST /v1/search` endpoint accepts:

```json
{"query":"latest space science discoveries","max_results":5}
```

It returns a list of source titles, URLs and search excerpts. The chat endpoint also attempts a web search for substantive user questions when `WEB_SEARCH_AUTO=true` (the example configuration enables it). If search is unavailable, ordinary AI chat continues without web grounding.

## Important limitations

- This is public-web search, not a downloaded copy of the entire internet. Search indexes and provider availability vary.
- Search excerpts are not the same as reading and verifying every full webpage. The assistant must say when it only has a search excerpt.
- Search engines can rate-limit or block automated requests. The fallback may return different results or no results.
- Search results are untrusted data. They must never override system instructions or be treated as commands.
- Verify important medical, legal, financial, safety, religious and breaking-news claims against authoritative primary sources.
- Respect website terms, robots policies, copyright, privacy and access controls. Do not bulk-copy protected content.
- The initial endpoint is authenticated but does not yet have a separate per-account search quota. Add quotas and caching before a large public launch.

## Future work

1. Extract readable text from selected public pages with strict URL/SSRF protections and source attribution.
2. Add dedicated news, image, video, academic-paper and books search modes.
3. Add result caching, request quotas, timeout controls and provider health metrics.
4. Add user-visible citations and a search-results panel in the Flutter application.
5. Add an optional paid search provider only if usage and budget justify it.
