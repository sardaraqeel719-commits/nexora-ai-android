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
- `POST /v1/chat` — generate an answer using recent conversation context; requires a verified account.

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
{"reply": "Your favourite colour is blue.", "usage_remaining": 49, "daily_limit": 50, "plan": "free"}
```

The API accepts up to 24 recent user/assistant messages per request. This is temporary request context supplied by the app; saved conversation history is managed separately. The Responses API request uses `store=False`. Chat requires a verified account and is subject to a per-account UTC-day request quota.

## Configuration

- `OPENAI_API_KEY`: required server-side secret.
- `OPENAI_MODEL`: required model ID enabled for your OpenAI API project. There is no assumed default; copy the exact model ID shown as available to your project.

## Before public launch

Configure HTTPS, persistent backups, provider spending limits, account/IP rate limits, abuse monitoring, and operational monitoring before exposing the backend publicly. Configure provider spending limits. Never commit a real `.env` file or put provider keys in Flutter/Dart code.


## Account API (initial backend foundation)

- `POST /v1/auth/register` — create an account with email and a password of at least 10 characters.
- `POST /v1/auth/login` — verify credentials and return a signed bearer token.
- `GET /v1/auth/me` — return the current account when a valid bearer token is supplied.
- `GET /v1/conversations` — list the signed-in user's saved chats.
- `GET /v1/conversations/{id}` — fetch one of that user's chats.
- `PUT /v1/conversations/{id}` — create or update a chat owned by the signed-in user.
- `DELETE /v1/conversations/{id}` — delete one of that user's chats.

Set a unique `AUTH_SECRET_KEY` (at least 32 characters) and a persistent `AUTH_DATABASE_PATH` on the backend host. Passwords are stored as Argon2 password hashes, not plaintext. Access tokens expire after 24 hours. Use HTTPS in production.

This is an initial account API foundation, not a complete production identity system. Add login rate limiting, refresh-token rotation, account deletion, backups, and security monitoring before public launch. The Flutter app stores chats locally for offline access and synchronizes them with these endpoints when a valid session and server connection are available.


## Legacy API email verification and password recovery

The Android app now uses Firebase Authentication email verification and password-reset links; SMTP is not required for those Firebase flows. The following SMTP configuration applies only if the legacy backend registration/reset endpoints are intentionally used:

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


## Authenticated AI chat and daily usage

- `POST /v1/chat` requires a verified account bearer token.
- `GET /v1/usage` returns the account's UTC-day request count, remaining allowance, and reset boundary.
- `DAILY_CHAT_LIMIT` controls the per-account daily request allowance (default 50; accepted configuration range 1–10000).
- When Firestore is enabled, usage is stored per account and UTC date in Firestore using a transaction, preventing concurrent requests from exceeding the allowance. Otherwise, local/test mode uses SQLite.
- The mobile app reads its session token from Android secure storage and sends it in the Authorization header. The OpenAI key is never shipped in the app.
- Chat responses include `usage_remaining` and `daily_limit`; limit exhaustion returns HTTP 429.

This is a basic request-count quota, not a billing meter or token-cost budget. Add IP/account rate limiting, abuse detection, provider spend caps, and operational monitoring before public launch. Requests are counted when accepted by the quota gate, including requests that later fail at the provider.


## Plans, subscriptions, and usage

- `GET /v1/plans` returns Free, Premium, and Pro plan limits and `payment_enabled: false`.
- `GET /v1/subscription` returns the signed-in account's active plan, expiry, daily allowance, and current usage.
- `GET /v1/usage` includes the active plan and remaining daily requests.
- Configure limits with `FREE_DAILY_CHAT_LIMIT` (50), `PREMIUM_DAILY_CHAT_LIMIT` (500), and `PRO_DAILY_CHAT_LIMIT` (2000).
- `POST /v1/admin/subscriptions` grants a time-limited Premium or Pro entitlement using the server-only `X-Admin-Key` secret.

**Payments are not enabled.** The admin grant endpoint is for internal testing only. It does not charge customers or verify payment receipts. Before accepting money, integrate a payment provider, verify signed webhooks, and implement renewals, cancellations, refunds, and reconciliation. Never put the admin key in the Android app.

## Firebase Authentication and optional Cloud Firestore

The Android app uses Firebase Authentication for email/password sign-up, sign-in,
email verification links, and password-reset links. The backend verifies Firebase
ID tokens with the Firebase Admin SDK, links verified identities to the internal
account record, and issues its short-lived API session token. Existing API routes
continue to use that API token, so chat, quota, and conversation authorization
remain server-controlled.

- Enable Email/Password in Firebase Authentication.
- Set `FIREBASE_SERVICE_ACCOUNT_JSON` in the backend host's secret manager, or
  configure Application Default Credentials. This is required for backend token
  verification even when Firestore persistence is not enabled.
- The exchange endpoint is `POST /v1/auth/firebase-session`; it accepts a Firebase
  ID token only over HTTPS and rejects unverified email addresses.
- Existing legacy accounts can be linked by exact email only after Firebase has
  verified that email. New Firebase users receive an internal account record on
  their first successful session exchange.

Set `FIREBASE_USE_FIRESTORE=true` after configuring backend credentials to enable persistent account profiles, subscriptions, daily chat usage, and conversations. Data is scoped beneath `users/{internal_user_id}`: conversations use `conversations/{conversation_id}`, plan entitlements use `private/subscription`, and quota records use `daily_usage/{YYYY-MM-DD}`. The backend restores the same internal user ID by looking up the Firebase UID in the persistent profile collection after an ephemeral SQLite reset.

Keep Firestore Security Rules denying all mobile-client reads and writes. The
Firebase Admin SDK accesses Firestore on the trusted server and is not governed
by client Security Rules. If Firestore is disabled, SQLite conversation storage
remains active. If enabled but unavailable, conversation endpoints return HTTP 503
rather than silently writing to a different store.

**Important:** Never commit a service-account JSON file, paste its private key into
chat, or bundle it in the Android app. Store it only as a backend-host secret.
Existing SQLite conversations are not automatically migrated. Back up and plan a
verified migration before changing live storage.


## Autonomous Agent — read-only research milestone

The authenticated Agent API provides:

- `POST /v1/agent/plan` — preview a bounded research plan without executing it.
- `POST /v1/agent/tasks` and `POST /v1/agent/tasks/{task_id}/start` — create and start a durable research task.
- `GET /v1/agent/tasks` and `GET /v1/agent/tasks/{task_id}` — read task status, progress, and result.
- Pause, resume, and cancel endpoints for task control.

The default zero-key path uses the existing public web-search integration to collect up to three result snippets, then creates a local extractive summary. It does not require a Groq/OpenAI key or a browser-provider token. Firestore applies atomic limits of three research pages per user/day, eight per account/day, and 100 per month.

Optional full-page reads can use Cloudflare Browser Run or the legacy Browserless provider. Remote browser access is disabled unless explicitly enabled and a dedicated free-tier credential is configured. Browser reads are GET-only, block private destinations and redirects, do not use user cookies or logins, and cannot submit forms, upload files, purchase, post, or send messages. No paid fallback or overage is enabled.

The optional Groq planner enhancement uses a separate `AGENT_GROQ_API_KEY` and explicit free-tier confirmation; it never reuses the chat provider key. See `backend/AUTONOMOUS_AGENT_ARCHITECTURE.md` and `backend/.env.example` for the implementation and configuration details.
