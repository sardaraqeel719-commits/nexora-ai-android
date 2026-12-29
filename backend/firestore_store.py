"""Firebase Admin initialization and optional Firestore persistence."""
import json
import os
from datetime import datetime, timedelta, timezone
from functools import lru_cache

from agent_task_state import (
    assert_task_lease, claim_task_record, renew_task_lease_record,
    transition_task_record, update_task_record,
)
from google.cloud import firestore as google_firestore

import firebase_admin
from firebase_admin import auth as firebase_auth, credentials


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
    app = get_firebase_app()
    return google_firestore.Client(
        project=app.project_id,
        credentials=app.credential.get_credential(),
    )


def verify_firebase_id_token(id_token: str) -> dict:
    return firebase_auth.verify_id_token(id_token, app=get_firebase_app(), check_revoked=True)


def _collection(user_id: int):
    client = get_firestore_client()
    if client is None:
        raise RuntimeError("Firestore is not enabled.")
    return client.collection("users").document(str(user_id)).collection("conversations")


def list_user_conversations(user_id: int) -> list[dict]:
    documents = _collection(user_id).order_by(
        "updated_at", direction=google_firestore.Query.DESCENDING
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


def _user_document(user_id: int):
    client = get_firestore_client()
    if client is None:
        raise RuntimeError("Firestore is not enabled.")
    return client.collection("users").document(str(user_id))


def save_user_profile(user_id: int, profile: dict) -> None:
    _user_document(user_id).set(profile, merge=True)


def get_user_profile(user_id: int) -> dict | None:
    snapshot = _user_document(user_id).get()
    return snapshot.to_dict() if snapshot.exists else None


def get_subscription(user_id: int) -> dict | None:
    snapshot = _user_document(user_id).collection("private").document("subscription").get()
    return snapshot.to_dict() if snapshot.exists else None


def set_subscription(user_id: int, plan: str, expires_at: str, updated_at: str) -> None:
    _user_document(user_id).collection("private").document("subscription").set({
        "plan": plan,
        "expires_at": expires_at,
        "updated_at": updated_at,
    })


def get_daily_usage(user_id: int, usage_date: str) -> int:
    snapshot = _user_document(user_id).collection("daily_usage").document(usage_date).get()
    return int((snapshot.to_dict() or {}).get("request_count", 0))


def reserve_daily_usage(user_id: int, usage_date: str, limit: int) -> int | None:
    reference = _user_document(user_id).collection("daily_usage").document(usage_date)
    transaction = get_firestore_client().transaction()

    @google_firestore.transactional
    def _reserve(transaction):
        snapshot = reference.get(transaction=transaction)
        used = int((snapshot.to_dict() or {}).get("request_count", 0))
        if used >= limit:
            return None
        used += 1
        transaction.set(reference, {
            "request_count": used,
            "updated_at": datetime.now(timezone.utc).isoformat(),
        }, merge=True)
        return used

    return _reserve(transaction)


def release_daily_usage(user_id: int, usage_date: str) -> None:
    reference = _user_document(user_id).collection("daily_usage").document(usage_date)
    transaction = get_firestore_client().transaction()

    @google_firestore.transactional
    def _release(transaction):
        snapshot = reference.get(transaction=transaction)
        if not snapshot.exists:
            return
        used = int((snapshot.to_dict() or {}).get("request_count", 0))
        if used <= 1:
            transaction.delete(reference)
        else:
            transaction.update(reference, {
                "request_count": used - 1,
                "updated_at": datetime.now(timezone.utc).isoformat(),
            })

    _release(transaction)


def find_user_profile_by_firebase_uid(uid: str) -> tuple[int, dict] | None:
    client = get_firestore_client()
    if client is None:
        raise RuntimeError("Firestore is not enabled.")
    matches = (
        client.collection("users")
        .where("firebase_uid", "==", uid)
        .limit(1)
        .stream()
    )
    for document in matches:
        return int(document.id), document.to_dict()
    return None


"""Account-scoped durable storage for autonomous agent task requests."""
from datetime import datetime, timezone
from uuid import uuid4


def _agent_tasks_collection(user_id: int):
    client = get_firestore_client()
    if client is None:
        raise RuntimeError("Firestore is not enabled.")
    return client.collection("users").document(str(user_id)).collection("agent_tasks")


def create_agent_task(user_id: int, goal: str) -> dict:
    collection = _agent_tasks_collection(user_id)
    now = datetime.now(timezone.utc).isoformat()
    task_id = uuid4().hex
    payload = {
        "id": task_id,
        "goal": goal,
        "status": "queued",
        "current_step": None,
        "steps_completed": 0,
        "steps_total": 0,
        "requires_approval": False,
        "result": None,
        "error": None,
        "created_at": now,
        "updated_at": now,
        "version": 0,
        "events": [],
        "workflow_run_id": None,
    }
    collection.document(task_id).create(payload)
    return payload


def get_agent_task(user_id: int, task_id: str) -> dict | None:
    snapshot = _agent_tasks_collection(user_id).document(task_id).get()
    return snapshot.to_dict() if snapshot.exists else None


def list_agent_tasks(user_id: int, limit: int = 20) -> list[dict]:
    snapshots = (
        _agent_tasks_collection(user_id)
        .order_by("created_at", direction=google_firestore.Query.DESCENDING)
        .limit(limit)
        .stream()
    )
    return [snapshot.to_dict() for snapshot in snapshots]



def set_agent_task_workflow_run(user_id: int, task_id: str, run_id: str) -> str | None:
    """Attach the durable workflow run without overwriting a competing owner."""
    reference = _agent_tasks_collection(user_id).document(task_id)
    transaction = get_firestore_client().transaction()

    @google_firestore.transactional
    def _attach(transaction):
        snapshot = reference.get(transaction=transaction)
        if not snapshot.exists:
            return None
        payload = snapshot.to_dict() or {}
        existing = payload.get("workflow_run_id")
        if existing:
            return existing
        if payload.get("status") not in {"queued", "planning", "running", "verifying"}:
            return None
        payload["workflow_run_id"] = run_id
        payload["updated_at"] = datetime.now(timezone.utc).isoformat()
        payload["version"] = int(payload.get("version", 0)) + 1
        events = list(payload.get("events") or [])
        events.append({
            "from": payload.get("status"),
            "to": payload.get("status"),
            "at": payload["updated_at"],
            "event": "workflow_started",
            "event_id": f"workflow-start:{run_id}",
        })
        payload["events"] = events[-50:]
        transaction.set(reference, payload, merge=False)
        return run_id

    return _attach(transaction)



def cancel_agent_task(user_id: int, task_id: str) -> dict | None:
    reference = _agent_tasks_collection(user_id).document(task_id)
    transaction = get_firestore_client().transaction()

    @google_firestore.transactional
    def _cancel(transaction):
        snapshot = reference.get(transaction=transaction)
        if not snapshot.exists:
            return None
        payload = snapshot.to_dict() or {}
        if payload.get("status") in {"completed", "failed", "cancelled"}:
            return payload
        updated = transition_task_record(
            payload,
            "cancelled",
            updated_at=datetime.now(timezone.utc).isoformat(),
        )
        transaction.set(reference, updated, merge=False)
        return updated

    return _cancel(transaction)




def claim_agent_task(
    user_id: int,
    task_id: str,
    worker_id: str,
    lease_seconds: int = 90,
    event_id: str | None = None,
) -> dict | None:
    """Atomically claim a queued task for one isolated worker."""
    if not worker_id or len(worker_id) > 128:
        raise ValueError("A valid worker identifier is required.")
    if lease_seconds < 15 or lease_seconds > 300:
        raise ValueError("Worker lease must be between 15 and 300 seconds.")
    reference = _agent_tasks_collection(user_id).document(task_id)
    transaction = get_firestore_client().transaction()

    @google_firestore.transactional
    def _claim(transaction):
        snapshot = reference.get(transaction=transaction)
        if not snapshot.exists:
            return None
        current = snapshot.to_dict() or {}
        now = datetime.now(timezone.utc)
        updated = claim_task_record(
            current, worker_id, now=now, lease_seconds=lease_seconds,
            event_id=event_id,
        )
        transaction.set(reference, updated, merge=False)
        return updated

    return _claim(transaction)



def transition_agent_task(
    user_id: int,
    task_id: str,
    new_status: str,
    *,
    worker_id: str | None = None,
    updates: dict | None = None,
    event_id: str | None = None,
) -> dict | None:
    """Atomically advance one task through the validated lifecycle.

    Worker ownership is checked when a task has a lease owner. Callers cannot
    rewrite identity, goal, timestamps, event history, or lifecycle metadata.
    """
    reference = _agent_tasks_collection(user_id).document(task_id)
    transaction = get_firestore_client().transaction()

    @google_firestore.transactional
    def _transition(transaction):
        snapshot = reference.get(transaction=transaction)
        if not snapshot.exists:
            return None
        current = snapshot.to_dict() or {}
        if event_id and any(event.get("event_id") == event_id for event in current.get("events", [])):
            return current
        if worker_id is not None:
            assert_task_lease(current, worker_id)
        updated = transition_task_record(
            current,
            new_status,
            updated_at=datetime.now(timezone.utc).isoformat(),
            updates=updates,
            event_id=event_id,
        )
        transaction.set(reference, updated, merge=False)
        return updated

    return _transition(transaction)



def renew_agent_task_lease(
    user_id: int,
    task_id: str,
    worker_id: str,
    lease_seconds: int = 90,
    event_id: str | None = None,
) -> dict | None:
    """Atomically renew a worker's lease before it expires."""
    if lease_seconds < 15 or lease_seconds > 300:
        raise ValueError("Worker lease must be between 15 and 300 seconds.")
    reference = _agent_tasks_collection(user_id).document(task_id)
    transaction = get_firestore_client().transaction()

    @google_firestore.transactional
    def _renew(transaction):
        snapshot = reference.get(transaction=transaction)
        if not snapshot.exists:
            return None
        current = snapshot.to_dict() or {}
        updated = renew_task_lease_record(
            current,
            worker_id,
            now=datetime.now(timezone.utc),
            lease_seconds=lease_seconds,
            event_id=event_id,
        )
        transaction.set(reference, updated, merge=False)
        return updated

    return _renew(transaction)




def update_agent_task_progress(
    user_id: int,
    task_id: str,
    worker_id: str,
    updates: dict,
    event_id: str,
) -> dict | None:
    """Persist idempotent step progress for the current worker."""
    reference = _agent_tasks_collection(user_id).document(task_id)
    transaction = get_firestore_client().transaction()

    @google_firestore.transactional
    def _update(transaction):
        snapshot = reference.get(transaction=transaction)
        if not snapshot.exists:
            return None
        current = snapshot.to_dict() or {}
        if any(event.get("event_id") == event_id for event in current.get("events", [])):
            return current
        assert_task_lease(current, worker_id)
        updated = update_task_record(
            current,
            updates,
            updated_at=datetime.now(timezone.utc).isoformat(),
            event_id=event_id,
        )
        transaction.set(reference, updated, merge=False)
        return updated

    return _update(transaction)



def reserve_agent_browser_session(
    user_id: int,
    usage_date: str,
    usage_month: str,
    daily_limit: int = 3,
    monthly_limit: int = 100,
    reservation_id: str | None = None,
    account_daily_limit: int = 8,
) -> bool:
    """Atomically reserve one conservative read-only browser session."""
    client = get_firestore_client()
    if client is None:
        raise RuntimeError("Firestore is not enabled.")
    global_ref = client.collection("agent_browser_quotas").document(usage_month)
    account_daily_ref = global_ref.collection("daily_usage").document(usage_date)
    reservation_ref = (
        client.collection("agent_browser_reservations").document(reservation_id)
        if reservation_id else None
    )
    daily_ref = (
        client.collection("users")
        .document(str(user_id))
        .collection("agent_browser_usage")
        .document(usage_date)
    )
    transaction = client.transaction()

    @google_firestore.transactional
    def _reserve(transaction):
        if reservation_ref is not None:
            reservation_snapshot = reservation_ref.get(transaction=transaction)
            if reservation_snapshot.exists:
                existing = reservation_snapshot.to_dict() or {}
                return existing.get("user_id") == user_id
        global_snapshot = global_ref.get(transaction=transaction)
        daily_snapshot = daily_ref.get(transaction=transaction)
        account_daily_snapshot = account_daily_ref.get(transaction=transaction)
        monthly_used = int((global_snapshot.to_dict() or {}).get("sessions", 0))
        daily_used = int((daily_snapshot.to_dict() or {}).get("sessions", 0))
        account_daily_used = int((account_daily_snapshot.to_dict() or {}).get("sessions", 0))
        if (
            monthly_used >= monthly_limit
            or daily_used >= daily_limit
            or account_daily_used >= account_daily_limit
        ):
            return False
        now = datetime.now(timezone.utc).isoformat()
        transaction.set(global_ref, {
            "sessions": monthly_used + 1,
            "updated_at": now,
        }, merge=True)
        transaction.set(account_daily_ref, {
            "sessions": account_daily_used + 1,
            "updated_at": now,
        }, merge=True)
        transaction.set(daily_ref, {
            "sessions": daily_used + 1,
            "updated_at": now,
        }, merge=True)
        if reservation_ref is not None:
            transaction.set(reservation_ref, {
                "user_id": user_id,
                "usage_date": usage_date,
                "usage_month": usage_month,
                "created_at": now,
            })
        return True

    return _reserve(transaction)
