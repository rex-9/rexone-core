# Database Schema Documentation (`rexone-core`)

| Parameter           | Configuration                                                                                                   |
| :------------------ | :-------------------------------------------------------------------------------------------------------------- |
| **Database Engine** | PostgreSQL 18                                                                                                   |
| **Schema Version**  | `2026_12_23_130000`                                                                                             |
| **Key Conventions** | UUID v4 Primary Keys (`gen_random_uuid()`), Soft Deletion (`discard` gem), Audit Tracking (`Auditable` concern) |

### 🏛️ Mandatory Synchronization Law (LAW.md #12)

This document MUST be updated synchronously **EVERY TIME** the database schema or `ApplicationRecord` models are created, migrated, altered, or updated. Leaving `docs/SCHEMA.md` out-of-sync with migrations or models is strictly prohibited. Keep this document focused exclusively on application records (omitting background and APM tables).

---

## 1. Architectural Overview & Global Patterns

All core business models inherit from [`ApplicationRecord`](app/models/application_record.rb):

```ruby
class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class
  include Discard::Model
  include Auditable

  default_scope -> { kept }
end
```

### Global Model Standards

1. **Primary Key**: UUID v4 default `gen_random_uuid()`.
2. **Soft Deletion (`Discard::Model`)**:
   - `discarded_at` timestamp: Record is hidden by default via `default_scope -> { kept }`.
   - Methods: `discard`, `undiscard`, `discarded?`, `kept?`.
   - Queries can bypass soft-deletion with `.with_discarded` or inspect soft-deleted records with `.discarded`.
3. **Auditing (`Auditable` Concern)**:
   - Tracks the actor who created, updated, discarded, or undiscarded each record via [`Current.user`](app/models/current.rb).
   - Foreign Keys (pointing to `users.id`):
     - `created_by_id`
     - `updated_by_id`
     - `discarded_by_id`
     - `undiscarded_by_id`
   - Timestamps: `undiscarded_at` (in addition to `discarded_at`).
4. **Agile Standard Migrations & Model Validations Doctrine (LAW C6)**:
   - **Clean Standard Migrations**: Migrations strictly define column types, nullability, foreign keys, and clean query and unique indexes.
   - **Single-Field & Composite Join Unique Indexes Permitted & Standard**:
     - Single-field natural unique keys (`settings.key`, `ai_profiles.key`, `coupons.code`, `payment_products.code`, `assets.url`, `iam_roles.name`, `iam_permissions.name`, `client_versions.number`, `client_versions.ios_build_number`, `client_versions.android_build_number`) enforce physical table-wide uniqueness at the database level.
     - Composite join/association unique keys (`iam_role_permissions [role_id, permission_id]`, `iam_user_roles [user_id, role_id]`, `iam_permissions [resource, action]`, `client_user_versions [user_id, platform]`) are standard and prevent duplicate join relations in the database.
     - Complex domain entitlements (`accesses [user_id, product_id]`, `user_notifications [user_id, operation_id]`) utilize clean standard query indexes with lifecycle uniqueness managed in Rails models.
   - **Zero Raw SQL Partial Indexes**: Raw SQL `WHERE` clauses (e.g. `where: "discarded_at IS NULL"`) in migrations are prohibited.
5. **Deterministic Strictly-Typed JSONB Metadata Architecture (`ApplicationMetadata` & `has_metadata` - Law U15)**:
   - Every JSONB metadata column across all ActiveRecord models is backed by a deterministic, typed sub-model inheriting from [`ApplicationMetadata`](app/models/application_metadata.rb) (`ActiveModel::Model` + `ActiveModel::Attributes`).
   - **Unified `has_metadata` Macro**: Models declare their metadata schema via `has_metadata MetadataClass` (or `has_metadata SubModelClass, attribute_name: :custom_attr`). ActiveRecord directly type-casts, validates, and serializes the column via `ActiveRecord::Type::Json`.
   - **Single Unified Accessor (`record.metadata`)**: `record.metadata` directly returns the strongly-typed `ApplicationMetadata` sub-model instance. Legacy dual accessors (`typed_metadata`) and leaking parent model delegator methods (`sync_status`, `sync_error`, `failed_at`, `app_version`, `component`, `action`, `endpoint`, `attempt`, `tts_status`, `width`, `height`, etc.) are completely wiped out. All metadata fields strictly live inside `record.metadata.*`, eliminating parent namespace pollution and database column collisions.
   - **Zero Loose Hash Access**: Direct hash subscripting (`record.metadata["key"]`), gambling, or `.dig` chains on ActiveRecord metadata columns are strictly banned across the codebase.
   - **Strict Whitelisting & Rogue Key Rejection**: `ApplicationMetadata.from_h` dynamically validates all incoming keys against declared model attributes. Any unrecognized/rogue keys trigger ActiveModel validation errors on save via standardized `validate_<noun>_structure` callbacks.
   - **OpenAPI / Swagger Full Transparency**: All metadata properties are explicitly exposed with precise types and constraints in `spec/openapi/v1.rb` and `swagger/v1/swagger.yaml`. Generic untyped `{ type: :object }` and "Arbitrary JSONB metadata" placeholders are strictly prohibited.
   - **ActiveJob & Hash Interoperability**: `ApplicationMetadata` includes custom `ActiveJob::Serializers::ObjectSerializer` for seamless background job delivery, along with full hash-like delegation (`[]`, `[]=`, `key?`, `dig`, `to_h`, `merge`, `slice`, `symbolize_keys`).
   - **Deterministic Media Metadata Contracts**: Media assets are backed by a unified typed metadata sub-model [`Asset::Metadata`](app/models/asset/metadata.rb) governing dimensions, durations, codecs, bitrates, audio channels, subtitles, and origin user telemetry.
   - **Model Ecosystem Mapping**:
     - `Asset` -> [`Asset::Metadata`](app/models/asset/metadata.rb)
     - `Client::Version` -> [`Client::Version::Metadata`](app/models/client/version/metadata.rb)
     - `Feedback` -> [`Feedback::Metadata`](app/models/feedback/metadata.rb)
     - `UserNotification` -> [`UserNotification::Metadata`](app/models/user_notification/metadata.rb)
     - `Notification` -> [`Notification::Metadata`](app/models/notification/metadata.rb)
     - `Payment::Coupon` -> [`Payment::Coupon::Metadata`](app/models/payment/coupon/metadata.rb)
     - `Payment::Purchase` -> [`Payment::Purchase::Metadata`](app/models/payment/purchase/metadata.rb), [`Payment::PaymentMethodDetails`](app/models/payment/payment_method_details.rb)
     - `Payment::Subscription` -> [`Payment::Subscription::Metadata`](app/models/payment/subscription/metadata.rb), [`Payment::PaymentMethodDetails`](app/models/payment/payment_method_details.rb)
     - `Ai::Run` -> [`Ai::Run::Metadata`](app/models/ai/run/metadata.rb)
     - `Ai::Profile` -> [`Ai::Profile::Settings`](app/models/ai/profile/settings.rb)
     - `Client::Log` -> [`Client::Log::Metadata`](app/models/client/log/metadata.rb)
     - `Chat::Message` -> [`Chat::Message::Metadata`](app/models/chat/message/metadata.rb)
     - `Chat::Room` -> [`Chat::Room::Metadata`](app/models/chat/room/metadata.rb)
   - **Zero Sequence/Reordering Collisions**: Multi-column sequence unique indexes on ordering/positional columns are banned to prevent drag-and-drop / re-indexing deadlocks.
   - **Model-Led Business Validation Authority**: Model validations enforce uniqueness across all records (including discarded/recycled records). This ensures administrators are immediately alerted if an entity already exists in the Recycle Bin ("has already been taken"), prompting them to restore it (`undiscard`) or permanently purge it from the bin (`destroy`) before creating a duplicate.
5. **Scope of this Document**:
   - Covers only **Application Records** representing business entities.
   - **Explicitly Excluded**: Background engine & telemetry tables (Solid Queue, Solid Cable, Solid Cache, Rails Pulse, and Rails Error Dashboard). See [Excluded Infrastructure Tables](#excluded-infrastructure-tables).

---

## 2. Entity-Relationship (ER) Diagram

```mermaid
erDiagram
  users ||--o{ iam_user_roles : "assigned"
  iam_roles ||--o{ iam_user_roles : "granted_to"
  iam_roles ||--o{ iam_role_permissions : "contains"
  iam_permissions ||--o{ iam_role_permissions : "included_in"

  users ||--o{ payment_subscriptions : "subscribes"
  users ||--o{ payment_purchases : "pays"
  users ||--o{ accesses : "holds"
  users ||--o{ coupons : "refers"
  users ||--o{ user_coupons : "redeems"
  payment_products ||--o{ payment_subscriptions : "defines_tier"
  payment_products ||--o{ payment_purchases : "purchased_in"
  payment_products ||--o{ accesses : "grants_access_to"
  payment_products ||--o{ user_coupons : "applied_to"
  coupons ||--o{ user_coupons : "tracks_redemptions"

  users ||--o{ chat_rooms : "owns"
  chat_rooms ||--o{ chat_messages : "contains"
  ai_profiles ||--o{ chat_messages : "controls"
  ai_profiles ||--o{ ai_runs : "records"
  users ||--o{ ai_runs : "executes"
  chat_messages ||--o{ ai_runs : "traces"

  users ||--o{ feedbacks : "submits"
  users ||--o{ client_logs : "originates"

  users ||--o{ user_notifications : "receives"
  notifications ||--o{ user_notifications : "templated_by"

  users ||--o{ client_user_versions : "runs"
  client_versions ||--o{ client_user_versions : "matches"
  client_versions ||--o{ feedbacks : "reports"
  client_versions ||--o{ client_logs : "reports"

  users ||--o{ assets : "assetable (polymorphic)"
  payment_products ||--o{ assets : "assetable (polymorphic)"
  chat_messages ||--o{ assets : "assetable (polymorphic)"
```

---

## 3. Identity & Access Management (IAM)

### 3.1. `users`

- **Model**: [`User`](app/models/user.rb)
- **Description**: Core identity table managing authentication (Devise + JWT revocation with JTI), profile, confirmation, and Stripe customer linking.

| Column                   | Type       | Nullable | Default             | Description / Notes                      |
| :----------------------- | :--------- | :------: | :------------------ | :--------------------------------------- |
| `id`                     | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                              |
| `name`                   | `string`   |    ✔️    | `NULL`              | Full display name (max 50 chars)         |
| `username`               | `string`   |    ❌    | -                   | Unique handle (`[a-z0-9_]`, 3..30 chars) |
| `email`                  | `string`   |    ❌    | `""`                | Unique email address                     |
| `encrypted_password`     | `string`   |    ❌    | `""`                | Bcrypt encrypted hash                    |
| `jti`                    | `string`   |    ❌    | -                   | Devise JWT revocation identifier         |
| `stripe_customer_id`     | `string`   |    ✔️    | `NULL`              | Stripe Customer ID (`cus_...`)           |
| `provider`               | `string`   |    ✔️    | `NULL`              | Auth provider (e.g. OAuth)               |
| `confirmation_token`     | `string`   |    ✔️    | `NULL`              | Devise confirmation token                |
| `confirmation_code`      | `string`   |    ✔️    | `NULL`              | 6-digit numeric verification code        |
| `confirmation_sent_at`   | `datetime` |    ✔️    | `NULL`              | When confirmation code was dispatched    |
| `confirmed_at`           | `datetime` |    ✔️    | `NULL`              | When account email was confirmed         |
| `unconfirmed_email`      | `string`   |    ✔️    | `NULL`              | Pending new email address                |
| `reset_password_token`   | `string`   |    ✔️    | `NULL`              | Password recovery token                  |
| `reset_password_sent_at` | `datetime` |    ✔️    | `NULL`              | Password recovery timestamp              |
| `remember_created_at`    | `datetime` |    ✔️    | `NULL`              | Devise remember me timestamp             |
| `sign_in_count`          | `integer`  |    ❌    | `0`                 | Total sign-ins counter                   |
| `current_sign_in_at`     | `datetime` |    ✔️    | `NULL`              | Current session start                    |
| `last_sign_in_at`        | `datetime` |    ✔️    | `NULL`              | Previous session start                   |
| `current_sign_in_ip`     | `string`   |    ✔️    | `NULL`              | Current IP address                       |
| `last_sign_in_ip`        | `string`   |    ✔️    | `NULL`              | Previous IP address                      |
| `failed_attempts`        | `integer`  |    ❌    | `0`                 | Consecutive failed login attempts        |
| `unlock_token`           | `string`   |    ✔️    | `NULL`              | Account lock release token               |
| `locked_at`              | `datetime` |    ✔️    | `NULL`              | Account lock timestamp                   |
| `created_by_id`          | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                        |
| `updated_by_id`          | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                       |
| `discarded_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                      |
| `undiscarded_by_id`      | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                       |
| `discarded_at`           | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                    |
| `undiscarded_at`         | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp        |
| `created_at`             | `datetime` |    ❌    | -                   | Timestamp                                |
| `updated_at`             | `datetime` |    ❌    | -                   | Timestamp                                |

**Indexes**:

- `index_users_on_email` (UNIQUE: `email`)
- `index_users_on_username` (UNIQUE: `username`)
- `index_users_on_jti` (UNIQUE: `jti`)
- `index_users_on_confirmation_token` (UNIQUE: `confirmation_token`)
- `index_users_on_reset_password_token` (UNIQUE: `reset_password_token`)
- `index_users_on_unlock_token` (UNIQUE: `unlock_token`)
- `index_users_on_discarded_at` (`discarded_at`)
- `index_users_on_created_by_id`, `updated_by_id`, `discarded_by_id`, `undiscarded_by_id`

**Foreign Keys**:

- Self-referencing FKs for `created_by_id`, `updated_by_id`, `discarded_by_id`, `undiscarded_by_id` -> `users(id)`.

**API representation and lifecycle invariants**:

- `UserSerializer` embeds the current IAM snapshot under `iam`: admin flags plus all/admin/non-admin role and permission collections. The current-user API therefore has no separate IAM aggregate endpoint.
- Super-admin accounts cannot be discarded.
- Discarded user accounts are rejected from authentication (`active_for_authentication?` returns `false` with `:inactive` message), their `jti` is rotated, and active platform sessions are evicted from Redis upon discard.

---

### 3.2. `iam_roles`

- **Model**: [`Iam::Role`](app/models/iam/role.rb)
- **Description**: RBAC roles (e.g. `super_admin`, `admin`, `user`).

| Column              | Type       | Nullable | Default             | Description / Notes                             |
| :------------------ | :--------- | :------: | :------------------ | :---------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                     |
| `name`              | `string`   |    ❌    | -                   | Role name (e.g. `super_admin`, `admin`, `user`) |
| `description`       | `text`     |    ✔️    | `NULL`              | Human-readable role description                 |
| `system`            | `boolean`  |    ✔️    | `false`             | Protected system role flag                      |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                               |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                              |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                             |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                              |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                           |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp               |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                                       |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                                       |

**Indexes**:

- `index_iam_roles_on_name` (`name`, unique)
- `index_iam_roles_on_discarded_at` (`discarded_at`)
- Auditing indexes on `created_by_id`, `updated_by_id`, `discarded_by_id`, `undiscarded_by_id`.

---

### 3.3. `iam_permissions`

- **Model**: [`Iam::Permission`](app/models/iam/permission.rb)
- **Description**: Granular permissions composed of an action (`read`, `create`, `update`, `delete`) and a resource.

| Column              | Type       | Nullable | Default             | Description / Notes                                                                                                                                                                                                                                                                                                                                                                                                       |
| :------------------ | :--------- | :------: | :------------------ | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                                                                                                                                                                                                                                                                                                                                                                               |
| `name`              | `string`   |    ❌    | -                   | Unique identifier (e.g. `read_users`, `create_payments`)                                                                                                                                                                                                                                                                                                                                                                  |
| `action`            | `string`   |    ❌    | -                   | Enum: `read`, `create`, `update`, `delete`                                                                                                                                                                                                                                                                                                                                                                                |
| `resource`          | `string`   |    ❌    | -                   | Enum of 26 canonical resources (`users`, `accesses`, `assets`, `notifications`, `user_notifications`, `feedbacks`, `analytics`, `speech`, `ai_profiles`, `ai_runs`, `ai_prices`, `chat_rooms`, `chat_messages`, `client_logs`, `client_versions`, `client_user_versions`, `iam_roles`, `iam_permissions`, `iam_user_roles`, `payment_products`, `payment_payments`, `payment_subscriptions`, `payment_purchases`, `payment_coupons`, `payment_user_coupons`, `settings`) |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                                                                                                                                                                                                                                                                                                                                                                         |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                                                                                                                                                                                                                                                                                                                                                                                        |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                                                                                                                                                                                                                                                                                                                                                                                       |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                                                                                                                                                                                                                                                                                                                                                                                        |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                                                                                                                                                                                                                                                                                                                                                                     |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp                                                                                                                                                                                                                                                                                                                                                                                         |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                                                                                                                                                                                                                                                                                                                                                                                                                 |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                                                                                                                                                                                                                                                                                                                                                                                                                 |

**Indexes**:

- `index_iam_permissions_on_name` (`name`, unique)
- `index_iam_permissions_on_resource_and_action` (`resource`, `action`, unique)
- Auditing indexes on `created_by_id`, `updated_by_id`, `discarded_by_id`, `undiscarded_by_id`, `discarded_at`.

**Mutation invariants**:

- Permissions must be discarded before permanent deletion and may be restored from the recycle bin.
- A role-permission assignment belonging to `super_admin` cannot be updated or removed.

---

### 3.4. `iam_user_roles`

- **Model**: [`Iam::UserRole`](app/models/iam/user_role.rb)
- **Description**: Join table linking Users to Roles (Many-to-Many).

| Column              | Type       | Nullable | Default             | Description / Notes               |
| :------------------ | :--------- | :------: | :------------------ | :-------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                       |
| `user_id`           | `uuid`     |    ❌    | -                   | FK to `users.id`                  |
| `role_id`           | `uuid`     |    ❌    | -                   | FK to `iam_roles.id`              |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                 |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder               |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp             |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                         |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                         |

**Indexes & Foreign Keys**:

- `index_iam_user_roles_on_user_id_and_role_id` (`user_id`, `role_id`, unique)
- `index_iam_user_roles_on_role_id` (`role_id`)
- `index_iam_user_roles_on_user_id` (`user_id`)
- FKs to `users(id)` and `iam_roles(id)`.

**Mutation invariants**:

- Role membership is changed only through the dedicated IAM user-role resource; admin user create/update does not accept role IDs.
- The final remaining `super_admin` assignment cannot be removed.
- System roles cannot be discarded or permanently deleted.
- The `super_admin` role's permission assignments cannot be updated or removed; newly introduced permissions may still be assigned automatically.

---

### 3.5. `iam_role_permissions`

- **Model**: [`Iam::RolePermission`](app/models/iam/role_permission.rb)
- **Description**: Join table linking Roles to Permissions (Many-to-Many).

| Column              | Type       | Nullable | Default             | Description / Notes               |
| :------------------ | :--------- | :------: | :------------------ | :-------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                       |
| `role_id`           | `uuid`     |    ❌    | -                   | FK to `iam_roles.id`              |
| `permission_id`     | `uuid`     |    ❌    | -                   | FK to `iam_permissions.id`        |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                 |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder               |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp             |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                         |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                         |

**Indexes & Foreign Keys**:

- `index_iam_role_permissions_on_role_id_and_permission_id` (`role_id`, `permission_id`, unique)
- `index_iam_role_permissions_on_role_id` (`role_id`)
- `index_iam_role_permissions_on_permission_id` (`permission_id`)
- FKs to `iam_roles(id)` and `iam_permissions(id)`.

---

## 4. Payments, Subscriptions & Products

### 4.1. `payment_products`

- **Model**: [`Payment::Product`](app/models/payment/product.rb)
- **Description**: Catalog of purchasable tiers and items across payment providers (Stripe, Google Play, Apple App Store) or free products.

| Column                   | Type       | Nullable | Default             | Description / Notes                                                                                         |
| :----------------------- | :--------- | :------: | :------------------ | :---------------------------------------------------------------------------------------------------------- |
| `id`                     | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                                                                 |
| `code`                   | `string`   |    ❌    | -                   | Immutable unique product code (10 alphanumeric chars)                                                       |
| `name`                   | `string`   |    ❌    | -                   | Product display name                                                                                        |
| `description`            | `text`     |    ✔️    | `NULL`              | Marketing / plan description                                                                                |
| `unit_amount`            | `integer`  |    ❌    | -                   | Price in smallest currency unit (cents, 0 = Free)                                                           |
| `currency`               | `string`   |    ❌    | -                   | Currency code (e.g. `usd`)                                                                                  |
| `interval`               | `string`   |    ✔️    | `NULL`              | Billing interval: `day`, `week`, `month`, `year`, or `NULL` (one-time / free)                               |
| `active`                 | `boolean`  |    ❌    | `true`              | Availability status                                                                                         |
| `consumable`             | `boolean`  |    ❌    | `false`             | Indicates repeatable consumable in-app purchases (e.g. one-time top-ups vs non-consumable unlocks)          |
| `stripe_product_id`      | `string`   |    ✔️    | `NULL`              | Stripe product identifier (`prod_...`). NULL if unavailable on Stripe / free (blank normalized to NULL)     |
| `stripe_price_id`        | `string`   |    ✔️    | `NULL`              | Stripe price/plan identifier (`price_...`). NULL if unavailable on Stripe / free (blank normalized to NULL) |
| `google_play_product_id` | `string`   |    ✔️    | `NULL`              | Google Play product/SKU identifier (e.g. `com.rexone.pro.monthly`). NULL if unavailable on Play Store (blank normalized to NULL) |
| `app_store_product_id`   | `string`   |    ✔️    | `NULL`              | Apple App Store product/in-app identifier (e.g. `com.rexone.pro.monthly`). NULL if unavailable on App Store (blank normalized to NULL) |
| `created_by_id`          | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                                                           |
| `updated_by_id`          | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                                                                          |
| `discarded_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                                                                         |
| `undiscarded_by_id`      | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                                                                          |
| `discarded_at`           | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                                                       |
| `undiscarded_at`         | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp                                                                           |
| `created_at`             | `datetime` |    ❌    | -                   | Timestamp                                                                                                   |
| `updated_at`             | `datetime` |    ❌    | -                   | Timestamp                                                                                                   |

**Indexes**:

- `index_payment_products_on_code` (`code`, unique)
- `index_payment_products_on_stripe_product_id` (`stripe_product_id`, unique)
- `index_payment_products_on_stripe_price_id` (`stripe_price_id`, unique)
- `index_payment_products_on_google_play_product_id` (`google_play_product_id`, unique)
- `index_payment_products_on_app_store_product_id` (`app_store_product_id`, unique)
- `index_payment_products_on_discarded_at` (`discarded_at`)

**Check Constraints**:

- `chk_payment_products_non_negative_unit_amount`: `unit_amount >= 0`

---

### 4.2. `payment_subscriptions`

- **Model**: [`Payment::Subscription`](app/models/payment/subscription.rb)
- **Description**: Recurring user subscription instances across payment providers (Stripe, Google Play, Apple App Store).

| Column                          | Type       | Nullable | Default             | Description / Notes                                                        |
| :------------------------------ | :--------- | :------: | :------------------ | :------------------------------------------------------------------------- |
| `id`                            | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                                |
| `user_id`                       | `uuid`     |    ❌    | -                   | FK to `users.id`                                                           |
| `product_id`                    | `uuid`     |    ❌    | -                   | FK to `payment_products.id`                                                |
| `provider`                      | `string`   |    ❌    | `"stripe"`          | Payment provider: `stripe`, `google_play`, `app_store`                     |
| `provider_subscription_id`      | `string`   |    ❌    | -                   | Universal provider subscription identifier (e.g. `sub_...` or store token) |
| `provider_customer_id`          | `string`   |    ✔️    | `NULL`              | Provider Customer ID (e.g. `cus_...`)                                      |
| `provider_subscription_item_id` | `string`   |    ✔️    | `NULL`              | Provider Subscription Item ID (e.g. `si_...`)                              |
| `provider_price_id`             | `string`   |    ✔️    | `NULL`              | Universal provider price / plan identifier (e.g. `price_...`)              |
| `status`                        | `string`   |    ❌    | `"incomplete"`      | Status: `incomplete`, `active`, `past_due`, `canceled`, `trialing`, etc.   |
| `currency`                      | `string`   |    ❌    | -                   | Lowercase ISO currency code                                                |
| `unit_amount`                   | `integer`  |    ❌    | -                   | Price snapshot in minor currency units                                     |
| `quantity`                      | `integer`  |    ❌    | `1`                 | Subscription item quantity                                                 |
| `interval`                      | `string`   |    ❌    | -                   | Recurring interval: `day`, `week`, `month`, or `year`                      |
| `interval_count`                | `integer`  |    ❌    | `1`                 | Number of intervals between billings                                       |
| `current_period_start`          | `datetime` |    ❌    | -                   | Subscription period start in UTC                                           |
| `current_period_end`            | `datetime` |    ❌    | -                   | Subscription period end in UTC                                             |
| `started_at`                    | `datetime` |    ❌    | -                   | Subscription start timestamp in UTC                                        |
| `ended_at`                      | `datetime` |    ✔️    | `NULL`              | When subscription ceased                                                   |
| `cancel_at`                     | `datetime` |    ✔️    | `NULL`              | Scheduled future cancellation time                                         |
| `canceled_at`                   | `datetime` |    ✔️    | `NULL`              | Timestamp cancellation was requested                                       |
| `cancel_at_period_end`          | `boolean`  |    ❌    | `false`             | Whether cancel occurs at period boundary                                   |
| `payment_method_id`             | `string`   |    ✔️    | `NULL`              | Payment method identifier                                                  |
| `payment_method_type`           | `string`   |    ✔️    | `NULL`              | Payment method type (e.g. `card`, `in_app`)                                |
| `payment_method_details`        | `jsonb`    |    ✔️    | `{}`                | Typed hash (brand, last4, exp_month, exp_year, country, type, funding, etc.) |
| `metadata`                      | `jsonb`    |    ✔️    | `{}`                | Validated key-value hash (Payment::Subscription::Metadata)                  |
| `created_by_id`                 | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                          |
| `updated_by_id`                 | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                                         |
| `discarded_by_id`               | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                                        |
| `undiscarded_by_id`             | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                                         |
| `discarded_at`                  | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                      |
| `undiscarded_at`                | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp                                          |
| `created_at`                    | `datetime` |    ❌    | -                   | Timestamp                                                                  |
| `updated_at`                    | `datetime` |    ❌    | -                   | Timestamp                                                                  |

**Indexes & Foreign Keys**:

- `index_payment_subscriptions_on_provider_and_provider_sub_id` (UNIQUE: `["provider", "provider_subscription_id"]`)
- `index_payment_subscriptions_on_provider_subscription_item_id` (`provider_subscription_item_id`)
- `index_payment_subscriptions_on_provider_price_id` (`provider_price_id`)
- `index_payment_subscriptions_on_provider` (`provider`)
- `index_payment_subscriptions_on_user_id_and_status` (`user_id`, `status`)
- `index_payment_subscriptions_on_user_id` (`user_id`)
- `index_payment_subscriptions_on_product_id` (`product_id`)
- `index_payment_subscriptions_on_status` (`status`)
- `index_payment_subscriptions_on_current_period_end` (`current_period_end`)
- FKs to `users(id)` and `payment_products(id)`.

**Check Constraints**:

- `chk_payment_subscriptions_positive_billing_fields`: `unit_amount >= 0 AND quantity > 0 AND interval_count > 0`

Subscription synchronization supports Stripe, Google Play, and Apple App Store. Integer price fields are stored as a subscription snapshot rather than read later from the mutable product row. Decimal prices are intentionally unsupported. Model validations normalize `currency` via `MoneyService.normalize_currency` and enforce `current_period_end >= current_period_start`.

---

### 4.3. `payment_purchases`

- **Model**: [`Payment::Purchase`](app/models/payment/purchase.rb)
- **Description**: One-time purchases across payment providers (Stripe, Google Play, Apple App Store).

| Column                   | Type       | Nullable | Default                     | Description / Notes                                    |
| :----------------------- | :--------- | :------: | :-------------------------- | :----------------------------------------------------- |
| `id`                     | `uuid`     |    ❌    | `gen_random_uuid()`         | Primary Key                                            |
| `user_id`                | `uuid`     |    ❌    | -                           | FK to `users.id`                                       |
| `product_id`             | `uuid`     |    ❌    | -                           | FK to `payment_products.id`                            |
| `provider`               | `string`   |    ❌    | `"stripe"`                  | Payment provider: `stripe`, `google_play`, `app_store` |
| `provider_payment_id`    | `string`   |    ❌    | -                           | Universal provider payment/order/transaction ID        |
| `provider_charge_id`     | `string`   |    ✔️    | `NULL`                      | Universal provider charge identifier                   |
| `provider_customer_id`   | `string`   |    ✔️    | `NULL`                      | Universal provider customer identifier                 |
| `client_secret`          | `string`   |    ✔️    | `NULL`                      | Client secret for frontend SDK                         |
| `unit_amount`            | `integer`  |    ❌    | -                           | Amount in minor currency units                         |
| `amount_received`        | `integer`  |    ✔️    | `0`                         | Actual captured amount in cents                        |
| `amount_capturable`      | `integer`  |    ✔️    | `0`                         | Authorized amount ready for capture                    |
| `currency`               | `string`   |    ❌    | -                           | Currency code (e.g. `usd`)                             |
| `status`                 | `string`   |    ❌    | `"requires_payment_method"` | Payment status: `succeeded`, `processing`, etc.        |
| `payment_method_id`      | `string`   |    ✔️    | `NULL`                      | Payment method identifier                              |
| `payment_method_type`    | `string`   |    ✔️    | `NULL`                      | Payment method category (e.g. `card`, `in_app`)        |
| `payment_method_details` | `jsonb`    |    ✔️    | `{}`                        | Detailed payment summary                               |
| `processing_at`          | `datetime` |    ✔️    | `NULL`                      | When processing began                                  |
| `paid_at`                | `datetime` |    ✔️    | `NULL`                      | When payment succeeded                                 |
| `canceled_at`            | `datetime` |    ✔️    | `NULL`                      | When payment was canceled                              |
| `refunded_at`            | `datetime` |    ✔️    | `NULL`                      | When purchase was refunded                             |
| `metadata`               | `jsonb`    |    ✔️    | `{}`                        | Validated key-value hash (`Payment::Purchase::Metadata`: `coupon_id`, `order_id`, `failure_code`, `decline_code`, `failure_message`) |
| `created_by_id`          | `uuid`     |    ✔️    | `NULL`                      | Auditing: Creator                                      |
| `updated_by_id`          | `uuid`     |    ✔️    | `NULL`                      | Auditing: Modifier                                     |
| `discarded_by_id`        | `uuid`     |    ✔️    | `NULL`                      | Auditing: Discarder                                    |
| `undiscarded_by_id`      | `uuid`     |    ✔️    | `NULL`                      | Auditing: Restorer                                     |
| `discarded_at`           | `datetime` |    ✔️    | `NULL`                      | Soft delete timestamp                                  |
| `undiscarded_at`         | `datetime` |    ✔️    | `NULL`                      | Soft delete restoration timestamp                      |
| `created_at`             | `datetime` |    ❌    | -                           | Timestamp                                              |
| `updated_at`             | `datetime` |    ❌    | -                           | Timestamp                                              |

**Indexes & Foreign Keys**:

- `index_payment_purchases_on_provider_and_provider_payment_id` (UNIQUE: `["provider", "provider_payment_id"]`)
- `index_payment_purchases_on_provider_charge_id` (UNIQUE: `provider_charge_id`)
- `index_payment_purchases_on_provider` (`provider`)
- `index_payment_purchases_on_user_id_and_created_at` (`user_id`, `created_at`)
- `index_payment_purchases_on_user_id` (`user_id`)
- `index_payment_purchases_on_product_id` (`product_id`)
- `index_payment_purchases_on_status` (`status`)
- `index_payment_purchases_on_payment_method_type` (`payment_method_type`)
- FKs to `users(id)` and `payment_products(id)`.

**Check Constraints**:

- `chk_payment_purchases_non_negative_amounts`: `unit_amount >= 0 AND COALESCE(amount_received, 0) >= 0 AND COALESCE(amount_capturable, 0) >= 0`

---

### 4.4. `payment_webhook_events`

- **Model**: [`Payment::WebhookEvent`](app/models/payment/webhook_event.rb)
- **Description**: Idempotent audit log and processing buffer for incoming webhook payloads across payment providers (Stripe, Google Play, Apple App Store).

| Column                  | Type       | Nullable | Default             | Description / Notes                            |
| :---------------------- | :--------- | :------: | :------------------ | :--------------------------------------------- |
| `id`                    | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                    |
| `provider`              | `string`   |    ❌    | `"stripe"`          | Provider: `stripe`, `google_play`, `app_store` |
| `provider_event_id`     | `string`   |    ❌    | -                   | Unique provider event ID (e.g. `evt_...`)      |
| `event_type`            | `string`   |    ❌    | -                   | Provider event name (e.g. `invoice.paid`)      |
| `status`                | `string`   |    ❌    | `"pending"`         | `pending`, `processing`, `processed`, `failed` |
| `livemode`              | `boolean`  |    ❌    | `false`             | True if production mode                        |
| `payload`               | `jsonb`    |    ❌    | `{}`                | Complete raw event payload                     |
| `attempt_count`         | `integer`  |    ❌    | `0`                 | Number of processing attempts                  |
| `received_at`           | `datetime` |    ❌    | -                   | When HTTP webhook was received                 |
| `processing_started_at` | `datetime` |    ✔️    | `NULL`              | Processing dispatch start                      |
| `processed_at`          | `datetime` |    ✔️    | `NULL`              | Successful completion time                     |
| `last_error`            | `text`     |    ✔️    | `NULL`              | Backtrace/error of failed execution            |
| `created_by_id`         | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                              |
| `updated_by_id`         | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                             |
| `discarded_by_id`       | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                            |
| `undiscarded_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                             |
| `discarded_at`          | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                          |
| `undiscarded_at`        | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp              |
| `created_at`            | `datetime` |    ❌    | -                   | Timestamp                                      |
| `updated_at`            | `datetime` |    ❌    | -                   | Timestamp                                      |

**Indexes**:

- `index_payment_webhook_events_on_provider_event_id` (UNIQUE: `provider_event_id`)
- `index_payment_webhook_events_on_provider` (`provider`)
- `index_payment_webhook_events_on_status_and_received_at` (`status`, `received_at`)
- `index_payment_webhook_events_on_event_type` (`event_type`)
- `index_payment_webhook_events_on_received_at` (`received_at`)

---

### 4.5. `coupons`

- **Model**: [`Payment::Coupon`](app/models/payment/coupon.rb)
- **Description**: Promotional discount codes and user referral coupons that can be applied during checkout. Supports percentage or fixed-amount discounts, currency restrictions, global and per-user redemption limits, expiration dates, and multi-tenant targeting restrictions (`target_role_ids`, `target_user_ids`, `target_product_ids`).

| Column               | Type       | Nullable | Default             | Description / Notes                                           |
| :------------------- | :--------- | :------: | :------------------ | :------------------------------------------------------------ |
| `id`                 | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                   |
| `title`              | `string`   |    ❌    | -                   | Marketing title / description of the promotion                |
| `description`        | `text`     |    ✔️    | `NULL`              | Detailed promo terms or campaign notes                        |
| `code`               | `string`   |    ❌    | -                   | Uppercase unique promo code (e.g. `SAVE20`, `REF-ALICE`)      |
| `coupon_type`        | `integer`  |    ❌    | `0`                 | Enum: `0: percentage` (1-100%), `1: fixed` (minor units)      |
| `amount`             | `integer`  |    ❌    | -                   | Discount magnitude: percentage (1-100) or fixed minor units   |
| `currency`           | `string`   |    ✔️    | `NULL`              | Minor units currency (e.g. `usd`). Nullable for percentage    |
| `metadata`           | `jsonb`    |    ❌    | `{}`                | Validated key-value hash (Payment::Coupon::Metadata: status, sync_error, failed_at, synced_at) |
| `max_usage`          | `integer`  |    ❌    | `0`                 | Total allowable redemptions across all users (0 = unlimited)  |
| `max_usage_per_user` | `integer`  |    ❌    | `1`                 | Maximum redemptions per individual user                       |
| `used_count`         | `integer`  |    ❌    | `0`                 | Atomic redemption counter (reconciled by weekly DataSync)     |
| `expires_at`         | `datetime` |    ✔️    | `NULL`              | UTC expiration timestamp (NULL = never expires)               |
| `referrer_id`        | `uuid`     |    ✔️    | `NULL`              | FK to `users.id` (user whose referral code this is)           |
| `target_role_ids`    | `uuid[]`   |    ❌    | `[]`                | Array of `iam_roles.id` that are eligible                     |
| `target_user_ids`    | `uuid[]`   |    ❌    | `[]`                | Array of `users.id` that are eligible                         |
| `target_product_ids` | `uuid[]`   |    ❌    | `[]`                | Array of `payment_products.id` that are eligible              |
| `provider`           | `string`   |    ❌    | `"stripe"`          | Payment provider identifier (`stripe`)                        |
| `provider_coupon_id` | `string`   |    ✔️    | `NULL`              | Remote provider coupon identifier (e.g. Stripe coupon ID)     |
| `active`             | `boolean`  |    ❌    | `true`              | Operational availability flag (deactivated upon soft-discard) |
| `created_by_id`      | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                             |
| `updated_by_id`      | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                            |
| `discarded_by_id`    | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                           |
| `undiscarded_by_id`  | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                            |
| `discarded_at`       | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                         |
| `undiscarded_at`     | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp                             |
| `created_at`         | `datetime` |    ❌    | -                   | Timestamp                                                     |
| `updated_at`         | `datetime` |    ❌    | -                   | Timestamp                                                     |

**Indexes & Foreign Keys**:

- `index_coupons_on_code` (`code`, unique)
- `index_coupons_on_provider_coupon_id` (`provider_coupon_id`)
- `index_coupons_on_provider` (`provider`)
- `index_coupons_on_referrer_id` (`referrer_id`)
- `index_coupons_on_expires_at` (`expires_at`)
- `index_coupons_on_coupon_type` (`coupon_type`)
- `index_coupons_on_discarded_at` (`discarded_at`)
- `index_coupons_on_target_role_ids` (`target_role_ids`, GIN)
- `index_coupons_on_target_user_ids` (`target_user_ids`, GIN)
- `index_coupons_on_target_product_ids` (`target_product_ids`, GIN)
- FK to `users(id)` via `referrer_id`.

**Check Constraints**:

- `chk_coupons_valid_amounts_and_limits`: `amount > 0 AND used_count >= 0 AND COALESCE(max_usage, 0) >= 0 AND COALESCE(max_usage_per_user, 0) >= 0`

**Stripe Synchronization & Immutability Invariants**:

- **Immutability of Financial Terms**: Financial parameters (`code`, `coupon_type`, `amount`, `currency`, `max_usage`, `expires_at`) are strictly immutable once created, ensuring deterministic parity with Stripe coupons. To alter terms, coupons must be destroyed and recreated.
- **Bi-Directional Metadata Sync**: `metadata` JSONB is converted to string maps and synced to Stripe upon creation and update.
- **Soft Delete vs Hard Delete**:
  - Soft-delete (`discard`) is purely local (sets `active = false` and blocks redemptions) so Stripe does not permanently burn the coupon ID, preserving restoration (`undiscard`) capabilities.
  - Hard-delete (`destroy`) permanently destroys both local DB records and remote Stripe coupons.
  - Inbound `coupon.deleted` webhooks from Stripe permanently destroy the local DB coupon (`coupon.destroy!`) to prevent accidental redemptions.
- **Batch Generation & Asynchronous Stripe Sync**:
  - Batch coupon creation (`POST /v1/admin/payment/coupons/batch`) creates up to 100 coupons per batch (configurable via `AppConfig::PAYMENT_BATCH_COUPON_LIMIT`, default 100).
  - All batch coupons are initially persisted with `active: false` and `metadata.status = "processing"`.
  - Stripe registration is enqueued asynchronously in slices of 50 via [`Payment::SyncBatchCouponsJob`](app/jobs/payment/sync_batch_coupons_job.rb) on queue `:payments`.
  - Successful coupons are set to `active: true` with `metadata.status = "succeeded"`.
  - Coupons that fail registration (or exhaust retries) remain permanently `active: false` with `metadata.status = "failed"` and `metadata.sync_error`.
  - Failed coupons cannot be manually updated to `active: true` (enforced via model validation `validate_failed_status_cannot_be_active`). Admins can inspect the error and hard delete them if appropriate.
- **Referral Coupon Auto-Creation & Third-Party Cleanup Cascade**:
  - Upon user registration, a default referral coupon (`REF<USERNAME>`, 10% off) is automatically generated for the user (`User#create_default_referral_coupon`).
  - When a user is deleted (`user.destroy`), all associated `referred_coupons` are destroyed via `dependent: :destroy`, which in turn triggers `Payment::Coupon#after_destroy` to permanently delete the remote Stripe coupon.
  - `User#after_destroy` automatically deletes the associated remote Stripe customer (`Stripe::Customer.delete`) if `stripe_customer_id` is present.
  - `Payment::Subscription#after_destroy` automatically cancels the remote Stripe subscription (`Stripe::Subscription.cancel`).
  - `Asset#after_destroy_commit` purges physical files from Garage S3 storage (`StorageService::Client.delete(storage_key)`).
  - This ensures zero orphaned resources on third-party providers (Stripe, Garage) during user cleanup, database pruning, integration tests, and e2e testing suites.

---

### 4.6. `user_coupons`

- **Model**: [`Payment::UserCoupon`](app/models/payment/user_coupon.rb)
- **Description**: Immutable audit ledger recording each coupon redemption associated with a purchase or subscription.

| Column              | Type       | Nullable | Default             | Description / Notes                                        |
| :------------------ | :--------- | :------: | :------------------ | :--------------------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                |
| `coupon_id`         | `uuid`     |    ❌    | -                   | FK to `coupons.id`                                         |
| `user_id`           | `uuid`     |    ❌    | -                   | FK to `users.id`                                           |
| `product_id`        | `uuid`     |    ❌    | -                   | FK to `payment_products.id`                                |
| `payment_id`        | `uuid`     |    ❌    | -                   | FK to `payment_purchases.id` or `payment_subscriptions.id` |
| `payment_type`      | `integer`  |    ❌    | `0`                 | Enum: `0: purchase`, `1: subscription`                     |
| `discount_amount`   | `integer`  |    ❌    | `0`                 | Actual discount deducted in minor currency units           |
| `original_amount`   | `integer`  |    ❌    | `0`                 | Product original price before discount                     |
| `final_amount`      | `integer`  |    ❌    | `0`                 | Net amount billed after coupon discount                    |
| `currency`          | `string`   |    ❌    | `"usd"`             | Currency identifier (e.g. `usd`, `mmk`, `sgd`)             |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                          |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                         |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                        |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                         |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                      |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp                          |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                                                  |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                                                  |

**Indexes & Foreign Keys**:

- `index_user_coupons_on_coupon_and_payment` (UNIQUE: `coupon_id`, `payment_id`, `payment_type`)
- `index_user_coupons_on_payment_id_and_payment_type` (`payment_id`, `payment_type`)
- `index_user_coupons_on_coupon_id_and_user_id` (`coupon_id`, `user_id`)
- `index_user_coupons_on_discarded_at` (`discarded_at`)
- FKs to `coupons(id)`, `users(id)`, and `payment_products(id)`.

**Check Constraints**:

- `chk_user_coupons_valid_discount_arithmetic`: `discount_amount >= 0 AND original_amount >= 0 AND final_amount >= 0 AND discount_amount <= original_amount AND final_amount = original_amount - discount_amount`

---

## 5. Product Access & Entitlements

### 5.1. `accesses`

- **Model**: [`Access`](app/models/access.rb)
- **Description**: Grants a User active entitlement to a Product (subscription-based or permanent).

| Column              | Type       | Nullable | Default             | Description / Notes                           |
| :------------------ | :--------- | :------: | :------------------ | :-------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                   |
| `user_id`           | `uuid`     |    ❌    | -                   | FK to `users.id`                              |
| `product_id`        | `uuid`     |    ❌    | -                   | FK to `payment_products.id`                   |
| `status`            | `string`   |    ❌    | `"active"`          | Enum: `active`, `expired`, `revoked`          |
| `granted_at`        | `datetime` |    ❌    | -                   | When entitlement was activated                |
| `expires_at`        | `datetime` |    ✔️    | `NULL`              | Future expiration timestamp (NULL = lifetime) |
| `expired_at`        | `datetime` |    ✔️    | `NULL`              | Actual expiration timestamp                   |
| `revoked_at`        | `datetime` |    ✔️    | `NULL`              | Actual administrative revocation timestamp    |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                             |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                            |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                           |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                            |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                         |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp             |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                                     |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                                     |

**Indexes & Foreign Keys**:

- `index_accesses_on_user_id_and_product_id` (`user_id`, `product_id`)
- `index_accesses_on_user_id_and_status` (`user_id`, `status`)
- `index_accesses_on_user_id` (`user_id`)
- `index_accesses_on_product_id` (`product_id`)
- `index_accesses_on_status` (`status`)
- `index_accesses_on_expires_at` (`expires_at`)
- FKs to `users(id)` and `payment_products(id)`.

---

## 6. Chat & AI Conversations

### 6.1. `chat_rooms`

- **Model**: [`Chat::Room`](app/models/chat/room.rb)
- **Description**: Flexible conversation thread container supporting 1-on-1 direct user chats, group chats, AI interactions, or multi-user/multi-AI hybrid rooms without rigid type constraints.

| Column              | Type       | Nullable | Default              | Description / Notes                 |
| :------------------ | :--------- | :------: | :------------------- | :---------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()`  | Primary Key                         |
| `user_id`           | `uuid`     |    ❌    | -                    | FK to `users.id`                    |
| `title`             | `string`   |    ✔️    | `"New Conversation"` | Conversation summary / thread title |
| `metadata`          | `jsonb`    |    ✔️    | `{}`                 | Structured room metadata (`Chat::Room::Metadata`: `topic`, `context_summary`) |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`               | Auditing: Creator                   |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`               | Auditing: Modifier                  |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`               | Auditing: Discarder                 |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`               | Auditing: Restorer                  |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`               | Soft delete timestamp               |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`               | Soft delete restoration timestamp   |
| `created_at`        | `datetime` |    ❌    | -                    | Timestamp                           |
| `updated_at`        | `datetime` |    ❌    | -                    | Timestamp                           |

**Indexes & Foreign Keys**:

- `index_chat_rooms_on_user_id_and_created_at` (`user_id`, `created_at`)
- `index_chat_rooms_on_user_id` (`user_id`)
- `index_chat_rooms_on_discarded_at` (`discarded_at`)
- FK to `users(id)`.

---

### 6.2. `chat_messages`

- **Model**: [`Chat::Message`](app/models/chat/message.rb)
- **Description**: Individual dialogue turns (user prompt or AI assistant response) with metadata and attached assets (e.g. TTS audio).

| Column              | Type       | Nullable | Default             | Description / Notes                                                                                                            |
| :------------------ | :--------- | :------: | :------------------ | :----------------------------------------------------------------------------------------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                                                                                    |
| `room_id`           | `uuid`     |    ❌    | -                   | FK to `chat_rooms.id`                                                                                                          |
| `ai_profile_id`     | `uuid`     |    ✔️    | `NULL`              | Optional FK to `ai_profiles.id` used for provider/model/prompt controls                                                        |
| `role`              | `string`   |    ❌    | -                   | Role: `user` or `assistant`                                                                                                    |
| `content`           | `text`     |    ❌    | -                   | Message text content                                                                                                           |
| `metadata`          | `jsonb`    |    ✔️    | `{}`                | Structured metadata (`Chat::Message::Metadata`: `status`, `system_prompt`, `temperature`, `max_tokens`, `assistant_message_id`, `error`, `usage`, `model`, `tts_status`, `tts_error`, `chunk_index`, `total_chunks`, `split_id`) |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                                                                              |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                                                                                             |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                                                                                            |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                                                                                             |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                                                                          |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp                                                                                              |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                                                                                                                      |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                                                                                                                      |

**Indexes & Foreign Keys**:

- `index_chat_messages_on_room_id_and_created_at` (`room_id`, `created_at`)
- `index_chat_messages_on_room_id` (`room_id`)
- `index_chat_messages_on_ai_profile_id` (`ai_profile_id`)
- `index_chat_messages_on_discarded_at` (`discarded_at`)
- FK to `chat_rooms(id)`.
- FK to `ai_profiles(id)`.

**Chunking & Invariants**:

- Long messages (> 2,000 chars) from users or assistant responses are split across sequential messages sharing `split_id` with `chunk_index` (0-based) and `total_chunks`.
- Consecutive user message chunks sharing `split_id` are stitched before AI runner execution so LLM receives complete context.

---

### 6.3. `ai_profiles`

- **Model**: [`Ai::Profile`](app/models/ai/profile.rb)
- **Description**: Server-controlled AI behavior profiles for chat and utility tasks. Clients request a capability/profile key; provider, model, prompt, limits, and timeout stay in Core.

| Column                 | Type       | Nullable | Default             | Description / Notes                        |
| :--------------------- | :--------- | :------: | :------------------ | :----------------------------------------- |
| `id`                   | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                |
| `key`                  | `string`   |    ❌    | -                   | Stable profile key                         |
| `name`                 | `string`   |    ❌    | -                   | Admin-readable profile name                |
| `enabled`              | `boolean`  |    ❌    | `true`              | Profile kill switch                        |
| `provider`             | `string`   |    ❌    | `"deepseek"`        | AI provider key                            |
| `model`                | `string`   |    ❌    | -                   | Provider model name                        |
| `temperature`          | `decimal`  |    ❌    | `0.7`               | Sampling control                           |
| `max_output_tokens`    | `integer`  |    ❌    | `2000`              | Maximum provider output tokens             |
| `context_max_tokens`   | `integer`  |    ❌    | `8000`              | Context budget for future context builders |
| `history_max_messages` | `integer`  |    ❌    | `20`                | Chat history window                        |
| `timeout_seconds`      | `integer`  |    ❌    | `30`                | Provider HTTP timeout                      |
| `system_prompt`        | `text`     |    ✔️    | `NULL`              | Server-controlled instruction prompt       |
| `settings`             | `jsonb`    |    ❌    | `{}`                | Structured sampling controls (`Ai::Profile::Settings`: `top_p`, `presence_penalty`, `frequency_penalty`, `stop_sequences`) |
| `created_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                          |
| `updated_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                         |
| `discarded_by_id`      | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                        |
| `undiscarded_by_id`    | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                         |
| `discarded_at`         | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                      |
| `undiscarded_at`       | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp          |
| `created_at`           | `datetime` |    ❌    | -                   | Timestamp                                  |
| `updated_at`           | `datetime` |    ❌    | -                   | Timestamp                                  |

**Indexes & Foreign Keys**:

- `index_ai_profiles_on_key` (`key`, unique)
- `index_ai_profiles_on_enabled` (`enabled`)
- `index_ai_profiles_on_discarded_at` (`discarded_at`)

---

### 6.4. `ai_runs`

- **Model**: [`Ai::Run`](app/models/ai/run.rb)
- **Description**: Lightweight AI execution telemetry for feature, profile, latency, token usage, status, and failures. Full prompts/responses remain in chat messages or request context, not duplicated here.

| Column                 | Type       | Nullable | Default             | Description / Notes                    |
| :--------------------- | :--------- | :------: | :------------------ | :------------------------------------- |
| `id`                   | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                            |
| `ai_profile_id`        | `uuid`     |    ✔️    | `NULL`              | Optional FK to `ai_profiles.id` (nullable for profile-optional runs like `transcribe`, `ocr`, `tts`) |
| `user_id`              | `uuid`     |    ❌    | -                   | FK to `users.id`                       |
| `chat_message_id`      | `uuid`     |    ✔️    | `NULL`              | Optional FK to `chat_messages.id`      |
| `feature`              | `string`   |    ❌    | -                   | AI feature key                         |
| `provider`             | `string`   |    ❌    | -                   | Provider used                          |
| `model`                | `string`   |    ❌    | -                   | Provider model used                    |
| `status`               | `string`   |    ❌    | -                   | `processing`, `completed`, or `failed` |
| `input_messages_count` | `integer`  |    ✔️    | `NULL`              | Number of submitted messages           |
| `input_chars`          | `integer`  |    ✔️    | `NULL`              | Input character count                  |
| `output_chars`         | `integer`  |    ✔️    | `NULL`              | Output character count                 |
| `prompt_tokens`        | `integer`  |    ✔️    | `NULL`              | Provider prompt token count            |
| `completion_tokens`    | `integer`  |    ✔️    | `NULL`              | Provider completion token count        |
| `total_tokens`         | `integer`  |    ✔️    | `NULL`              | Provider total token count             |
| `cost`                 | `decimal`  |    ❌    | `0.0`               | Financial expenditure in USD (precision: 12, scale: 6) |
| `latency_ms`           | `integer`  |    ✔️    | `NULL`              | End-to-end provider latency            |
| `error`                | `text`     |    ✔️    | `NULL`              | Normalized failure message             |
| `metadata`             | `jsonb`    |    ❌    | `{}`                | Lightweight context labels (`Ai::Run::Metadata`) |
| `created_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                      |
| `updated_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                     |
| `discarded_by_id`      | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                    |
| `undiscarded_by_id`    | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                     |
| `discarded_at`         | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                  |
| `undiscarded_at`       | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp      |
| `created_at`           | `datetime` |    ❌    | -                   | Timestamp                              |
| `updated_at`           | `datetime` |    ❌    | -                   | Timestamp                              |

**Indexes & Foreign Keys**:

- `index_ai_runs_on_ai_profile_id` (`ai_profile_id`)
- `index_ai_runs_on_user_id` (`user_id`)
- `index_ai_runs_on_chat_message_id` (`chat_message_id`)
- `index_ai_runs_on_feature` (`feature`)
- `index_ai_runs_on_status` (`status`)
- `index_ai_runs_on_created_at` (`created_at`)
- `index_ai_runs_on_discarded_at` (`discarded_at`)
- FK to `ai_profiles(id)`, `users(id)`, and `chat_messages(id)`.

---

### 6.5. `ai_prices`

- **Model**: [`Ai::Price`](app/models/ai/price.rb)
- **Description**: Model pricing table storing token cost rates (per million tokens) for input, cached input, and output tokens in USD. Synced dynamically from the upstream open pricing registry.

| Column                    | Type       | Nullable | Default             | Description / Notes                                    |
| :------------------------ | :--------- | :------: | :------------------ | :----------------------------------------------------- |
| `id`                      | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                            |
| `provider`                | `string`   |    ❌    | -                   | Provider key (`deepseek`, `gemini`, `openai`, `anthropic`) |
| `model`                   | `string`   |    ❌    | -                   | Model identifier (`deepseek-chat`, `gpt-4o`, etc.)     |
| `currency`                | `string`   |    ❌    | `'usd'`             | Pricing currency (standardized to 3-letter lowercase usd) |
| `input_cost_per_million`  | `decimal`  |    ❌    | `0.0`               | Cost per 1,000,000 uncached input tokens (12,6)        |
| `cached_cost_per_million` | `decimal`  |    ❌    | `0.0`               | Cost per 1,000,000 prompt cache hit tokens (12,6)      |
| `output_cost_per_million` | `decimal`  |    ❌    | `0.0`               | Cost per 1,000,000 generated output tokens (12,6)      |
| `created_by_id`           | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                      |
| `updated_by_id`           | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                     |
| `discarded_by_id`         | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                    |
| `undiscarded_by_id`       | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                     |
| `discarded_at`            | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                  |
| `undiscarded_at`          | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp                      |
| `created_at`              | `datetime` |    ❌    | -                   | Timestamp                                              |
| `updated_at`              | `datetime` |    ❌    | -                   | Timestamp                                              |

**Indexes & Foreign Keys**:

- `index_ai_prices_on_provider_and_model` (`provider, model`, unique)
- `index_ai_prices_on_discarded_at` (`discarded_at`)
- FK to `users(id)` for created/updated/discarded/undiscarded user references.

---

## 7. Media & Storage

### 7.1. `assets`

- **Model**: [`Asset`](app/models/asset.rb)
- **Description**: Polymorphic storage tracking for files, images, videos, avatars, and audio with background compression lifecycle.

| Column              | Type       | Nullable | Default             | Description / Notes                                                                             |
| :------------------ | :--------- | :------: | :------------------ | :---------------------------------------------------------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                                                     |
| `name`              | `string`   |    ❌    | -                   | File original name / identifier                                                                 |
| `title`             | `string`   |    ✔️    | `NULL`              | Human-friendly display title (defaults to name / original filename upon creation)               |
| `description`       | `text`     |    ✔️    | `NULL`              | Optional asset description or caption                                                           |
| `url`               | `string`   |    ❌    | -                   | Accessible CDN or storage URL                                                                   |
| `storage_key`       | `string`   |    ✔️    | `NULL`              | Cloud bucket path (e.g. `user/{user_id}/avatar_profile_12345.png`)                              |
| `type`              | `string`   |    ❌    | `"general"`         | Semantic role: `general`, `avatar`, `thumbnail`, `subtitle`, `tts`, `attachment` (STI disabled) |
| `source`            | `string`   |    ❌    | `"upload"`          | Source: `upload`, `google`                                                                      |
| `format`            | `string`   |    ✔️    | `NULL`              | Media kind: `image`, `audio`, `video`, `doc`, `subtitle`                                        |
| `extension`         | `string`   |    ✔️    | `NULL`              | File extension without dot                                                                      |
| `size_bytes`        | `bigint`   |    ✔️    | `NULL`              | File size in bytes                                                                              |
| `duration_secs`     | `integer`  |    ✔️    | `NULL`              | Video/audio duration in seconds                                                                 |
| `status`            | `string`   |    ❌    | `"pending"`         | Pipeline status: `pending`, `processing`, `ready`, `optimal`, `failed`                          |
| `extracted_text`    | `text`     |    ✔️    | `NULL`              | Cached text extracted from documents, OCR images, or audio attachments for AI chat context      |
| `metadata`          | `jsonb`    |    ❌    | `{}`                | Strictly typed metadata sub-model ([`Asset::Metadata`](app/models/asset/metadata.rb), including direct-upload state keys `upload_id`, `upload_strategy`, `upload_part_size`, `upload_total_parts`, `intended_parent_asset_id`) |
| `assetable_type`    | `string`   |    ✔️    | `NULL`              | Polymorphic owner type (`User`, `Chat::Message`, etc.)                                          |
| `assetable_id`      | `uuid`     |    ✔️    | `NULL`              | Polymorphic owner ID                                                                            |
| `parent_asset_id`   | `uuid`     |    ✔️    | `NULL`              | Source asset for a thumbnail or subtitle child (compressible video or audio parent)             |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                                               |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                                                              |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                                                             |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                                                              |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                                           |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Soft delete restoration timestamp                                                               |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                                                                                       |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                                                                                       |

**Indexes**:

- `index_assets_on_url` (`url`, unique)
- `index_assets_on_assetable_type_and_assetable_id` (`assetable_type`, `assetable_id`)
- `index_assets_on_parent_asset_id` (`parent_asset_id`)
- `index_assets_on_name` (`name`)
- `index_assets_on_title` (`title`)
- `index_assets_on_status` (`status`)
- `index_assets_on_type` (`type`)
- `index_assets_on_discarded_at` (`discarded_at`)

**Storage Partition Independence**:

- `Asset` has no knowledge of Garage environment partitions and all model and controller queries cover the complete assets table. Garage alone applies or preserves `dev/`, `uat/`, and `prod/` storage-key prefixes. Super-admin storage statistics aggregate every database asset.

**Generated Video Thumbnails**:

- A compressible video or audio parent may own one thumbnail and one subtitle. That one-of-each rule is enforced on `Asset` (`type` unique per `parent_asset_id`), not by a unique database index. Thumbnail generation runs asynchronously on the `media` queue, stores a WebP object beside its source video, and preserves the original asset's polymorphic owner. Admin may also upload an image thumbnail for a compressible video or audio parent; uploaded SVG thumbnails remain `pending` while `Media::ConvertImageJob` stores the PNG replacement and then hands it to the normal image-compression pipeline. The automatic compression is pass one, so a meaningfully reduced PNG remains eligible for the configured manual second pass. `.srt` and `.vtt` children are stored as `type`/`format` `subtitle` and are not compressed; admin attaches or replaces them with `POST /v1/admin/assets/:id/subtitle/upload`.

**Child Asset Type Immutability & Parent Assignment**:

- Child assets (assets created as or converted to child types with `parent_asset_id.present?`, such as thumbnails and subtitles) have immutable types once established. The `type` attribute cannot be updated or changed away from its designated child role (`thumbnail` or `subtitle`). Standalone main assets can be transitioned to child types (`thumbnail` or `subtitle`) by assigning a valid parent asset (automatically replacing and purging an existing parent thumbnail when assigned). Parent assets cannot be child assets themselves, nor can an asset be assigned to itself as parent.

**Audio Compression**:

- Compressible audio extensions (`mp3`, `wav`, `m4a`, `aac`, `ogg`, `flac`, `amr`) follow the same optimal-first `media` queue pipeline as images and videos. WAV, FLAC, OGG, and AMR are normalized to `m4a` (AAC); the asset `extension` is updated to `m4a` while the original storage object is safely replaced.

---

## 8. User Feedback

### 8.1. `feedbacks`

- **Model**: [`Feedback`](app/models/feedback.rb)
- **Description**: In-app feedback reports, ratings, bug tickets, and admin triage tracking. Clients send `app_version`; Core stores nullable `version_id`.

| Column              | Type       | Nullable | Default             | Description / Notes                                                                                                                                |
| :------------------ | :--------- | :------: | :------------------ | :------------------------------------------------------------------------------------------------------------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                                                                                                        |
| `user_id`           | `uuid`     |    ✔️    | `NULL`              | Submitting user (optional for guest feedback)                                                                                                      |
| `content`           | `text`     |    ❌    | -                   | Feedback message / report                                                                                                                          |
| `rating`            | `integer`  |    ✔️    | `NULL`              | Star rating (1..5)                                                                                                                                 |
| `category`          | `string`   |    ❌    | `"general"`         | Enum: `general`, `bug`, `feature`, `improvement`, etc.                                                                                             |
| `priority`          | `string`   |    ❌    | `"normal"`          | Enum: `low`, `normal`, `high`, `urgent`                                                                                                            |
| `status`            | `string`   |    ❌    | `"new"`             | Enum: `new`, `in_progress`, `resolved`, `closed`                                                                                                   |
| `platform`          | `string`   |    ❌    | `"web"`             | Enum: `web`, `ios`, `android`                                                                                                                      |
| `admin_notes`       | `text`     |    ✔️    | `NULL`              | Internal triage / resolver comments                                                                                                                |
| `version_id`        | `uuid`     |    ✔️    | `NULL`              | Matching `Client::Version` if ingest `app_version` matches `number`. API still accepts `app_version`; serializers derive it from `version.number`. |
| `browser`           | `string`   |    ✔️    | `NULL`              | Client browser                                                                                                                                     |
| `os`                | `string`   |    ✔️    | `NULL`              | Operating system                                                                                                                                   |
| `device`            | `string`   |    ✔️    | `NULL`              | Client hardware                                                                                                                                    |
| `page`              | `string`   |    ✔️    | `NULL`              | Source page URL or route                                                                                                                           |
| `metadata`          | `jsonb`    |    ❌    | `{}`                | Validated key-value hash (`Feedback::Metadata`: `app_version`, `locale`, `user_agent`, `viewport`) |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                                                                                                  |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                                                                                                                 |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                                                                                                                |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                                                                                                                 |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                                                                                              |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                                                                                                                                          |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                                                                                                                                          |

**Indexes & Foreign Keys**:

- `index_feedbacks_on_user_id` (`user_id`)
- `index_feedbacks_on_category` (`category`)
- `index_feedbacks_on_priority` (`priority`)
- `index_feedbacks_on_status` (`status`)
- `index_feedbacks_on_platform` (`platform`)
- `index_feedbacks_on_rating` (`rating`)
- `index_feedbacks_on_created_at` (`created_at`)
- `index_feedbacks_on_discarded_at` (`discarded_at`)
- `index_feedbacks_on_version_id` (`version_id`)
- FK to `users(id)`; FK to `client_versions(id)` `ON DELETE NULL`.

---

## 9. Diagnostics & Logging

### 9.1. `client_logs`

- **Model**: [`Client::Log`](app/models/client/log.rb)
- **Description**: Frontend client runtime error tracking, session snapshots, and resolution management. Clients send `app_version`; Core stores nullable `version_id`.

| Column                 | Type       | Nullable | Default             | Description / Notes                                                                                                                                |
| :--------------------- | :--------- | :------: | :------------------ | :------------------------------------------------------------------------------------------------------------------------------------------------- |
| `id`                   | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                                                                                                        |
| `user_id`              | `uuid`     |    ✔️    | `NULL`              | Authenticated user (if logged in)                                                                                                                  |
| `message`              | `string`   |    ❌    | -                   | Error message string                                                                                                                               |
| `severity`             | `string`   |    ❌    | `"error"`           | `debug`, `info`, `warning`, `error`, `critical`                                                                                                    |
| `platform`             | `string`   |    ✔️    | `NULL`              | `web`, `ios`, `android`                                                                                                                            |
| `environment`          | `string`   |    ✔️    | `NULL`              | `development`, `staging`, `production`                                                                                                             |
| `url`                  | `string`   |    ✔️    | `NULL`              | Page URL where error triggered                                                                                                                     |
| `method`               | `string`   |    ✔️    | `NULL`              | Associated HTTP method                                                                                                                             |
| `user_agent`           | `string`   |    ✔️    | `NULL`              | User Agent string                                                                                                                                  |
| `version_id`           | `uuid`     |    ✔️    | `NULL`              | Matching `Client::Version` if ingest `app_version` matches `number`. API still accepts `app_version`; serializers derive it from `version.number`. |
| `os`                   | `string`   |    ✔️    | `NULL`              | Operating system                                                                                                                                   |
| `os_version`           | `string`   |    ✔️    | `NULL`              | OS version number                                                                                                                                  |
| `browser`              | `string`   |    ✔️    | `NULL`              | Browser family                                                                                                                                     |
| `device`               | `string`   |    ✔️    | `NULL`              | Hardware device info                                                                                                                               |
| `request_id`           | `string`   |    ✔️    | `NULL`              | Correlating server request ID                                                                                                                      |
| `occurrence_count`     | `integer`  |    ✔️    | `1`                 | Deduplicated occurrence count                                                                                                                      |
| `last_occurred_at`     | `datetime` |    ✔️    | `NULL`              | Most recent occurrence timestamp                                                                                                                   |
| `resolved_at`          | `datetime` |    ✔️    | `NULL`              | Triage resolution timestamp                                                                                                                        |
| `resolved_by_id`       | `uuid`     |    ✔️    | `NULL`              | FK to `users.id` who resolved                                                                                                                      |
| `metadata`             | `jsonb`    |    ❌    | `{}`                | Deterministic typed metadata (`Client::Log::Metadata`)                                                                                              |
| `cookies`              | `jsonb`    |    ✔️    | `{}`                | Cookie key snapshot                                                                                                                                |
| `local_storage_keys`   | `string[]` |    ✔️    | `[]`                | LocalStorage keys present (native PostgreSQL array, GIN indexed)                                                                                   |
| `session_storage_keys` | `string[]` |    ✔️    | `[]`                | SessionStorage keys present (native PostgreSQL array, GIN indexed)                                                                                 |
| `stack_trace`          | `text[]`   |    ✔️    | `[]`                | Structured stack trace frames (native PostgreSQL array)                                                                                            |
| `created_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                                                                                                  |
| `updated_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                                                                                                                 |
| `discarded_at`         | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                                                                                              |
| `created_at`           | `datetime` |    ❌    | -                   | Timestamp                                                                                                                                          |
| `updated_at`           | `datetime` |    ❌    | -                   | Timestamp                                                                                                                                          |

**Indexes & Foreign Keys**:

- `index_client_logs_on_local_storage_keys` (GIN: `local_storage_keys`)
- `index_client_logs_on_session_storage_keys` (GIN: `session_storage_keys`)
- `index_client_logs_on_platform_and_severity` (`platform`, `severity`)
- `index_client_logs_on_user_id_and_created_at` (`user_id`, `created_at`)
- `index_client_logs_on_user_id` (`user_id`)
- `index_client_logs_on_environment` (`environment`)
- `index_client_logs_on_resolved_at` (`resolved_at`)
- `index_client_logs_on_resolved_by_id` (`resolved_by_id`)
- `index_client_logs_on_version_id` (`version_id`)
- FKs to `users(id)` for `user_id`, `resolved_by_id`, `created_by_id`, `updated_by_id`; FK to `client_versions(id)` `ON DELETE NULL`.

---

## 10. Multi-Channel Notifications

### 10.1. `notifications`

- **Model**: [`Notification`](app/models/notification.rb)
- **Description**: Central multi-channel notification registry managing content, placeholders, counters, and provider template IDs for In-App (Socket), Push Notifications, and Email.

| Column              | Type       | Nullable | Default             | Description / Notes                                        |
| :------------------ | :--------- | :------: | :------------------ | :--------------------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                |
| `event`             | `string`   |    ❌    | -                   | Unique event key (e.g. `welcome`, `general_announcement`)  |
| `name`              | `string`   |    ❌    | -                   | Human-readable notification name                           |
| `description`       | `text`     |    ✔️    | `NULL`              | Administrative description                                 |
| `category`          | `string`   |    ❌    | `broadcast`         | `system`, `marketing`, or `broadcast`                      |
| `link`              | `string`   |    ✔️    | `NULL`              | Default target navigation URL/path                         |
| `cta_text`          | `string`   |    ✔️    | `NULL`              | Call-to-action button text for destination link            |
| `clients`           | `string[]` |    ❌    | `['web', 'mobile']` | Target client platforms (`web`, `mobile`)                  |
| `admin`             | `boolean`  |    ❌    | `true`              | Indicates if notification is available for admin broadcast |
| `metadata`          | `jsonb`    |    ✔️    | `{}`                | Validated key-value hash (`Notification::Metadata`: `source`, `product_name`, `active_until`, `amount`, `currency`) |
| `in_app_title`      | `string`   |    ✔️    | `NULL`              | In-app notification title template                         |
| `in_app_body`       | `text`     |    ✔️    | `NULL`              | In-app notification body template                          |
| `push_title`        | `string`   |    ✔️    | `NULL`              | Push notification title template                           |
| `push_body`         | `text`     |    ✔️    | `NULL`              | Push notification body template                            |
| `push_template_id`  | `string`   |    ✔️    | `NULL`              | Provider-agnostic push template ID                         |
| `email_subject`     | `string`   |    ✔️    | `NULL`              | Email subject line template                                |
| `email_body`        | `text`     |    ✔️    | `NULL`              | Email HTML body template                                   |
| `email_template_id` | `string`   |    ✔️    | `NULL`              | Provider-agnostic transactional email template ID          |
| `sent_count`        | `integer`  |    ❌    | `0`                 | Total dispatches count                                     |
| `read_count`        | `integer`  |    ❌    | `0`                 | Total read receipts count                                  |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Admin author FK (`users.id`)                               |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Last updater FK (`users.id`)                               |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Discard actor FK (`users.id`)                              |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Undiscard actor FK (`users.id`)                            |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                      |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Undiscard timestamp                                        |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                                                  |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                                                  |

**Indexes & Foreign Keys**:

- `index_notifications_on_event` (`event`)
- `index_notifications_on_category` (`category`)
- `index_notifications_on_discarded_at` (`discarded_at`)
- FKs to `users(id)` for `created_by_id`, `updated_by_id`, `discarded_by_id`, `undiscarded_by_id`.

### 10.2. `user_notifications`

- **Model**: [`UserNotification`](app/models/user_notification.rb)
- **Description**: Persistent historical inbox store for user in-app notifications dispatched via ActionCable WebSocket. Stores immutable snapshot text rendered at dispatch time.

| Column              | Type       | Nullable | Default             | Description / Notes                                                   |
| :------------------ | :--------- | :------: | :------------------ | :-------------------------------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                           |
| `user_id`           | `uuid`     |    ❌    | -                   | Recipient user FK (`users.id`)                                        |
| `notification_id`   | `uuid`     |    ✔️    | `NULL`              | Originating notification FK (`notifications.id`, nullified on delete) |
| `title`             | `string`   |    ❌    | -                   | Immutable rendered title                                              |
| `message`           | `text`     |    ❌    | -                   | Immutable rendered body message                                       |
| `link`              | `string`   |    ✔️    | `NULL`              | Deep link target URL or app route                                     |
| `clients`           | `string[]` |    ❌    | `['web', 'mobile']` | Target client platforms (`web`, `mobile`)                             |
| `metadata`          | `jsonb`    |    ❌    | `{}`                | Validated key-value hash (`UserNotification::Metadata`, including `type`, `source`, `user_name`, `time`, `cta_text`, `error`, `assets`, `product_name`, `active_until`, `amount`, `currency`, `asset_id`, `status`, `size_bytes`, `url`, `message_id`, `message_ids`, `room_id`, `order_id`, `channel`, `thumbnail`) |
| `operation_id`      | `string`   |    ✔️    | `NULL`              | Optional background operation correlation ID                          |
| `operation_type`    | `string`   |    ✔️    | `NULL`              | Optional background operation type                                    |
| `operation_status`  | `string`   |    ✔️    | `NULL`              | Optional background operation status                                  |
| `read_at`           | `datetime` |    ✔️    | `NULL`              | Read status timestamp                                                 |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Creator FK (`users.id`)                                               |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Last updater FK (`users.id`)                                          |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Discard actor FK (`users.id`)                                         |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Undiscard actor FK (`users.id`)                                       |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                 |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Undiscard timestamp                                                   |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp                                                             |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp                                                             |

**Indexes & Foreign Keys**:

- `index_user_notifications_on_clients` (GIN: `clients`)
- `index_user_notifications_on_user_id_and_created_at` (`user_id`, `created_at`)
- `index_user_notifications_on_user_id_and_read_at` (`user_id`, `read_at`)
- `index_user_notifications_on_user_id_and_operation_id` (`user_id`, `operation_id`) - idempotency scoped uniqueness via model validation (`validates :operation_id, uniqueness: { scope: :user_id }, allow_nil: true`)
- `index_user_notifications_on_discarded_at` (`discarded_at`)
- FK to `users(id)` on delete cascade.
- FK to `notifications(id)` on delete nullify.
- FKs to `users(id)` for `created_by_id`, `updated_by_id`, `discarded_by_id`, `undiscarded_by_id`.

---

## 11. Versions & Installs

### 11.1. `client_versions`

- **Model**: [`Client::Version`](app/models/client/version.rb)
- **Description**: Global mobile/web marketing versions. Force-update is stored per row (`is_force_update`). Only one kept row may be `published` at a time: saving a published version yanks every other kept published row. Public check computes `update_required` (client behind the live version) and `must_update` (the live version is force and greater than the client). Store listing URLs live in `settings` (`store.ios_url`, `store.android_url`), not on this table.

| Column                 | Type       | Nullable | Default             | Description / Notes                                                                                           |
| :--------------------- | :--------- | :------: | :------------------ | :------------------------------------------------------------------------------------------------------------ |
| `id`                   | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                                                                   |
| `number`               | `string`   |    ❌    | -                   | Marketing semver `x.y.z`, unique among kept rows                                                              |
| `title`                | `string`   |    ❌    | -                   | Release title                                                                                                 |
| `description`          | `text`     |    ✔️    | `NULL`              | Release notes                                                                                                 |
| `is_force_update`      | `boolean`  |    ❌    | `false`             | Client::Version flag; public check exposes computed `must_update`, not this column                            |
| `status`               | `string`   |    ❌    | `"draft"`           | Frozen enum: `draft`, `published`, `yanked` (`VersionConstants::Status`). Unique among kept `published` rows. |
| `released_at`          | `datetime` |    ✔️    | `NULL`              | Set on first publish if blank; future value = scheduled. UTC.                                                 |
| `ios_build_number`     | `integer`  |    ✔️    | `NULL`              | Informational iOS `CFBundleVersion`; unique among kept when present. Not used for `must_update`.              |
| `android_build_number` | `integer`  |    ✔️    | `NULL`              | Informational Android `versionCode`; unique among kept when present. Not used for `must_update`.              |
| `metadata`             | `jsonb`    |    ✔️    | `{}`                | Validated key-value hash (`Client::Version::Metadata`: `release_notes`, `min_os_version`)                     |
| `created_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                                                             |
| `updated_by_id`        | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                                                                            |
| `discarded_by_id`      | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                                                                           |
| `undiscarded_by_id`    | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                                                                            |
| `discarded_at`         | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                                                         |
| `undiscarded_at`       | `datetime` |    ✔️    | `NULL`              | Restore timestamp                                                                                             |
| `created_at`           | `datetime` |    ❌    | -                   | Timestamp (UTC)                                                                                               |
| `updated_at`           | `datetime` |    ❌    | -                   | Timestamp (UTC)                                                                                               |

**Indexes & Foreign Keys**:

- `index_client_versions_on_number` (`number`, unique)
- `index_client_versions_on_ios_build_number` (`ios_build_number`, unique)
- `index_client_versions_on_android_build_number` (`android_build_number`, unique)
- `index_client_versions_on_status` (`status`) - single published version enforced via `yank_other_published_versions` model callback
- `index_client_versions_on_released_at` (`released_at`)
- `index_client_versions_on_discarded_at` (`discarded_at`)
- FKs: audit columns → `users(id)`.

**Live scope** (public check): kept + `status = published` + (`released_at` is `NULL` or `<= now`). At most one kept published row exists. Versions are discard/undiscard only (non-destroyable). `install_count` is computed (kept `client_user_versions` rows whose `version_id` matches); it is not a stored column. Feedback and client-log ingest send `app_version` (marketing semver); Core links `version_id` when a kept `client_versions.number` matches (using `lookup_by_number` which resolves raw semver or `+build` suffix), otherwise null. Context and metadata retain the client's build number and full version details.

### 11.2. `client_user_versions`

- **Model**: [`Client::UserVersion`](app/models/client/user_version.rb)
- **Description**: Current client snapshot per user per platform (`web` / `android` / `ios`). One kept row per pair; repeat checks update `number`, `build_number`, and `last_seen_at`. `User#latest_user_version` is the kept row with the newest `last_seen_at` (Administrate user show).

| Column              | Type       | Nullable | Default             | Description / Notes                                              |
| :------------------ | :--------- | :------: | :------------------ | :--------------------------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                      |
| `user_id`           | `uuid`     |    ❌    | -                   | FK to `users.id`                                                 |
| `platform`          | `string`   |    ❌    | -                   | Frozen enum: `web`, `android`, `ios` (`AuthConstants::Platform`) |
| `number`            | `string`   |    ❌    | -                   | Client marketing semver last reported                            |
| `build_number`      | `integer`  |    ✔️    | `NULL`              | Client `build_number` snapshot; informational only               |
| `version_id`        | `uuid`     |    ✔️    | `NULL`              | Matching `Client::Version` if `number` matches a version         |
| `last_seen_at`      | `datetime` |    ❌    | -                   | Last successful authenticated check (UTC)                        |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                               |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                              |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                               |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                            |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Restore timestamp                                                |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp (UTC)                                                  |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp (UTC)                                                  |

**Indexes & Foreign Keys**:

- `index_client_user_versions_on_user_id_and_platform` (`user_id`, `platform`, unique)
- `index_client_user_versions_on_number` (`number`)
- `index_client_user_versions_on_last_seen_at` (`last_seen_at`)
- `index_client_user_versions_on_discarded_at` (`discarded_at`)
- `index_client_user_versions_on_user_id` (`user_id`)
- `index_client_user_versions_on_version_id` (`version_id`)
- FK to `users(id)`; FK to `client_versions(id)` `ON DELETE NULL`.

### 11.3. `settings`

- **Model**: [`Setting`](app/models/setting.rb)
- **Description**: Typed key-value runtime configuration registry persisted in PostgreSQL (`59` seeded keys across `8` categories, including public mobile IAP flags `payment.iap_ios_enabled` and `payment.iap_android_enabled`) so operators can update operational parameters without redeploying the server or inflating `.env`. Reads are cached via `SettingService` (60s TTL, automatic cache invalidation on write) with registry fallback before seeding; environment-locked storage topology (`S3_*`, `STORAGE_PROVIDER`) remains in `.env`.

| Column              | Type       | Nullable | Default             | Description / Notes                                                                                                    |
| :------------------ | :--------- | :------: | :------------------ | :--------------------------------------------------------------------------------------------------------------------- |
| `id`                | `uuid`     |    ❌    | `gen_random_uuid()` | Primary Key                                                                                                            |
| `key`               | `string`   |    ❌    | -                   | Unique dotted lowercase namespace (`general`, `auth`, `email`, `notification`, `payment`, `ai`, `speech`, `media`) |
| `category`          | `string`   |    ❌    | -                   | Enum: `general`, `auth`, `email`, `notification`, `payment`, `ai`, `speech`, `media` (`SettingConstants::Category`) |
| `label`             | `string`   |    ❌    | -                   | Human-readable title displayed in Admin UI                                                                             |
| `description`       | `text`     |    ❌    | -                   | Plain-English explanation of runtime impact                                                                            |
| `value_type`        | `string`   |    ❌    | `"string"`          | Enum: `string`, `integer`, `decimal`, `boolean`, `url` (`SettingConstants::ValueType`)                              |
| `value`             | `text`     |    ✔️    | `NULL`              | Current runtime value stored as string; cast via `typed_value`                                                         |
| `default_value`     | `text`     |    ✔️    | `NULL`              | Registry default restored by reset action                                                                              |
| `allowed_values`    | `jsonb`    |    ❌    | `[]`                | Optional enum list constraining valid `value` choices                                                                  |
| `is_public`         | `boolean`  |    ❌    | `false`             | Exposes `key => typed_value` on unauthenticated `GET /v1/settings/public` when `true`                                  |
| `created_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Creator                                                                                                      |
| `updated_by_id`     | `uuid`     |    ✔️    | `NULL`              | Auditing: Modifier                                                                                                     |
| `discarded_by_id`   | `uuid`     |    ✔️    | `NULL`              | Auditing: Discarder                                                                                                    |
| `undiscarded_by_id` | `uuid`     |    ✔️    | `NULL`              | Auditing: Restorer                                                                                                     |
| `discarded_at`      | `datetime` |    ✔️    | `NULL`              | Soft delete timestamp                                                                                                  |
| `undiscarded_at`    | `datetime` |    ✔️    | `NULL`              | Restore timestamp                                                                                                      |
| `created_at`        | `datetime` |    ❌    | -                   | Timestamp (UTC)                                                                                                        |
| `updated_at`        | `datetime` |    ❌    | -                   | Timestamp (UTC)                                                                                                        |

**Indexes & Foreign Keys**:

- `index_settings_on_key` (`key`, unique)
- `index_settings_on_category` (`category`)
- `index_settings_on_is_public` (`is_public`)
- `index_settings_on_discarded_at` (`discarded_at`)
- Auditing indexes on `created_by_id`, `updated_by_id`, `discarded_by_id`, `undiscarded_by_id` (FKs → `users(id)`).

---

## 12. Summary Matrix of Core Tables

| Table Name               | Model                                                                                                           | Domain         | Soft Deletion | Audited | Polymorphic Targets                  |
| :----------------------- | :-------------------------------------------------------------------------------------------------------------- | :------------- | :-----------: | :-----: | :----------------------------------- |
| `users`                  | [`User`](app/models/user.rb)                                   | IAM            |      ✔️       |   ✔️    | -                                    |
| `iam_roles`              | [`Iam::Role`](app/models/iam/role.rb)                          | IAM            |      ✔️       |   ✔️    | -                                    |
| `iam_permissions`        | [`Iam::Permission`](app/models/iam/permission.rb)              | IAM            |      ✔️       |   ✔️    | -                                    |
| `iam_user_roles`         | [`Iam::UserRole`](app/models/iam/user_role.rb)                 | IAM            |      ✔️       |   ✔️    | -                                    |
| `iam_role_permissions`   | [`Iam::RolePermission`](app/models/iam/role_permission.rb)     | IAM            |      ✔️       |   ✔️    | -                                    |
| `payment_products`       | [`Payment::Product`](app/models/payment/product.rb)            | Billing        |      ✔️       |   ✔️    | `assets` (`assetable`)               |
| `payment_subscriptions`  | [`Payment::Subscription`](app/models/payment/subscription.rb)  | Billing        |      ✔️       |   ✔️    | -                                    |
| `payment_purchases`      | [`Payment::Purchase`](app/models/payment/purchase.rb)          | Billing        |      ✔️       |   ✔️    | -                                    |
| `payment_webhook_events` | [`Payment::WebhookEvent`](app/models/payment/webhook_event.rb) | Billing        |      ✔️       |   ✔️    | -                                    |
| `coupons`                | [`Payment::Coupon`](app/models/payment/coupon.rb)              | Billing        |      ✔️       |   ✔️    | -                                    |
| `user_coupons`           | [`Payment::UserCoupon`](app/models/payment/user_coupon.rb)     | Billing        |      ✔️       |   ✔️    | -                                    |
| `accesses`               | [`Access`](app/models/access.rb)                               | Access Control |      ✔️       |   ✔️    | -                                    |
| `chat_rooms`             | [`Chat::Room`](app/models/chat/room.rb)                        | AI / Chat      |      ✔️       |   ✔️    | -                                    |
| `chat_messages`          | [`Chat::Message`](app/models/chat/message.rb)                  | AI / Chat      |      ✔️       |   ✔️    | `assets` (`assetable`)               |
| `ai_profiles`            | [`Ai::Profile`](app/models/ai/profile.rb)                      | AI / Chat      |      ✔️       |   ✔️    | -                                    |
| `ai_runs`                | [`Ai::Run`](app/models/ai/run.rb)                              | AI / Chat      |      ✔️       |   ✔️    | -                                    |
| `ai_prices`              | [`Ai::Price`](app/models/ai/price.rb)                          | AI / Chat      |      ✔️       |   ✔️    | -                                    |
| `assets`                 | [`Asset`](app/models/asset.rb)                                 | Media          |      ✔️       |   ✔️    | Belongs to `assetable` (Polymorphic) |
| `feedbacks`              | [`Feedback`](app/models/feedback.rb)                           | Support        |      ✔️       |   ✔️    | -                                    |
| `client_logs`            | [`Client::Log`](app/models/client/log.rb)                                                                       | Diagnostics    |      ✔️       |   ✔️    | -                                    |
| `notifications`          | [`Notification`](app/models/notification.rb)                   | Notifications  |      ✔️       |   ✔️    | -                                    |
| `user_notifications`     | [`UserNotification`](app/models/user_notification.rb)          | Notifications  |      ✔️       |   ✔️    | -                                    |
| `client_versions`        | [`Client::Version`](app/models/client/version.rb)                                                               | Versions       |      ✔️       |   ✔️    | -                                    |
| `client_user_versions`   | [`Client::UserVersion`](app/models/client/user_version.rb)                                                      | Versions       |      ✔️       |   ✔️    | -                                    |
| `settings`           | [`Setting`](app/models/setting.rb)                                                                       | Configuration  |      ✔️       |   ✔️    | -                                    |

---

## 13. Excluded Infrastructure Tables

The following tables are managed automatically by backend engine gems and are excluded from core application business logic:

| Engine / Gem                    | Tables Excluded                                                                                                                                                                                                                                                                                                                                                                                                          | Purpose                                                                     |
| :------------------------------ | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :-------------------------------------------------------------------------- |
| **Solid Queue**                 | `solid_queue_batch_executions`, `solid_queue_batches`, `solid_queue_blocked_executions`, `solid_queue_claimed_executions`, `solid_queue_failed_executions`, `solid_queue_jobs`, `solid_queue_pauses`, `solid_queue_processes`, `solid_queue_ready_executions`, `solid_queue_recurring_executions`, `solid_queue_recurring_tasks`, `solid_queue_scheduled_executions`, `solid_queue_semaphores`                           | PostgreSQL-backed ActiveJob asynchronous background job processing engine.  |
| **Solid Cable**                 | `solid_cable_messages`                                                                                                                                                                                                                                                                                                                                                                                                   | PostgreSQL-backed ActionCable WebSocket message bus.                        |
| **Solid Cache**                 | `solid_cache_entries`                                                                                                                                                                                                                                                                                                                                                                                                    | PostgreSQL-backed Rails caching store.                                      |
| **Rails Pulse**                 | `rails_pulse_deployments`, `rails_pulse_job_runs`, `rails_pulse_jobs`, `rails_pulse_operations`, `rails_pulse_queries`, `rails_pulse_requests`, `rails_pulse_routes`, `rails_pulse_summaries`                                                                                                                                                                                                                            | APM and SQL/request latency performance monitoring telemetry.               |
| **Rails Error Dashboard (RED)** | `rails_error_dashboard_applications`, `rails_error_dashboard_cascade_patterns`, `rails_error_dashboard_diagnostic_dumps`, `rails_error_dashboard_error_baselines`, `rails_error_dashboard_error_comments`, `rails_error_dashboard_error_logs`, `rails_error_dashboard_error_occurrences`, `rails_error_dashboard_rack_attack_events`, `rails_error_dashboard_storm_events`, `rails_error_dashboard_swallowed_exceptions` | Server-side exception tracking, error deduplication, and anomaly detection. |
