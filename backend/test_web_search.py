import sys
from types import SimpleNamespace

import web_search


def test_search_uses_fallback_provider_after_primary_failure(monkeypatch):
    calls = []

    class FakeDDGS:
        def __init__(self, timeout):
            assert timeout == web_search.SEARCH_TIMEOUT_SECONDS

        def text(self, query, **kwargs):
            calls.append(kwargs["backend"])
            if kwargs["backend"] == "google":
                raise RuntimeError("provider blocked")
            if kwargs["backend"] == "bing":
                return [{
                    "title": "Pakistan overview",
                    "href": "https://example.com/pakistan",
                    "body": "A public research source.",
                }]
            return []

    monkeypatch.setitem(sys.modules, "ddgs", SimpleNamespace(DDGS=FakeDDGS))
    results = web_search.search_web("Pakistan public research", max_results=3)

    assert calls[:2] == ["google", "bing"]
    assert len(results) == 1
    assert results[0]["title"] == "Pakistan overview"


def test_search_merges_unique_results_across_providers(monkeypatch):
    class FakeDDGS:
        def __init__(self, timeout):
            pass

        def text(self, query, **kwargs):
            if kwargs["backend"] == "google":
                return [
                    {"title": "A", "href": "https://example.com/a", "body": "first"},
                    {"title": "Duplicate", "href": "https://example.com/a", "body": "duplicate"},
                ]
            if kwargs["backend"] == "bing":
                return [{"title": "B", "url": "https://example.org/b", "snippet": "second"}]
            return []

    monkeypatch.setitem(sys.modules, "ddgs", SimpleNamespace(DDGS=FakeDDGS))
    results = web_search.search_web("research topic", max_results=3)

    assert [item["title"] for item in results] == ["A", "B"]
    assert len({item["url"] for item in results}) == 2


def test_search_rejects_non_http_and_credential_urls(monkeypatch):
    class FakeDDGS:
        def __init__(self, timeout):
            pass

        def text(self, query, **kwargs):
            if kwargs["backend"] == "google":
                return [
                    {"title": "Local", "href": "file:///etc/passwd"},
                    {"title": "Credentials", "href": "https://user:pass@example.com/"},
                    {"title": "Valid", "href": "https://example.com/valid"},
                ]
            return []

    monkeypatch.setitem(sys.modules, "ddgs", SimpleNamespace(DDGS=FakeDDGS))
    results = web_search.search_web("research topic", max_results=3)

    assert len(results) == 1
    assert results[0]["url"] == "https://example.com/valid"


def test_search_returns_empty_for_blank_query():
    assert web_search.search_web("   ") == []


def test_search_handles_missing_ddgs_package(monkeypatch):
    class MissingModule:
        def find_spec(self, fullname, path=None, target=None):
            return None

    # A direct import failure is represented by removing the optional module
    # from the import table and replacing Python's import hook for this name.
    original_import = __import__

    def guarded_import(name, *args, **kwargs):
        if name == "ddgs":
            raise ImportError("not installed")
        return original_import(name, *args, **kwargs)

    monkeypatch.setattr("builtins.__import__", guarded_import)
    assert web_search.search_web("Pakistan") == []
