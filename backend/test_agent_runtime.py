import pytest
from agent_runtime import ActionKind, AgentAction, AgentPlan, AgentPlanError, needs_user_approval, validate_public_http_url

def test_valid_research_plan():
    plan = AgentPlan("Research public information", (
        AgentAction(ActionKind.NAVIGATE, "Open search page", "https://example.com"),
        AgentAction(ActionKind.READ_PAGE, "Read public results"),
    ))
    plan.validate()

@pytest.mark.parametrize("url", [
    "file:///etc/passwd", "javascript:alert(1)", "http://127.0.0.1/admin",
    "http://192.168.1.1/", "http://localhost/", "http://service.local/",
    "https://user:password@example.com/",
])
def test_rejects_unsafe_urls(url):
    with pytest.raises(AgentPlanError):
        validate_public_http_url(url)

def test_rejects_sensitive_action_without_approval():
    action = AgentAction(ActionKind.PURCHASE, "Buy selected item", "https://shop.example/checkout")
    with pytest.raises(AgentPlanError):
        action.validate()

def test_sensitive_action_requires_approval():
    action = AgentAction(ActionKind.SEND_MESSAGE, "Send message", "https://example.com/messages", requires_approval=True)
    action.validate()
    assert needs_user_approval(action)

def test_click_requires_selector():
    with pytest.raises(AgentPlanError):
        AgentAction(ActionKind.CLICK, "Click continue").validate()

def test_plan_step_limit():
    actions = tuple(AgentAction(ActionKind.READ_PAGE, f"Read page {i}") for i in range(2))
    with pytest.raises(AgentPlanError):
        AgentPlan("Read pages", actions, max_steps=1).validate()
