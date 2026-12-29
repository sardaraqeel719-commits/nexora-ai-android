"""Read-only Browserless worker for the first NEXORA browser milestone.

The worker never receives user cookies or credentials. It only performs GET
requests, blocks private/local destinations on every browser request, and
returns bounded page text. It is disabled unless a separately provisioned
Browserless free-tier token and explicit feature flags are present.
"""
from __future__ import annotations

import asyncio
import ipaddress
import os
import socket
from urllib.parse import quote, urlsplit

from agent_runtime import AgentPlanError, validate_public_http_url


class BrowserWorkerUnavailable(RuntimeError):
    pass


def browser_worker_config() -> tuple[str, str]:
    """Return the approved CDP endpoint and credential for the selected free provider."""
    if os.getenv("AGENT_BROWSER_ENABLED", "").strip().lower() not in {"1", "true", "yes"}:
        raise BrowserWorkerUnavailable("Browser execution is disabled.")
    if os.getenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "").strip().lower() not in {"1", "true", "yes"}:
        raise BrowserWorkerUnavailable("A verified free browser tier has not been confirmed.")

    provider = os.getenv("AGENT_BROWSER_PROVIDER", "browserless").strip().lower()
    if provider == "cloudflare":
        account_id = os.getenv("CLOUDFLARE_ACCOUNT_ID", "").strip()
        token = os.getenv("CLOUDFLARE_BROWSER_API_TOKEN", "").strip()
        if not account_id or not token:
            raise BrowserWorkerUnavailable(
                "Cloudflare Browser Run account ID and dedicated API token are not configured."
            )
        if not account_id.isalnum() or len(account_id) < 16:
            raise BrowserWorkerUnavailable("Cloudflare account ID is invalid.")
        endpoint = (
            "wss://api.cloudflare.com/client/v4/accounts/"
            + account_id
            + "/browser-rendering/devtools/browser?keep_alive=5000"
        )
        return endpoint, token

    if provider != "browserless":
        raise BrowserWorkerUnavailable("The configured browser provider is not supported.")
    token = os.getenv("BROWSERLESS_API_KEY", "").strip()
    endpoint = os.getenv(
        "BROWSERLESS_WS_ENDPOINT", "wss://production-sfo.browserless.io"
    ).strip().rstrip("/")
    if not token:
        raise BrowserWorkerUnavailable("Browserless token is not configured.")
    parsed = urlsplit(endpoint)
    if (
        parsed.scheme != "wss"
        or parsed.hostname not in {
            "production-sfo.browserless.io",
            "production-lon.browserless.io",
            "production-ams.browserless.io",
        }
        or parsed.username is not None
        or parsed.password is not None
        or parsed.port is not None
        or parsed.path not in {"", "/"}
        or parsed.query
        or parsed.fragment
    ):
        raise BrowserWorkerUnavailable(
            "Browserless endpoint must use an approved host without credentials or custom URL parts."
        )
    return endpoint, token


async def _assert_public_destination(url: str) -> None:
    clean = validate_public_http_url(url)
    host = urlsplit(clean).hostname
    if not host:
        raise AgentPlanError("URL has no hostname.")
    try:
        records = await asyncio.wait_for(
            asyncio.to_thread(socket.getaddrinfo, host, None, type=socket.SOCK_STREAM),
            timeout=3.0,
        )
    except Exception as exc:
        raise AgentPlanError("Could not safely resolve the destination hostname.") from exc
    addresses = {record[4][0] for record in records}
    if not addresses:
        raise AgentPlanError("Destination hostname did not resolve.")
    for raw_address in addresses:
        address = ipaddress.ip_address(raw_address.split("%", 1)[0])
        if not address.is_global:
            raise AgentPlanError("Private or non-public network destinations are blocked.")


async def read_public_page(url: str) -> dict:
    """Open one public page in a remote isolated browser and return bounded text."""
    await _assert_public_destination(url)
    endpoint, token = browser_worker_config()
    try:
        from playwright.async_api import async_playwright
    except ImportError as exc:
        raise BrowserWorkerUnavailable("Playwright worker dependency is unavailable.") from exc

    browser = None
    try:
        async with async_playwright() as playwright:
            if os.getenv("AGENT_BROWSER_PROVIDER", "browserless").strip().lower() == "cloudflare":
                browser = await playwright.chromium.connect_over_cdp(
                    endpoint,
                    headers={"Authorization": f"Bearer {token}"},
                    timeout=15000,
                )
            else:
                browser = await playwright.chromium.connect_over_cdp(
                    f"{endpoint}?token={quote(token, safe='')}",
                    timeout=15000,
                )
            context = await browser.new_context(
                accept_downloads=False,
                service_workers="block",
                java_script_enabled=True,
                ignore_https_errors=False,
            )
            page = await context.new_page()
            await page.set_viewport_size({"width": 1280, "height": 800})

            async def guard_request(route):
                request = route.request
                try:
                    if request.method.upper() != "GET":
                        await route.abort()
                        return
                    await _assert_public_destination(request.url)
                    if request.resource_type in {"image", "media", "font"}:
                        await route.abort()
                        return
                    # Playwright's normal continue_ follows redirects without invoking
                    # this handler again. Fetch one hop only and reject every redirect
                    # so a public URL cannot bounce the remote browser to a private host.
                    response = await route.fetch(max_redirects=0, timeout=15000)
                    if 300 <= response.status < 400:
                        await route.abort()
                        return
                    await route.fulfill(response=response)
                except Exception:
                    await route.abort()

            await page.route("**/*", guard_request)
            response = await page.goto(
                url,
                wait_until="domcontentloaded",
                timeout=20000,
            )
            if response is None:
                raise BrowserWorkerUnavailable("The page did not return a readable response.")
            if response.status >= 400:
                raise BrowserWorkerUnavailable(f"The page returned HTTP {response.status}.")
            title = (await page.title())[:300]
            text = (await page.locator("body").inner_text(timeout=8000))[:12000]
            final_url = page.url
            await context.close()
            return {
                "title": title,
                "url": final_url,
                "text": text,
                "truncated": len(text) >= 12000,
                "http_status": response.status,
            }
    except BrowserWorkerUnavailable:
        raise
    except Exception as exc:
        raise BrowserWorkerUnavailable("The remote browser could not complete this read-only visit.") from exc
    finally:
        if browser is not None:
            try:
                await browser.close()
            except Exception:
                pass
