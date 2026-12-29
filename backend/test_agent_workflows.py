from vercel import workflow

from agent_workflows import wf


def test_vercel_workflow_registry_is_configured():
    assert isinstance(wf, workflow.Workflows)



def test_read_only_plan_accepts_bounded_public_navigation():
    from agent_workflows import validate_read_only_plan

    actions = validate_read_only_plan({
        "actions": [
            {"kind": "navigate", "description": "Open source", "url": "https://example.com"},
            {"kind": "read_page", "description": "Read source", "url": "https://example.org"},
        ]
    })
    assert len(actions) == 2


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
