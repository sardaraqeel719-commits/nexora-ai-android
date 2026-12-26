import os
from contextlib import asynccontextmanager
from typing import Literal

from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException
from openai import AsyncOpenAI
from pydantic import BaseModel, Field

from auth import router as auth_router
from conversations import router as conversations_router

load_dotenv()
API_KEY = os.getenv("OPENAI_API_KEY", "").strip()
MODEL = os.getenv("OPENAI_MODEL", "gpt-6-luna").strip()
client = AsyncOpenAI(api_key=API_KEY) if API_KEY else None


class ChatTurn(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(min_length=1, max_length=8000)


class ChatRequest(BaseModel):
    messages: list[ChatTurn] = Field(min_length=1, max_length=24)


class ChatResponse(BaseModel):
    reply: str


@asynccontextmanager
async def lifespan(_: FastAPI):
    yield
    if client:
        await client.close()


app = FastAPI(title="NEXORA AI API", version="0.3.0", lifespan=lifespan)
app.include_router(auth_router)
app.include_router(conversations_router)


@app.get("/health")
async def health():
    return {"status": "ok", "service": "nexora-ai-api"}


@app.post("/v1/chat", response_model=ChatResponse)
async def chat(payload: ChatRequest):
    if client is None:
        raise HTTPException(status_code=503, detail="AI service is not configured on the server.")

    conversation = [
        {"role": turn.role, "content": turn.content.strip()}
        for turn in payload.messages
    ]
    try:
        response = await client.responses.create(
            model=MODEL,
            instructions=(
                "You are NEXORA AI, a helpful and respectful assistant. "
                "Reply in the same language as the latest user message unless asked otherwise. "
                "Use the conversation history to understand follow-up questions."
            ),
            input=conversation,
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
