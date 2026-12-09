# 🏛️ RexOne - Administrator & User Manual

> **The Authoritative Operational & Client Guide** for System Administrators, Domain Operators, and End Users across Web and Mobile.

---

## 📋 Table of Contents

1. [Part I: Administrator Manual (Control Center `/admin`)](#part-i-administrator-manual-control-center-admin)
   - [1.1 Accessing the Control Center & RBAC Governance](#11-accessing-the-control-center--rbac-governance)
   - [1.2 Analytics & Telemetry Overview (`/admin/analytics`)](#12-analytics--telemetry-overview-adminanalytics)
   - [1.3 Commerce, Products, Coupons & Entitlements](#13-commerce-products-coupons--entitlements)
   - [1.4 IAM: Users & Roles Management (`/admin/users`, `/admin/roles`)](#14-iam-users--roles-management-adminusers-adminroles)
   - [1.5 Asset Control Center & Garage S3 (`/admin/assets`)](#15-asset-control-center--garage-s3-adminassets)
   - [1.6 AI Profiles & Execution Audit Runs (`/admin/ai/*`)](#16-ai-profiles--execution-audit-runs-adminai)
   - [1.7 Communication, Support & Observability](#17-communication-support--observability)
   - [1.8 Client Version Management & Store Review Bypass (`/admin/versions`)](#18-client-version-management--store-review-bypass-adminversions)
   - [1.9 Control Center Settings (`/admin/settings`)](#19-control-center-settings-adminsettings)
2. [Part II: User Manual (Web & Mobile Client)](#part-ii-user-manual-web--mobile-client)
   - [2.1 Authentication & Account Security](#21-authentication--account-security)
   - [2.2 Home Dashboard & Anapana Sanctuary](#22-home-dashboard--anapana-sanctuary)
   - [2.3 AI Workspace & Voice Interaction (`/ai`)](#23-ai-workspace--voice-interaction-ai)
   - [2.4 Subscriptions, Payments & Promo Coupons (`/payment`)](#24-subscriptions-payments--promo-coupons-payment)
   - [2.5 User Profile, Preferences & Notifications (`/profile`)](#25-user-profile-preferences--notifications-profile)

---

# Part I: Administrator Manual (Control Center `/admin`)

## 1.1 Accessing the Control Center & RBAC Governance

1. **Entry Route (`/admin`)**:
   - Sign in with an account assigned `super_admin`, `admin`, or any specialized `*_admin` role.
   - Navigating to **`/admin`** automatically verifies your administrative role (`AdminRootRoute`) and redirects you to the first module you have permission to read (or `/admin/settings` if no read modules are assigned).
2. **Granular Action Gating (`AdminRootRoute` & `usePermissions`)**:
   - Every route and CUD button is gated by four canonical actions: `read`, `create`, `update`, and `delete`.
   - Soft-deleted records move to each module's **Recycle Bin (`/bin`)**, where authorized administrators (`delete` permission) can restore (`undiscard`) or permanently purge (`destroy`) them.
3. **Real-Time IAM Session Enforcement**:
   - When an administrator modifies a user's roles or a role's permissions, Core immediately revokes active JWT sessions for affected users and dispatches a real-time WebSocket notification so updated permissions take effect cleanly on re-authentication.

---

## 1.2 Analytics & Telemetry Overview (`/admin/analytics`)

- Inspect platform-wide KPIs across selectable time windows, including user growth, active subscriptions, revenue velocity, AI token consumption, storage utilization, and server health metrics.

---

## 1.3 Commerce, Products, Coupons & Entitlements

1. **Products (`/admin/products`)**:
   - Create and manage one-time or recurring subscription products synchronized with Stripe, Apple App Store, and Google Play Billing.
2. **Purchases & Subscriptions (`/admin/purchases`, `/admin/subscriptions`)**:
   - Audit completed checkout transactions, active/canceled subscription lifecycles, renewal timestamps, and payment provider references.
3. **Coupons & User Coupons (`/admin/coupons`, `/admin/user-coupons`)**:
   - Create **Single Coupons** (custom uppercase code) or **Batch Coupons** (up to 100 unique codes with a custom prefix and one-click CSV export).
   - Configure percentage or fixed discounts, 100% free instant-entitlement coupons, redemption limits, and expiration windows.
4. **Access Entitlements (`/admin/accesses`)**:
   - Inspect, manually grant, or adjust user product entitlements and expiration dates.

---

## 1.4 IAM: Users & Roles Management (`/admin/users`, `/admin/roles`)

1. **Users (`/admin/users`)**:
   - Search and filter users by confirmation status, role, or activity.
   - Create new users, edit profile details, assign/revoke IAM roles, or soft-delete (`discard`) accounts to `/admin/users/bin`.
2. **Roles (`/admin/roles` - Super Admin Only)**:
   - Define custom roles (`*_admin`) and toggle granular `read`, `create`, `update`, and `delete` permissions across all domain resources.

---

## 1.5 Asset Control Center & Garage S3 (`/admin/assets`)

1. **Storage Telemetry**:
   - Monitor live VPS disk capacity and self-hosted Garage S3 bucket usage at the top of `/admin/assets`.
2. **Uploading & Managing Assets (`/admin/assets/create`)**:
   - Upload images, audio tracks, videos, or documents using pre-signed S3 tickets (`storage_key`).
   - Trigger background FFmpeg video/image compression, regenerate or upload custom thumbnails, and attach `.srt` / `.vtt` subtitle tracks (`Upload Subtitle`) directly to audio/video assets.

---

## 1.6 AI Profiles & Execution Audit Runs (`/admin/ai/*`)

1. **AI Profiles (`/admin/ai/profiles`)**:
   - Configure LLM assistant personas, provider/model bindings (DeepSeek, Gemini), system prompts, temperature, and token limits.
   - Trigger **Sync Prices** to keep model token pricing up to date.
2. **AI Runs (`/admin/ai/runs`)**:
   - Audit every LLM execution with prompt/completion token counts, latency, execution status, and calculated USD cost.

---

## 1.7 Communication, Support & Observability

1. **Notifications & User Notifications (`/admin/notifications`)**:
   - Manage reusable notification templates and dispatch targeted or broadcast notifications across in-app WebSockets, OneSignal push, and email.
2. **Chat Rooms & Messages (`/admin/chat/rooms`, `/admin/chat/messages`)**:
   - Inspect and moderate AI/user chat rooms and message histories.
3. **Feedback (`/admin/feedback`)**:
   - Review user-submitted feedback and support inquiries.
4. **Client Logs (`/admin/logs`)**:
   - Inspect structured frontend/mobile exception logs, stack traces, and device metadata; mark issues as resolved or unresolved.

---

## 1.8 Client Version Management & Store Review Bypass (`/admin/versions`)

- Register iOS and Android semantic versions (`version`), configure skippable or mandatory (`force_update`) upgrade prompts, and toggle `payment_enabled` to control App Store / Google Play review bypass behavior remotely.

---

## 1.9 Control Center Settings (`/admin/settings`)

Click **Settings** (gear icon) at the bottom of the Admin left sidebar to manage:
1. **Administrator Session**: View your active identity, email, and assigned IAM role badges, return to the public **User View** (`/home`), or **Sign Out**.
2. **Appearance & Atmosphere**: Toggle between **Night Sanctuary (Dark)** and **Daylight Clarity (Light)** themes, and enable/disable the **Calm Sanctuary Background** (pauses ambient background canvas animations during long admin sessions).
3. **Workspace & Localization**: Switch interface language between **English (`en`)** and **Burmese (`my` / မြန်မာ)** and inspect local vs. UTC system timezones.
4. **System & Environment Diagnostics**: View live API endpoint, WebSocket endpoint, storage provider (`garage`), and session state.

---

# Part II: User Manual (Web & Mobile Client)

## 2.1 Authentication & Account Security

- **Unified Auth Dialog (`?dialog=auth&step=...`)**: Sign up with email/password, verify your account via 6-digit email OTP code, sign in with email or Google OAuth, or reset a forgotten password via OTP verification.
- **Continue URL Preservation**: Accessing any protected route while signed out automatically saves your destination and redirects you back seamlessly after signing in.

---

## 2.2 Home Dashboard & Anapana Sanctuary

- **Home (`/home`)**: Central launchpad providing quick navigation to the AI Workspace, Payments & Subscriptions, Profile settings, and (for administrators) the Admin Control Center.
- **Anapana Sanctuary (`/anapana`)**: Guided mindfulness of breathing timer with ambient visual stillness and audio chimes, accessible to both guests and signed-in users.

---

## 2.3 AI Workspace & Voice Interaction (`/ai`)

- **Multi-Room Queued Chat**: Create, rename, or clear conversation rooms with queued message delivery, live thinking states, and real-time WebSocket streaming (`useAiSocket`).
- **Speech Synthesis & Recognition**: Play streamed MP3 text-to-speech (`TTS`) on assistant responses or use voice input (`STT`) to dictate messages.

---

## 2.4 Subscriptions, Payments & Promo Coupons (`/payment`)

- Browse available plans and products, validate promotional coupon codes with instant discount breakdowns (including 100% free instant activation), complete Stripe Checkout or native mobile In-App Purchases, and manage/cancel/resume active subscriptions.

---

## 2.5 User Profile, Preferences & Notifications (`/profile`)

- Update your display name, username, avatar photo, password, theme (Dark/Light), and language (`English` / `မြန်မာ`), and manage real-time in-app notifications from the top navigation bell menu.
