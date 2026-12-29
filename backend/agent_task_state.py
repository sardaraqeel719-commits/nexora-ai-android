"""Pure, testable state-transition rules for durable Agent tasks."""
from __future__ import annotations

from copy import deepcopy

TERMINAL_STATUSES = {"completed", "failed", "cancelled"}
ALLOWED_TRANSITIONS = {
    "queued": {"planning", "cancelled", "failed"},
    "planning": {"awaiting_approval", "running", "paused", "failed", "cancelled"},
    "awaiting_approval": {"running", "paused", "cancelled"},
    "running": {"awaiting_approval", "verifying", "paused", "failed", "cancelled"},
    "verifying": {"running", "completed", "paused", "failed", "cancelled"},
    "paused": {"planning", "running", "cancelled"},
    "completed": set(),
    "failed": set(),
    "cancelled": set(),
}
ALLOWED_UPDATES = {
    "current_step", "steps_completed", "steps_total", "requires_approval",
    "result", "error", "lease_owner", "lease_expires_at",
}


class InvalidAgentTaskTransition(ValueError):
    """Raised when a task attempts an illegal lifecycle transition."""


def transition_task_record(
    current: dict,
    new_status: str,
    *,
    updated_at: str,
    updates: dict | None = None,
) -> dict:
    """Return a new task record after validating status and mutable fields."""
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
    updated["updated_at"] = updated_at
    updated["version"] = int(current.get("version", 0)) + 1

    events = list(current.get("events") or [])
    events.append({
        "from": old_status,
        "to": new_status,
        "at": updated_at,
    })
    updated["events"] = events[-50:]
    return updated
