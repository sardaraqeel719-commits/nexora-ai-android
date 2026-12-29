from types import SimpleNamespace

from fastapi.testclient import TestClient

import main
import agent_tasks


def _auth_headers(monkeypatch, tmp_path):
    import auth
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "agent-users.db"))
    monkeypatch.setattr("auth._send_email", lambda *args: None)
    with TestClient(main.app) as client:
        client.post("/v1/auth/register", json={
            "email": "agent@example.com", "password": "long-secure-password"
        })
        token = auth._issue_action_token(1, "verify_email")
        response = client.post("/v1/auth/verify-email", json={"token": token})
        return {"Authorization": f"Bearer {response.json()['access_token']}"}


def test_agent_task_requires_authentication():
    with TestClient(main.app) as client:
        assert client.post("/v1/agent/tasks", json={"goal": "Research public websites"}).status_code == 401


def test_agent_chat_searches_public_sources_and_returns_cited_results(monkeypatch, tmp_path):
    headers = _auth_headers(monkeypatch, tmp_path)
    monkeypatch.setattr(agent_tasks, "search_web", lambda query, limit: [
        {"title": "Solar energy facts", "url": "https://example.com/solar", "snippet": "Solar energy converts sunlight into electricity through photovoltaic cells."},
        {"title": "Renewable energy report", "url": "https://example.org/report", "snippet": "Renewable energy sources include solar and wind power."},
    ])

    async def summarize(goal, pages):
        assert goal == "پاکستان میں سولر انرجی"
        assert len(pages) == 2
        assert pages[0]["source"] == "public_search_snippet"
        return "## Findings\nSolar energy converts sunlight into electricity. [S1]"

    monkeypatch.setattr(agent_tasks, "summarize_agent_research", summarize)
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/agent/chat",
            json={"message": "پاکستان میں سولر انرجی"},
            headers=headers,
        )
    assert response.status_code == 200
    payload = response.json()
    assert "Solar energy" in payload["reply"]
    assert len(payload["sources"]) == 2
    assert payload["sources"][0]["url"] == "https://example.com/solar"
    assert payload["research_mode"] == "public_search_snippets"
    assert "مکمل ویب صفحات نہیں پڑھے گئے" in payload["message"]


def test_agent_chat_requires_authentication():
    with TestClient(main.app) as client:
        response = client.post("/v1/agent/chat", json={"message": "Search public information"})
    assert response.status_code == 401


def test_agent_chat_returns_clear_error_when_search_has_no_safe_results(monkeypatch, tmp_path):
    headers = _auth_headers(monkeypatch, tmp_path)
    monkeypatch.setattr(agent_tasks, "search_web", lambda query, limit: [
        {"title": "Unsafe result", "url": "http://127.0.0.1/admin", "snippet": "unsafe"},
    ])
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/agent/chat",
            json={"message": "Find public information about this topic"},
            headers=headers,
        )
    assert response.status_code == 503
    assert "safe readable results" in response.json()["detail"]


def test_agent_plan_preview_endpoint_is_registered_and_returns_proposal(monkeypatch, tmp_path):
    from agent_runtime import ActionKind, AgentAction, AgentPlan

    async def fake_plan(goal):
        return AgentPlan(
            goal=goal,
            actions=(AgentAction(
                kind=ActionKind.READ_PAGE,
                description="Read a public source",
                url="https://example.com",
            ),),
            metadata={"planner_mode": "local_search"},
        )

    monkeypatch.setattr(agent_tasks, "create_agent_plan", fake_plan)
    monkeypatch.setattr(agent_tasks, "_agent_execution_available", lambda: False)
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/agent/plan",
            json={"goal": "Research public information and summarize it"},
            headers=headers,
        )
    assert response.status_code == 200
    payload = response.json()
    assert payload["goal"] == "Research public information and summarize it"
    assert payload["actions"][0]["kind"] == "read_page"
    assert payload["execution_available"] is False
    assert payload["planner_mode"] == "local_search"
    assert "free local public-search planner" in payload["message"]
    assert "No browser actions" in payload["message"]


def test_agent_plan_preview_requires_authentication():
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/agent/plan",
            json={"goal": "Research public information and summarize it"},
        )
    assert response.status_code == 401


def test_agent_execution_available_with_keyless_planner_and_firestore(monkeypatch):
    monkeypatch.delenv("AGENT_WORKFLOW_ENABLED", raising=False)
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: True)
    assert agent_tasks._agent_execution_available()


def test_agent_execution_can_be_disabled_explicitly(monkeypatch):
    monkeypatch.setenv("AGENT_WORKFLOW_ENABLED", "false")
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: True)
    assert agent_tasks._agent_execution_available() is False


def test_agent_task_storage_disabled_fails_closed(monkeypatch, tmp_path):
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: False)
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/agent/tasks",
            json={"goal": "Research public websites and summarize findings"},
            headers=headers,
        )
    assert response.status_code == 503
    assert response.json()["detail"]["code"] == "agent_storage_unavailable"


def test_agent_task_create_list_get_cancel(monkeypatch, tmp_path):
    store = {}
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: True)

    def create(user_id, goal):
        task = {
            "id": "task-123", "goal": goal, "status": "queued",
            "current_step": None, "steps_completed": 0, "steps_total": 0,
            "requires_approval": False, "result": None, "error": None,
            "created_at": "2026-12-29T00:00:00+00:00",
            "updated_at": "2026-12-29T00:00:00+00:00",
        }
        store[(user_id, "task-123")] = task
        return task

    monkeypatch.setattr(agent_tasks.firestore_store, "create_agent_task", create)
    monkeypatch.setattr(agent_tasks.firestore_store, "list_agent_tasks", lambda user_id: list(store.values()))
    monkeypatch.setattr(agent_tasks.firestore_store, "get_agent_task", lambda user_id, task_id: store.get((user_id, task_id)))

    def cancel(user_id, task_id):
        task = store.get((user_id, task_id))
        if task:
            task = {**task, "status": "cancelled"}
            store[(user_id, task_id)] = task
        return task

    monkeypatch.setattr(agent_tasks.firestore_store, "cancel_agent_task", cancel)
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        created = client.post(
            "/v1/agent/tasks",
            json={"goal": "Research public websites and summarize findings"},
            headers=headers,
        )
        assert created.status_code == 202
        task_id = created.json()["id"]
        assert client.get("/v1/agent/tasks", headers=headers).json()["tasks"][0]["id"] == task_id
        assert client.get(f"/v1/agent/tasks/{task_id}", headers=headers).status_code == 200
        cancelled = client.post(f"/v1/agent/tasks/{task_id}/cancel", headers=headers)
        assert cancelled.status_code == 200
        assert cancelled.json()["status"] == "cancelled"


def test_agent_task_is_private_to_user(monkeypatch, tmp_path):
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(agent_tasks.firestore_store, "get_agent_task", lambda user_id, task_id: None)
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        response = client.get("/v1/agent/tasks/another-users-task", headers=headers)
    assert response.status_code == 404


def test_browser_read_requires_authentication():
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/agent/browser/read",
            json={"url": "https://example.com"},
        )
    assert response.status_code == 401


def test_browser_read_disabled_by_default(monkeypatch, tmp_path):
    monkeypatch.delenv("AGENT_BROWSER_ENABLED", raising=False)
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/agent/browser/read",
            json={"url": "https://example.com"},
            headers=headers,
        )
    assert response.status_code == 503



def test_agent_task_pause_and_resume(monkeypatch, tmp_path):
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: True)
    state = {"status": "queued"}

    def transition(user_id, task_id, new_status):
        if task_id != "task-pause":
            return None
        from datetime import datetime, timezone
        from agent_task_state import transition_task_record
        current = {
            "id": task_id,
            "goal": "Research public websites and summarize findings",
            "status": state["status"],
            "current_step": None,
            "steps_completed": 0,
            "steps_total": 0,
            "requires_approval": False,
            "result": None,
            "error": None,
            "created_at": "2026-12-29T00:00:00+00:00",
            "updated_at": "2026-12-29T00:00:00+00:00",
            "version": 0,
            "events": [],
        }
        updated = transition_task_record(
            current, new_status, updated_at=datetime.now(timezone.utc).isoformat()
        )
        state["status"] = updated["status"]
        return updated

    monkeypatch.setattr(agent_tasks.firestore_store, "transition_agent_task", transition)
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        paused = client.post("/v1/agent/tasks/task-pause/pause", headers=headers)
        assert paused.status_code == 200
        assert paused.json()["status"] == "paused"
        resumed = client.post("/v1/agent/tasks/task-pause/resume", headers=headers)
        assert resumed.status_code == 200
        assert resumed.json()["status"] == "queued"


def test_agent_task_pause_rejects_missing_task(monkeypatch, tmp_path):
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(agent_tasks.firestore_store, "transition_agent_task", lambda *args: None)
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        response = client.post("/v1/agent/tasks/missing/pause", headers=headers)
    assert response.status_code == 404



def test_browser_read_uses_authenticated_user_for_quota(monkeypatch, tmp_path):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("BROWSERLESS_API_KEY", "test-token")
    headers = _auth_headers(monkeypatch, tmp_path)
    monkeypatch.setattr(agent_tasks, "browser_worker_config", lambda: ("wss://approved", "token"))
    async def safe_destination(url):
        return None
    monkeypatch.setattr(agent_tasks, "_assert_public_destination", safe_destination)
    observed = {}
    def reserve(user_id, *args, **kwargs):
        observed["user_id"] = user_id
        return False
    monkeypatch.setattr(agent_tasks.firestore_store, "reserve_agent_browser_session", reserve)
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/agent/browser/read",
            json={"url": "https://example.com"},
            headers=headers,
        )
    assert response.status_code == 429
    assert observed["user_id"] == 1


def test_browser_read_fails_closed_when_quota_storage_errors(monkeypatch, tmp_path):
    monkeypatch.setenv("AGENT_BROWSER_ENABLED", "true")
    monkeypatch.setenv("AGENT_BROWSER_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("BROWSERLESS_API_KEY", "test-token")
    headers = _auth_headers(monkeypatch, tmp_path)
    monkeypatch.setattr(agent_tasks, "browser_worker_config", lambda: ("wss://approved", "token"))
    async def safe_destination(url):
        return None
    monkeypatch.setattr(agent_tasks, "_assert_public_destination", safe_destination)
    def fail_storage(*args, **kwargs):
        raise RuntimeError("connection reset")
    monkeypatch.setattr(agent_tasks.firestore_store, "reserve_agent_browser_session", fail_storage)
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/agent/browser/read",
            json={"url": "https://example.com"},
            headers=headers,
        )
    assert response.status_code == 503



def test_start_agent_task_is_disabled_by_default(monkeypatch, tmp_path):
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(agent_tasks.firestore_store, "get_agent_task", lambda *args: {
        "id": "task-start", "goal": "Research public sources", "status": "queued",
        "created_at": "2026-12-29T00:00:00+00:00",
        "updated_at": "2026-12-29T00:00:00+00:00",
    })
    monkeypatch.setattr(agent_tasks, "_agent_execution_available", lambda: False)
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        response = client.post("/v1/agent/tasks/task-start/start", headers=headers)
    assert response.status_code == 503


def test_start_agent_task_queues_durable_workflow(monkeypatch, tmp_path):
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(agent_tasks, "_agent_execution_available", lambda: True)
    monkeypatch.setattr(agent_tasks.firestore_store, "get_agent_task", lambda *args: {
        "id": "task-start", "goal": "Research public sources", "status": "queued",
        "created_at": "2026-12-29T00:00:00+00:00",
        "updated_at": "2026-12-29T00:00:00+00:00",
    })
    class FakeRun:
        run_id = "wrun_test123"
    async def fake_start(function, **kwargs):
        assert function is agent_tasks.execute_agent_task
        assert kwargs == {"user_id": 1, "task_id": "task-start"}
        return FakeRun()
    monkeypatch.setattr(agent_tasks.workflow, "start", fake_start)
    monkeypatch.setattr(
        agent_tasks.firestore_store,
        "set_agent_task_workflow_run",
        lambda user_id, task_id, run_id: run_id,
    )
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        response = client.post("/v1/agent/tasks/task-start/start", headers=headers)
    assert response.status_code == 202
    assert response.json()["workflow_run_id"] == "wrun_test123"


def test_start_agent_task_reuses_existing_workflow_run(monkeypatch, tmp_path):
    monkeypatch.setattr(agent_tasks.firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(agent_tasks.firestore_store, "get_agent_task", lambda *args: {
        "id": "task-start", "goal": "Research public sources", "status": "running",
        "workflow_run_id": "wrun_existing",
        "created_at": "2026-12-29T00:00:00+00:00",
        "updated_at": "2026-12-29T00:00:00+00:00",
    })
    async def unexpected_start(*args, **kwargs):
        raise AssertionError("Existing workflow must not be started again.")
    monkeypatch.setattr(agent_tasks.workflow, "start", unexpected_start)
    headers = _auth_headers(monkeypatch, tmp_path)
    with TestClient(main.app) as client:
        response = client.post("/v1/agent/tasks/task-start/start", headers=headers)
    assert response.status_code == 202
    assert response.json()["workflow_run_id"] == "wrun_existing"



def test_roman_urdu_economy_request_expands_to_focused_search():
    query = agent_tasks._agent_search_query("PAKISTAN ki economy per Urdu Mai smjhao")
    assert "Pakistan economy" in query
    assert "GDP" in query
    assert "voice changer" not in query


def test_pakistan_economy_search_filters_unrelated_results():
    query = agent_tasks._agent_search_query("PAKISTAN ki economy per Urdu Mai smjhao")
    assert agent_tasks._agent_result_relevant(query, {
        "title": "Pakistan Economic Survey",
        "snippet": "GDP growth, inflation, exports and fiscal deficit.",
    })
    assert not agent_tasks._agent_result_relevant(query, {
        "title": "6 Voice Changers for Free Fire",
        "snippet": "Change your voice while playing games.",
    })
