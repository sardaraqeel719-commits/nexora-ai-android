# NEXORA AI backend deployment

The API is container-ready. It is not publicly deployed by this repository change; deployment requires an account at a hosting provider and private credentials.

## Container

Build with `backend/` as the Docker build context:

```sh
docker build -t nexora-ai-api ./backend
docker run --rm -p 8000:8000 \
  -v nexora-data:/data \
  -e OPENAI_API_KEY='YOUR_SERVER_SIDE_KEY' \
  -e AUTH_SECRET_KEY='GENERATE_A_UNIQUE_RANDOM_SECRET_AT_LEAST_32_CHARACTERS' \
  -e AUTH_DATABASE_PATH=/data/nexora.db \
  -e OPENAI_MODEL='YOUR_ENABLED_MODEL_ID' \
  nexora-ai-api
```

Use a persistent volume mounted at `/data`. Without persistent storage, SQLite accounts, subscriptions, usage, and conversations can be lost when a container is replaced.

## Required production environment

- `OPENAI_API_KEY`: secret OpenAI API key. Keep it only in the hosting provider's secret manager.
- `AUTH_SECRET_KEY`: unique random secret of at least 32 characters.
- `AUTH_DATABASE_PATH`: `/data/nexora.db` on persistent storage.
- `OPENAI_MODEL`: required exact model ID enabled for your API project; the backend intentionally has no guessed default.
- `FIREBASE_SERVICE_ACCOUNT_JSON`: backend-only Firebase service-account JSON secret (or configure Application Default Credentials); required to verify Firebase ID tokens.
- `FIREBASE_USE_FIRESTORE=true`: optional; enables Firestore conversation storage after Firebase credentials are configured.
- `PREMIUM_ADMIN_KEY`: optional server-only administrative secret; never put it in the Android app.

Set the host's health-check path to `/health`. After deployment, verify `GET /health`, account registration and email delivery, then Firebase email/password sign-up, email verification, `POST /v1/auth/firebase-session`, authenticated `POST /v1/chat`, and conversation sync.

## Android connection

Build the Android app with the deployed HTTPS origin (no trailing slash):

```sh
flutter build appbundle --release --dart-define=API_BASE_URL=https://YOUR_API_HOST
```

The current CI debug bundle intentionally builds without a production URL. It proves the Android source compiles; it does not mean a live backend has been deployed or connected.

## Before accepting public traffic

Use HTTPS, persistent backups, provider spending limits, account/IP rate limits, abuse monitoring, SMTP delivery monitoring, and an incident-response process. Do not expose SQLite over the network or commit real secrets.
