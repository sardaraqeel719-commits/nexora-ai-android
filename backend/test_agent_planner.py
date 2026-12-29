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
