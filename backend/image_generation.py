import os
import logging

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
