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


def test_step_progress_is_bounded():
    updated = transition_task_record(
        task("running"), "verifying", updated_at="now",
        updates={"steps_completed": 2, "steps_total": 3},
    )
    assert updated["steps_completed"] == 2


def test_worker_lease_fields_cannot_be_changed_by_generic_transition():
    with pytest.raises(InvalidAgentTaskTransition):
        transition_task_record(
            task("running"), "verifying", updated_at="now",
            updates={"lease_owner": "attacker"},
        )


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



def test_expired_worker_lease_can_be_reclaimed_but_active_lease_cannot():
    from datetime import datetime, timezone
    from agent_task_state import claim_task_record

    current = task("running")
    current.update({
        "lease_owner": "worker-old",
        "lease_expires_at": "2026-12-29T01:00:00+00:00",
    })
    now = datetime(2026, 12, 29, 2, 0, tzinfo=timezone.utc)
    recovered = claim_task_record(current, "worker-new", now=now)
    assert recovered["lease_owner"] == "worker-new"
    assert recovered["status"] == "running"
    assert recovered["events"][-1]["event"] == "expired_lease_reclaimed"

    current["lease_expires_at"] = "2026-12-29T03:00:00+00:00"
    with pytest.raises(InvalidAgentTaskTransition):
        claim_task_record(current, "worker-new", now=now)


def test_worker_can_renew_lease_only_while_it_owns_it():
    from datetime import datetime, timezone
    from agent_task_state import renew_task_lease_record

    current = task("running")
    current.update({
        "lease_owner": "worker-a",
        "lease_expires_at": "2026-12-29T02:00:00+00:00",
    })
    now = datetime(2026, 12, 29, 1, 0, tzinfo=timezone.utc)
    renewed = renew_task_lease_record(current, "worker-a", now=now)
    assert renewed["lease_expires_at"] > current["lease_expires_at"]
    with pytest.raises(InvalidAgentTaskTransition):
        renew_task_lease_record(current, "worker-b", now=now)


def test_terminal_transition_releases_worker_lease():
    current = task("running")
    current.update({
        "lease_owner": "worker-a",
        "lease_expires_at": "2026-12-29T02:00:00+00:00",
    })
    completed = transition_task_record(
        current, "verifying", updated_at="now"
    )
    # Verification may continue under the same lease.
    assert completed["lease_owner"] == "worker-a"
    completed = transition_task_record(
        completed, "completed", updated_at="later"
    )
    assert "lease_owner" not in completed
    assert "lease_expires_at" not in completed



def test_transition_event_id_makes_firestore_step_retry_idempotent():
    current = task()
    first = transition_task_record(
        current, "planning", updated_at="now", event_id="step-claim"
    )
    retried = transition_task_record(
        first, "planning", updated_at="later", event_id="step-claim"
    )
    assert retried == first
    assert retried["version"] == 1
    assert len(retried["events"]) == 1


def test_progress_update_is_idempotent_and_protects_identity():
    from agent_task_state import update_task_record

    current = task("running")
    first = update_task_record(
        current, {"steps_completed": 1, "steps_total": 2, "current_step": "Reading"},
        updated_at="now", event_id="progress-1",
    )
    retried = update_task_record(
        first, {"steps_completed": 2, "steps_total": 2},
        updated_at="later", event_id="progress-1",
    )
    assert retried == first
    with pytest.raises(InvalidAgentTaskTransition):
        update_task_record(
            current, {"goal": "replace goal"}, updated_at="now"
        )
