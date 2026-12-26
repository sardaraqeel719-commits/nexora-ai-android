import os
import sqlite3
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Literal

from dotenv import load_dotenv
from fastapi import Depends, FastAPI, HTTPException
from openai import AsyncOpenAI
from pydantic import BaseModel, Field

from auth import UserResponse, _connect, get_current_user, router as auth_router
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
    usage_remaining: int
    daily_limit: int


def _daily_limit() -> int:
    try:
        return max(1, min(int(os.getenv("DAILY_CHAT_LIMIT", "50")), 10000))
    except ValueError:
        return 50


def _reserve_chat_request(user_id: int) -> tuple[int, int]:
    limit = _daily_limit()
    today = datetime.now(timezone.utc).date().isoformat()
    with _connect() as connection:
        connection.execute(
            """
            CREATE TABLE IF NOT EXISTS chat_usage (
                user_id INTEGER NOT NULL,
                usage_date TEXT NOT NULL,
                request_count INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (user_id, usage_date),
                FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
            )
            """
        )
        connection.execute("BEGIN IMMEDIATE")
        row = connection.execute(
            "SELECT request_count FROM chat_usage WHERE user_id = ? AND usage_date = ?",
            (user_id, today),
        ).fetchone()
        used = row["request_count"] if row else 0
        if used >= limit:
            raise HTTPException(
                status_code=429,
                detail={
                    "code": "daily_limit_reached",
                    "message": "You have reached today's chat limit. Please try again tomorrow.",
                    "daily_limit": limit,
                    "usage_remaining": 0,
                },
            )
        used += 1
        connection.execute(
            """
            INSERT INTO chat_usage (user_id, usage_date, request_count)
            VALUES (?, ?, ?)
            ON CONFLICT(user_id, usage_date)
            DO UPDATE SET request_count = excluded.request_count
            """,
            (user_id, today, used),
        )
    return limit - used, limit


@asynccontextmanager
async def lifespan(_: FastAPI):
    yield
    if client:
        await client.close()


app = FastAPI(title="NEXORA AI API", version="0.4.0", lifespan=lifespan)
app.include_router(auth_router)
app.include_router(conversations_router)


@app.get("/health")
async def health():
    return {"status": "ok", "service": "nexora-ai-api"}


@app.get("/v1/usage")
async def usage(user: UserResponse = Depends(get_current_user)):
    limit = _daily_limit()
    today = datetime.now(timezone.utc).date().isoformat()
    with _connect() as connection:
        row = connection.execute(
            "SELECT request_count FROM chat_usage WHERE user_id = ? AND usage_date = ?",
            (user.id, today),
        ).fetchone()
    used = row["request_count"] if row else 0
    return {
        "daily_limit": limit,
        "usage_today": used,
        "usage_remaining": max(0, limit - used),
        "resets_at": "00:00 UTC",
    }


@app.post("/v1/chat", response_model=ChatResponse)
async def chat(
    payload: ChatRequest,
    user: UserResponse = Depends(get_current_user),
):
    remaining, limit = _reserve_chat_request(user.id)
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
        return ChatResponse(
            reply=reply,
            usage_remaining=remaining,
            daily_limit=limit,
        )
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=502, detail="The AI service could not complete this request.")
