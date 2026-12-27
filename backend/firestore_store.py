"""Optional Firestore persistence for authenticated conversation data.

Firestore is enabled only when FIREBASE_USE_FIRESTORE=true. Credentials are
loaded from FIREBASE_SERVICE_ACCOUNT_JSON or Application Default Credentials.
Never place service-account credentials in the mobile app or repository.
"""
import json
import os
from functools import lru_cache

import firebase_admin
from firebase_admin import credentials, firestore


def firestore_enabled() -> bool:
    return os.getenv("FIREBASE_USE_FIRESTORE", "").strip().lower() in {"1", "true", "yes"}


@lru_cache(maxsize=1)
def get_firestore_client():
    if not firestore_enabled():
        return None

    raw_credentials = os.getenv("FIREBASE_SERVICE_ACCOUNT_JSON", "").strip()
    try:
        firebase_app = firebase_admin.get_app()
    except ValueError:
        if raw_credentials:
            try:
                service_account = json.loads(raw_credentials)
            except json.JSONDecodeError as exc:
                raise RuntimeError("FIREBASE_SERVICE_ACCOUNT_JSON must contain valid JSON.") from exc
            firebase_app = firebase_admin.initialize_app(
                credentials.Certificate(service_account)
            )
        else:
            # Uses GOOGLE_APPLICATION_CREDENTIALS or the host's attached identity.
            firebase_app = firebase_admin.initialize_app()

    return firestore.client(app=firebase_app)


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
