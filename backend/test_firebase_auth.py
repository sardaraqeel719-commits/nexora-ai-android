from fastapi.testclient import TestClient

import main
import firestore_store
import auth


def test_firebase_session_creates_verified_internal_account(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "firebase-users.db"))
    monkeypatch.setattr(
        firestore_store,
        "verify_firebase_id_token",
        lambda token: {
            "uid": "firebase-user-123",
            "email": "firebase@example.com",
            "email_verified": True,
        },
    )

    with TestClient(main.app) as client:
        response = client.post(
            "/v1/auth/firebase-session",
            json={"id_token": "f" * 200},
        )
        assert response.status_code == 200
        assert response.json()["token_type"] == "bearer"

        profile = client.get(
            "/v1/auth/me",
            headers={"Authorization": f"Bearer {response.json()['access_token']}"},
        )
        assert profile.status_code == 200
        assert profile.json()["email"] == "firebase@example.com"

    with auth._connect() as connection:
        row = connection.execute(
            "SELECT firebase_uid, is_verified FROM users WHERE email = ?",
            ("firebase@example.com",),
        ).fetchone()
    assert row["firebase_uid"] == "firebase-user-123"
    assert row["is_verified"] == 1


def test_firebase_session_rejects_unverified_email(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "unverified-users.db"))
    monkeypatch.setattr(
        firestore_store,
        "verify_firebase_id_token",
        lambda token: {
            "uid": "unverified-user",
            "email": "unverified@example.com",
            "email_verified": False,
        },
    )

    with TestClient(main.app) as client:
        response = client.post(
            "/v1/auth/firebase-session",
            json={"id_token": "f" * 200},
        )
    assert response.status_code == 403
