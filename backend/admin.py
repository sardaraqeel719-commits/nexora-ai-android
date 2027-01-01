"""Owner-only administration and Firebase Cloud Messaging endpoints."""
import hashlib
import os
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from firebase_admin import messaging
from google.cloud.firestore_v1 import Increment

import firestore_store
from auth import UserResponse, get_current_user

router = APIRouter(tags=["admin"])
ADMIN_EMAILS = {email.strip().lower() for email in os.getenv("NEXORA_ADMIN_EMAILS", "sardaraqeel701@gmail.com,sardaraqeel719@gmail.com,abdulwahabquraishi01@gmail.com").split(",") if email.strip()}
ADMIN_EMAIL = os.getenv("NEXORA_ADMIN_EMAIL", "").strip().lower()


def require_admin(user: UserResponse = Depends(get_current_user)) -> UserResponse:
    if user.email.strip().lower() not in (ADMIN_EMAILS | ({ADMIN_EMAIL} if ADMIN_EMAIL else set())):
        raise HTTPException(status_code=403, detail="Administrator access is restricted.")
    return user


def _db():
    if not firestore_store.firestore_enabled():
        raise HTTPException(status_code=503, detail="Admin storage is not configured.")
    try:
        firestore_store.get_firebase_app()
        return firestore_store.get_firestore_client()
    except Exception:
        raise HTTPException(status_code=503, detail="Admin storage is temporarily unavailable.")


class DeviceTokenRequest(BaseModel):
    token: str = Field(min_length=20, max_length=4096)


class AdminNotificationRequest(BaseModel):
    title: str = Field(min_length=1, max_length=100)
    body: str = Field(min_length=1, max_length=1000)


@router.post("/v1/devices/token")
def register_device_token(
    payload: DeviceTokenRequest,
    user: UserResponse = Depends(get_current_user),
):
    db = _db()
    token_hash = hashlib.sha256(payload.token.encode("utf-8")).hexdigest()
    device_ref = db.collection("users").document(str(user.id)).collection("devices").document(token_hash)
    device_ref.set({
        "token": payload.token,
        "updated_at": datetime.now(timezone.utc).isoformat(),
        "platform": "android",
    }, merge=True)
    print(f"FCM_DEVICE_REGISTERED user_id={user.id} token_hash={token_hash[:12]}")
    return {"status": "registered", "device_id": token_hash[:12]}


@router.get("/v1/admin/users")
def admin_list_users(_: UserResponse = Depends(require_admin)):
    db = _db()
    users = []
    for document in db.collection("users").stream():
        profile = document.to_dict() or {}
        email = str(profile.get("email") or "").strip()
        if not email:
            continue
        users.append({
            "id": document.id,
            "name": profile.get("display_name") or profile.get("name") or email.split("@", 1)[0],
            "email": email,
            "verified": bool(profile.get("is_verified", False)),
            "created_at": profile.get("created_at"),
        })
    users.sort(key=lambda item: str(item.get("created_at") or ""), reverse=True)
    return {"users": users, "total": len(users), "limit": None}


def _send_fcm_batches(token_documents, title: str, body: str, message_type: str):
    if not token_documents:
        return {"status": "no_registered_devices", "devices": 0, "sent": 0, "failed": 0}
    sent = 0
    failed = 0
    stale_refs = []
    failure_reasons: dict[str, int] = {}
    for offset in range(0, len(token_documents), 500):
        batch_docs = token_documents[offset:offset + 500]
        batch_tokens = [item[1] for item in batch_docs]
        try:
            result = messaging.send_each_for_multicast(
                messaging.MulticastMessage(
                    notification=messaging.Notification(title=title, body=body),
                    data={"type": message_type},
                    tokens=batch_tokens,
                    android=messaging.AndroidConfig(
                        priority="high",
                        ttl=timedelta(days=28),
                    ),
                    apns=messaging.APNSConfig(
                        headers={"apns-expiration": str(int((datetime.now(timezone.utc) + timedelta(days=28)).timestamp()))}
                    ),
                )
            )
            sent += result.success_count
            failed += result.failure_count
            for index, response in enumerate(result.responses):
                if not response.success:
                    error = response.exception
                    code = str(getattr(error, "code", None) or type(error).__name__ or "unknown")
                    failure_reasons[code] = failure_reasons.get(code, 0) + 1
                    normalized_code = code.strip().upper()
                    # FCM can surface invalid/stale registration tokens as
                    # UnregisteredError, NOT_FOUND, or the canonical provider
                    # error string depending on SDK/API version.
                    if (
                        isinstance(error, messaging.UnregisteredError)
                        or normalized_code in {
                            "NOT_FOUND",
                            "UNREGISTERED",
                            "MESSAGING/REGISTRATION-TOKEN-NOT-REGISTERED",
                        }
                        or "REGISTRATION-TOKEN-NOT-REGISTERED" in normalized_code
                    ):
                        stale_refs.append(batch_docs[index][0])
        except Exception as error:
            failed += len(batch_tokens)
            code = str(getattr(error, "code", None) or type(error).__name__ or "batch_error")
            failure_reasons[code] = failure_reasons.get(code, 0) + len(batch_tokens)
    for reference in stale_refs:
        try:
            reference.delete()
        except Exception:
            pass
    return {
        "status": "queued" if sent else "failed",
        "devices": len(token_documents),
        "sent": sent,
        "failed": failed,
        "stale_tokens_removed": len(stale_refs),
        "failure_reasons": failure_reasons,
    }


@router.post("/v1/admin/notifications")
def admin_send_notification(
    payload: AdminNotificationRequest,
    user: UserResponse = Depends(require_admin),
):
    db = _db()
    now = datetime.now(timezone.utc).isoformat()
    notification = {
        "title": payload.title.strip(),
        "body": payload.body.strip(),
        "created_at": now,
        "created_by": user.email.strip().lower(),
    }
    db.collection("admin_notifications").add(notification)

    token_documents = []
    for user_doc in db.collection("users").stream():
        for device_doc in user_doc.reference.collection("devices").stream():
            token = (device_doc.to_dict() or {}).get("token")
            if isinstance(token, str) and token:
                token_documents.append((device_doc.reference, token))
    return _send_fcm_batches(
        token_documents, payload.title.strip(), payload.body.strip(), "admin_broadcast"
    )


class FeedbackRequest(BaseModel):
    rating: str = Field(pattern="^(like|dislike)$")


class ReportRequest(BaseModel):
    response: str = Field(min_length=1, max_length=8000)


@router.post("/v1/feedback")
def submit_chat_feedback(
    payload: FeedbackRequest,
    user: UserResponse = Depends(get_current_user),
):
    db = _db()
    now = datetime.now(timezone.utc)
    day = (now + timedelta(hours=5)).date().isoformat()
    counter = db.collection("chat_feedback_daily").document(day)
    field = "likes" if payload.rating == "like" else "dislikes"
    counter.set({
        "date": day,
        "likes": Increment(1) if field == "likes" else Increment(0),
        "dislikes": Increment(1) if field == "dislikes" else Increment(0),
        "updated_at": now.isoformat(),
    }, merge=True)
    return {"status": "recorded"}


@router.post("/v1/chat/report")
def report_chat_response(
    payload: ReportRequest,
    user: UserResponse = Depends(get_current_user),
):
    db = _db()
    now = datetime.now(timezone.utc)
    db.collection("chat_reports").add({
        "user_id": str(user.id),
        "user_email": user.email.strip().lower(),
        "response": payload.response[:4000],
        "created_at": now.isoformat(),
        "status": "new",
    })
    return {"status": "reported"}


@router.get("/v1/admin/feedback")
def admin_feedback_summary(
    _: UserResponse = Depends(require_admin),
):
    db = _db()
    today = (datetime.now(timezone.utc) + timedelta(hours=5)).date().isoformat()
    snapshot = db.collection("chat_feedback_daily").document(today).get()
    data = snapshot.to_dict() if snapshot.exists else {}
    return {
        "date": today,
        "likes": int((data or {}).get("likes", 0)),
        "dislikes": int((data or {}).get("dislikes", 0)),
    }


@router.post("/v1/admin/users/{target_user_id}/notifications")
def admin_send_user_notification(
    target_user_id: int,
    payload: AdminNotificationRequest,
    user: UserResponse = Depends(require_admin),
):
    db = _db()
    target = db.collection("users").document(str(target_user_id))
    if not target.get().exists:
        raise HTTPException(status_code=404, detail="User not found.")
    now = datetime.now(timezone.utc).isoformat()
    target.collection("notifications").add({
        "title": payload.title.strip(),
        "body": payload.body.strip(),
        "created_at": now,
        "created_by": user.email.strip().lower(),
        "read": False,
    })
    token_documents = []
    for device in target.collection("devices").stream():
        token = (device.to_dict() or {}).get("token")
        if isinstance(token, str) and token:
            token_documents.append((device.reference, token))
    return _send_fcm_batches(
        token_documents, payload.title.strip(), payload.body.strip(), "admin_direct"
    )
