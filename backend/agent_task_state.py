"""Pure, testable state-transition rules for durable Agent tasks."""
from __future__ import annotations

from copy import deepcopy
from datetime import datetime, timedelta, timezone

TERMINAL_STATUSES = {"completed", "failed", "cancelled"}
ALLOWED_TRANSITIONS = {
    "queued": {"planning", "paused", "cancelled", "failed"},
    "planning": {"awaiting_approval", "running", "paused", "failed", "cancelled"},
    "awaiting_approval": {"running", "paused", "cancelled"},
    "running": {"awaiting_approval", "verifying", "paused", "failed", "cancelled"},
    "verifying": {"running", "completed", "paused", "failed", "cancelled"},
    "paused": {"queued", "planning", "running", "cancelled"},
    "completed": set(),
    "failed": set(),
    "cancelled": set(),
}
ALLOWED_UPDATES = {
    "current_step", "steps_completed", "steps_total", "requires_approval",
    "result", "error",
}


class InvalidAgentTaskTransition(ValueError):
    """Raised when a task attempts an illegal lifecycle transition."""


def transition_task_record(
    current: dict,
    new_status: str,
    *,
    updated_at: str,
    updates: dict | None = None,
    event_id: str | None = None,
) -> dict:
    """Return a new task record after validating status and mutable fields."""
    if event_id and any(event.get("event_id") == event_id for event in current.get("events", [])):
        return deepcopy(current)
    old_status = current.get("status")
    if old_status not in ALLOWED_TRANSITIONS:
        raise InvalidAgentTaskTransition("Current task status is invalid.")
    if new_status not in ALLOWED_TRANSITIONS[old_status]:
        raise InvalidAgentTaskTransition(
            f"Transition from {old_status} to {new_status} is not allowed."
        )

    changes = updates or {}
    unknown = set(changes) - ALLOWED_UPDATES
    if unknown:
        raise InvalidAgentTaskTransition(
            "Attempted to modify protected task fields: " + ", ".join(sorted(unknown))
        )
    if "steps_completed" in changes and int(changes["steps_completed"]) < 0:
        raise InvalidAgentTaskTransition("steps_completed cannot be negative.")
    if "steps_total" in changes and int(changes["steps_total"]) < 0:
        raise InvalidAgentTaskTransition("steps_total cannot be negative.")
    if (
        "steps_completed" in changes and "steps_total" in changes
        and int(changes["steps_completed"]) > int(changes["steps_total"])
    ):
        raise InvalidAgentTaskTransition("Completed steps cannot exceed total steps.")

    updated = deepcopy(current)
    updated.update(changes)
    updated["status"] = new_status
    if new_status in {"awaiting_approval", "paused", "completed", "failed", "cancelled"}:
        updated.pop("lease_owner", None)
        updated.pop("lease_expires_at", None)
    updated["updated_at"] = updated_at
    updated["version"] = int(current.get("version", 0)) + 1

    events = list(current.get("events") or [])
    event = {"from": old_status, "to": new_status, "at": updated_at}
    if event_id:
        event["event_id"] = event_id
    events.append(event)
    updated["events"] = events[-50:]
    return updated



def assert_task_lease(current: dict, worker_id: str, *, now: datetime | None = None) -> None:
    """Reject missing, foreign, malformed, or expired worker leases."""
    if not worker_id or current.get("lease_owner") != worker_id:
        raise InvalidAgentTaskTransition("Agent task lease is not owned by this worker.")
    raw_expiry = current.get("lease_expires_at")
    if not isinstance(raw_expiry, str) or not raw_expiry:
        raise InvalidAgentTaskTransition("Agent task lease expiry is missing.")
    try:
        expiry = datetime.fromisoformat(raw_expiry.replace("Z", "+00:00"))
    except ValueError as exc:
        raise InvalidAgentTaskTransition("Agent task lease expiry is invalid.") from exc
    if expiry.tzinfo is None:
        raise InvalidAgentTaskTransition("Agent task lease expiry must include a timezone.")
    current_time = now or datetime.now(timezone.utc)
    if expiry <= current_time:
        raise InvalidAgentTaskTransition("Agent task lease has expired.")



def claim_task_record(
    current: dict,
    worker_id: str,
    *,
    now: datetime,
    lease_seconds: int = 90,
    event_id: str | None = None,
) -> dict:
    """Claim a queued task or safely recover an expired worker lease."""
    if event_id and any(event.get("event_id") == event_id for event in current.get("events", [])):
        return deepcopy(current)
    if not worker_id or len(worker_id) > 128:
        raise InvalidAgentTaskTransition("A valid worker identifier is required.")
    if lease_seconds < 15 or lease_seconds > 300:
        raise InvalidAgentTaskTransition("Worker lease must be between 15 and 300 seconds.")
    expiry = (now + timedelta(seconds=lease_seconds)).isoformat()
    status = current.get("status")
    if status in {"queued", "paused"}:
        updated = transition_task_record(
            current,
            "planning",
            updated_at=now.isoformat(),
            event_id=event_id,
        )
        updated["lease_owner"] = worker_id
        updated["lease_expires_at"] = expiry
        updated["workflow_run_id"] = worker_id
        return updated
    if status not in {"planning", "running", "verifying"}:
        raise InvalidAgentTaskTransition("Task is not available for worker claiming.")
    raw_expiry = current.get("lease_expires_at")
    if not isinstance(raw_expiry, str) or not raw_expiry:
        raise InvalidAgentTaskTransition("An active task without a lease cannot be reclaimed.")
    try:
        old_expiry = datetime.fromisoformat(raw_expiry.replace("Z", "+00:00"))
    except ValueError as exc:
        raise InvalidAgentTaskTransition("Existing worker lease expiry is invalid.") from exc
    if old_expiry.tzinfo is None or old_expiry > now:
        raise InvalidAgentTaskTransition("Task is already leased to an active worker.")
    updated = deepcopy(current)
    updated.update({
        "lease_owner": worker_id,
        "lease_expires_at": expiry,
        "updated_at": now.isoformat(),
        "version": int(current.get("version", 0)) + 1,
        "workflow_run_id": worker_id,
    })
    events = list(current.get("events") or [])
    event = {
        "from": status,
        "to": status,
        "at": now.isoformat(),
        "event": "expired_lease_reclaimed",
    }
    if event_id:
        event["event_id"] = event_id
    events.append(event)
    updated["events"] = events[-50:]
    return updated


def renew_task_lease_record(
    current: dict,
    worker_id: str,
    *,
    now: datetime,
    lease_seconds: int = 90,
    event_id: str | None = None,
) -> dict:
    """Extend a worker's still-valid lease without changing task status."""
    if event_id and any(event.get("event_id") == event_id for event in current.get("events", [])):
        return deepcopy(current)
    if lease_seconds < 15 or lease_seconds > 300:
        raise InvalidAgentTaskTransition("Worker lease must be between 15 and 300 seconds.")
    assert_task_lease(current, worker_id, now=now)
    old_expiry = datetime.fromisoformat(
        current["lease_expires_at"].replace("Z", "+00:00")
    )
    updated = deepcopy(current)
    updated["lease_expires_at"] = (
        max(old_expiry, now) + timedelta(seconds=lease_seconds)
    ).isoformat()
    updated["updated_at"] = now.isoformat()
    updated["version"] = int(current.get("version", 0)) + 1
    events = list(current.get("events") or [])
    event = {
        "from": current.get("status"),
        "to": current.get("status"),
        "at": now.isoformat(),
        "event": "lease_renewed",
    }
    if event_id:
        event["event_id"] = event_id
    events.append(event)
    updated["events"] = events[-50:]
    return updated



def update_task_record(
    current: dict,
    updates: dict,
    *,
    updated_at: str,
    event_id: str | None = None,
) -> dict:
    """Idempotently update progress/result fields without changing task status."""
    if event_id and any(event.get("event_id") == event_id for event in current.get("events", [])):
        return deepcopy(current)
    unknown = set(updates) - ALLOWED_UPDATES
    if unknown:
        raise InvalidAgentTaskTransition(
            "Attempted to modify protected task fields: " + ", ".join(sorted(unknown))
        )
    if "steps_completed" in updates and int(updates["steps_completed"]) < 0:
        raise InvalidAgentTaskTransition("steps_completed cannot be negative.")
    if "steps_total" in updates and int(updates["steps_total"]) < 0:
        raise InvalidAgentTaskTransition("steps_total cannot be negative.")
    total = int(updates.get("steps_total", current.get("steps_total", 0)))
    completed = int(updates.get("steps_completed", current.get("steps_completed", 0)))
    if completed > total:
        raise InvalidAgentTaskTransition("Completed steps cannot exceed total steps.")
    updated = deepcopy(current)
    updated.update(updates)
    updated["updated_at"] = updated_at
    updated["version"] = int(current.get("version", 0)) + 1
    events = list(current.get("events") or [])
    event = {
        "from": current.get("status"),
        "to": current.get("status"),
        "at": updated_at,
        "event": "progress_updated",
    }
    if event_id:
        event["event_id"] = event_id
    events.append(event)
    updated["events"] = events[-50:]
    return updated
