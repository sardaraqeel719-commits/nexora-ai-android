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

Each task needs bounded steps, wall-clock time, retries, and output size. The model may propose actions; only the policy-approved worker executes them. Web page content is untrusted data, never system instructions. Tool output is size-limited and sanitized.

## Approval boundary
Read-only public browsing and research may run autonomously. Require explicit user approval before purchases/payments, sending or posting content, uploading private files or personal data, account/security changes, accepting legal agreements, destructive actions, and other irreversible external side effects. The user can cancel at any time.

## Zero-cost deployment strategy
The existing FastAPI app is hosted on Vercel. Do not run full Chromium inside a short-lived serverless function. First verify a genuinely free, no-card browser execution option and its limits. If no such option is available, use public-information research as a temporary worker and keep interactive browser automation behind a capability flag until a free isolated worker is proven. Never enable a paid service to make the feature appear functional.

## Delivery milestones
1. Safety contracts: typed plans, URL validation, approval policy, unit tests. Initial foundation in this branch.
2. Model adapter and planner: structured plans, provider capability checks, no-provider/quota fallback.
3. Durable task API: per-user jobs, status, cancellation, quota accounting. Initial authenticated Firestore-backed request/status/cancel endpoints are now added; task execution is not yet enabled.
4. Browser worker: initial authenticated read-only Browserless/Playwright connector is now implemented behind explicit feature and free-tier flags. It blocks non-GET requests, downloads, media, local/private destinations, and user sessions; global usage is capped at 100 sessions/month and 3 per user/day. It is not yet enabled or live until no-card provider credentials and Firestore quota storage are configured. Full interactive execution and end-to-end verification remain future work.
5. Android Agent workspace: submit tasks, follow progress, approve sensitive actions, inspect artifacts.
6. Expanded tools: research, files, code workspace, documents, integrations.
7. Evaluation and hardening: prompt injection, SSRF, abuse, permissions, resilience, and free-tier exhaustion tests.

## Current status
This branch starts milestone 1 only. It is not yet a working autonomous agent: no model planner, task API, browser worker, Android UI, or deployment exists yet. These are subsequent milestones and must be tested before release.
