import asyncio
import base64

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



def test_image_understanding_requires_cloudflare_credentials(monkeypatch):
    monkeypatch.delenv("CLOUDFLARE_ACCOUNT_ID", raising=False)
    monkeypatch.delenv("CLOUDFLARE_API_TOKEN", raising=False)

    with pytest.raises(HTTPException) as error:
        asyncio.run(
            image_generation.understand_image(
                image_generation.ImageUnderstandingRequest(
                    prompt="What is in this picture?",
                    image_base64="aGVsbG8=",
                    mime_type="image/png",
                ),
                user=object(),
            )
        )

    assert error.value.status_code == 503


def test_image_understanding_sends_data_url_to_free_vision_model(monkeypatch):
    monkeypatch.setenv("CLOUDFLARE_ACCOUNT_ID", "test-account")
    monkeypatch.setenv("CLOUDFLARE_API_TOKEN", "test-token")
    captured = {}

    class FakeResponse:
        status_code = 200

        def raise_for_status(self):
            return None

        def json(self):
            return {"result": {"response": "A red car parked beside a tree."}}

    class FakeAsyncClient:
        def __init__(self, timeout):
            captured["timeout"] = timeout

        async def __aenter__(self):
            return self

        async def __aexit__(self, exc_type, exc, traceback):
            return False

        async def post(self, url, headers, json):
            captured["url"] = url
            captured["headers"] = headers
            captured["json"] = json
            return FakeResponse()

    monkeypatch.setattr(image_generation.httpx, "AsyncClient", FakeAsyncClient)
    image = base64.b64encode(b"fake-png-bytes").decode("ascii")
    result = asyncio.run(
        image_generation.understand_image(
            image_generation.ImageUnderstandingRequest(
                prompt="What is in this picture?",
                image_base64=image,
                mime_type="image/png",
            ),
            user=object(),
        )
    )

    assert result == {
        "reply": "A red car parked beside a tree.",
        "model": "Llama 4 Scout",
    }
    assert captured["url"].endswith(
        "/accounts/test-account/ai/run/@cf/meta/llama-4-scout-17b-16e-instruct"
    )
    assert captured["headers"]["Authorization"] == "Bearer test-token"
    parts = captured["json"]["messages"][0]["content"]
    assert parts[0]["text"] == "What is in this picture?"
    assert parts[1]["image_url"]["url"] == f"data:image/png;base64,{image}"


def test_image_understanding_rejects_invalid_base64(monkeypatch):
    monkeypatch.setenv("CLOUDFLARE_ACCOUNT_ID", "test-account")
    monkeypatch.setenv("CLOUDFLARE_API_TOKEN", "test-token")

    with pytest.raises(HTTPException) as error:
        asyncio.run(
            image_generation.understand_image(
                image_generation.ImageUnderstandingRequest(
                    prompt="Describe it",
                    image_base64="not-valid-base64!",
                    mime_type="image/png",
                ),
                user=object(),
            )
        )

    assert error.value.status_code == 400
