import os
from contextlib import asynccontextmanager

from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException
from openai import AsyncOpenAI
from pydantic import BaseModel, Field

load_dotenv()
API_KEY = os.getenv("OPENAI_API_KEY", "").strip()
MODEL = os.getenv("OPENAI_MODEL", "gpt-6.2-sol").strip()
client = AsyncOpenAI(api_key=API_KEY) if API_KEY else None


class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=8000)


class ChatResponse(BaseModel):
    reply: str


@asynccontextmanager
async def lifespan(_: FastAPI):
    yield
    if client:
        await client.close()


app = FastAPI(title="NEXORA AI API", version="0.1.0", lifespan=lifespan)


@app.get("/health")
async def health():
    return {"status": "ok", "service": "nexora-ai-api"}


@app.post("/v1/chat", response_model=ChatResponse)
async def chat(payload: ChatRequest):
    if not payload.message.strip():
        raise HTTPException(status_code=400, detail="Message cannot be empty.")
    if client is None:
        raise HTTPException(status_code=503, detail="AI service is not configured on the server.")
    try:
        response = await client.responses.create(
            model=MODEL,
            instructions=(
                "You are NEXORA AI, a helpful and respectful assistant. "
                "Reply in the same language as the user unless asked otherwise."
            ),
            input=payload.message.strip(),
            max_output_tokens=1200,
            store=False,
        )
        reply = response.output_text.strip()
        if not reply:
            raise HTTPException(status_code=502, detail="The AI returned an empty reply.")
        return ChatResponse(reply=reply)
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=502, detail="The AI service could not complete this request.")
