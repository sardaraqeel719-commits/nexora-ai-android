import hashlib
import os
import secrets
import smtplib
import sqlite3
from datetime import datetime, timedelta, timezone
from email.message import EmailMessage
from pathlib import Path

import jwt
from fastapi import APIRouter, Depends, HTTPException, Request, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, EmailStr, Field
from pwdlib import PasswordHash

import firestore_store

router = APIRouter(prefix="/v1/auth", tags=["authentication"])
bearer = HTTPBearer(auto_error=False)
password_hash = PasswordHash.recommended()
ALGORITHM = "HS256"
TOKEN_LIFETIME_HOURS = 24
ACTION_TOKEN_MINUTES = 30


class RegisterRequest(BaseModel):
    email: EmailStr
    password: str = Field(min_length=10, max_length=128)


class LoginRequest(BaseModel):
    email: EmailStr
    password: str = Field(min_length=1, max_length=128)


class EmailActionRequest(BaseModel):
    email: EmailStr


class TokenActionRequest(BaseModel):
    token: str = Field(min_length=32, max_length=256)


class ResetPasswordRequest(TokenActionRequest):
    new_password: str = Field(min_length=10, max_length=128)


class UserResponse(BaseModel):
    id: int
    email: EmailStr


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int


def _database_path() -> str:
    configured = os.getenv("AUTH_DATABASE_PATH", "").strip()
    if configured:
        return configured
    # Vercel serverless deployments have a read-only application directory;
    # only /tmp is writable. Firestore remains the persistent account store.
    if os.getenv("VERCEL", "").strip().lower() in {"1", "true"}:
        return "/tmp/nexora.db"
    return "backend/nexora.db"


def _connect():
    path = Path(_database_path())
    path.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(path)
    connection.row_factory = sqlite3.Row
    connection.execute(
        """
        CREATE TABLE IF NOT EXISTS users (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            email TEXT NOT NULL UNIQUE COLLATE NOCASE,
            password_hash TEXT NOT NULL,
            created_at TEXT NOT NULL,
            is_verified INTEGER NOT NULL DEFAULT 0
        )
        """
    )
    columns = {
        row["name"] for row in connection.execute("PRAGMA table_info(users)")
    }
    if "is_verified" not in columns:
        connection.execute(
            "ALTER TABLE users ADD COLUMN is_verified INTEGER NOT NULL DEFAULT 1"
        )
    if "token_version" not in columns:
        connection.execute(
            "ALTER TABLE users ADD COLUMN token_version INTEGER NOT NULL DEFAULT 0"
        )
    if "firebase_uid" not in columns:
        connection.execute("ALTER TABLE users ADD COLUMN firebase_uid TEXT")
    connection.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_users_firebase_uid ON users(firebase_uid) "
        "WHERE firebase_uid IS NOT NULL"
    )
    connection.execute(
        """
        CREATE TABLE IF NOT EXISTS auth_action_tokens (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL,
            purpose TEXT NOT NULL,
            token_hash TEXT NOT NULL UNIQUE,
            expires_at TEXT NOT NULL,
            created_at TEXT NOT NULL,
            FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
        )
        """
    )
    return connection


def _secret() -> str:
    secret = os.getenv("AUTH_SECRET_KEY", "").strip()
    if len(secret) < 32 or secret.lower().startswith("replace_"):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Account service is not configured on the server.",
        )
    return secret


def _create_token(user_id: int) -> TokenResponse:
    with _connect() as connection:
        row = connection.execute(
            "SELECT token_version FROM users WHERE id = ?", (user_id,)
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=401, detail="Account not found.")
    expires = datetime.now(timezone.utc) + timedelta(hours=TOKEN_LIFETIME_HOURS)
    token = jwt.encode(
        {"sub": str(user_id), "ver": row["token_version"], "exp": expires},
        _secret(),
        algorithm=ALGORITHM,
    )
    return TokenResponse(
        access_token=token,
        expires_in=TOKEN_LIFETIME_HOURS * 60 * 60,
    )


def _enforce_rate_limit(
    action: str,
    request: Request,
    max_attempts: int,
    window_seconds: int,
) -> None:
    """Apply a persistent per-client-IP limit to sensitive authentication actions."""
    client_ip = request.client.host if request.client else "unknown"
    action_key = hashlib.sha256(
        f"{action}:{client_ip}".encode("utf-8")
    ).hexdigest()
    now = datetime.now(timezone.utc)
    with _connect() as connection:
        connection.execute(
            """
            CREATE TABLE IF NOT EXISTS auth_rate_limits (
                action_key TEXT PRIMARY KEY,
                window_started_at TEXT NOT NULL,
                request_count INTEGER NOT NULL
            )
            """
        )
        connection.execute(
            "CREATE INDEX IF NOT EXISTS idx_auth_rate_limits_window "
            "ON auth_rate_limits(window_started_at)"
        )
        connection.execute("BEGIN IMMEDIATE")
        # Authentication windows never exceed one hour; two days safely retains
        # active counters while bounding storage from old IP/action combinations.
        stale_before = (now - timedelta(days=2)).isoformat()
        connection.execute(
            "DELETE FROM auth_rate_limits WHERE window_started_at < ?",
            (stale_before,),
        )
        row = connection.execute(
            "SELECT window_started_at, request_count FROM auth_rate_limits WHERE action_key = ?",
            (action_key,),
        ).fetchone()
        if row is None:
            connection.execute(
                "INSERT INTO auth_rate_limits (action_key, window_started_at, request_count) VALUES (?, ?, 1)",
                (action_key, now.isoformat()),
            )
            return
        started = datetime.fromisoformat(row["window_started_at"])
        elapsed = (now - started).total_seconds()
        if elapsed >= window_seconds:
            connection.execute(
                "UPDATE auth_rate_limits SET window_started_at = ?, request_count = 1 WHERE action_key = ?",
                (now.isoformat(), action_key),
            )
            return
        if row["request_count"] >= max_attempts:
            retry_after = max(1, int(window_seconds - elapsed))
            raise HTTPException(
                status_code=429,
                detail="Too many authentication attempts. Please try again later.",
                headers={"Retry-After": str(retry_after)},
            )
        connection.execute(
            "UPDATE auth_rate_limits SET request_count = request_count + 1 WHERE action_key = ?",
            (action_key,),
        )


def _hash_action_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def _send_email(recipient: str, subject: str, body: str) -> None:
    host = os.getenv("SMTP_HOST", "").strip()
    username = os.getenv("SMTP_USERNAME", "").strip()
    password = os.getenv("SMTP_PASSWORD", "")
    sender = os.getenv("EMAIL_FROM", "").strip()
    if not all((host, username, password, sender)):
        raise HTTPException(
            status_code=503,
            detail="Email delivery is not configured on the server.",
        )
    message = EmailMessage()
    message["Subject"] = subject
    message["From"] = sender
    message["To"] = recipient
    message.set_content(body)
    try:
        port = int(os.getenv("SMTP_PORT", "587"))
        if port == 465:
            with smtplib.SMTP_SSL(host, port, timeout=15) as smtp:
                smtp.login(username, password)
                smtp.send_message(message)
        else:
            with smtplib.SMTP(host, port, timeout=15) as smtp:
                smtp.starttls()
                smtp.login(username, password)
                smtp.send_message(message)
    except (OSError, smtplib.SMTPException, ValueError):
        raise HTTPException(
            status_code=503,
            detail="Email could not be delivered. Please try again later.",
        )


def _issue_action_token(user_id: int, purpose: str) -> str:
    raw_token = secrets.token_urlsafe(32)
    now = datetime.now(timezone.utc)
    expires = now + timedelta(minutes=ACTION_TOKEN_MINUTES)
    with _connect() as connection:
        connection.execute(
            "DELETE FROM auth_action_tokens WHERE user_id = ? AND purpose = ?",
            (user_id, purpose),
        )
        connection.execute(
            """
            INSERT INTO auth_action_tokens
                (user_id, purpose, token_hash, expires_at, created_at)
            VALUES (?, ?, ?, ?, ?)
            """,
            (
                user_id,
                purpose,
                _hash_action_token(raw_token),
                expires.isoformat(),
                now.isoformat(),
            ),
        )
    return raw_token


def _consume_action_token(raw_token: str, purpose: str):
    now = datetime.now(timezone.utc)
    with _connect() as connection:
        connection.execute("BEGIN IMMEDIATE")
        row = connection.execute(
            """
            SELECT id, user_id, expires_at FROM auth_action_tokens
            WHERE token_hash = ? AND purpose = ?
            """,
            (_hash_action_token(raw_token), purpose),
        ).fetchone()
        if row is None:
            return None
        connection.execute(
            "DELETE FROM auth_action_tokens WHERE id = ?", (row["id"],)
        )
    if datetime.fromisoformat(row["expires_at"]) <= now:
        return None
    return row["user_id"]


def get_current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer),
) -> UserResponse:
    if credentials is None:
        raise HTTPException(status_code=401, detail="Sign in to continue.")
    try:
        payload = jwt.decode(
            credentials.credentials,
            _secret(),
            algorithms=[ALGORITHM],
        )
        user_id = int(payload["sub"])
        token_version = int(payload.get("ver", 0))
    except HTTPException:
        raise
    except (jwt.PyJWTError, KeyError, TypeError, ValueError):
        raise HTTPException(status_code=401, detail="Your session is invalid or expired.")

    with _connect() as connection:
        row = connection.execute(
            "SELECT id, email, is_verified, token_version FROM users WHERE id = ?", (user_id,)
        ).fetchone()
    if row is None and firestore_store.firestore_enabled():
        try:
            profile = firestore_store.get_user_profile(user_id)
        except Exception:
            raise HTTPException(status_code=503, detail="Account storage is temporarily unavailable.")
        if profile and profile.get("is_verified") is True:
            stored_version = int(profile.get("token_version", 0))
            if token_version != stored_version:
                raise HTTPException(status_code=401, detail="Your session has expired. Please sign in again.")
            return UserResponse(id=user_id, email=profile["email"])
    if row is None:
        raise HTTPException(status_code=401, detail="Account not found.")
    if not row["is_verified"]:
        raise HTTPException(status_code=403, detail="Verify your email to use your account.")
    if token_version != row["token_version"]:
        raise HTTPException(status_code=401, detail="Your session has expired. Please sign in again.")
    return UserResponse(id=row["id"], email=row["email"])



class FirebaseSessionRequest(BaseModel):
    id_token: str = Field(min_length=100, max_length=10000)


def _stable_firebase_user_id(uid: str) -> int:
    # Stable across restarts so Firestore conversation paths do not change when
    # a free host's ephemeral SQLite database is recreated.
    digest = hashlib.sha256(f"nexora-firebase:{uid}".encode("utf-8")).digest()
    return (int.from_bytes(digest[:7], "big") & ((1 << 52) - 1)) or 1


@router.post("/firebase-session", response_model=TokenResponse)
def firebase_session(payload: FirebaseSessionRequest, request: Request):
    """Exchange a verified Firebase ID token for the API's short-lived session."""
    _enforce_rate_limit("firebase_session", request, 30, 900)
    try:
        decoded = firestore_store.verify_firebase_id_token(payload.id_token)
    except Exception:
        raise HTTPException(status_code=401, detail="Firebase sign-in token is invalid or expired.")

    uid = decoded.get("uid")
    email = decoded.get("email")
    if not isinstance(uid, str) or not uid or not isinstance(email, str) or not email:
        raise HTTPException(status_code=401, detail="Firebase account is missing required identity details.")
    if decoded.get("email_verified") is not True:
        raise HTTPException(status_code=403, detail="Please verify your email before signing in.")

    normalized_email = email.strip().lower()
    now = datetime.now(timezone.utc).isoformat()
    with _connect() as connection:
        connection.execute("BEGIN IMMEDIATE")
        row = connection.execute(
            "SELECT id, email FROM users WHERE firebase_uid = ?", (uid,)
        ).fetchone()
        if row is None:
            row = connection.execute(
                "SELECT id, email FROM users WHERE email = ? COLLATE NOCASE",
                (normalized_email,),
            ).fetchone()
            if row is not None:
                connection.execute(
                    "UPDATE users SET firebase_uid = ?, is_verified = 1 WHERE id = ?",
                    (uid, row["id"]),
                )
            else:
                persistent_profile = None
                if firestore_store.firestore_enabled():
                    try:
                        persistent_profile = firestore_store.find_user_profile_by_firebase_uid(uid)
                    except Exception:
                        raise HTTPException(status_code=503, detail="Account storage is temporarily unavailable.")
                user_id = persistent_profile[0] if persistent_profile else _stable_firebase_user_id(uid)
                try:
                    connection.execute(
                        "INSERT INTO users (id, email, password_hash, created_at, is_verified, firebase_uid) "
                        "VALUES (?, ?, ?, ?, 1, ?)",
                        (user_id, normalized_email, password_hash.hash(secrets.token_urlsafe(48)), now, uid),
                    )
                except sqlite3.IntegrityError:
                    raise HTTPException(status_code=409, detail="Unable to create this account safely. Please contact support.")
                row = connection.execute(
                    "SELECT id, email FROM users WHERE id = ?", (user_id,)
                ).fetchone()
        elif row["email"].lower() != normalized_email:
            raise HTTPException(status_code=401, detail="Firebase account email does not match the linked account.")

        user_id = row["id"]
        connection.execute("UPDATE users SET is_verified = 1 WHERE id = ?", (user_id,))
    if firestore_store.firestore_enabled():
        try:
            firestore_store.save_user_profile(user_id, {
                "firebase_uid": uid,
                "email": normalized_email,
                "display_name": str(decoded.get("name") or "").strip(),
                "is_verified": True,
                "token_version": 0,
                "created_at": now,
                "updated_at": now,
            })
        except Exception:
            raise HTTPException(status_code=503, detail="Account storage is temporarily unavailable.")
    return _create_token(user_id)


@router.post("/register", status_code=202)
def register(payload: RegisterRequest, request: Request):
    _enforce_rate_limit("register", request, 5, 3600)
    _secret()
    email = str(payload.email).lower()
    hashed = password_hash.hash(payload.password)
    try:
        with _connect() as connection:
            cursor = connection.execute(
                """
                INSERT INTO users (email, password_hash, created_at, is_verified)
                VALUES (?, ?, ?, 0)
                """,
                (email, hashed, datetime.now(timezone.utc).isoformat()),
            )
            user_id = cursor.lastrowid
    except sqlite3.IntegrityError:
        raise HTTPException(status_code=409, detail="An account with this email already exists.")
    token = _issue_action_token(user_id, "verify_email")
    _send_email(
        email,
        "Verify your NEXZIN AI account",
        f"Your NEXZIN AI verification token is:\n\n{token}\n\n"
        f"It expires in {ACTION_TOKEN_MINUTES} minutes. If you did not create this account, ignore this email.",
    )
    return {"status": "verification_sent", "message": "Check your email for a verification token."}


@router.post("/verify-email", response_model=TokenResponse)
def verify_email(payload: TokenActionRequest, request: Request):
    _enforce_rate_limit("verify_email", request, 10, 900)
    user_id = _consume_action_token(payload.token, "verify_email")
    if user_id is None:
        raise HTTPException(status_code=400, detail="The verification token is invalid or expired.")
    with _connect() as connection:
        connection.execute("UPDATE users SET is_verified = 1 WHERE id = ?", (user_id,))
        row = connection.execute("SELECT is_verified FROM users WHERE id = ?", (user_id,)).fetchone()
    if row is None or not row["is_verified"]:
        raise HTTPException(status_code=400, detail="Email verification could not be completed.")
    return _create_token(user_id)


@router.post("/resend-verification", status_code=202)
def resend_verification(payload: EmailActionRequest, request: Request):
    _enforce_rate_limit("resend_verification", request, 3, 3600)
    email = str(payload.email).lower()
    with _connect() as connection:
        row = connection.execute(
            "SELECT id, is_verified FROM users WHERE email = ? COLLATE NOCASE",
            (email,),
        ).fetchone()
    if row is not None and not row["is_verified"]:
        token = _issue_action_token(row["id"], "verify_email")
        _send_email(
            email,
            "Your NEXZIN AI verification token",
            f"Your verification token is:\n\n{token}\n\n"
            f"It expires in {ACTION_TOKEN_MINUTES} minutes.",
        )
    return {"status": "accepted", "message": "If verification is pending, an email will be sent."}


@router.post("/forgot-password", status_code=202)
def forgot_password(payload: EmailActionRequest, request: Request):
    _enforce_rate_limit("forgot_password", request, 3, 3600)
    email = str(payload.email).lower()
    with _connect() as connection:
        row = connection.execute(
            "SELECT id FROM users WHERE email = ? COLLATE NOCASE",
            (email,),
        ).fetchone()
    if row is not None:
        token = _issue_action_token(row["id"], "reset_password")
        _send_email(
            email,
            "Reset your NEXZIN AI password",
            f"Your password reset token is:\n\n{token}\n\n"
            f"It expires in {ACTION_TOKEN_MINUTES} minutes. If you did not request this, ignore this email.",
        )
    return {"status": "accepted", "message": "If the account exists, a reset email will be sent."}


@router.post("/reset-password")
def reset_password(payload: ResetPasswordRequest, request: Request):
    _enforce_rate_limit("reset_password", request, 10, 900)
    user_id = _consume_action_token(payload.token, "reset_password")
    if user_id is None:
        raise HTTPException(status_code=400, detail="The reset token is invalid or expired.")
    hashed = password_hash.hash(payload.new_password)
    with _connect() as connection:
        connection.execute(
            "UPDATE users SET password_hash = ?, token_version = token_version + 1 WHERE id = ?",
            (hashed, user_id),
        )
        connection.execute(
            "DELETE FROM auth_action_tokens WHERE user_id = ?", (user_id,)
        )
    return {"status": "password_updated", "message": "Your password has been updated. Please sign in again."}


@router.post("/login", response_model=TokenResponse)
def login(payload: LoginRequest, request: Request):
    _enforce_rate_limit("login", request, 10, 900)
    _secret()
    with _connect() as connection:
        row = connection.execute(
            "SELECT id, email, password_hash, is_verified, firebase_uid FROM users WHERE email = ? COLLATE NOCASE",
            (str(payload.email),),
        ).fetchone()
    if row is None or not password_hash.verify(payload.password, row["password_hash"]):
        raise HTTPException(status_code=401, detail="Email or password is incorrect.")
    if row["firebase_uid"]:
        raise HTTPException(status_code=401, detail="This account uses Firebase sign-in. Please sign in through the app.")
    if not row["is_verified"]:
        raise HTTPException(status_code=403, detail="Please verify your email before signing in.")
    return _create_token(row["id"])


@router.get("/me", response_model=UserResponse)
def me(user: UserResponse = Depends(get_current_user)):
    return user
