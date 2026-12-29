import pytest

from agent_task_state import (
    InvalidAgentTaskTransition,
    transition_task_record,
)


def task(status="queued"):
    return {
        "id": "task-1",
        "goal": "Research public information",
        "status": status,
        "created_at": "2026-12-29T00:00:00+00:00",
        "updated_at": "2026-12-29T00:00:00+00:00",
        "version": 0,
        "events": [],
    }


def test_valid_task_progression_records_version_and_event():
    updated = transition_task_record(
        task(), "planning", updated_at="2026-12-29T01:00:00+00:00"
    )
    assert updated["status"] == "planning"
    assert updated["version"] == 1
    assert updated["events"] == [{
        "from": "queued", "to": "planning",
        "at": "2026-12-29T01:00:00+00:00",
    }]


@pytest.mark.parametrize("status", ["completed", "failed", "cancelled"])
def test_terminal_tasks_cannot_be_restarted(status):
    with pytest.raises(InvalidAgentTaskTransition):
        transition_task_record(
            task(status), "running", updated_at="2026-12-29T01:00:00+00:00"
        )


def test_invalid_transition_is_rejected():
    with pytest.raises(InvalidAgentTaskTransition):
        transition_task_record(
            task(), "completed", updated_at="2026-12-29T01:00:00+00:00"
        )


def test_protected_fields_cannot_be_overwritten():
    with pytest.raises(InvalidAgentTaskTransition):
        transition_task_record(
            task(), "planning", updated_at="now",
            updates={"goal": "replace user goal"},
        )


def test_step_progress_is_bounded_and_lease_fields_are_allowed():
    updated = transition_task_record(
        task("running"), "verifying", updated_at="now",
        updates={
            "steps_completed": 2,
            "steps_total": 3,
            "lease_owner": "worker-a",
            "lease_expires_at": "later",
        },
    )
    assert updated["steps_completed"] == 2
    assert updated["lease_owner"] == "worker-a"


def test_step_progress_cannot_exceed_total():
    with pytest.raises(InvalidAgentTaskTransition):
        transition_task_record(
            task("running"), "verifying", updated_at="now",
            updates={"steps_completed": 4, "steps_total": 3},
        )


def test_event_history_is_bounded_to_last_50():
    current = task("running")
    current["events"] = [{"index": i} for i in range(50)]
    updated = transition_task_record(
        current, "verifying", updated_at="now"
    )
    assert len(updated["events"]) == 50
    assert updated["events"][-1]["to"] == "verifying"



def test_worker_lease_must_be_owned_and_unexpired():
    from datetime import datetime, timezone
    from agent_task_state import assert_task_lease

    current = {
        "lease_owner": "worker-a",
        "lease_expires_at": "2026-12-29T02:00:00+00:00",
    }
    assert_task_lease(
        current, "worker-a",
        now=datetime(2026, 12, 29, 1, 0, tzinfo=timezone.utc),
    )
    with pytest.raises(InvalidAgentTaskTransition):
        assert_task_lease(
            current, "worker-b",
            now=datetime(2026, 12, 29, 1, 0, tzinfo=timezone.utc),
        )
    with pytest.raises(InvalidAgentTaskTransition):
        assert_task_lease(
            current, "worker-a",
            now=datetime(2026, 12, 29, 3, 0, tzinfo=timezone.utc),
        )
