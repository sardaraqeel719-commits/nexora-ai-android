# NEXORA AI Backend

FastAPI gateway that keeps the OpenAI API key on the server.

## Run locally

1. Install Python 3.10 or newer.
2. From the repository root, run: `pip install -r backend/requirements.txt`
3. Copy `backend/.env.example` to `backend/.env`.
4. Add your real key to `backend/.env` as `OPENAI_API_KEY=...`.
5. Start: `uvicorn main:app --app-dir backend --host 0.0.0.0 --port 8000`

Health check: `GET /health`

Chat endpoint: `POST /v1/chat`

Request body: `{"message":"Hello, NEXORA AI"}`

Response body: `{"reply":"Hello! How can I help?"}`

## Before public launch

- Keep the real `.env` private and never put API keys in the Android app.
- Add authentication, per-user rate limits, usage limits, and abuse monitoring.
- Use HTTPS in production and restrict CORS if a web client is added.
- Configure provider spending limits and monitor usage.

This starter does not yet include user accounts, persistent chat history, or production-grade abuse protection.
