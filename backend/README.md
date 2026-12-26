# NEXORA AI Backend

FastAPI gateway for NEXORA AI. The OpenAI API key stays on the server.

## Local setup

1. Install Python 3.10 or newer.
2. From the repository root, install dependencies:
   `pip install -r backend/requirements.txt`
3. Copy `backend/.env.example` to `backend/.env`.
4. Add your API key to `backend/.env` as `OPENAI_API_KEY=...`.
5. Start the API:
   `uvicorn main:app --app-dir backend --host 0.0.0.0 --port 8000`

## Endpoints

- `GET /health` — basic service health.
- `POST /v1/chat` — generate an answer using recent conversation context.

Example request:

```json
{
  "messages": [
    {"role": "user", "content": "My favourite colour is blue."},
    {"role": "assistant", "content": "Thanks for telling me."},
    {"role": "user", "content": "What is my favourite colour?"}
  ]
}
```

Example response:

```json
{"reply": "Your favourite colour is blue."}
```

The API accepts up to 24 recent user/assistant messages per request. This is temporary request context supplied by the app; it is not a saved account history. The Responses API request uses `store=False`.

## Configuration

- `OPENAI_API_KEY`: required server-side secret.
- `OPENAI_MODEL`: optional model override; defaults to `gpt-6-luna`.

## Before public launch

Add authentication, per-user rate limits, usage limits, abuse monitoring, HTTPS, and operational monitoring before exposing the backend publicly. Configure provider spending limits. Never commit a real `.env` file or put provider keys in Flutter/Dart code.


## Account API (initial backend foundation)

- `POST /v1/auth/register` — create an account with email and a password of at least 10 characters.
- `POST /v1/auth/login` — verify credentials and return a signed bearer token.
- `GET /v1/auth/me` — return the current account when a valid bearer token is supplied.
- `GET /v1/conversations` — list the signed-in user's saved chats.
- `GET /v1/conversations/{id}` — fetch one of that user's chats.
- `PUT /v1/conversations/{id}` — create or update a chat owned by the signed-in user.
- `DELETE /v1/conversations/{id}` — delete one of that user's chats.

Set a unique `AUTH_SECRET_KEY` (at least 32 characters) and a persistent `AUTH_DATABASE_PATH` on the backend host. Passwords are stored as Argon2 password hashes, not plaintext. Access tokens expire after 24 hours. Use HTTPS in production.

This is an initial account API foundation, not a complete production identity system. Add email verification, password reset, login rate limiting, refresh-token rotation, account deletion, backups, and security monitoring before public launch. The Flutter app stores chats locally for offline access and synchronizes them with these endpoints when a valid session and server connection are available.


## Email verification and password recovery

Configure SMTP before enabling account registration:

- `SMTP_HOST`, `SMTP_PORT` (587 for STARTTLS or 465 for TLS)
- `SMTP_USERNAME`, `SMTP_PASSWORD`
- `EMAIL_FROM`

Account endpoints:

- `POST /v1/auth/register` — creates an unverified account and emails a one-time verification token.
- `POST /v1/auth/verify-email` — consumes the token and returns a session token.
- `POST /v1/auth/resend-verification` — sends a new verification token when verification is pending.
- `POST /v1/auth/forgot-password` — sends a one-time password reset token. The response does not disclose whether the email exists.
- `POST /v1/auth/reset-password` — consumes the reset token and changes the password.

Action tokens are stored as SHA-256 hashes, expire after 30 minutes, and are single-use. Passwords remain Argon2-hashed. Delivery is performed over SMTP with TLS. Configure SMTP credentials with your hosting provider's secret manager; do not commit real credentials. Add provider-level rate limits, monitoring, and abuse controls before public launch.
