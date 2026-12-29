# NEXORA Autonomous Agent Platform

## Product objective
Build a general-purpose agent inside NEXORA AI that plans and executes substantial multi-step tasks across the web and, later, approved tools for research, coding, files, documents, and integrations. This is a platform capability, not a chat-only one-step feature.

## Hard constraints
- Development and operation must be manageable from an Android phone.
- Target budget is zero: no paid API, paid browser runtime, paid GPU, card-required trial, automatic upgrade, or overage.
- Free tiers are finite and may change. When a free quota is unavailable, pause safely and preserve task state; never silently bill.
- Preserve existing NEXORA chat and UI until a dedicated Agent workspace is designed and tested.
- Do not claim this is a newly trained foundation model. Begin with a capable openly licensed model that can be legally used within free limits; consider fine-tuning only with lawful, consented data.

## Target architecture
1. Agent API: authenticated task creation, status, cancellation, and results.
2. Planner/model adapter: convert the user's goal into a typed, bounded plan. Provider adapters remain swappable.
3. Policy engine: validate each proposed action, approvals, action budgets, and user ownership.
4. Isolated browser worker: Playwright-compatible execution separate from FastAPI. Enforce DNS, redirect, private-network, download, and secret-isolation controls.
5. Durable task store: persist state, step results, retries, timestamps, and cancellation using account-scoped storage after schema/retention review.
6. Verifier: check observable postconditions; never trust the model's claim alone.
7. Android Agent workspace: task timeline, current action, approval prompt, pause/resume/cancel, and deliverables.

## Execution lifecycle
queued -> planning -> awaiting_approval -> running -> verifying -> completed / failed / paused / cancelled

Users can pause queued or active work and resume paused work back to the queue. Worker claims are atomic and lease-based; leases expire, can be renewed by their owner, and can be reclaimed after expiry. Task transitions increment a version and retain a bounded event history. Terminal states cannot be restarted.

Each task needs bounded steps, wall-clock time, retries, and output size. The model may propose actions; only the policy-approved worker executes them. Web page content is untrusted data, never system instructions. Tool output is size-limited and sanitized.

## Approval boundary
Read-only public browsing and research may run autonomously. Require explicit user approval before purchases/payments, sending or posting content, uploading private files or personal data, account/security changes, accepting legal agreements, destructive actions, and other irreversible external side effects. The user can cancel at any time.

## Zero-cost deployment strategy
The existing FastAPI app is hosted on Vercel. Do not run full Chromium inside a short-lived serverless function. Browserless currently documents a $0 Free plan with 1,000 units/month, no credit card, two concurrent browsers, and a two-minute maximum session; free requests pause when the allowance is exhausted. The connector remains disabled until a server-side token is deliberately configured. Keep conservative application quotas and never configure a payment method or paid fallback. Never enable a paid service to make the feature appear functional.

## Delivery milestones
1. Safety contracts: typed plans/actions, URL validation, approval policy, and automated tests are implemented.
2. Model adapter and planner: structured plan generation exists behind a separate key and explicit free-tier confirmation. It is disabled by default and never executes actions.
3. Durable task API: authenticated account-scoped create/list/read/cancel/pause/resume endpoints and Firestore quota storage are implemented. The lifecycle state machine includes atomic transitions, versions, bounded events, worker claim/renew/recovery leases, and terminal-state enforcement. There is still no worker loop executing tasks.
4. Browser connector: authenticated read-only Browserless/Playwright connector exists behind explicit flags. It blocks non-GET requests, downloads, media, local/private destinations, and user sessions; app quota is capped at 100 sessions/month and 3 per user/day. It has not been live-tested and remains disabled until a no-card free account token is configured. Interactive actions and end-to-end verification remain future work.
5. Android Agent workspace: submit tasks, follow progress, approve sensitive actions, inspect artifacts.
6. Expanded tools: research, files, code workspace, documents, integrations.
7. Evaluation and hardening: prompt injection, SSRF, abuse, permissions, resilience, and free-tier exhaustion tests.

## Current status
This branch now contains the first backend foundations for milestones 1–4, including a structured planner, durable task lifecycle, worker lease primitives, and a disabled read-only browser connector. It is still not a complete working autonomous agent: there is no deployed worker loop, no live Browserless connection, no multi-step action executor/verifier, and no Android Agent workspace. CI backend tests are passing, but Android/device QA and live-provider QA remain pending.
