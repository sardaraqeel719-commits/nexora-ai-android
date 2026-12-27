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



def test_firebase_linked_account_cannot_use_legacy_password_login(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "linked-user.db"))
    monkeypatch.setattr(
        firestore_store,
        "verify_firebase_id_token",
        lambda token: {
            "uid": "linked-firebase-user",
            "email": "legacy@example.com",
            "email_verified": True,
        },
    )

    with TestClient(main.app) as client:
        with auth._connect() as connection:
            connection.execute(
                "INSERT INTO users (email, password_hash, created_at, is_verified) "
                "VALUES (?, ?, ?, 1)",
                (
                    "legacy@example.com",
                    auth.password_hash.hash("legacy-secure-password"),
                    "2026-01-01T00:00:00+00:00",
                ),
            )
        linked = client.post(
            "/v1/auth/firebase-session",
            json={"id_token": "f" * 200},
        )
        assert linked.status_code == 200

        legacy_login = client.post(
            "/v1/auth/login",
            json={"email": "legacy@example.com", "password": "legacy-secure-password"},
        )
        assert legacy_login.status_code == 401
        assert "Firebase sign-in" in legacy_login.json()["detail"]



def test_firebase_user_id_is_stable_across_database_recreation(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setattr(
        firestore_store,
        "verify_firebase_id_token",
        lambda token: {
            "uid": "stable-firebase-uid",
            "email": "stable@example.com",
            "email_verified": True,
        },
    )

    ids = []
    for database_name in ("first.db", "after-restart.db"):
        monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / database_name))
        with TestClient(main.app) as client:
            response = client.post(
                "/v1/auth/firebase-session",
                json={"id_token": "f" * 200},
            )
            assert response.status_code == 200
            profile = client.get(
                "/v1/auth/me",
                headers={"Authorization": f"Bearer {response.json()['access_token']}"},
            )
            assert profile.status_code == 200
            ids.append(profile.json()["id"])

    assert ids[0] == ids[1]
