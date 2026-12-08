# Hybrid Offline-First SaaS Architecture Specification (v1)

> **Status:** Canonical Architecture Specification for v1 Hybrid SaaS Evolution  
> **Scope:** Single-Owner, Single-Active-Device (WhatsApp-Style), Hybrid Offline-First Flutter Client + Self-Hosted FastAPI & PostgreSQL Backend  
> **Note on Legacy Draft:** [SaaS_Build_Plan.md](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/docs/SaaS_Build_Plan.md) has been superseded and replaced by a pointer to this document. Do not use Node.js, multi-device LWW, or WebSocket sync for v1.  
> **Architectural Invariant:** Must strictly preserve the one-directional layering and feature-module rules defined in [AGENTS.md](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/AGENTS.md).

---

## 1. Core Product & Architecture Decisions (Locked for v1)

This product is **not** a pure always-online cloud SaaS. Its core Unique Selling Proposition (USP) is that garage operations continue smoothly with **zero internet dependency** during billing, parts lookup, job card management, and reporting, while still gaining SaaS licensing, server-backed recovery, and online financial controls.

| Decision Area | Locked v1 Choice | Rationale |
|---|---|---|
| **Target User Model** | **Single user (Shop Owner) per shop; 1 user per device** | Eliminates multi-staff RBAC and data-visibility complexity in v1. |
| **Device Concurrency** | **Single Active Device per account (WhatsApp-style lock)** | Eliminates offline multi-device race conditions (`currentStock`, `invoiceNumber`, concurrent `editBill`) for v1. Multi-device concurrency is explicitly deferred to v2. |
| **Backend Stack** | **FastAPI (Python) + PostgreSQL** on self-hosted Ubuntu server | Matches project direction in [Build_Plan.md](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/docs/Build_Plan.md) and keeps all data/backups on owner-controlled hardware. |
| **Sync Transport** | **Trigger-based + periodic HTTP REST (`POST /sync/push`, `GET /sync/pull`)** | Simple, firewall-friendly, stateless HTTP. **No WebSocket sync in v1.** |
| **Offline Login Grace** | **24 hours** from last successful online verification | Balances offline garage reliability with anti-sharing/subscription enforcement. |
| **Feature Gating** | **Single cryptographically signed Entitlement Token** (e.g., Ed25519 JWT) | Tamper-resistant offline gating verified by public key on device, enforced authoritatively on server. |
| **Personal Finance** | **100% Online-Only** (no offline reads/writes or local ledger authority) | Sensitive personal owner ledger lives authoritatively on the server. |
| **Delete Operations** | **100% Online-Only** (requires live server confirmation) | Prevents offline deletion desync, accidental data loss, and tombstone ambiguity across sync/restore. |
| **Backups** | **Self-hosted Ubuntu server only** (no Google Drive or 3rd-party cloud) | Satisfies data sovereignty; combines PostgreSQL automated backups + encrypted shop snapshot archives. |

---

## 2. System Topology & Layering Alignment

### 2.1 High-Level Hybrid Architecture

```mermaid
flowchart LR
    subgraph Device["Single Active Flutter Device"]
        UI["Screens & Widgets (Riverpod)"]
        Svc["Services (Business Logic + FeatureGate)"]
        LocalRepo["SQLite Repositories + Outbox"]
        OnlineRepo["API Repositories (Auth, Personal Finance, Deletes, Backup)"]
        SQLite[("Local Drift/SQLite\nshop_<shop_id>.sqlite\n(Current schema v7 -> v8)")]
        Sec["FlutterSecureStorage\n(Tokens + Signed Entitlement + Device Secret)"]
    end

    subgraph Server["Self-Hosted Ubuntu Server"]
        Nginx["Nginx Reverse Proxy (TLS)"]
        FastAPI["FastAPI Backend"]
        PG[("PostgreSQL\n(Tenant-Scoped by shop_id)")]
        Backups[("/var/backups/\n(pg_dump + Encrypted Shop Archives)")]
    end

    UI --> Svc
    Svc --> LocalRepo
    Svc --> OnlineRepo
    LocalRepo --> SQLite
    Svc --> Sec
    OnlineRepo -- "HTTPS REST" --> Nginx
    LocalRepo -. "Trigger + Periodic Sync\nPOST /sync/push | GET /sync/pull" .-> Nginx
    Nginx --> FastAPI
    FastAPI --> PG
    FastAPI --> Backups
```

### 2.2 Compliance with `AGENTS.md`

- **One-directional layering remains intact:** `Screens/Widgets → Providers → Services → Repository Interfaces → Implementations (SQLite or API)`.
- **No direct DB calls from UI/Providers:** Online-only modules (Auth, Subscription, Personal Finance, Server Backups) use `repositories/api/` implementations behind existing or new `repositories/interfaces/` contracts—Services stay backend-agnostic.
- **Transaction abstraction needed:** Currently [BillingService](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/billing/services/billing_service.dart#L25) and [PurchaseService](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/purchases/services/purchase_service.dart#L11) take `AppDatabase` directly to invoke `database.transaction(...)`. Before adding the sync outbox, introduce a `TransactionRunner` interface in `core/` so Services execute atomic local writes (domain table + `sync_outbox` insert) without importing `app_database.dart` directly.

---

## 3. Multi-Tenancy & Evolving `EstablishmentConfig` / `ShopSettings`

### 3.1 Current State in Codebase
1. [EstablishmentConfig](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/core/config/establishment_config.dart) holds compile-time fallback constants (`Mestry Motors`, phone, address, services).
2. In `schemaVersion = 7` of [app_database.dart](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/database/app_database.dart#L189-L204), `ShopSettingsTable` (`shop_settings`) was added with a single hardcoded row ID `'primary_shop'` in [SqliteShopSettingsRepository](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/settings/repositories/sqlite/sqlite_shop_settings_repository.dart#L8).

### 3.2 How Tenant Scoping Works in Hybrid v1
A **Tenant** equals one **Shop** (`shop_id` UUID). Because v1 targets a single owner per shop:

1. **First-Time Login & Onboarding Setup:**
   - User creates an account / logs in via FastAPI.
   - If the user has no `shop` yet, the onboarding flow collects their business profile ([ShopSettings](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/settings/models/shop_settings.dart): `businessName`, `ownerName`, `phone`, `address`, `services`, `upiId`).
   - FastAPI creates the `shops` row, assigns a server-generated `shop_id` UUID, binds `owner_user_id = user.id`, and returns the `Shop` record + initial signed Entitlement Token.
   - `EstablishmentConfig` remains **only** as an empty/default form template or fallback for unmigrated legacy imports—never as a live shop identity after login.
2. **Backend Isolation (PostgreSQL):**
   - Every tenant-owned table in PostgreSQL includes `shop_id UUID NOT NULL REFERENCES shops(id)`.
   - FastAPI extracts `shop_id` strictly from the verified JWT / database membership—**never** from a client-supplied query param or body field without ownership verification.
   - Unique constraints like `part_number` (`Parts`) and `invoice_number` (`Invoices`) become composite constraints scoped per tenant: `UNIQUE (shop_id, part_number)` and `UNIQUE (shop_id, invoice_number)`.
3. **Client Isolation (Local SQLite):**
   - Instead of a single static filename `inventory_management.sqlite` ([app_database.dart#L319](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/database/app_database.dart#L319)), store one SQLite database file per `shop_id`: `shop_<shop_id>.sqlite`.
   - **Legacy Upgrade Path:** When an existing single-shop user upgrades and creates/links their SaaS shop for the first time, `LegacyMigrationService` detects `inventory_management.sqlite`, pre-fills `ShopSetupScreen` from `shop_settings` (`'primary_shop'`), copies the DB to `shop_<shop_id>.sqlite` (running Drift `v7 → v8`), queues all synced business rows into `sync_outbox`, uploads legacy `personal_finance_*` rows once via `POST /api/v1/personal-finance/import`, and renames the old file to `inventory_management.sqlite.migrated.bak`.
   - Logging out or switching accounts never leaks one shop's SQLite rows into another shop's session.

---

## 4. WhatsApp-Style Single Active Device Lock

Because **selling, billing, inventory adjustments, purchases, and job card edits happen on 1 active device only in v1**, the server enforces a strict **Single Active Device** invariant (just like primary-device WhatsApp):

### 4.1 Device Registration & Handover Flow

```mermaid
sequenceDiagram
    participant DevA as Device A (Old Phone)
    participant API as FastAPI Server
    participant DevB as Device B (New Phone)

    DevB->>API: POST /api/v1/auth/login (email/phone, password, device_id)
    API-->>DevB: 409 ACTIVE_DEVICE_CONFLICT { active_device_name, last_seen_at }
    Note over DevB: Warn: "Any unsynced offline bills on your previous device will not sync automatically."
    DevB->>API: POST /api/v1/auth/login { ..., force_takeover: true }
    API->>API: TX: Revoke Device A tokens, set shops.active_device_id = DevB
    API-->>DevB: 200 OK { access_token, refresh_token, entitlement_token }
    DevB->>API: GET /api/v1/sync/pull?cursor=0
    API-->>DevB: Full shop dataset up to latest server_seq
    DevA->>API: POST /api/v1/sync/push (or refresh / delete)
    API-->>DevA: 401 DEVICE_SESSION_REPLACED
    Note over DevA: Keep shop_<shop_id>.sqlite intact; clear tokens & return cleanly to LoginScreen
```

### 4.2 Rules Enforced by Single Active Device
1. **Unilateral Takeover with Explicit Data-Loss Warning:** Logging in on a second device (Phone B) when another device is active (`409 ACTIVE_DEVICE_CONFLICT`) prompts the owner with an explicit confirmation warning:
   > *"Any unsynced offline bills on your previous device will not sync automatically."*
   Only after explicit confirmation does Phone B send `force_takeover: true`.
2. **Instant Revocation on Server:** Once `shops.active_device_id` switches to Device B, every API endpoint (`/auth/refresh`, `/sync/push`, `/sync/pull`, `/backups/*`, and delete endpoints) verifies `jwt.device_id == shop.active_device_id`. Any request from Device A fails immediately with `401 DEVICE_SESSION_REPLACED`.
3. **Non-Destructive Re-Login on Device A (`401 DEVICE_SESSION_REPLACED`):**
   - When Device A receives `401 DEVICE_SESSION_REPLACED`, it clears only its local auth tokens (`FlutterSecureStorage`), stops background sync retries, **preserves `shop_<shop_id>.sqlite` (including `sync_outbox`) intact**, and navigates cleanly to `LoginScreen` with a plain-English notice so the user can re-sign in without losing local data.
4. **Why This Eliminates v1 Concurrency Bugs:**
   - **No `currentStock` split-brain:** Only one device creates `Purchases`, `ServiceParts`, and `StockMovements` at a time.
   - **No `invoiceNumber` collision:** Only one device increments `Counters('invoice_number')` at a time; single integer sequential GST/garage invoice numbers (`#1, #2, #3...`) continue working unchanged.
   - **No concurrent `editBill()` conflicts:** Only one device edits invoices or job cards.

---

## 5. Authentication, 24-Hour Offline Grace & Single Signed Entitlement Token

### 5.1 Auth & User Model (Backend PostgreSQL)
Since v1 is single-user (owner-only, 1 user = 1 shop), keep the model simple:
- **`users`**: `id (UUID PK)`, `email (UNIQUE)`, `phone (UNIQUE)`, `password_hash` (Argon2id), `display_name`, `is_active`, `created_at`, `deleted_at`.
- **`shops`**: `id (UUID PK)`, `owner_user_id (FK -> users.id)`, `business_name`, `owner_name`, `phone`, `address`, `services`, `upi_id`, `active_device_id (TEXT/UUID NULL — stores client device_id directly)`, `sync_epoch (INT DEFAULT 1)`, `created_at`, `updated_at`.
- **`refresh_tokens`**: `id (UUID PK)`, `user_id (FK)`, `device_id (TEXT)`, `token_hash (UNIQUE)`, `expires_at`, `is_revoked`, `created_at`.

### 5.2 24-Hour Offline Login Grace Period (Expiry UX & Anti-Rollback)
1. **Online Verification on Startup & Sync:** Every app launch (when online), login, `/auth/refresh`, `/sync/push`, and `/sync/pull` verifies the session and returns a fresh **Signed Entitlement Token** containing `verified_at` and `offline_grace_until = verified_at + 24 hours`.
2. **Client Storage (`FlutterSecureStorage` with `AndroidOptions(resetOnError: true)`):**
   - `access_token` (15-minute TTL)
   - `refresh_token` (30-day rotating TTL)
   - `device_id` (UUID stored on device; sent in `X-Device-Id` over HTTPS)
   - `entitlement_token` (single Ed25519 signed JWS)
   - `clock_high_water_mark_ms` (high-water mark of the latest trusted wall-clock timestamp seen by the app, updated on startup, app resume, and sync).
3. **Anti-Clock-Rollback Protection:**
   - Because an offline device's system clock can be manually turned back to bypass `offline_grace_until`, the client compares `current_wall_clock_ms` against `clock_high_water_mark_ms` with a small **`5-minute` clock-skew tolerance** (`~300,000 ms`).
   - If `current_wall_clock_ms + 5 minutes < clock_high_water_mark_ms`, the app treats the clock as tampered/rolled back, **fails closed** immediately, and requires an online verification sync before re-enabling writes.
   - Whenever `current_wall_clock_ms > clock_high_water_mark_ms`, advance and persist `clock_high_water_mark_ms`.
4. **Startup & Runtime Guard (`24h` Rule & Read-Only Expiry UX):**
   - **If `now <= offline_grace_until` (and no clock rollback detected):** App opens directly into `MainNavigationShell` and allows full offline-capable garage operations.
   - **If `now > offline_grace_until` (or clock rollback detected):**
     - If internet is available → silently call `/api/v1/auth/refresh` (which checks `active_device_id` + subscription status and issues a new 24h `entitlement_token`).
     - If offline (or server unreachable) → **enter Read-Only Mode** (do not lock the owner out of viewing existing records). The owner can still view existing customers, inventory levels, job cards, past invoices, and reports, while **all create/edit/mutation actions are blocked** behind a persistent banner/prompt to reconnect and verify online. Existing unsynced local SQLite data is **never deleted**; once internet returns, verification unlocks writes and triggers sync.
     - If server responds `401 DEVICE_SESSION_REPLACED` → follow the Stranded Outbox rules in §4.2 (export first if `sync_outbox` is non-empty). If `401 TOKEN_REVOKED`, return to login.

### 5.3 Single Signed Entitlement Token (Feature Gating & Key Rotation)
Instead of fetching separate user, subscription, and feature-flag endpoints or storing mutable booleans in SQLite, FastAPI signs **one** compact **Ed25519 Entitlement Token** (JWS/JWT) per verified session, including a **`kid` (Key ID)** in the header for seamless key rotation:

**Token Header:**
```json
{
  "alg": "EdDSA",
  "typ": "JWT",
  "kid": "ent-key-2026-12"
}
```

**Token Payload:**
```json
{
  "sub": "user-uuid",
  "shop_id": "shop-uuid",
  "device_id": "device-uuid",
  "tier": "pro",
  "status": "active",
  "features": [
    "core_pos",
    "pdf_export",
    "reports_advanced",
    "personal_finance",
    "server_sync",
    "server_backup",
    "unlimited_parts"
  ],
  "limits": {
    "max_parts": -1,
    "max_active_devices": 1,
    "max_server_backups": 5
  },
  "verified_at": "2026-12-01T16:30:00Z",
  "offline_grace_until": "2026-12-02T16:30:00Z",
  "sub_expires_at": "2027-01-01T16:30:00Z"
}
```

**Triple-Layer Enforcement & Key Rotation:**
1. **Crypto Verification & Key Rotation on Device (`FeatureGateService`):** The Flutter app holds a **map/list of valid Ed25519 public keys keyed by `kid`** (plus optional server-delivered public key updates during online auth/sync for upcoming keys). On startup and before gated actions, `FeatureGateService` reads `header.kid`, looks up the matching public key, and verifies the Ed25519 signature, `device_id`, and `offline_grace_until <= now` (plus anti-rollback check). Rotating the server's signing key (`kid-v1` → `kid-v2`) never breaks offline users mid-24h grace window. Tampering with local storage or presenting an unknown `kid` fails closed immediately.
2. **UI + Service Layer Gating:**
   - UI wraps gated destinations/actions in `FeatureGatedWidget`.
   - Domain Services (e.g., `ReportService`, `PartService`, `SyncService`, `BackupService`) assert `featureGate.require(FeatureKey.xxx)` and throw `FeatureGatedException` if missing.
3. **Server Middleware Gating (FastAPI Dependency):** Every protected FastAPI route checks the authoritative `subscriptions` table in PostgreSQL (and returns HTTP `403 SUBSCRIPTION_REQUIRED` if expired/downgraded), so even a patched client cannot use server sync, personal finance, deletes, or backups without an active plan.

---

## 6. Offline-Capable vs. Online-Only Module Matrix

Every module and operation in the current codebase falls into one of two strict execution modes:

### 6.1 Module Classification

| Module / Operation | Mode | Storage / Execution Path | Notes & Edge Cases |
|---|---|---|---|
| **Customers** (Create, Read, Update, Search) | **Offline-Capable** | Local SQLite + Outbox Sync | Delete is **Online-Only** (see §6.3). |
| **Parts & Inventory** (Create, Read, Update, Stock Adjust) | **Offline-Capable** | Local SQLite + Outbox Sync | Part deletion is already unsupported in [PartService.deletePart()](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/parts/services/part_service.dart#L190-L200). |
| **Purchases** (Record stock-in, View history) | **Offline-Capable** | Local SQLite + Outbox Sync | Updates `Purchases`, `Parts.currentStock`, and `StockMovements` atomically. |
| **Billing & Job Cards** (Create, Update, Cancel status, Bill, `editBill`, Invoice list) | **Offline-Capable** | Local SQLite + Outbox Sync | See §6.3 for `editBill()` internal `service_parts` replacement handling. |
| **Business Expenses** (`isPersonal == false`) | **Offline-Capable** | Local SQLite + Outbox Sync | Standard garage expense tracking. |
| **Personal Expenses** (`isPersonal == true`) | **Online-Only (or Split Guard)** | Requires Online Check | See §6.2 for `ExpenseService` cross-posting rule. |
| **Employees, Salaries & Attendance** (Create, Update, Pay, Mark attendance) | **Offline-Capable** | Local SQLite + Outbox Sync | `deleteEmployee` and `deleteAttendance` are **Online-Only**. |
| **Dashboard & Reports & PDF/WhatsApp** | **Offline-Capable** | Reads Local SQLite | Note: [ReportService](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/reports/services/report_service.dart#L120-L136) reads `Expense.isPersonal`, not `PersonalFinance`. |
| **Shop Settings** (Edit business profile, UPI ID) | **Offline-Capable** | Local SQLite + Outbox Sync | Syncs to `shops` table on server. |
| **Personal Finance** (Accounts, Credits/Debits, Balances, Monthly Summary) | **100% Online-Only** | Direct FastAPI REST (`ApiPersonalFinance*Repository`) | **No offline cache mutations, no outbox.** Blocks cleanly with `NetworkRequiredException` when offline. |
| **All Delete Operations** | **100% Online-Only** | Server-First `DELETE` API → Local SQLite purge | Must verify server deletion succeeded before removing from local DB. |
| **Auth / Device Handover / Subscription / Server Backups** | **100% Online-Only** | Direct FastAPI REST | Within 24h login grace, app remains usable offline for offline-capable modules. |

### 6.2 Handling `PersonalFinance` Online-Only Coupling (`ExpenseService`)
Today, [PersonalFinanceService](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/personal_finance/services/personal_finance_service.dart) uses SQLite repositories (`SqlitePersonalFinanceAccountRepository`, `SqlitePersonalFinanceTransactionRepository`), and [ExpenseService.createExpense()](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/expenses/services/expense_service.dart#L48-L60) executes:
```dart
if (isPersonal && personalFinanceService != null) {
  try {
    await personalFinanceService!.addTransaction(...);
  } catch (_) {
    // currently swallows failure silently
  }
}
```
**Required v1 Refactor:**
1. Swap `personalFinanceAccountRepositoryProvider` and `personalFinanceTransactionRepositoryProvider` in [personal_finance_provider.dart](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/personal_finance/providers/personal_finance_provider.dart#L13-L23) to **API-only implementations** (`ApiPersonalFinanceAccountRepository`, `ApiPersonalFinanceTransactionRepository`) backed by FastAPI + PostgreSQL.
2. Remove `personalFinanceAccounts` and `personalFinanceTransactions` from offline sync (`POST /sync/push`, `GET /sync/pull`) and from local SQLite authority.
3. **Fix `ExpenseService` silent catch:** When `isPersonal == true`, `ExpenseService.createExpense()` must **require internet connectivity** before saving the expense, and if posting to `PersonalFinanceService` fails (offline or server error), **fail loudly** with a clear `NetworkRequiredException` / `AppException` instead of silently dropping the personal finance debit! (Alternatively, disable the `"Personal Expense"` toggle in the Add Expense UI when offline with an explicit `"Requires internet"` indicator.)

### 6.3 Handling "Delete Also Needs Internet" Across Existing Codebase
User-initiated deletes found in the current codebase:
- [CustomerService.deleteCustomer(id)](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/customers/services/customer_service.dart#L79-L86)
- [SalaryService.deleteEmployee(id)](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/salaries/services/salary_service.dart#L90-L118)
- [AttendanceService.deleteAttendance(id)](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/salaries/services/attendance_service.dart#L207-L213)
- [PersonalFinanceTransactionRepository.delete(id)](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/personal_finance/repositories/interfaces/personal_finance_transaction_repository.dart#L42) (already online-only)

**Execution Flow for Any Delete Operation:**
1. Check `featureGate` + connectivity. If offline, immediately throw `NetworkRequiredException('Deleting records requires an active internet connection.')`.
2. Verify any local/unsynced dependency safeguards (e.g., customer has no local unsynced service jobs).
3. Send `DELETE /api/v1/{resource}/{id}` to FastAPI (with device token + `shop_id` check).
4. FastAPI validates referential integrity in PostgreSQL and marks `deleted_at = now()` (soft-delete audit trail on server) or deletes if safe, returning `200 OK` + updated `server_seq`.
5. Only after receiving `200 OK`, delete (or mark deleted) the record in local SQLite.

**Important Distinction — `BillingService.editBill()` Atomic Outbox Payload:**
In [BillingService.editBill()](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/billing/services/billing_service.dart#L484), editing an invoice offline calls `servicePartRepository.deleteByServiceId(service.id)` to replace line items (`ServiceParts`) and adjusts stock. That is **not** a user entity-delete action—it is an internal replacement inside an offline bill edit:
- Do **not** block `editBill()` when offline.
- **Write ONE atomic mutation event in `sync_outbox`** (`entity_type: "bill_bundle"`, `entity_id: invoice.id`, `operation: "BILL_UPDATED"`) carrying the complete edited state: updated `service_job`, updated `invoice`, the **full replacement `service_parts` list**, `stock_movements` deltas (`bill_edit_restore` + new `bill`), and updated `parts` stock—**never** separate `DELETE` + `INSERT` rows in `sync_outbox`.
- FastAPI processes `BILL_UPDATED` inside a **single PostgreSQL transaction** (deleting/replacing all `service_parts` for `service_id`, updating `service_jobs` & `invoices`, appending `stock_movements`, and updating `parts`), guaranteeing all-or-nothing consistency.

*(Note: [BillingService.cancelJobCard()](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/billing/services/billing_service.dart#L88-L99) sets `status = 'cancelled'` rather than deleting rows, so it works offline via normal status update sync.)*

---

## 7. Sync Engine Design (Trigger-Based + Periodic HTTP REST)

**No WebSockets in v1.** Sync uses an **Outbox + Monotonic Server Sequence Cursor** over standard HTTP REST (`POST /sync/push` and `GET /sync/pull`).

### 7.1 Why Outbox + `server_seq` (Instead of Client-Clock Timestamps)
Relying solely on `GET /sync/pull?since=<client_timestamp>` (client `updated_at`) causes subtle data loss if a phone's clock is wrong or shifted. Instead:
- Every local write creates/updates the business row AND inserts a mutation entry into `sync_outbox` **inside the same Drift SQLite transaction**.
- PostgreSQL assigns a monotonically increasing `server_seq` (`BIGSERIAL` per shop or global sequence) on every server commit.
- The client stores `last_pulled_seq` in `sync_state` and pulls `GET /api/v1/sync/pull?after_seq=<last_pulled_seq>`.

### 7.2 Local Drift Schema Evolution (Current `v7` → `v8`)
*(Note: [app_database.dart](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/database/app_database.dart#L232) is currently at `schemaVersion = 7`.)*

In `schemaVersion = 8`:
1. **Add `sync_outbox` table:**
   - `id` (`TEXT PK`, UUID — serves as server idempotency key!)
   - `entity_type` (`TEXT` — e.g., `'customer'`, `'part'`, `'purchase'`, `'service_job'`, `'service_part'`, `'stock_movement'`, `'invoice'`, `'expense'`, `'employee'`, `'salary_payment'`, `'attendance'`, `'counter'`, `'shop_settings'`, or `'bill_bundle'`)
   - `entity_id` (`TEXT`)
   - `operation` (`TEXT` — `'upsert'` | `'BILL_CREATED'` | `'BILL_UPDATED'`)
   - `payload_json` (`TEXT` — for `'BILL_UPDATED'`, carries `{ service, invoice, serviceParts: [...], stockMovements: [...], parts: [...] }` as one atomic bundle)
   - `created_at` (`TEXT`)
   - `retry_count` (`INTEGER DEFAULT 0`)
   - `last_error` (`TEXT NULL`)
2. **Add `sync_state` key-value table:**
   - `last_pulled_seq` (`INTEGER DEFAULT 0`)
   - `sync_epoch` (`INTEGER DEFAULT 1` — incremented on server restore to force clean re-hydration)
   - `last_sync_at` (`TEXT NULL`)
3. **Add `updated_at` & `is_deleted` (`DEFAULT 0`) columns** to synchronized business tables (`Customers`, `Parts`, `Purchases`, `ServiceJobs`, `ServiceParts`, `StockMovements`, `Invoices`, `Expenses`, `Employees`, `SalaryPayments`, `Attendances`, `Counters`, `ShopSettingsTable`) so local state cleanly mirrors server tombstones/revisions.

### 7.3 Sync Triggers (When Sync Runs)
Sync executes `pushPendingOutbox()` followed by `pullDelta()`:
1. **App Startup & App Resume** (`AppLifecycleState.resumed`), if online and within/refreshing auth.
2. **Post-Write Trigger (Debounced):** Whenever `sync_outbox` receives a new mutation, schedule a debounced sync (e.g., `3 seconds` after the last write) if online—batches rapid edits (like adding multiple parts to a job card) into a single `POST /sync/push`.
3. **Connectivity Restored Trigger:** When network state transitions from offline → online.
4. **Periodic Timer / Background Task:** Every `10–15 minutes` while the app is open, plus optional periodic `WorkManager` sync on Android when connected.
5. **Manual "Sync Now" Action:** Exposed in Settings / top status indicator showing `Synced`, `Pending (N changes)`, or `Offline`.

### 7.4 HTTP REST Endpoints Contract

#### `POST /api/v1/sync/push`
- **Headers:** `Authorization: Bearer <access_token>`, `X-Device-Id: <device_id>`
- **Body:**
  ```json
  {
    "sync_epoch": 1,
    "mutations": [
      {
        "mutation_id": "uuid-from-sync_outbox",
        "entity_type": "customer",
        "entity_id": "cust-uuid",
        "operation": "upsert",
        "payload": { "..." : "..." },
        "client_created_at": "2026-12-01T16:40:00Z"
      }
    ]
  }
  ```
- **Server Behavior:**
  1. Verifies JWT, `shop.active_device_id == device_id` (`401 DEVICE_SESSION_REPLACED` otherwise), subscription entitlement (`403` otherwise), and `sync_epoch` match (`409 EPOCH_MISMATCH` if server restored a backup).
  2. Processes mutations inside a PostgreSQL transaction in dependency order (using `processed_mutations(mutation_id)` table so network retries are **100% idempotent**).
  3. Updates/inserts tenant-scoped tables, assigns new `server_seq`, and returns `{ "acked_mutation_ids": [...], "latest_seq": 482, "entitlement_token": "..." }`.
  4. Client deletes `acked_mutation_ids` from `sync_outbox` atomically.

#### `GET /api/v1/sync/pull?after_seq=<n>&limit=500`
- **Server Behavior:**
  1. Verifies active device lock & entitlement.
  2. Queries all tenant rows for `shop_id` where `server_seq > after_seq` ordered by `server_seq ASC` (and dependency table order for initial hydration when `after_seq = 0`).
  3. Returns `{ "sync_epoch": 1, "next_seq": 482, "has_more": false, "changes": { "customers": [...], ... }, "entitlement_token": "..." }`.
  4. Client applies incoming rows inside a single Drift transaction (never writing back into `sync_outbox`!) and updates `last_pulled_seq = next_seq`.
  5. **Unified `PersonalFinance` Sync:** `personalFinanceAccounts` (`personal_finance_account`) and `personalFinanceTransactions` (`personal_finance_transaction`) sync offline-first in the same `/sync/push` & `/sync/pull` pipeline, gated cleanly by `FeatureKey.personalFinance`.

---

## 8. FastAPI + PostgreSQL Backend Architecture (Ubuntu Server)

### 8.1 Recommended Backend Directory Structure
Hosted separately on the Ubuntu server behind Nginx TLS (`https://api.yourdomain.com`):

```text
inventory-saas-backend/
├── docker-compose.yml            # PostgreSQL 16 + FastAPI (uvicorn/gunicorn) + Nginx
├── alembic/                      # SQLAlchemy / Alembic schema migrations
├── app/
│   ├── main.py                   # FastAPI entrypoint, CORS, rate limiting, health check
│   ├── core/
│   │   ├── config.py             # Env secrets, Ed25519 signing keys, DB URL, backup path
│   │   ├── security.py           # Argon2id hashing, JWT, Ed25519 entitlement signing, HMAC
│   │   └── deps.py               # get_current_user, require_active_device, require_feature
│   ├── models/                   # SQLAlchemy ORM models (users, shops, devices, sync tables, personal_finance, backups)
│   ├── schemas/                  # Pydantic v2 request/response schemas
│   ├── routers/
│   │   ├── auth.py               # /auth/signup, /login, /refresh, /logout, /devices/takeover
│   │   ├── shop.py               # /shop/setup, /shop/settings
│   │   ├── sync.py               # /sync/push, /sync/pull
│   │   ├── deletes.py            # Online-only DELETE endpoints (/customers/{id}, /employees/{id}, /attendances/{id})
│   │   ├── personal_finance.py   # /personal-finance/accounts, /transactions, /summary, /import (legacy onboarding)
│   │   ├── subscriptions.py      # /subscriptions/checkout, /webhooks/youpi, /entitlement
│   │   ├── backups.py            # /backups/upload, /backups/list, /backups/{id}/restore
│   │   └── admin.py              # /admin (FastAPI HTML dashboard) + /admin/api/*
│   └── services/                 # Business validation, sync processor, YouPI-PG webhook, AES-256-GCM backup crypto
└── tests/                        # pytest + httpx async test suite against test PostgreSQL DB
```

### 8.3 Owner Admin Dashboard (`/admin` Web UI on FastAPI)
Served directly by FastAPI at `/admin` (protected by admin login / session cookie) so the owner/operator can manage shops from any browser:
- **Active Users (Last 7 Days):** Lists shops/users with `last_seen_at >= now() - interval '7 days'` (sourced from `devices.last_seen_at` / `shops.updated_at`), displaying:
  - Owner phone number (`users.phone` / `shops.phone`)
  - Business name (`shops.business_name`)
  - Physical address (`shops.address`)
  - Current subscription tier (`free` / `pro`) and `last_seen_at`
- **Remote Grant / Revoke Access:**
  - **Revoke Access:** Downgrades `subscriptions.tier` to `'free'` (Free / Read-Only mode) **while keeping the user's login active**. On the user's next token refresh or sync, FastAPI issues an updated signed Entitlement Token reflecting `tier: "free"` (which locks Pro features and write/sync privileges per `FeatureGateService`).
  - **Grant Access:** Upgrades/restores `subscriptions.tier` to `'pro'` (`status = 'active'`), effective immediately on the user's next refresh/sync.

### 8.2 Key FastAPI Guarantees
- **Tenant Isolation Middleware / Dependencies:** Every service method accepts `shop_id` from `require_active_device()` dependency; never trusts client-passed `shop_id`.
- **Single-Device Lock Check:** Implemented centrally in `require_active_device()` so every authenticated endpoint enforces `shops.active_device_id == token.device_id`.
- **Billing Atomicity on Push (`BILL_CREATED` / `BILL_UPDATED`):** When `bill_bundle` mutations arrive in `POST /sync/push`, FastAPI executes the entire bundle inside **one PostgreSQL transaction**. In particular, `BILL_UPDATED` (produced by `BillingService.editBill()`) atomically replaces all `service_parts` rows for that `service_id` from the payload's full replacement list, updates `service_jobs` and `invoices`, inserts the `stock_movements` audit entries, and updates `parts` stock balances—never leaving a partial delete/insert state on failure.

---

## 9. Server-Only Backup & Disaster Recovery

No third-party cloud storage (no Google Drive, no AWS S3) is used; backups stay strictly on your self-hosted Ubuntu server.

1. **Layer 1 — Automated Infrastructure Backups (Server-Wide):**
   - Daily cron job on Ubuntu running `pg_dump` (custom/compressed format) into `/var/backups/inventory-saas/server/` with rotation (e.g., 7 daily, 4 weekly, 6 monthly) + optional encrypted off-box copy.
   - Protects **both** synced shop data and online-only `personal_finance` data continuously.
2. **Layer 2 — Per-Shop Encrypted Snapshot Archives (`/var/backups/inventory-saas/shops/<shop_id>/`):**
   - Retains the existing JSON snapshot format from [BackupService](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/export/services/backup_service.dart) (fixing [SqliteBackupRepository.exportAllTables()](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/export/repositories/sqlite/sqlite_backup_repository.dart#L22-L44) to include `shop_settings` as well!).
   - **Important:** When creating a server backup snapshot (`POST /api/v1/backups/create`), **require internet** and assemble/verify the snapshot on the server (so online-only `personal_finance` data is included cleanly alongside synced shop data, encrypted with AES-256-GCM via `HKDF(SERVER_MASTER_KEY, shop_id)`, keeping the latest N backups per shop).
   - **Coordinated Restore (`POST /api/v1/backups/{backup_id}/restore`):**
     - Requires internet + active device lock.
     - First runs `POST /sync/push` or warns if local `sync_outbox` has unpushed data.
     - Server restores the shop's PostgreSQL rows from the decrypted snapshot inside a transaction and **increments `shops.sync_epoch`**.
     - Client sees the new `sync_epoch`, clears local SQLite tables, and hydrates cleanly via `GET /sync/pull?after_seq=0`.
   - Local file export/share in [BackupScreen](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/features/export/screens/backup_screen.dart) can optionally remain for offline emergency portability, while **restore** requires online server coordination once synced so local SQLite and PostgreSQL never diverge.

---

## 10. Phased Implementation Roadmap (Starting From Current Codebase)

1. **Phase A — Ubuntu Server & FastAPI Skeleton:** Docker Compose (`postgres:16-alpine`, `fastapi`, `nginx`), Alembic schema (`users`, `shops`, `devices`, `refresh_tokens`, `subscriptions`, `subscription_payments`, `processed_mutations`, tenant-scoped business tables, `personal_finance_*`, `shop_backups`), `/health` check.
2. **Phase B — Auth, Single-Device Lock & Onboarding Setup:** FastAPI `/auth/*` + `/shop/setup` + Ed25519 Entitlement Token signing; Flutter `AuthService`, `FlutterSecureStorage`, `LoginScreen`, `ShopSetupScreen` (evolving `EstablishmentConfig`/`ShopSettingsTable`), `24h` offline grace guard, and `shop_<shop_id>.sqlite` DB path switching + legacy DB import.
3. **Phase C — Subscription & Entitlement Gating:** YouPI-PG webhook integration + FastAPI tier enforcement + Flutter `FeatureGateService` verifying the single signed Entitlement Token + paywall/checkout UI.
4. **Phase D — Online-Only Personal Finance & Online-Only Deletes:** Switch `PersonalFinance` repositories to FastAPI API implementations; fix `ExpenseService.createExpense(isPersonal: true)` internet enforcement; route `deleteCustomer`, `deleteEmployee`, `deleteAttendance` through server-first `DELETE` APIs.
5. **Phase E — Offline-First Sync Engine (Drift v7 → v8):** Abstract `TransactionRunner` out of `BillingService` & `PurchaseService`; add `sync_outbox`, `sync_state`, `updated_at`, `is_deleted` in Drift `v8`; implement `SyncService` (`POST /sync/push`, `GET /sync/pull`) with startup/post-write/connectivity/periodic triggers (no WebSockets).
6. **Phase F — Server-Only Encrypted Backups & Hardening:** Server `pg_dump` cron + encrypted `/var/backups` shop snapshots + `sync_epoch` restore coordination + HMAC request signing + full `flutter test`, `flutter analyze`, and `pytest` regression suites.

---

## 11. Explicitly Deferred to v2 (Out of Scope for v1)

When you later decide to unlock **multiple simultaneous active devices** or **multiple staff logins** for a single shop, the v1 design intentionally preserves clean upgrade paths:
1. **Multi-Device Concurrent Stock:** Replace direct `currentStock` overwrites with server-side aggregation of the existing append-only `StockMovements` ledger (`current_stock = current_stock + delta`) + negative-stock discrepancy alerts.
2. **Multi-Device Concurrent Invoice Numbering:** Move from single shop counter (`Counters('invoice_number')`) to per-device counter prefixes (e.g., `INV-A-0105`, `INV-B-0012`) or pre-allocated server number blocks.
3. **Multi-Device Concurrent `editBill()` & Natural Key Collisions:** Add optimistic locking (`base_version` conflict resolution UI) and deterministic merge rules for `(shop_id, part_number)` and `(shop_id, employee_id, date)`.
4. **Multi-User Staff Roles (RBAC):** Add `shop_memberships` roles (`owner`, `manager`, `mechanic`) and role-scoped sync filtering (hiding `personal_finance`, `salary_payments`, and wholesale `purchasePrice` from staff devices).

---

## 12. Pro AI Add-On: Photo-to-Purchase Bill Extraction & `pgvector` Synonym Matching

To eliminate manual multi-line supplier bill entry while preserving strict server-side secret isolation:

1. **Client Entitlement & Flow:**
   - `FeatureKey.invoiceScan` (`'invoice_scan'`) added to [feature_key.dart](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/lib/core/feature_gate/feature_key.dart); `PurchaseService.isInvoiceScanUnlocked()` unlocks for active `SubscriptionTier.pro` or explicit `invoice_scan` feature grants.
   - `ApiPurchaseInvoiceScanRepository` sends `POST /api/v1/purchases/extract-invoice` (`{"image_base64": "...", "mime_type": "image/jpeg|png|webp"}`) through `ApiClient` (Bearer JWT + `X-Device-Id`, 60s timeout).
   - `PurchaseService.recordBulkPurchases(...)` commits new/updated `parts` and `purchases` atomically locally and enqueues `'part'` and `'purchase'` mutations to `sync_outbox`.
2. **Backend Contract (FastAPI + PostgreSQL `pgvector`):**
   - Enforce `require_active_device()` + Pro subscription (`403` `SUBSCRIPTION_REQUIRED` on Free tier) + per-shop rate limiting.
   - Vision LLM extracts `supplier_name`, `invoice_date`, `invoice_total`, `warnings`, and `items[]` (`raw_name`, `part_number`, `quantity`, `unit_cost` as net landed cost inclusive of GST/discounts, `mrp`, `line_total`, `confidence`).
   - Hybrid `pg_trgm` + `pgvector` cosine similarity matches each line against tenant-scoped `parts` (`WHERE shop_id = :shop_id AND is_deleted = false`) and a shared `master_parts_catalog` to resolve supplier synonyms (e.g., `"FRONT CALIPER ASSY"` → `"pulsar disc brake cylinder"`), returning `matched_part_id`, `match_score`, `match_reason`, `alternate_matches`, `suggested_category`, and `suggested_clean_name`.
