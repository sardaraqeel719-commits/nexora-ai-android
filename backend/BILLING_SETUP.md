# Google Play Billing integration checklist

NEXORA AI sells digital AI features inside an Android app. For a Google Play-distributed release, use Google Play Billing unless the app is eligible for and enrolled in a specific alternative-billing program. Do not add direct Easypaisa, JazzCash, card, or website checkout links to the in-app digital subscription flow without confirming current Play policy eligibility for the target market.

## Current implementation status

- The backend exposes Free, Premium, and Pro plan metadata.
- The backend can grant time-limited test entitlements through `POST /v1/admin/subscriptions`. This is an internal test mechanism only.
- `GET /v1/subscription` and `GET /v1/usage` report the current entitlement and daily allowance.
- Purchases are not enabled. The app must not claim a customer has paid or activate a paid plan based only on a client-provided value.
- No product IDs, Play Console products, Android application ID, service account, or Play Developer API access have been configured in this repository yet.

## Required Play Console setup

1. Generate and commit the Flutter Android platform project; choose and permanently confirm the Android application ID.
2. Create the app in Google Play Console and enable Play Billing.
3. Create subscription products and base plans for Premium and Pro. Product IDs must be stable and match the backend allowlist.
4. Configure the Google Play Developer API and grant the backend service account the required Play Console permissions.
5. Store the service-account credentials in the hosting provider's secret manager. Never put them in Flutter assets, source control, or client configuration.
6. Configure Real-time Developer Notifications (RTDN) through Google Cloud Pub/Sub so renewals, cancellations, grace periods, account holds, and revocations update entitlements.
7. Configure Play license testers and test purchases using an internal testing track before production.

## Required secure purchase flow

1. Flutter loads subscription products from Google Play using the official `in_app_purchase` plugin.
2. The user starts the purchase through Google Play's billing UI.
3. The app sends the product ID and purchase token to the authenticated backend.
4. The backend verifies the token with Google Play Developer API `purchases.subscriptionsv2.get`, checks the product allowlist, active subscription state, expiry, and account association, and rejects duplicate tokens.
5. Only after successful verification does the backend create/update the user's subscription entitlement.
6. The backend acknowledges a valid new subscription purchase using the Google Play Developer API.
7. RTDN events trigger a fresh lookup with `subscriptionsv2.get`; the backend updates or revokes access based on Google's current state.
8. The client refreshes `GET /v1/subscription`. The client must never grant entitlements itself.

## Release blockers

- Android platform folder and application ID are absent from the current repository.
- Product IDs and regional prices must be created in Play Console; do not hardcode guessed prices.
- Google Play Developer API access and service-account credentials must be configured by the app owner.
- Backend purchase verification, token deduplication, acknowledgement, RTDN processing, and automated lifecycle tests must be implemented before accepting payments.
- Current admin entitlement grants must remain server-only and must never be exposed to the Android app.

References:
- https://developer.android.com/google/play/billing
- https://developer.android.com/google/play/billing/lifecycle/subscriptions
- https://developer.android.com/google/play/billing/security
- https://pub.dev/packages/in_app_purchase
