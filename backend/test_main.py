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


def test_register_login_and_current_user(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    with TestClient(main.app) as client:
        registered = client.post(
            "/v1/auth/register",
            json={"email": "person@example.com", "password": "long-secure-password"},
        )
        assert registered.status_code == 201
        token = registered.json()["access_token"]
        profile = client.get(
            "/v1/auth/me",
            headers={"Authorization": f"Bearer {token}"},
        )
        assert profile.status_code == 200
        assert profile.json()["email"] == "person@example.com"
        logged_in = client.post(
            "/v1/auth/login",
            json={"email": "PERSON@example.com", "password": "long-secure-password"},
        )
        assert logged_in.status_code == 200


def test_register_rejects_duplicate_email(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    with TestClient(main.app) as client:
        payload = {"email": "person@example.com", "password": "long-secure-password"}
        assert client.post("/v1/auth/register", json=payload).status_code == 201
        assert client.post("/v1/auth/register", json=payload).status_code == 409


def test_profile_requires_token(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    with TestClient(main.app) as client:
        assert client.get("/v1/auth/me").status_code == 401


def test_conversation_sync_is_private_to_account(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    with TestClient(main.app) as client:
        first = client.post(
            "/v1/auth/register",
            json={"email": "first@example.com", "password": "long-secure-password"},
        ).json()["access_token"]
        second = client.post(
            "/v1/auth/register",
            json={"email": "second@example.com", "password": "long-secure-password"},
        ).json()["access_token"]
        first_headers = {"Authorization": f"Bearer {first}"}
        second_headers = {"Authorization": f"Bearer {second}"}
        payload = {
            "title": "My first chat",
            "updated_at": 1735000000000,
            "messages": [{"role": "user", "content": "Hello from my account"}],
        }
        saved = client.put(
            "/v1/conversations/chat-123",
            json=payload,
            headers=first_headers,
        )
        assert saved.status_code == 200
        listed = client.get("/v1/conversations", headers=first_headers)
        assert listed.json()["conversations"][0]["id"] == "chat-123"
        hidden = client.get(
            "/v1/conversations/chat-123",
            headers=second_headers,
        )
        assert hidden.status_code == 404
        forbidden_update = client.put(
            "/v1/conversations/chat-123",
            json=payload,
            headers=second_headers,
        )
        assert forbidden_update.status_code == 404
        assert client.delete(
            "/v1/conversations/chat-123",
            headers=first_headers,
        ).status_code == 200


def test_conversation_sync_requires_authentication(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    with TestClient(main.app) as client:
        assert client.get("/v1/conversations").status_code == 401
