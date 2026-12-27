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



def test_firebase_session_persists_profile_when_firestore_enabled(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "firestore-profile.db"))
    saved = {}
    monkeypatch.setattr(firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(firestore_store, "find_user_profile_by_firebase_uid", lambda uid: None)
    monkeypatch.setattr(
        firestore_store,
        "verify_firebase_id_token",
        lambda token: {
            "uid": "persisted-user-uid",
            "email": "persisted@example.com",
            "email_verified": True,
        },
    )
    monkeypatch.setattr(
        firestore_store,
        "save_user_profile",
        lambda user_id, profile: saved.update({"user_id": user_id, **profile}),
    )

    with TestClient(main.app) as client:
        response = client.post(
            "/v1/auth/firebase-session",
            json={"id_token": "f" * 200},
        )
    assert response.status_code == 200
    assert saved["firebase_uid"] == "persisted-user-uid"
    assert saved["email"] == "persisted@example.com"
    assert saved["is_verified"] is True


def test_firebase_session_restores_original_firestore_user_id(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_SECRET_KEY", "test-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("AUTH_DATABASE_PATH", str(tmp_path / "restore-user.db"))
    monkeypatch.setattr(firestore_store, "firestore_enabled", lambda: True)
    monkeypatch.setattr(
        firestore_store,
        "verify_firebase_id_token",
        lambda token: {
            "uid": "existing-persistent-uid",
            "email": "existing@example.com",
            "email_verified": True,
        },
    )
    monkeypatch.setattr(
        firestore_store,
        "find_user_profile_by_firebase_uid",
        lambda uid: (123456789, {
            "firebase_uid": uid,
            "email": "existing@example.com",
            "is_verified": True,
        }),
    )
    monkeypatch.setattr(firestore_store, "save_user_profile", lambda *args: None)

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
    assert profile.json()["id"] == 123456789
