import asyncio\nfrom types import SimpleNamespace\n\nfrom vercel import workflow

from agent_workflows import wf


def test_vercel_workflow_registry_is_configured():
    assert isinstance(wf, workflow.Workflows)



def test_read_only_plan_accepts_bounded_public_navigation():
    from agent_workflows import validate_read_only_plan

    actions = validate_read_only_plan({
        "actions": [
            {"kind": "navigate", "description": "Open source", "url": "https://example.com"},
            {"kind": "read_page", "description": "Read source", "url": "https://example.org", "snippet": "Useful public evidence."},
        ]
    })
    assert len(actions) == 2\n    assert actions[1]["snippet"] == "Useful public evidence."


def test_read_only_plan_rejects_interactive_and_sensitive_actions():
    import pytest
    from agent_runtime import AgentPlanError
    from agent_workflows import validate_read_only_plan

    with pytest.raises(AgentPlanError):
        validate_read_only_plan({
            "actions": [{"kind": "click", "description": "Click submit", "url": "https://example.com"}]
        })


def test_read_only_plan_rejects_private_addresses_and_more_than_three_pages():
    import pytest
    from agent_runtime import AgentPlanError
    from agent_workflows import validate_read_only_plan

    with pytest.raises(AgentPlanError):
        validate_read_only_plan({
            "actions": [{"kind": "read_page", "description": "Private", "url": "http://127.0.0.1"}]
        })
    with pytest.raises(AgentPlanError):
        validate_read_only_plan({
            "actions": [
                {"kind": "read_page", "description": str(i), "url": f"https://example{i}.com"}
                for i in range(4)
            ]
        })



def test_read_public_page_uses_search_snippet_when_browser_not_configured(monkeypatch):
    import agent_workflows
    import firestore_store
    from agent_browser import BrowserWorkerUnavailable

    def unavailable():
        raise BrowserWorkerUnavailable("No remote browser configured.")

    monkeypatch.setattr(agent_workflows, "browser_worker_config", unavailable)
    monkeypatch.setattr(agent_workflows.workflow, "get_step_metadata", lambda: SimpleNamespace(step_id="test-step"))
    monkeypatch.setattr(
        firestore_store,
        "reserve_agent_browser_session",
        lambda *args, **kwargs: True,
    )
    result = asyncio.run(agent_workflows.read_public_page_step(
        1,
        "https://example.com/research",
        "Example research source",
        "This is a bounded public search-result snippet for the research task.",
    ))
    assert result["source"] == "public_search_snippet"
    assert result["title"] == "Example research source"
    assert "bounded public search-result snippet" in result["text"]


def test_read_public_page_search_snippet_still_obeys_quota(monkeypatch):
    import agent_workflows
    import firestore_store
    from agent_browser import BrowserWorkerUnavailable
    import pytest
    from vercel import workflow

    def unavailable():
        raise BrowserWorkerUnavailable("No remote browser configured.")

    monkeypatch.setattr(agent_workflows, "browser_worker_config", unavailable)
    monkeypatch.setattr(agent_workflows.workflow, "get_step_metadata", lambda: SimpleNamespace(step_id="test-step"))
    monkeypatch.setattr(
        firestore_store,
        "reserve_agent_browser_session",
        lambda *args, **kwargs: False,
    )
    with pytest.raises(workflow.FatalError):
        asyncio.run(agent_workflows.read_public_page_step(
            1,
            "https://example.com/research",
            "Example research source",
            "A safe public search snippet.",
        ))
