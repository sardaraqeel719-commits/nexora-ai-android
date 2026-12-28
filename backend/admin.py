"""Owner-only administration and Firebase Cloud Messaging endpoints."""
import hashlib
import os
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from firebase_admin import messaging

import firestore_store
from auth import UserResponse, get_current_user

router = APIRouter(tags=["admin"])
ADMIN_EMAILS = {email.strip().lower() for email in os.getenv("NEXORA_ADMIN_EMAILS", "sardaraqeel701@gmail.com,sardaraqeel719@gmail.com").split(",") if email.strip()}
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
    db.collection("users").document(str(user.id)).collection("devices").document(token_hash).set({
        "token": payload.token,
        "updated_at": datetime.now(timezone.utc).isoformat(),
    }, merge=True)
    return {"status": "registered"}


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
    return {"users": users, "total": len(users)}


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

    tokens = []
    for user_doc in db.collection("users").stream():
        for device_doc in user_doc.reference.collection("devices").stream():
            token = (device_doc.to_dict() or {}).get("token")
            if isinstance(token, str) and token and token not in tokens:
                tokens.append(token)

    sent = 0
    failed = 0
    for offset in range(0, len(tokens), 500):
        batch = tokens[offset:offset + 500]
        try:
            result = messaging.send_each_for_multicast(
                messaging.MulticastMessage(
                    notification=messaging.Notification(
                        title=payload.title.strip(),
                        body=payload.body.strip(),
                    ),
                    data={"type": "admin_broadcast"},
                    tokens=batch,
                )
            )
            sent += result.success_count
            failed += result.failure_count
        except Exception:
            failed += len(batch)
    return {"status": "sent", "devices": len(tokens), "sent": sent, "failed": failed}


class FeedbackRequest(BaseModel):
    rating: str = Field(pattern="^(like|dislike)$")
    response: str = Field(min_length=1, max_length=8000)


class ReportRequest(BaseModel):
    response: str = Field(min_length=1, max_length=8000)


@router.post("/v1/feedback")
def submit_chat_feedback(
    payload: FeedbackRequest,
    user: UserResponse = Depends(get_current_user),
):
    db = _db()
    now = datetime.now(timezone.utc)
    db.collection("chat_feedback").add({
        "user_id": str(user.id),
        "user_email": user.email.strip().lower(),
        "rating": payload.rating,
        "response": payload.response[:4000],
        "day": (now + timedelta(hours=5)).date().isoformat(),
        "created_at": now.isoformat(),
    })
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
    days: int = 3650,
):
    if days < 1 or days > 3650:
        raise HTTPException(status_code=422, detail="Days must be between 1 and 3650.")
    db = _db()
    start = (datetime.now(timezone.utc) + timedelta(hours=5)).date() - timedelta(days=days - 1)
    totals = {}
    for offset in range(days):
        day = (start + timedelta(days=offset)).isoformat()
        totals[day] = {"date": day, "likes": 0, "dislikes": 0}
    unique_users = {day: {"like": set(), "dislike": set()} for day in totals}
    for document in db.collection("chat_feedback").stream():
        item = document.to_dict() or {}
        day = str(item.get("day") or "")
        rating = item.get("rating")
        if day not in totals or rating not in ("like", "dislike"):
            continue
        unique_users[day][rating].add(str(item.get("user_id") or document.id))
    for day, ratings in unique_users.items():
        totals[day]["likes"] = len(ratings["like"])
        totals[day]["dislikes"] = len(ratings["dislike"])
    return {
        "days": list(totals.values()),
        "total_likes": sum(item["likes"] for item in totals.values()),
        "total_dislikes": sum(item["dislikes"] for item in totals.values()),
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
    tokens = []
    for device in target.collection("devices").stream():
        token = (device.to_dict() or {}).get("token")
        if isinstance(token, str) and token and token not in tokens:
            tokens.append(token)
    sent = 0
    failed = 0
    for offset in range(0, len(tokens), 500):
        batch = tokens[offset:offset + 500]
        try:
            result = messaging.send_each_for_multicast(
                messaging.MulticastMessage(
                    notification=messaging.Notification(
                        title=payload.title.strip(),
                        body=payload.body.strip(),
                    ),
                    data={"type": "admin_direct"},
                    tokens=batch,
                )
            )
            sent += result.success_count
            failed += result.failure_count
        except Exception:
            failed += len(batch)
    return {"status": "sent", "devices": len(tokens), "sent": sent, "failed": failed}
