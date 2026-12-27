"""Firebase Admin initialization and optional Firestore persistence."""
import json
import os
from functools import lru_cache

import firebase_admin
from firebase_admin import auth as firebase_auth, credentials, firestore


def firestore_enabled() -> bool:
    return os.getenv("FIREBASE_USE_FIRESTORE", "").strip().lower() in {"1", "true", "yes"}


@lru_cache(maxsize=1)
def get_firebase_app():
    try:
        return firebase_admin.get_app()
    except ValueError:
        raw_credentials = os.getenv("FIREBASE_SERVICE_ACCOUNT_JSON", "").strip()
        if raw_credentials:
            try:
                service_account = json.loads(raw_credentials)
            except json.JSONDecodeError as exc:
                raise RuntimeError("FIREBASE_SERVICE_ACCOUNT_JSON must contain valid JSON.") from exc
            credential = credentials.Certificate(service_account)
            return firebase_admin.initialize_app(credential)
        # Uses GOOGLE_APPLICATION_CREDENTIALS or the host's attached identity.
        return firebase_admin.initialize_app()


@lru_cache(maxsize=1)
def get_firestore_client():
    if not firestore_enabled():
        return None
    return firestore.client(app=get_firebase_app())


def verify_firebase_id_token(id_token: str) -> dict:
    return firebase_auth.verify_id_token(id_token, app=get_firebase_app(), check_revoked=True)


def _collection(user_id: int):
    client = get_firestore_client()
    if client is None:
        raise RuntimeError("Firestore is not enabled.")
    return client.collection("users").document(str(user_id)).collection("conversations")


def list_user_conversations(user_id: int) -> list[dict]:
    documents = _collection(user_id).order_by(
        "updated_at", direction=firestore.Query.DESCENDING
    ).stream()
    return [document.to_dict() for document in documents]


def get_user_conversation(user_id: int, conversation_id: str) -> dict | None:
    snapshot = _collection(user_id).document(conversation_id).get()
    return snapshot.to_dict() if snapshot.exists else None


def save_user_conversation(user_id: int, conversation_id: str, payload: dict) -> None:
    _collection(user_id).document(conversation_id).set(
        {"id": conversation_id, **payload}, merge=False
    )


def delete_user_conversation(user_id: int, conversation_id: str) -> bool:
    reference = _collection(user_id).document(conversation_id)
    snapshot = reference.get()
    if not snapshot.exists:
        return False
    reference.delete()
    return True
