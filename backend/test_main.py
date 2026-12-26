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
        response = client.post("/v1/chat", json={"message": "Hello"})
    assert response.status_code == 503
