# Universal Payment & In-App Purchase Architecture (`rexone-core`)

## 1. Summary

RexOne implements a unified payment system across three providers plus free local products, backed by a single catalog and transactional domain model:

1. **Stripe**: Web checkout sessions, recurring customer subscriptions, card payments, promo coupons, and bidirectional webhooks (`POST /webhooks/stripe`).
2. **Google Play Store**: Android one-time and recurring in-app purchases verified server-side against Google Play Developer API v3 (`purchases.products.get` and `purchases.subscriptionsv2.get`), plus Real-Time Developer Notifications via Pub/Sub OIDC webhooks (`POST /webhooks/google_play`).
3. **Apple App Store**: iOS one-time and auto-renewable subscriptions verified server-side via Apple `x5c` certificate chain + ES256 JWS signature validation (with optional App Store Server API cross-verification), plus App Store Server Notifications V2 webhooks (`POST /webhooks/app_store`).
4. **Free Products**: Zero-cost tiers (`unit_amount: 0`, `stripe_price_id: nil`) that grant immediate lifetime entitlements via `AccessService.grant` without external checkout calls.

All transactions resolve to the same domain entities:
- Purchases: [`Payment::Purchase`](app/models/payment/purchase.rb)
- Subscriptions: [`Payment::Subscription`](app/models/payment/subscription.rb)
- Entitlements: [`Access`](app/models/access.rb) via [`AccessService.grant`](app/services/access_service.rb) and [`AccessService.revoke`](app/services/access_service.rb)

---

## 2. Architecture & Provider Boundary

Payment integrations live under `app/services/payment/` behind `Payment::Providers::Client` (Law C5):

```text
app/services/payment/
├── iap_service.rb               # Unified IAP verification, SKU resolution, and guardrails
└── providers/
    ├── base.rb                  # Abstract provider interface (Payment::Providers::Base)
    ├── client.rb                # Provider multiplexer & product catalog router
    ├── error.rb                 # Provider error hierarchy (Error, Error::Signature, Error::Transient, Error::Verification)
    ├── stripe.rb                # Stripe checkout, catalog sync, subscriptions & webhooks
    ├── google_play.rb           # Google Play Developer API v3 verification & RTDN webhooks
    └── app_store.rb             # Apple StoreKit 2 JWS / Server API verification & V2 webhooks
```

### 2.1. Channel Routing (`Payment::Providers::Client`)

Product creation and updates route on the request parameter `enable_stripe` (there is no `available_on_stripe` DB column or serialized JSON field; clients inspect `stripe_price_id` and `supported_providers`, symmetrical with `google_play_product_id` and `app_store_product_id`):
- **Free Products (`unit_amount == 0`)**: Persisted locally with `stripe_product_id: nil`, `stripe_price_id: nil`, and `interval: nil`.
- **Stripe-Only Products (`enable_stripe: true`, no store SKUs)**: Created and synced with Stripe Product/Price APIs. Stripe minimum charge limits apply.
- **Google-Play-Only / App-Store-Only Products (`enable_stripe: false` + store SKU)**: Persisted locally without Stripe API calls or Stripe minimum charge limits, enabling per-store pricing.
- **Hybrid / Omnichannel Products (`enable_stripe: true` + one or both store SKUs)**: Synced with Stripe Product/Price APIs while storing `google_play_product_id` and/or `app_store_product_id` (and mirroring SKUs into Stripe product metadata).
- **Dynamic Channel Toggling**: Passing `enable_stripe: true` on a non-Stripe product attaches a Stripe product/price; passing `enable_stripe: false` (when at least one other channel remains configured) deactivates the Stripe product/price and clears `stripe_product_id` and `stripe_price_id`.

All blank string values for `stripe_product_id`, `stripe_price_id`, `google_play_product_id`, and `app_store_product_id` are normalized to `nil` in `Payment::Product` so empty inputs never collide on PostgreSQL unique indexes.

---

## 3. Database Schema & Store Catalog

| Table | Column | Type | Nullable | Description |
| :--- | :--- | :--- | :---: | :--- |
| `payment_products` | `consumable` | `boolean` | No | Repeatable consumable flag for mobile IAP clients (default `false`) |
| `payment_products` | `stripe_product_id` | `string` | Yes | Stripe product identifier (`prod_...`, unique) |
| `payment_products` | `stripe_price_id` | `string` | Yes | Stripe price identifier (`price_...`, unique) |
| `payment_products` | `google_play_product_id` | `string` | Yes | Google Play SKU (unique) |
| `payment_products` | `app_store_product_id` | `string` | Yes | Apple App Store SKU (unique) |
| `payment_purchases` | `provider` | `string` | No | Provider name (`stripe`, `google_play`, `app_store`) |
| `payment_purchases` | `provider_payment_id` | `string` | No | External transaction / order / PaymentIntent ID (unique) |
| `payment_subscriptions` | `provider` | `string` | No | Provider name (`stripe`, `google_play`, `app_store`) |
| `payment_subscriptions` | `provider_subscription_id` | `string` | No | External subscription ID (`sub_...`, Apple `originalTransactionId`, or Google base order ID, unique) |
| `payment_webhook_events` | `provider` | `string` | No | Provider name (`stripe`, `google_play`, `app_store`) |
| `payment_webhook_events` | `provider_event_id` | `string` | No | External event ID (`evt_...`, Apple `notificationUUID`, or Pub/Sub `messageId`, unique) |

### 3.1. Database Financial Constraints & Model Invariants

PostgreSQL check constraints and unique indexes back model validations across all payment tables:
- `payment_products`: `unit_amount >= 0` (`chk_payment_products_non_negative_unit_amount`).
- `payment_purchases`: `unit_amount >= 0 AND COALESCE(amount_received, 0) >= 0 AND COALESCE(amount_capturable, 0) >= 0` (`chk_payment_purchases_non_negative_amounts`).
- `payment_subscriptions`: `unit_amount >= 0 AND quantity > 0 AND interval_count > 0` (`chk_payment_subscriptions_positive_billing_fields`), plus model validation requiring `current_period_end >= current_period_start`.
- `coupons`: `amount > 0 AND used_count >= 0 AND COALESCE(max_usage, 0) >= 0 AND COALESCE(max_usage_per_user, 0) >= 0` (`chk_coupons_valid_amounts_and_limits`).
- `user_coupons`: unique redemption key on `(coupon_id, payment_id, payment_type)` (`index_user_coupons_on_coupon_and_payment`) and check constraint `discount_amount >= 0 AND original_amount >= 0 AND final_amount >= 0 AND discount_amount <= original_amount AND final_amount = original_amount - discount_amount` (`chk_user_coupons_valid_discount_arithmetic`).

All five payment models normalize `currency` via `MoneyService.normalize_currency` and validate integer minor units.

---

## 4. Configuration & Runtime Public Flags

### 4.1. Server Environment Credentials (`.env`)

Configured via `AppConfig` (`config/app_config.rb`):
- **Apple App Store**: `APPLE_APP_STORE_BUNDLE_ID`, `APPLE_APP_STORE_ISSUER_ID`, `APPLE_APP_STORE_KEY_ID`, `APPLE_APP_STORE_PRIVATE_KEY`, `APPLE_APP_STORE_ENVIRONMENT` (`Production` or `Sandbox`).
- **Google Play**: `GOOGLE_PLAY_PACKAGE_NAME`, `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` (JSON string or path to key file), `GOOGLE_PLAY_PUBSUB_AUDIENCE`, `GOOGLE_PLAY_PUBSUB_SERVICE_ACCOUNT_EMAIL`.

### 4.2. Runtime Public Settings (`GET /v1/settings/public`)

Mobile clients enable or disable native store checkout at runtime without app rebuilds via `SettingConstants::Keys`:
- `payment.iap_ios_enabled` (boolean, default `false`, `is_public: true`): When `true`, iOS clients are strictly Apple App Store IAP only, and `POST /v1/payment/session` rejects paid iOS checkout requests with HTTP 422 (`payment.checkout.iap_required_on_platform`).
- `payment.iap_android_enabled` (boolean, default `false`, `is_public: true`): When `true`, Android clients are strictly Google Play IAP only, and `POST /v1/payment/session` rejects paid Android checkout requests with HTTP 422 (`payment.checkout.iap_required_on_platform`).

Web clients always use Stripe and are unaffected by mobile IAP flags. Free products and 100%-discounted free one-time grants remain allowed on all platforms.

### 4.3. Canonical Money & Currency Math (`MoneyService`)

All currency decimals, subunit names (`subunit_name_for`), safe decimal parsing (`to_decimal`), strict whole-number minor-unit parsing (`parse_strict_minor`), exact decimal conversion (`minor_to_decimal`), minor/major conversions, Google Play micros (`from_micros`), Google Play units/nanos (`from_units_and_nanos`), Apple App Store milliunits (`from_milliunits`), Stripe minimum charge limits (`STRIPE_MINIMUM_LIMITS`, `STRIPE_DEFAULT_MINIMUM`, `stripe_minimum_limits`, `stripe_default_minimum`, `stripe_minimum_minor`, `below_stripe_minimum?`), percentage discounts, and minor/major formatted price strings (`format`, `format_major`) route exclusively through `MoneyService` (`app/services/money_service.rb`). Zero-decimal currencies (including `mmk` and `jpy`), 2-decimal currencies (`usd`, `sgd`, `eur`, `gbp`), and 3-decimal currencies (`kwd`, `bhd`, `jod`, `omr`, `tnd`) are computed with `BigDecimal` using explicit `BigDecimal::ROUND_HALF_UP` rounding and reject `NaN`/`Infinity` safely.

---

## 5. API Endpoints

### 5.1. Client Endpoints (`/v1/payment`)

| Method | Endpoint | Description |
| :--- | :--- | :--- |
| `GET` | `/v1/payment/products` | Lists active products. Supports `?search=`, `?recurring=true\|false`, and `?provider=stripe\|google_play\|app_store\|in_app` (single or comma-separated list). |
| `GET` | `/v1/payment/products/:id` | Returns a single product including `stripe_price_id`, `consumable`, store SKUs, and `supported_providers`. |
| `POST` | `/v1/payment/session` | Creates a Stripe Checkout session (or grants instant access for free / 100%-discounted one-time products inside a single user-locked transaction with `unit_amount: 0` / `amount_received: 0`, rolling back completely if coupon limits are exhausted). Fails closed with `422` (`payment.coupons.sync_failed`) if a requested Stripe coupon cannot be synced. Returns `422` if the user already has an active or trialing recurring subscription across any provider, if OS IAP enforcement is active on `ios`/`android` for paid products, or if a paid product has no `stripe_price_id` (`available_on_stripe? == false`). |
| `GET` | `/v1/payment/session/:session_id` | Inspects and reconciles a Stripe Checkout session owned by the authenticated user. Returns `404` without triggering fulfillment when the session belongs to another user (`metadata.user_id` and `stripe_customer_id` ownership check). |
| `POST` | `/v1/payment/verify` | Verifies an Apple App Store or Google Play purchase/subscription server-side and grants access without overwriting or shortening active cross-provider Web Stripe entitlements. |
| `GET` | `/v1/payment/subscriptions` | Lists current user subscriptions across all providers (`stripe`, `app_store`, `google_play`) with `provider`, `provider_label`, `cancelable`, formatted `price`, `current_period_end`, and product metadata so mobile apps display active Web Stripe plans accurately. |
| `POST` | `/v1/payment/subscriptions/:id/cancel` | Schedules end-of-period cancellation for Stripe subscriptions. Rejects store-managed IAP subscriptions with `422`. |
| `POST` | `/v1/payment/subscriptions/:id/resume` | Resumes a scheduled Stripe cancellation. Rejects store-managed IAP subscriptions with `422`. |
| `GET` | `/v1/payment/purchases` | Lists current user one-time purchases. |
| `POST` | `/v1/payment/coupons/validate` | Validates promo/referral coupon codes for Stripe checkout. |

#### Payload: `POST /v1/payment/verify`

```json
{
  "provider": "app_store",
  "product_id": "81ab5c7b-2677-451a-adb5-763985260086",
  "store_product_id": "com.example.app.pro.monthly",
  "receipt_data": "eyJhbGciOiJFUzI1NiIsIng1YyI6WyIuLi4iXX0...",
  "purchase_token": "opaque_google_play_token",
  "transaction_id": "2000000123456789",
  "package_name": "com.example.app"
}
```

- `provider` must be `google_play` or `app_store` (`PaymentConstants::Provider::IN_APP`).
- Either `product_id` (UUID) or `store_product_id` (store SKU) must be provided. Restore Purchases flows pass `store_product_id` when no local checkout UUID is active.
- Custom Stripe coupons (`coupon_code`) are rejected with `422` on IAP verification; use native App Store / Play Store promotional offers instead.
- Verified store price and currency returned by Apple/Google APIs are persisted on `Payment::Purchase` and `Payment::Subscription` (falling back to product price only when omitted by the store).

### 5.2. Admin Endpoints (`/v1/admin/payment`)

| Method | Endpoint | Description |
| :--- | :--- | :--- |
| `GET` | `/v1/admin/payment/products` | Lists products (supports `?provider=`, `?search=`, `?discarded=true`, sorting, pagination, and `meta.config.providers`). |
| `POST` | `/v1/admin/payment/products` | Creates a Stripe-only, Play-only, App-Store-only, Hybrid, or Free product (`enable_stripe`, `consumable`, `google_play_product_id`, `app_store_product_id`). |
| `PUT` | `/v1/admin/payment/products/:id` | Updates product details, store SKUs, `consumable`, or toggles Stripe via `enable_stripe`. |
| `POST` | `/v1/admin/payment/products/:id/discard` | Soft-deletes product and deactivates Stripe entries when enabled on Stripe. |
| `POST` | `/v1/admin/payment/products/:id/undiscard` | Restores soft-deleted product and reactivates Stripe entries when enabled on Stripe. |

---

## 6. Inbound Webhooks & Unified Lifecycle

All three providers persist verified events to `payment_webhook_events` and process them asynchronously via `Payment::ProcessWebhookJob` on the `:payments` queue (`Payment::Providers::Client.process_webhook(webhook_event.payload, provider: webhook_event.provider)`):

| Endpoint | Authentication / Verification | Lifecycle Handling |
| :--- | :--- | :--- |
| `POST /webhooks/stripe` | `Stripe-Signature` HMAC header | Checkout completion (`checkout.session.completed`, `checkout.session.async_payment_succeeded`), full & partial refunds (`charge.refunded`), disputes (`charge.dispute.created`), subscription create/update/delete, invoice/payment failures (with out-of-order guard protecting succeeded purchases), product/price/coupon sync. |
| `POST /webhooks/app_store` | Apple Server Notifications V2 JWS (`x5c` certificate chain anchored to Apple Root CA + ES256 signature + `bundleId` check) | `SUBSCRIBED`, `DID_RENEW`, `OFFER_REDEEMED`, `RENEWAL_EXTENDED`, `DID_CHANGE_RENEWAL_STATUS` (auto-renew off/on), `EXPIRED`, `DID_FAIL_TO_RENEW` (grace period & past due), `GRACE_PERIOD_EXPIRED`, `REFUND`, `REVOKE`, `TEST`. |
| `POST /webhooks/google_play` | Google Cloud Pub/Sub OIDC Bearer JWT verified against Google JWKS (`iss`, `aud`, `email_verified`, optional service account email) + `packageName` check + Google Play Developer API v3 state lookup | `SUBSCRIPTION_PURCHASED`, `SUBSCRIPTION_RENEWED`, `SUBSCRIPTION_RECOVERED`, `SUBSCRIPTION_RESTARTED`, `SUBSCRIPTION_DEFERRED`, `SUBSCRIPTION_CANCELED`, `SUBSCRIPTION_EXPIRED`, `SUBSCRIPTION_REVOKED`, `SUBSCRIPTION_ON_HOLD`, `SUBSCRIPTION_IN_GRACE_PERIOD`, `SUBSCRIPTION_PAUSED`, `ONE_TIME_PRODUCT_PURCHASED`, `ONE_TIME_PRODUCT_CANCELED`, `TEST`. |

All subscription and purchase state transitions acquire `user.lock!` before locking payment rows inside a single database transaction (with single `ActiveRecord::RecordNotUnique` retry), verify account ownership, prevent re-promotion of refunded purchases, revoke entitlements through `AccessService.revoke_if_unentitled` so concurrent active subscriptions or unrefunded purchases remain protected, and dispatch unified `NotificationService::Center` alerts (`payment_success`, `subscription_created`, `subscription_canceled`, `subscription_resumed`, `payment_failed`) after commit. Analytics revenue aggregation (`AnalyticsService::Overview`) sums net collected purchase amounts (`COALESCE(amount_received, 0)` for partially refunded purchases, `unit_amount` for unrefunded succeeded purchases) so 100%-off coupons, full refunds, and partial refunds reconcile accurately.
