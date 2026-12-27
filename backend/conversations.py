import json
import sqlite3

from fastapi import APIRouter, Depends, HTTPException, Path as ApiPath
from pydantic import BaseModel, Field, model_validator

from auth import UserResponse, _connect, get_current_user
from firestore_store import firestore_enabled, get_firestore_client
import firestore_store

router = APIRouter(prefix="/v1/conversations", tags=["conversations"])


class ConversationMessage(BaseModel):
    role: str = Field(pattern="^(user|assistant)$")
    content: str = Field(min_length=1, max_length=8000)


class ConversationPayload(BaseModel):
    title: str = Field(min_length=1, max_length=120)
    updated_at: int = Field(ge=0)
    messages: list[ConversationMessage] = Field(min_length=1, max_length=200)

    @model_validator(mode="after")
    def validate_total_content(self):
        total_chars = sum(len(message.content) for message in self.messages)
        if total_chars > 100_000:
            raise ValueError("A conversation cannot exceed 100,000 characters.")
        return self


def _ensure_table(connection: sqlite3.Connection) -> None:
    connection.execute(
        """
        CREATE TABLE IF NOT EXISTS conversations (
            id TEXT PRIMARY KEY,
            user_id INTEGER NOT NULL,
            title TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            messages_json TEXT NOT NULL,
            FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
        )
        """
    )


def _serialize(row: sqlite3.Row) -> dict:
    return {
        "id": row["id"],
        "title": row["title"],
        "updated_at": row["updated_at"],
        "messages": json.loads(row["messages_json"]),
    }


def _firestore_available() -> bool:
    if not firestore_enabled():
        return False
    try:
        get_firestore_client()
        return True
    except Exception:
        raise HTTPException(
            status_code=503,
            detail="Cloud conversation storage is temporarily unavailable.",
        )


@router.get("")
def list_conversations(user: UserResponse = Depends(get_current_user)):
    if _firestore_available():
        try:
            return {"conversations": firestore_store.list_user_conversations(user.id)}
        except Exception:
            raise HTTPException(status_code=503, detail="Cloud conversation storage is temporarily unavailable.")
    with _connect() as connection:
        _ensure_table(connection)
        rows = connection.execute(
            """
            SELECT id, title, updated_at, messages_json
            FROM conversations WHERE user_id = ?
            ORDER BY updated_at DESC
            """,
            (user.id,),
        ).fetchall()
    return {"conversations": [_serialize(row) for row in rows]}


@router.get("/{conversation_id}")
def get_conversation(
    conversation_id: str = ApiPath(min_length=1, max_length=80, pattern=r"^[A-Za-z0-9_-]+$"),
    user: UserResponse = Depends(get_current_user),
):
    if _firestore_available():
        try:
            conversation = firestore_store.get_user_conversation(user.id, conversation_id)
        except Exception:
            raise HTTPException(status_code=503, detail="Cloud conversation storage is temporarily unavailable.")
        if conversation is None:
            raise HTTPException(status_code=404, detail="Conversation not found.")
        return conversation
    with _connect() as connection:
        _ensure_table(connection)
        row = connection.execute(
            """
            SELECT id, title, updated_at, messages_json
            FROM conversations WHERE id = ? AND user_id = ?
            """,
            (conversation_id, user.id),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="Conversation not found.")
    return _serialize(row)


@router.put("/{conversation_id}")
def save_conversation(
    payload: ConversationPayload,
    conversation_id: str = ApiPath(min_length=1, max_length=80, pattern=r"^[A-Za-z0-9_-]+$"),
    user: UserResponse = Depends(get_current_user),
):
    messages = [message.model_dump() for message in payload.messages]
    data = {
        "title": payload.title,
        "updated_at": payload.updated_at,
        "messages": messages,
    }
    if _firestore_available():
        try:
            firestore_store.save_user_conversation(user.id, conversation_id, data)
        except Exception:
            raise HTTPException(status_code=503, detail="Cloud conversation storage is temporarily unavailable.")
        return {"status": "saved", "id": conversation_id}
    with _connect() as connection:
        _ensure_table(connection)
        connection.execute("BEGIN IMMEDIATE")
        cursor = connection.execute(
            """
            INSERT INTO conversations (id, user_id, title, updated_at, messages_json)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                updated_at = excluded.updated_at,
                messages_json = excluded.messages_json
            WHERE conversations.user_id = excluded.user_id
            """,
            (
                conversation_id,
                user.id,
                payload.title,
                payload.updated_at,
                json.dumps(messages, ensure_ascii=False),
            ),
        )
        if cursor.rowcount == 0:
            raise HTTPException(status_code=404, detail="Conversation not found.")
    return {"status": "saved", "id": conversation_id}


@router.delete("/{conversation_id}")
def delete_conversation(
    conversation_id: str = ApiPath(min_length=1, max_length=80, pattern=r"^[A-Za-z0-9_-]+$"),
    user: UserResponse = Depends(get_current_user),
):
    if _firestore_available():
        try:
            deleted = firestore_store.delete_user_conversation(user.id, conversation_id)
        except Exception:
            raise HTTPException(status_code=503, detail="Cloud conversation storage is temporarily unavailable.")
        if not deleted:
            raise HTTPException(status_code=404, detail="Conversation not found.")
        return {"status": "deleted"}
    with _connect() as connection:
        _ensure_table(connection)
        cursor = connection.execute(
            "DELETE FROM conversations WHERE id = ? AND user_id = ?",
            (conversation_id, user.id),
        )
    if cursor.rowcount == 0:
        raise HTTPException(status_code=404, detail="Conversation not found.")
    return {"status": "deleted"}
