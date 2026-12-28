import os
import logging
import base64
import binascii

import httpx
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from auth import UserResponse, get_current_user

logger = logging.getLogger(__name__)
router = APIRouter()
MODEL = "@cf/black-forest-labs/flux-2-klein-9b"
CLOUDFLARE_API = "https://api.cloudflare.com/client/v4"


class ImageGenerationRequest(BaseModel):
    prompt: str = Field(min_length=3, max_length=1000)


@router.post("/v1/images/generate")
async def generate_image(
    payload: ImageGenerationRequest,
    user: UserResponse = Depends(get_current_user),
):
    """Generate an image through the server-side Cloudflare Workers AI binding."""
    account_id = os.getenv("CLOUDFLARE_ACCOUNT_ID", "").strip()
    api_token = os.getenv("CLOUDFLARE_API_TOKEN", "").strip()
    if not account_id or not api_token:
        raise HTTPException(
            status_code=503,
            detail="The free image service is not configured on the server yet.",
        )

    url = f"{CLOUDFLARE_API}/accounts/{account_id}/ai/run/{MODEL}"
    try:
        # FLUX.2 Klein 9B requires multipart form data (not JSON).
        # Keep image generation on Cloudflare's free daily allocation; never
        # configure automatic paid overage or send credentials to the app.
        form_data = {
            "prompt": payload.prompt.strip(),
            "width": "1024",
            "height": "1024",
        }
        async with httpx.AsyncClient(timeout=90.0) as client:
            response = await client.post(
                url,
                headers={"Authorization": f"Bearer {api_token}"},
                files={key: (None, value) for key, value in form_data.items()},
            )
        if response.status_code == 429:
            raise HTTPException(
                status_code=429,
                detail="The free image-generation allowance is temporarily exhausted. Please try later.",
            )
        response.raise_for_status()
        data = response.json()
        result = data.get("result") if isinstance(data, dict) else None
        image = result.get("image") if isinstance(result, dict) else None
        if not isinstance(image, str) or not image:
            raise HTTPException(
                status_code=502,
                detail="The image service returned an invalid image.",
            )
        return {"image_base64": image, "model": "FLUX.2 Klein 9B"}
    except HTTPException:
        raise
    except httpx.HTTPStatusError as exc:
        logger.warning("Cloudflare image request failed with HTTP %s", exc.response.status_code)
        raise HTTPException(
            status_code=502,
            detail="The free image service could not complete the request.",
        ) from exc
    except (httpx.TimeoutException, httpx.RequestError) as exc:
        logger.warning("Cloudflare image request failed: %s", type(exc).__name__)
        raise HTTPException(
            status_code=503,
            detail="The free image service is temporarily unavailable.",
        ) from exc


VISION_MODEL = "@cf/meta/llama-4-scout-17b-16e-instruct"


class ImageUnderstandingRequest(BaseModel):
    prompt: str = Field(default="Describe this image and identify its important details.", min_length=2, max_length=1000)
    image_base64: str = Field(min_length=1, max_length=5_600_000)
    mime_type: str = Field(pattern=r"^image/(jpeg|png|webp)$")


@router.post("/v1/images/understand")
async def understand_image(
    payload: ImageUnderstandingRequest,
    user: UserResponse = Depends(get_current_user),
):
    """Answer a user's question about an image using Cloudflare's free-tier vision model."""
    account_id = os.getenv("CLOUDFLARE_ACCOUNT_ID", "").strip()
    api_token = os.getenv("CLOUDFLARE_API_TOKEN", "").strip()
    if not account_id or not api_token:
        raise HTTPException(
            status_code=503,
            detail="The free image-understanding service is not configured on the server yet.",
        )

    try:
        image_bytes = base64.b64decode(payload.image_base64, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise HTTPException(status_code=400, detail="The selected image is invalid.") from exc
    if not image_bytes or len(image_bytes) > 4 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="Images must be 4 MB or smaller.")

    data_url = f"data:{payload.mime_type};base64,{payload.image_base64}"
    url = f"{CLOUDFLARE_API}/accounts/{account_id}/ai/run/{VISION_MODEL}"
    request_body = {
        "messages": [
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": payload.prompt.strip()},
                    {"type": "image_url", "image_url": {"url": data_url}},
                ],
            }
        ],
        "max_tokens": 900,
    }
    try:
        async with httpx.AsyncClient(timeout=90.0) as client:
            response = await client.post(
                url,
                headers={"Authorization": f"Bearer {api_token}"},
                json=request_body,
            )
        if response.status_code == 429:
            raise HTTPException(
                status_code=429,
                detail="The free AI allowance is temporarily exhausted. Please try again after the daily reset.",
            )
        response.raise_for_status()
        data = response.json()
        result = data.get("result") if isinstance(data, dict) else None
        answer = result.get("response") if isinstance(result, dict) else None
        if not isinstance(answer, str) or not answer.strip():
            raise HTTPException(status_code=502, detail="The vision service returned an invalid response.")
        return {"reply": answer.strip(), "model": "Llama 4 Scout"}
    except HTTPException:
        raise
    except httpx.HTTPStatusError as exc:
        logger.warning("Cloudflare vision request failed with HTTP %s", exc.response.status_code)
        raise HTTPException(status_code=502, detail="The free image-understanding service could not complete the request.") from exc
    except (httpx.TimeoutException, httpx.RequestError) as exc:
        logger.warning("Cloudflare vision request failed: %s", type(exc).__name__)
        raise HTTPException(status_code=503, detail="The free image-understanding service is temporarily unavailable.") from exc
