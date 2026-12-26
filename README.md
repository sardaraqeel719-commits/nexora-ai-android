# NEXORA AI

**Tagline:** Intelligence Without Limits.

NEXORA AI is an Android-first, Flutter-based all-in-one AI assistant.

## Current project status

The repository contains a Flutter starter UI, a chat screen/client, and an initial FastAPI backend gateway. The chat client can call the backend when `API_BASE_URL` is configured. A working AI response still requires a deployed/running backend and a valid server-side OpenAI API key.

The project is not yet production-ready. The app includes email/password registration and sign-in, email verification, password recovery, secure device token storage, account-scoped conversation sync, authenticated AI chat, per-account daily quotas, and a Plans & Usage dashboard. Free, Premium, and Pro entitlements exist on the backend, but paid purchases are not enabled. See `backend/BILLING_SETUP.md` for the Google Play Billing implementation plan and current release blockers.

## Run the Flutter app

1. Install Flutter.
2. Run `flutter pub get`.
3. Configure the backend URL at build time, for example:
   `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000`
4. For a physical Android phone, use the backend computer's reachable LAN address during local development. For production, use an HTTPS API URL.

## Run the backend

See [backend/README.md](backend/README.md). The backend reads `OPENAI_API_KEY` from a server-side environment file and calls the OpenAI Responses API. Never place this key in Flutter/Dart code or commit a real `.env` file.

## Account setup

The mobile account screens use the same `API_BASE_URL` build-time setting as chat. The backend must be deployed with a persistent database path and unique `AUTH_SECRET_KEY` before registration or sign-in can work. See [backend/README.md](backend/README.md) for server configuration. Session tokens are stored using Android secure storage; never place server secrets in the app.

## Technology

- Flutter / Dart
- FastAPI / Python
- OpenAI Responses API

## Planned roadmap

- AI chat and conversation history
- Multilingual conversations and translation
- Voice input and spoken responses
- Image understanding and image generation
- PDF and document understanding
- Writing, summaries, and email assistance
- Study and coding assistance
- Web research and search
- Reminders and personal productivity tools
- Audio transcription and summarization
- User-controlled personalization and memory
- Secure accounts, usage quotas, and subscription plans
- Google Play subscription purchases (integration pending)

## Security before public launch

Configure HTTPS, persistent backups, provider spending limits, account/IP rate limits, abuse monitoring, and operational monitoring before exposing the backend publicly. Configure provider spending limits and monitor usage.


## Android platform

The initial Android source scaffold now uses application ID `com.nexoraai.app` and includes the Flutter Kotlin entry point, Gradle Kotlin DSL configuration, and Google Play Billing Flutter dependency. The scaffold still needs the Flutter-generated Gradle wrapper scripts/JAR and an actual Android build verification before it can be considered release-ready. See `android/README.md` and `backend/BILLING_SETUP.md`.


## Backend deployment

The API container build and secure deployment instructions are in [backend/DEPLOYMENT.md](backend/DEPLOYMENT.md). A live deployment still requires a hosting provider, persistent storage, and private API/SMTP secrets.
