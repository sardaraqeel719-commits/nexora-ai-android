from types import SimpleNamespace

from fastapi.testclient import TestClient

import main


def test_health_endpoint():
    with TestClient(main.app) as client:
        response = client.get("/health")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_chat_requires_server_api_key(monkeypatch):
    monkeypatch.setattr(main, "client", None)
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/chat",
            json={"messages": [{"role": "user", "content": "Hello"}]},
        )
    assert response.status_code == 503


def test_chat_rejects_invalid_role():
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/chat",
            json={"messages": [{"role": "system", "content": "Not allowed"}]},
        )
    assert response.status_code == 422


def test_chat_rejects_more_than_24_turns():
    messages = [{"role": "user", "content": "Hello"}] * 25
    with TestClient(main.app) as client:
        response = client.post("/v1/chat", json={"messages": messages})
    assert response.status_code == 422


def test_chat_passes_context_and_disables_provider_storage(monkeypatch):
    captured = {}

    class FakeResponses:
        async def create(self, **kwargs):
            captured.update(kwargs)
            return SimpleNamespace(output_text="A blue car.")

    class FakeClient:
        responses = FakeResponses()

    monkeypatch.setattr(main, "client", FakeClient())
    payload = {
        "messages": [
            {"role": "user", "content": "What color is the car?"},
            {"role": "assistant", "content": "You have not told me yet."},
            {"role": "user", "content": "It is blue. What color is it?"},
        ]
    }
    with TestClient(main.app) as client:
        response = client.post("/v1/chat", json=payload)

    assert response.status_code == 200
    assert response.json() == {"reply": "A blue car."}
    assert captured["input"] == payload["messages"]
    assert captured["store"] is False
