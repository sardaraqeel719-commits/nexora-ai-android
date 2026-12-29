import asyncio
import json
from types import SimpleNamespace

import pytest

import agent_planner
from agent_runtime import ActionKind, AgentPlanError


def test_planner_disabled_without_explicit_free_confirmation(monkeypatch):
    monkeypatch.delenv("AGENT_GROQ_FREE_TIER_CONFIRMED", raising=False)
    with pytest.raises(agent_planner.PlannerUnavailable):
        agent_planner._planner_client()


def test_planner_requires_separate_agent_key_and_model(monkeypatch):
    monkeypatch.setenv("AGENT_GROQ_FREE_TIER_CONFIRMED", "true")
    monkeypatch.delenv("AGENT_GROQ_API_KEY", raising=False)
    monkeypatch.delenv("AGENT_GROQ_MODEL", raising=False)
    with pytest.raises(agent_planner.PlannerUnavailable):
        agent_planner._planner_client()


def test_planner_validates_output_and_forces_sensitive_approval(monkeypatch):
    monkeypatch.setenv("AGENT_GROQ_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("AGENT_GROQ_API_KEY", "test-key")
    monkeypatch.setenv("AGENT_GROQ_MODEL", "test-model")

    class FakeClient:
        async def create(self, **kwargs):
            return SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=json.dumps({
                "goal": "Send an email",
                "actions": [{
                    "kind": "send_message",
                    "description": "Send the approved email",
                    "url": "https://mail.example/send",
                    "selector": "button.send"
                }]
            })))])

    class FakeCompletions:
        chat = SimpleNamespace(completions=FakeClient())

    class FakeAsyncClient:
        def __init__(self, **kwargs):
            self.chat = FakeCompletions.chat
        async def close(self):
            pass

    monkeypatch.setattr(agent_planner, "AsyncOpenAI", FakeAsyncClient)
    plan = asyncio.run(agent_planner.create_agent_plan("Send an email"))
    assert plan.actions[0].kind == ActionKind.SEND_MESSAGE
    assert plan.goal == "Send an email"
    assert plan.actions[0].requires_approval is True


def test_planner_rejects_private_network_url(monkeypatch):
    monkeypatch.setenv("AGENT_GROQ_FREE_TIER_CONFIRMED", "true")
    monkeypatch.setenv("AGENT_GROQ_API_KEY", "test-key")
    monkeypatch.setenv("AGENT_GROQ_MODEL", "test-model")

    class FakeClient:
        async def create(self, **kwargs):
            return SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=json.dumps({
                "goal": "Visit local admin",
                "actions": [{
                    "kind": "navigate", "description": "Open local admin",
                    "url": "http://127.0.0.1/"
                }]
            })))])

    class FakeAsyncClient:
        def __init__(self, **kwargs):
            self.chat = SimpleNamespace(completions=FakeClient())
        async def close(self):
            pass

    monkeypatch.setattr(agent_planner, "AsyncOpenAI", FakeAsyncClient)
    with pytest.raises(agent_planner.PlannerUnavailable):
        asyncio.run(agent_planner.create_agent_plan("Visit local admin"))

def test_local_search_planner_works_without_model_credentials(monkeypatch):
    monkeypatch.delenv("AGENT_GROQ_FREE_TIER_CONFIRMED", raising=False)
    monkeypatch.delenv("AGENT_GROQ_API_KEY", raising=False)
    monkeypatch.delenv("AGENT_GROQ_MODEL", raising=False)
    monkeypatch.setattr(agent_planner, "search_web", lambda query, max_results: [
        {"title": "Solar overview", "url": "https://example.com/solar", "snippet": "Public source"},
        {"title": "Energy report", "url": "https://example.org/energy", "snippet": "Public source"},
    ])
    plan = asyncio.run(agent_planner.create_agent_plan(
        "Research solar energy and summarize the key findings"
    ))
    assert plan.metadata["planner_mode"] == "local_search"
    assert len(plan.actions) == 2
    assert all(action.kind == ActionKind.READ_PAGE for action in plan.actions)
    assert plan.actions[0].value == "Public source"


def test_local_search_planner_discards_private_destinations(monkeypatch):
    monkeypatch.delenv("AGENT_GROQ_FREE_TIER_CONFIRMED", raising=False)
    monkeypatch.delenv("AGENT_GROQ_API_KEY", raising=False)
    monkeypatch.delenv("AGENT_GROQ_MODEL", raising=False)
    monkeypatch.setattr(agent_planner, "search_web", lambda query, max_results: [
        {"title": "Unsafe", "url": "http://127.0.0.1/admin", "snippet": "unsafe"},
    ])
    with pytest.raises(agent_planner.PlannerUnavailable):
        asyncio.run(agent_planner.create_agent_plan("Research a private local admin page"))


def test_local_extractive_summary_does_not_require_model_api(monkeypatch):
    def unavailable():
        raise agent_planner.PlannerUnavailable("No model configured")
    monkeypatch.setattr(agent_planner, "_planner_client", unavailable)
    result = asyncio.run(agent_planner.summarize_agent_research(
        "solar energy",
        [{
            "title": "Solar report",
            "url": "https://example.com/solar",
            "text": "Solar energy converts sunlight into electricity. "
                    "Photovoltaic panels generate power from sunlight. "
                    "This is a sufficiently long third sentence for extraction.",
        }],
    ))
    assert "local extractive summary" in result.lower()
    assert "Solar energy converts sunlight into electricity." in result
    assert "Limitations" in result



def test_local_summary_uses_urdu_headings_and_translates_evidence(monkeypatch):
    monkeypatch.setattr(agent_planner, "_translate_to_urdu", lambda text: "اردو ترجمہ")
    result = agent_planner._local_extractive_summary(
        "PAKISTAN ki economy Urdu mai samjhao",
        [{
            "title": "Pakistan Economic Survey",
            "url": "https://example.com/economy",
            "text": "Pakistan economy grew during the year with higher exports and improved revenue collection.",
            "source": "public_search_snippet",
        }],
    )
    assert "## نتائج اور اہم نکات" in result
    assert "اردو ترجمہ" in result
    assert "## حدود اور تصدیق" in result
