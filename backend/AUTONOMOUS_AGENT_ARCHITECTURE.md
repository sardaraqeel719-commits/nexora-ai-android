# NEXORA Autonomous Agent Platform

## Product objective
Build a general-purpose agent inside NEXORA AI that plans and executes substantial multi-step tasks across the web and, later, approved tools for research, coding, files, documents, and integrations. This is a platform capability, not a chat-only one-step feature.

## Hard constraints
- Development and operation must be manageable from an Android phone.
- Target budget is zero: no paid API, paid browser runtime, paid GPU, card-required trial, automatic upgrade, or overage.
- Free tiers are finite and may change. When a free quota is unavailable, pause safely and preserve task state; never silently bill.
- Preserve existing NEXORA chat, login, and UI; expose the Agent through a separate Tools workspace.
- Do not claim this is a newly trained foundation model. Begin with a capable openly licensed model that can be legally used within free limits; consider fine-tuning only with lawful, consented data.

## Target architecture
1. Agent API: authenticated task creation, status, cancellation, and results.
2. Planner/model adapter: convert the user's goal into a typed, bounded plan. Provider adapters remain swappable.
3. Policy engine: validate each proposed action, approvals, action budgets, and user ownership.
4. Isolated read-only web access: use bounded public-search snippets by default with no API key; optionally use a remote Playwright-compatible browser for full page reads. Enforce DNS, redirect, private-network, download, and secret-isolation controls.
5. Durable task store: persist state, step results, retries, timestamps, and cancellation using account-scoped storage after schema/retention review.
6. Verifier: check observable postconditions; never trust the model's claim alone.
7. Android Agent workspace: task timeline, current action, approval prompt, pause/resume/cancel, and deliverables.

## Execution lifecycle
queued -> planning -> awaiting_approval -> running -> verifying -> completed / failed / paused / cancelled

The current API supports pausing queued tasks and resuming paused tasks back to the queue. Pausing active work is intentionally not exposed until durable workflow pause hooks exist. Worker claims are atomic and lease-based; leases expire, can be renewed by their owner, and can be reclaimed after expiry. Task transitions increment a version and retain a bounded event history. Terminal states cannot be restarted.

Each task needs bounded steps, wall-clock time, retries, and output size. The model may propose actions; only the policy-approved worker executes them. Web page content is untrusted data, never system instructions. Tool output is size-limited and sanitized.

## Approval boundary
Read-only public browsing and research may run autonomously. Require explicit user approval before purchases/payments, sending or posting content, uploading private files or personal data, account/security changes, accepting legal agreements, destructive actions, and other irreversible external side effects. The user can cancel at any time.

## Zero-cost deployment strategy
The existing FastAPI app is hosted on Vercel. Do not run full Chromium inside a short-lived serverless function. The preferred optional provider is Cloudflare Browser Run over its documented CDP endpoint, using a dedicated API token with Browser Run - Edit permission. Cloudflare Workers Free currently includes 10 browser minutes/day, three concurrent browser sessions, and a 60-second browser timeout; usage beyond the free allowance is not available on Workers Free. Keep the connector disabled until a separate server-side token is configured and the account is confirmed to remain on Workers Free. Application quotas reserve at most eight 60-second sessions per Cloudflare account per UTC day (eight minutes), three per user/day, and 100 total per month, leaving a safety buffer under the ten-minute daily free allowance. The backend must enforce these limits atomically in Firestore. No payment method or paid fallback may be configured. Browserless remains an optional legacy provider, not a prerequisite.

## Delivery milestones
1. Safety contracts: typed plans/actions, URL validation, approval policy, and automated tests are implemented.
2. Model adapter and planner: a keyless local public-search planner and extractive summarizer are available by default. A separate Groq free-tier model is an optional enhancement, gated by a dedicated key and explicit free-tier confirmation; the chat key is never reused.
3. Durable task API: authenticated account-scoped create/list/read/cancel/pause/resume endpoints and Firestore quota storage are implemented. The lifecycle state machine includes atomic transitions, versions, bounded events, worker claim/renew/recovery leases, and terminal-state enforcement. A Vercel durable workflow entrypoint is implemented for bounded read-only research, but deployment and live execution have not yet been verified.
4. Browser connector: keyless public-search snippet execution is available as a bounded fallback, with Firestore quotas of 3 pages/user/day, 8 pages/account/day, and 100/month. Optional Cloudflare Browser Run and legacy Browserless connectors provide full-page reads when separately configured; they block non-GET requests, downloads, media, private destinations, redirect chains, and user sessions. Interactive actions and end-to-end verification remain future work.
5. Android Agent workspace: an initial separate Tools screen and authenticated API client now support plan preview, task creation, task listing, status/progress/results, and available queued-task controls. Approval UI and live execution remain future work.
6. Expanded tools: research, files, code workspace, documents, integrations.
7. Evaluation and hardening: prompt injection, SSRF, abuse, permissions, resilience, and free-tier exhaustion tests.

## Current status
This branch contains the backend foundations for milestones 1–4 and an initial Android Agent workspace/API client. The workspace is not yet live-verified. It is still not a complete working autonomous agent: the Browserless provider is not configured, the optional Groq enhancement and remote Browser Run connector are not configured in the preview environment, the latest branch could not be redeployed because Vercel's free API deployment quota is exhausted for 24 hours, and physical Android/device QA remains pending. The local planner can now use public search snippets without model or browser credentials, subject to Firestore quotas. The authenticated plan-preview route is registered in the current preview deployment; GET returns 405 with Allow: POST, not 404. The latest backend CI now passes 158 tests, including local planner fallback, plan-preview routing, redirect blocking, and Cloudflare endpoint validation; the current APK build is still running. Backend CI has passed on earlier branch commits; the current combined backend/Flutter CI run is pending.
