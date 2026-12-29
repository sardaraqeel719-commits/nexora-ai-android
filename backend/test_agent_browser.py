import asyncio

import pytest

import agent_browser
from agent_runtime import AgentPlanError


def test_browser_disabled_by_default(monkeypatch):
    monkeypatch.delenv("AGENT_BROWSER_ENABLED", raising=False)
    with pytest.raises(agent_browser.BrowserWorkerUnavailable):
        agent_browser.browser_worker_config()


def test_browser_requires_explicit_free_confirmation(monkeypatch):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("BROWSERLESS_API_KEY", "test-token")
    monkeypatch.delenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", raising=False)
    with pytest.raises(agent_browser.BrowserWorkerUnavailable):
        agent_browser.browser_worker_config()


def test_browser_endpoint_host_is_allowlisted(monkeypatch):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("BROWSERLESS_API_KEY", "test-token")
    monkeypatch.setenv("BROWSERLESS_WS_ENDPOINT", "wss://evil.example")
    with pytest.raises(agent_browser.BrowserWorkerUnavailable):
        agent_browser.browser_worker_config()


def test_cloudflare_config_requires_dedicated_credentials(monkeypatch):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("AGENT_BROWSER_PROVIDER", "cloudflare")
    monkeypatch.setenv("CLOUDFLARE_ACCOUNT_ID", "a" * 32)
    monkeypatch.delenv("CLOUDFLARE_BROWSER_API_TOKEN", raising=False)
    with pytest.raises(agent_browser.BrowserWorkerUnavailable):
        agent_browser.browser_worker_config()


def test_cloudflare_config_builds_cdp_endpoint_without_exposing_token(monkeypatch):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("AGENT_BROWSER_PROVIDER", "cloudflare")
    monkeypatch.setenv("CLOUDFLARE_ACCOUNT_ID", "a" * 32)
    monkeypatch.setenv("CLOUDFLARE_BROWSER_API_TOKEN", "secret-token")
    endpoint, token = agent_browser.browser_worker_config()
    assert endpoint == (
        "wss://api.cloudflare.com/client/v4/accounts/"
        + ("a" * 32)
        + "/browser-rendering/devtools/browser?keep_alive=60000"
    )
    assert "secret-token" not in endpoint
    assert token == "secret-token"


def test_cloudflare_config_rejects_malformed_account_id(monkeypatch):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("AGENT_BROWSER_PROVIDER", "cloudflare")
    monkeypatch.setenv("CLOUDFLARE_ACCOUNT_ID", "not-an-account")
    monkeypatch.setenv("CLOUDFLARE_BROWSER_API_TOKEN", "secret-token")
    with pytest.raises(agent_browser.BrowserWorkerUnavailable):
        agent_browser.browser_worker_config()


def test_unknown_browser_provider_is_rejected(monkeypatch):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("AGENT_BROWSER_PROVIDER", "unknown")
    with pytest.raises(agent_browser.BrowserWorkerUnavailable):
        agent_browser.browser_worker_config()


def test_browserless_config_accepts_explicit_free_setup(monkeypatch):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("BROWSERLESS_API_KEY", "test-token")
    endpoint, token = agent_browser.browser_worker_config()
    assert endpoint == "wss://production-sfo.browserless.io"
    assert token == "test-token"


def test_public_destination_rejects_local_literal():
    with pytest.raises(AgentPlanError):
        asyncio.run(agent_browser._assert_public_destination("http://127.0.0.1/"))


@pytest.mark.parametrize("endpoint", [
    "wss://user:pass@production-sfo.browserless.io",
    "wss://production-sfo.browserless.io:9443",
    "wss://production-sfo.browserless.io/custom",
    "wss://production-sfo.browserless.io?other=1",
    "wss://production-sfo.browserless.io#fragment",
])
def test_browser_endpoint_rejects_credentials_ports_and_custom_url_parts(monkeypatch, endpoint):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("BROWSERLESS_API_KEY", "test-token")
    monkeypatch.setenv("BROWSERLESS_WS_ENDPOINT", endpoint)
    with pytest.raises(agent_browser.BrowserWorkerUnavailable):
        agent_browser.browser_worker_config()
