from types import SimpleNamespace

from fastapi import HTTPException
from fastapi.testclient import TestClient

import main



def test_invalid_smtp_port_returns_service_unavailable(monkeypatch):
    import auth

    monkeypatch.setenv("SMTP_HOST", "smtp.example.com")
    monkeypatch.setenv("SMTP_USERNAME", "user")
    monkeypatch.setenv("SMTP_PASSWORD", "password")
    monkeypatch.setenv("EMAIL_FROM", "noreply@example.com")
    monkeypatch.setenv("SMTP_PORT", "not-a-port")

    try:
        auth._send_email("person@example.com", "Subject", "Body")
    except HTTPException as exc:
        assert exc.status_code == 503
        assert exc.detail == "Email could not be delivered. Please try again later."
    else:
        raise AssertionError("Invalid SMTP port must return HTTP 503")


def test_health_endpoint():
    with TestClient(main.app) as client:
        response = client.get("/health")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_deep_research_synthesis_prompt_does_not_trigger_duplicate_auto_search():
    prompt = (
        "Prepare a clear, structured research report about climate adaptation. "
        "Use only supplied public sources and do not claim full-page verification."
    )
    assert main._should_auto_search(prompt, enabled=True) is False


def test_web_search_requires_authentication():
    with TestClient(main.app) as client:
        response = client.post("/v1/search", json={"query": "latest science news"})
    assert response.status_code == 401


def test_web_search_returns_sources(monkeypatch, tmp_path):
    expected = [{
        "title": "Example science source",
        "url": "https://example.com/science",
        "snippet": "A short source excerpt.",
    }]
    monkeypatch.setattr(main, "search_web", lambda query, max_results: expected)
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/search",
            json={"query": "latest science news", "max_results": 5},
            headers=headers,
        )
    assert response.status_code == 200
    assert response.json()["result_count"] == 1
    assert response.json()["results"] == expected


def _verified_chat_user(client, monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    monkeypatch.setenv("DAILY_CHAT_LIMIT", "2")
    monkeypatch.setattr("auth._send_email", lambda *args: None)
    client.post(
        "/v1/auth/register",
        json={"email": "chat@example.com", "password": "long-secure-password"},
    )
    import auth
    token = auth._issue_action_token(1, "verify_email")
    verified = client.post("/v1/auth/verify-email", json={"token": token})
    return {"Authorization": f"Bearer {verified.json()['access_token']}"}


def test_chat_requires_authentication():
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/chat",
            json={"messages": [{"role": "user", "content": "Hello"}]},
        )
    assert response.status_code == 401


def test_chat_requires_server_api_key(monkeypatch, tmp_path):
    monkeypatch.setattr(main, "client", None)
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/chat",
            json={"messages": [{"role": "user", "content": "Hello"}]},
            headers=headers,
        )
    assert response.status_code == 503


def test_chat_rejects_invalid_role(monkeypatch, tmp_path):
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/chat",
            json={"messages": [{"role": "system", "content": "Not allowed"}]},
            headers=headers,
        )
    assert response.status_code == 422


def test_chat_rejects_more_than_24_turns(monkeypatch, tmp_path):
    messages = [{"role": "user", "content": "Hello"}] * 25
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post("/v1/chat", json={"messages": messages}, headers=headers)
    assert response.status_code == 422


def test_chat_passes_context_and_disables_provider_storage(monkeypatch, tmp_path):
    captured = {}
    monkeypatch.setattr(main, "search_web", lambda query, max_results: [])

    class FakeResponses:
        async def create(self, **kwargs):
            captured.update(kwargs)
            return SimpleNamespace(output_text="A blue car.")

    class FakeClient:
        responses = FakeResponses()

    monkeypatch.setattr(main, "client", FakeClient())
    monkeypatch.setattr(main, "MODEL", "test-model")
    payload = {
        "messages": [
            {"role": "user", "content": "What color is the car?"},
            {"role": "assistant", "content": "You have not told me yet."},
            {"role": "user", "content": "It is blue. What color is it?"},
        ]
    }
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post("/v1/chat", json=payload, headers=headers)

    assert response.status_code == 200
    assert response.json() == {
        "reply": "A blue car.",
        "usage_remaining": 1,
        "daily_limit": 2,
        "plan": "free",
    }
    assert captured["input"] == payload["messages"]
    assert captured["store"] is False



def test_chat_adds_live_web_sources_to_ai_context(monkeypatch, tmp_path):
    captured = {}

    class FakeResponses:
        async def create(self, **kwargs):
            captured.update(kwargs)
            return SimpleNamespace(output_text="A sourced answer.")

    class FakeClient:
        responses = FakeResponses()

    monkeypatch.setattr(main, "client", FakeClient())
    monkeypatch.setattr(main, "groq_client", None)
    monkeypatch.setattr(main, "MODEL", "test-model")
    monkeypatch.setattr(
        main,
        "search_web",
        lambda query, max_results: [{
            "title": "Trusted reference",
            "url": "https://example.org/reference",
            "snippet": "Verified public information excerpt.",
        }],
    )
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/chat",
            json={"messages": [{"role": "user", "content": "Explain the latest science discovery today"}]},
            headers=headers,
        )
    assert response.status_code == 200
    assert "LIVE WEB SEARCH RESULTS" in captured["instructions"]
    assert "https://example.org/reference" in captured["instructions"]


def test_provider_failure_refunds_daily_chat_usage(monkeypatch, tmp_path):
    class FailingResponses:
        async def create(self, **kwargs):
            raise RuntimeError("provider unavailable")

    class FakeClient:
        responses = FailingResponses()

    monkeypatch.setattr(main, "client", FakeClient())
    monkeypatch.setattr(main, "MODEL", "test-model")
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        payload = {"messages": [{"role": "user", "content": "Hello"}]}
        response = client.post("/v1/chat", json=payload, headers=headers)
        assert response.status_code == 502
        usage = client.get("/v1/usage", headers=headers)
        assert usage.status_code == 200
        assert usage.json()["usage_today"] == 0
        assert usage.json()["usage_remaining"] == 2


def test_daily_chat_limit_is_enforced_per_account(monkeypatch, tmp_path):
    class FakeResponses:
        async def create(self, **kwargs):
            return SimpleNamespace(output_text="Hello.")

    class FakeClient:
        responses = FakeResponses()

    monkeypatch.setattr(main, "client", FakeClient())
    monkeypatch.setattr(main, "MODEL", "test-model")
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        payload = {"messages": [{"role": "user", "content": "Hello"}]}
        assert client.post("/v1/chat", json=payload, headers=headers).status_code == 200
        assert client.post("/v1/chat", json=payload, headers=headers).status_code == 200
        limited = client.post("/v1/chat", json=payload, headers=headers)
        assert limited.status_code == 429
        assert limited.json()["detail"]["code"] == "daily_limit_reached"
        usage = client.get("/v1/usage", headers=headers)
        assert usage.json()["usage_today"] == 2
        assert usage.json()["usage_remaining"] == 0



def _register_unverified(client, monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    monkeypatch.setenv("SMTP_HOST", "smtp.example.com")
    monkeypatch.setenv("SMTP_USERNAME", "test-user")
    monkeypatch.setenv("SMTP_PASSWORD", "test-password")
    monkeypatch.setenv("EMAIL_FROM", "noreply@example.com")
    monkeypatch.setattr("auth._send_email", lambda *args: None)
    response = client.post(
        "/v1/auth/register",
        json={"email": "person@example.com", "password": "long-secure-password"},
    )
    return response


def test_register_requires_email_verification(monkeypatch, tmp_path):
    with TestClient(main.app) as client:
        response = _register_unverified(client, monkeypatch, tmp_path)
        assert response.status_code == 202
        assert response.json()["status"] == "verification_sent"
        login = client.post(
            "/v1/auth/login",
            json={"email": "person@example.com", "password": "long-secure-password"},
        )
        assert login.status_code == 403


def test_verify_email_enables_login(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    monkeypatch.setattr("auth._send_email", lambda *args: None)
    with TestClient(main.app) as client:
        registered = client.post(
            "/v1/auth/register",
            json={"email": "person@example.com", "password": "long-secure-password"},
        )
        assert registered.status_code == 202
        import auth
        with auth._connect() as connection:
            row = connection.execute(
                "SELECT token_hash FROM auth_action_tokens WHERE purpose = 'verify_email'"
            ).fetchone()
        # In tests only, issue a fresh raw token through the token helper.
        token = auth._issue_action_token(1, "verify_email")
        verified = client.post("/v1/auth/verify-email", json={"token": token})
        assert verified.status_code == 200
        assert client.get(
            "/v1/auth/me",
            headers={"Authorization": f"Bearer {verified.json()['access_token']}"},
        ).status_code == 200


def test_reset_password_token_is_single_use(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    monkeypatch.setattr("auth._send_email", lambda *args: None)
    with TestClient(main.app) as client:
        client.post(
            "/v1/auth/register",
            json={"email": "person@example.com", "password": "long-secure-password"},
        )
        import auth
        verify_token = auth._issue_action_token(1, "verify_email")
        verified = client.post("/v1/auth/verify-email", json={"token": verify_token})
        assert verified.status_code == 200
        old_access_token = verified.json()["access_token"]
        client.post("/v1/auth/forgot-password", json={"email": "person@example.com"})
        reset_token = auth._issue_action_token(1, "reset_password")
        reset = client.post(
            "/v1/auth/reset-password",
            json={"token": reset_token, "new_password": "another-secure-password"},
        )
        assert reset.status_code == 200
        assert client.post(
            "/v1/auth/reset-password",
            json={"token": reset_token, "new_password": "third-secure-password"},
        ).status_code == 400
        assert client.post(
            "/v1/auth/login",
            json={"email": "person@example.com", "password": "another-secure-password"},
        ).status_code == 200
        assert client.get(
            "/v1/auth/me",
            headers={"Authorization": f"Bearer {old_access_token}"},
        ).status_code == 401



def test_login_rate_limit_blocks_repeated_attempts(monkeypatch, tmp_path):
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        del headers
        payload = {"email": "chat@example.com", "password": "incorrect-password"}
        for _ in range(10):
            response = client.post("/v1/auth/login", json=payload)
            assert response.status_code == 401
        limited = client.post("/v1/auth/login", json=payload)
        assert limited.status_code == 429
        assert int(limited.headers["Retry-After"]) > 0



def test_auth_rate_limit_removes_expired_ip_counters(monkeypatch, tmp_path):
    import auth
    from datetime import datetime, timedelta, timezone

    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    stale_key = "stale-counter"
    stale_time = (datetime.now(timezone.utc) - timedelta(days=3)).isoformat()
    with auth._connect() as connection:
        connection.execute(
            "CREATE TABLE IF NOT EXISTS auth_rate_limits ("
            "action_key TEXT PRIMARY KEY, window_started_at TEXT NOT NULL, "
            "request_count INTEGER NOT NULL)"
        )
        connection.execute(
            "INSERT INTO auth_rate_limits VALUES (?, ?, ?)",
            (stale_key, stale_time, 7),
        )

    request = SimpleNamespace(client=SimpleNamespace(host="192.0.2.10"))
    auth._enforce_rate_limit("login", request, 10, 900)

    with auth._connect() as connection:
        assert connection.execute(
            "SELECT 1 FROM auth_rate_limits WHERE action_key = ?",
            (stale_key,),
        ).fetchone() is None



def test_forgot_password_does_not_reveal_unknown_email(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/auth/forgot-password",
            json={"email": "unknown@example.com"},
        )
    assert response.status_code == 202


def test_register_rejects_duplicate_email(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    with TestClient(main.app) as client:
        payload = {"email": "person@example.com", "password": "long-secure-password"}
        monkeypatch.setattr("auth._send_email", lambda *args: None)
        assert client.post("/v1/auth/register", json=payload).status_code == 202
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
        monkeypatch.setattr("auth._send_email", lambda *args: None)
        import auth
        client.post(
            "/v1/auth/register",
            json={"email": "first@example.com", "password": "long-secure-password"},
        )
        first_verify = auth._issue_action_token(1, "verify_email")
        first = client.post("/v1/auth/verify-email", json={"token": first_verify}).json()["access_token"]
        client.post(
            "/v1/auth/register",
            json={"email": "second@example.com", "password": "long-secure-password"},
        )
        second_verify = auth._issue_action_token(2, "verify_email")
        second = client.post("/v1/auth/verify-email", json={"token": second_verify}).json()["access_token"]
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



def test_conversation_sync_rejects_invalid_id(monkeypatch, tmp_path):
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.get("/v1/conversations/invalid.id", headers=headers)
        invalid_update = client.put(
            "/v1/conversations/invalid.id",
            json={
                "title": "Invalid id",
                "updated_at": 1735000000000,
                "messages": [{"role": "user", "content": "Hello"}],
            },
            headers=headers,
        )
        invalid_delete = client.delete(
            "/v1/conversations/invalid.id",
            headers=headers,
        )
    assert response.status_code == 422
    assert invalid_update.status_code == 422
    assert invalid_delete.status_code == 422


def test_conversation_sync_rejects_oversized_total_content(monkeypatch, tmp_path):
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        payload = {
            "title": "Large conversation",
            "updated_at": 1735000000000,
            "messages": [
                {"role": "user", "content": "x" * 8000}
                for _ in range(13)
            ],
        }
        response = client.put(
            "/v1/conversations/large-chat",
            json=payload,
            headers=headers,
        )
    assert response.status_code == 422


def test_conversation_sync_requires_authentication(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    with TestClient(main.app) as client:
        assert client.get("/v1/conversations").status_code == 401


def test_plan_catalog_discloses_payment_is_not_enabled():
    with TestClient(main.app) as client:
        response = client.get("/v1/plans")
    assert response.status_code == 200
    data = response.json()
    assert data["payment_enabled"] is False
    assert [plan["id"] for plan in data["plans"]] == ["free", "premium", "pro"]


def test_free_plan_and_admin_upgrade(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    monkeypatch.setenv("PREMIUM_ADMIN_KEY", "test-admin-key-for-premium")
    monkeypatch.setenv("FREE_DAILY_CHAT_LIMIT", "2")
    monkeypatch.setenv("PREMIUM_DAILY_CHAT_LIMIT", "20")
    monkeypatch.setattr("auth._send_email", lambda *args: None)
    with TestClient(main.app) as client:
        client.post("/v1/auth/register", json={
            "email": "plans@example.com", "password": "long-secure-password"
        })
        import auth
        token = auth._issue_action_token(1, "verify_email")
        verified = client.post("/v1/auth/verify-email", json={"token": token})
        headers = {"Authorization": f"Bearer {verified.json()['access_token']}"}
        initial = client.get("/v1/subscription", headers=headers)
        assert initial.status_code == 200
        assert initial.json()["plan"] == "free"
        assert initial.json()["daily_limit"] == 2
        denied = client.post(
            "/v1/admin/subscriptions",
            headers={"X-Admin-Key": "wrong"},
            json={"user_id": 1, "plan": "premium", "days": 30},
        )
        assert denied.status_code == 401
        granted = client.post(
            "/v1/admin/subscriptions",
            headers={"X-Admin-Key": "test-admin-key-for-premium"},
            json={"user_id": 1, "plan": "premium", "days": 30},
        )
        assert granted.status_code == 200
        upgraded = client.get("/v1/subscription", headers=headers)
        assert upgraded.json()["plan"] == "premium"
        assert upgraded.json()["daily_limit"] == 20


def test_admin_subscription_rejects_unknown_account(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "users.db"))
    monkeypatch.setenv("PREMIUM_ADMIN_KEY", "test-admin-key-for-premium")
    with TestClient(main.app) as client:
        response = client.post(
            "/v1/admin/subscriptions",
            headers={"X-Admin-Key": "test-admin-key-for-premium"},
            json={"user_id": 999, "plan": "pro", "days": 7},
        )
    assert response.status_code == 404


def test_chat_requires_explicit_model_configuration(monkeypatch, tmp_path):
    monkeypatch.setattr(main, "client", object())
    monkeypatch.setattr(main, "MODEL", "")
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/chat",
            json={"messages": [{"role": "user", "content": "Hello"}]},
            headers=headers,
        )
    assert response.status_code == 503
    assert response.json()["detail"] == "AI service is not configured on the server."
    usage = client.get("/v1/usage", headers=headers)
    assert usage.status_code == 200
    assert usage.json()["usage_today"] == 0


def test_chat_stream_emits_incremental_markdown_tokens(monkeypatch, tmp_path):
    class FakeStream:
        def __aiter__(self):
            async def generate():
                yield SimpleNamespace(choices=[SimpleNamespace(delta=SimpleNamespace(content="## Hello"))])
                yield SimpleNamespace(choices=[SimpleNamespace(delta=SimpleNamespace(content=" **world**"))])
            return generate()

    class FakeCompletions:
        async def create(self, **kwargs):
            assert kwargs["stream"] is True
            return FakeStream()

    class FakeChat:
        completions = FakeCompletions()

    class FakeClient:
        chat = FakeChat()

    monkeypatch.setattr(main, "client", FakeClient())
    monkeypatch.setattr(main, "groq_client", None)
    monkeypatch.setattr(main, "MODEL", "test-model")
    monkeypatch.setattr(main, "search_web", lambda query, max_results: [])
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/chat/stream",
            json={"messages": [{"role": "user", "content": "Please explain Markdown headings"}]},
            headers=headers,
        )
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/event-stream")
    assert '"type": "delta"' in response.text
    assert "## Hello" in response.text
    assert '"type": "done"' in response.text


def test_chat_stream_recovers_when_provider_stream_is_empty(monkeypatch, tmp_path):
    class EmptyStream:
        def __aiter__(self):
            async def generate():
                if False:
                    yield None
            return generate()

    class FakeCompletions:
        def __init__(self):
            self.calls = 0

        async def create(self, **kwargs):
            self.calls += 1
            if kwargs["stream"] is True:
                return EmptyStream()
            assert kwargs["stream"] is False
            return SimpleNamespace(
                choices=[
                    SimpleNamespace(
                        message=SimpleNamespace(content="Recovered assistant reply")
                    )
                ]
            )

    completions = FakeCompletions()

    class FakeChat:
        pass

    class FakeClient:
        pass

    fake_chat = FakeChat()
    fake_chat.completions = completions
    fake_client = FakeClient()
    fake_client.chat = fake_chat

    monkeypatch.setattr(main, "client", fake_client)
    monkeypatch.setattr(main, "groq_client", None)
    monkeypatch.setattr(main, "MODEL", "test-model")
    monkeypatch.setattr(main, "search_web", lambda query, max_results: [])

    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/chat/stream",
            json={"messages": [{"role": "user", "content": "Explain gravity"}]},
            headers=headers,
        )

    assert response.status_code == 200
    assert response.text.count('"type": "delta"') == 1
    assert "Recovered assistant reply" in response.text
    assert '"type": "done"' in response.text
    assert '"type": "error"' not in response.text
    assert completions.calls == 2



def test_default_chat_style_is_short_unless_detail_is_requested():
    assert not main._is_explicit_detail_request("What is photosynthesis?")
    assert not main._is_explicit_detail_request("آسان الفاظ میں بتاؤ")
    assert main._is_explicit_detail_request("Explain photosynthesis in detail")
    assert main._is_explicit_detail_request("مجھے تفصیل سے سمجھائیں")


def test_auto_search_requires_live_fact_or_explicit_research():
    assert main._should_auto_search("Find unique brand names for an AI app")
    assert main._should_auto_search("Please search the web for current AI news")
    assert main._should_auto_search("آج کی تازہ ترین خبریں بتائیں")
    assert not main._should_auto_search("Write me a short poem about friendship")
    assert not main._should_auto_search("مجھے دوستی پر شاعری لکھ کر دو")
    assert not main._should_auto_search("Tell me a fun fact", enabled=False)



def test_image_generation_requires_cloudflare_configuration(monkeypatch, tmp_path):
    monkeypatch.delenv("CLOUDFLARE_ACCOUNT_ID", raising=False)
    monkeypatch.delenv("CLOUDFLARE_API_TOKEN", raising=False)
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/images/generate",
            json={"prompt": "A photorealistic forest at sunrise"},
            headers=headers,
        )
    assert response.status_code == 503
    assert "not configured" in response.json()["detail"]


def test_image_generation_uses_server_side_cloudflare_token(monkeypatch, tmp_path):
    import image_generation

    monkeypatch.setenv("CLOUDFLARE_ACCOUNT_ID", "test-account")
    monkeypatch.setenv("CLOUDFLARE_API_TOKEN", "server-only-test-token")
    captured = {}

    class FakeResponse:
        status_code = 200

        def raise_for_status(self):
            return None

        def json(self):
            return {"success": True, "result": {"image": "ZmFrZV9pbWFnZQ=="}}

    class FakeAsyncClient:
        def __init__(self, timeout):
            captured["timeout"] = timeout

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return None

        async def post(self, url, headers, files):
            captured.update({"url": url, "headers": headers, "files": files})
            return FakeResponse()

    monkeypatch.setattr(image_generation.httpx, "AsyncClient", FakeAsyncClient)
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/images/generate",
            json={"prompt": "A photorealistic forest at sunrise"},
            headers=headers,
        )

    assert response.status_code == 200
    assert response.json() == {
        "image_base64": "ZmFrZV9pbWFnZQ==",
        "model": "FLUX.2 Klein 9B",
    }
    assert captured["headers"]["Authorization"] == "Bearer server-only-test-token"
    assert captured["files"]["prompt"][1] == "A photorealistic forest at sunrise"
    assert captured["files"]["width"][1] == "1024"
    assert captured["files"]["height"][1] == "1024"



def test_feedback_endpoint_requires_authentication():
    with TestClient(main.app) as client:
        response = client.post("/v1/feedback", json={"rating": "like"})
    assert response.status_code == 401


def test_feedback_endpoint_increments_daily_counters_without_storing_individual_feedback(monkeypatch, tmp_path):
    import firestore_store
    from google.cloud.firestore_v1 import Increment

    writes = []

    class FakeDocument:
        def set(self, payload, merge=False):
            writes.append((payload, merge))

    class FakeCollection:
        def document(self, day):
            assert len(day) == 10
            return FakeDocument()

    class FakeFirestore:
        def collection(self, name):
            assert name == "chat_feedback_daily"
            return FakeCollection()

    monkeypatch.setattr(firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(firestore_store, "get_firebase_app", lambda: object())
    monkeypatch.setattr(firestore_store, "get_firestore_client", lambda: FakeFirestore())

    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        liked = client.post("/v1/feedback", json={"rating": "like"}, headers=headers)
        disliked = client.post("/v1/feedback", json={"rating": "dislike"}, headers=headers)

    assert liked.status_code == 200
    assert liked.json() == {"status": "recorded"}
    assert disliked.status_code == 200
    assert disliked.json() == {"status": "recorded"}
    assert len(writes) == 2
    assert all(merge for _, merge in writes)
    assert isinstance(writes[0][0]["likes"], Increment) and writes[0][0]["likes"]._value == 1
    assert isinstance(writes[0][0]["dislikes"], Increment) and writes[0][0]["dislikes"]._value == 0
    assert isinstance(writes[1][0]["likes"], Increment) and writes[1][0]["likes"]._value == 0
    assert isinstance(writes[1][0]["dislikes"], Increment) and writes[1][0]["dislikes"]._value == 1
    assert all("user_email" not in payload and "user_id" not in payload for payload, _ in writes)


def test_admin_users_endpoint_returns_all_firestore_users_without_limit(monkeypatch, tmp_path):
    import firestore_store

    class FakeDocument:
        def __init__(self, index):
            self.id = str(index)
        def to_dict(self):
            return {"email": f"user{self.id}@example.com", "created_at": self.id}

    class FakeCollection:
        def limit(self, amount):
            raise AssertionError("Admin users query must not impose a fixed limit")
        def stream(self):
            return [FakeDocument(index) for index in range(237)]

    class FakeFirestore:
        def collection(self, name):
            assert name == "users"
            return FakeCollection()

    monkeypatch.setattr(firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(firestore_store, "get_firebase_app", lambda: object())
    monkeypatch.setattr(firestore_store, "get_firestore_client", lambda: FakeFirestore())
    import admin
    from auth import UserResponse
    monkeypatch.setitem(
        main.app.dependency_overrides,
        admin.require_admin,
        lambda: UserResponse(id=1, email="chat@example.com"),
    )

    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.get("/v1/admin/users", headers=headers)

    assert response.status_code == 200
    assert response.json()["total"] == 237
    assert len(response.json()["users"]) == 237
    assert response.json()["limit"] is None


def test_admin_feedback_summary_reads_only_today_counter_document(monkeypatch, tmp_path):
    import firestore_store
    from datetime import datetime, timedelta, timezone

    today = (datetime.now(timezone.utc) + timedelta(hours=5)).date().isoformat()
    calls = []

    class FakeSnapshot:
        exists = True
        def to_dict(self):
            return {"likes": 4, "dislikes": 2}

    class FakeDocument:
        def get(self):
            calls.append(today)
            return FakeSnapshot()

    class FakeCollection:
        def document(self, day):
            assert day == today
            return FakeDocument()

    class FakeFirestore:
        def collection(self, name):
            assert name == "chat_feedback_daily"
            return FakeCollection()

    monkeypatch.setattr(firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(firestore_store, "get_firebase_app", lambda: object())
    monkeypatch.setattr(firestore_store, "get_firestore_client", lambda: FakeFirestore())
    monkeypatch.setattr("admin.ADMIN_EMAILS", {"chat@example.com"})

    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.get("/v1/admin/feedback", headers=headers)

    assert response.status_code == 200
    assert response.json() == {"date": today, "likes": 4, "dislikes": 2}
    assert calls == [today]


def test_feedback_endpoint_rejects_invalid_rating(monkeypatch, tmp_path):
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/feedback", json={"rating": "neutral"}, headers=headers
        )
    assert response.status_code == 422


def test_feedback_endpoint_reports_storage_unavailable(monkeypatch, tmp_path):
    import firestore_store

    monkeypatch.setattr(firestore_store, "firestore_enabled", lambda: False)
    with TestClient(main.app) as client:
        headers = _verified_chat_user(client, monkeypatch, tmp_path)
        response = client.post(
            "/v1/feedback", json={"rating": "like"}, headers=headers
        )
    assert response.status_code == 503



def test_study_mode_instructions_allow_detailed_academic_answers_and_visuals():
    instructions = main._mode_instructions("study")
    assert "Do not apply the ordinary chat 1-3 sentence limit" in instructions
    assert "charts" in instructions
    assert "worked examples" in instructions


def test_ordinary_chat_mode_instructions_keep_answers_concise_and_plain():
    instructions = main._mode_instructions("chat")
    assert "1-3 concise sentences" in instructions
    assert "STRICT VISUAL OUTPUT BAN" in instructions
    assert "Never output charts, graphs, plots" in instructions
    assert "ordinary readable sentences or short bullets only" in instructions


def test_chat_request_defaults_to_ordinary_chat_and_accepts_study_mode():
    ordinary = main.ChatRequest(messages=[{"role": "user", "content": "Hello"}])
    study = main.ChatRequest(
        messages=[{"role": "user", "content": "Explain photosynthesis"}],
        mode="study",
    )
    assert ordinary.mode == "chat"
    assert study.mode == "study"



def test_extract_word_text_reads_paragraphs_and_tables():
    import io
    from docx import Document
    from document_tools import extract_word_text

    document = Document()
    document.add_paragraph("Quarterly report")
    table = document.add_table(rows=1, cols=2)
    table.rows[0].cells[0].text = "Revenue"
    table.rows[0].cells[1].text = "120"
    buffer = io.BytesIO()
    document.save(buffer)

    extracted, truncated = extract_word_text(buffer.getvalue())
    assert "Quarterly report" in extracted
    assert "Revenue | 120" in extracted
    assert truncated is False


def test_extract_word_text_rejects_invalid_docx():
    from document_tools import extract_word_text

    try:
        extract_word_text(b"not a word document")
    except ValueError as exc:
        assert "valid, readable DOCX" in str(exc)
    else:
        raise AssertionError("Invalid DOCX data must be rejected")
