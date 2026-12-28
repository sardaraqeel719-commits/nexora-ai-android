import asyncio

import pytest
from fastapi import HTTPException

import image_generation


def test_image_generation_requires_cloudflare_credentials(monkeypatch):
    monkeypatch.delenv("CLOUDFLARE_ACCOUNT_ID", raising=False)
    monkeypatch.delenv("CLOUDFLARE_API_TOKEN", raising=False)

    with pytest.raises(HTTPException) as error:
        asyncio.run(
            image_generation.generate_image(
                image_generation.ImageGenerationRequest(prompt="A detailed landscape"),
                user=object(),
            )
        )

    assert error.value.status_code == 503
    assert "not configured" in error.value.detail


def test_image_generation_sends_flux2_multipart_and_returns_image(monkeypatch):
    monkeypatch.setenv("CLOUDFLARE_ACCOUNT_ID", "test-account")
    monkeypatch.setenv("CLOUDFLARE_API_TOKEN", "test-token")
    captured = {}

    class FakeResponse:
        status_code = 200

        def raise_for_status(self):
            return None

        def json(self):
            return {"result": {"image": "dGVzdC1pbWFnZQ=="}}

    class FakeAsyncClient:
        def __init__(self, timeout):
            captured["timeout"] = timeout

        async def __aenter__(self):
            return self

        async def __aexit__(self, exc_type, exc, traceback):
            return False

        async def post(self, url, headers, files):
            captured["url"] = url
            captured["headers"] = headers
            captured["files"] = files
            return FakeResponse()

    monkeypatch.setattr(image_generation.httpx, "AsyncClient", FakeAsyncClient)

    result = asyncio.run(
        image_generation.generate_image(
            image_generation.ImageGenerationRequest(prompt="A detailed landscape"),
            user=object(),
        )
    )

    assert result == {
        "image_base64": "dGVzdC1pbWFnZQ==",
        "model": "FLUX.2 Klein 9B",
    }
    assert captured["url"].endswith(
        "/accounts/test-account/ai/run/@cf/black-forest-labs/flux-2-klein-9b"
    )
    assert captured["headers"]["Authorization"] == "Bearer test-token"
    assert captured["files"]["prompt"] == (None, "A detailed landscape")
    assert captured["files"]["width"] == (None, "1024")
    assert captured["files"]["height"] == (None, "1024")
