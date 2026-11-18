# SaaS Build Plan — Phased Implementation Guide

> **Sovereign Multi-Tenant SaaS Transformation Roadmap**  
> **Target Products:** Flutter Client App + Node.js Backend Server (`/home/journalkenobi/projects/inventory-saas-backend`) + YouPI-PG Integration  
> **Engineering Invariant:** Each phase represents an independently deployable and testable increment. Never start phase $N+1$ until phase $N$ passes its Definition of Done.

---

## 0. Phase Dependency Map

```mermaid
flowchart TD
    P0["Phase 0: Server & Docker Infrastructure"] --> P1["Phase 1: Backend Auth (Node.js + Postgres)"]
    P1 --> P2["Phase 2: Flutter Client Auth (Login, SecureStorage)"]
    P1 --> P3["Phase 3: Backend Subscriptions (YouPI-PG Gateway)"]
    P2 --> P4["Phase 4: Flutter Subscription UI (WebView Checkout)"]
    P3 --> P4
    P4 --> P5["Phase 5: Triple-Layer Feature Gating"]
    P1 --> P6["Phase 6: Backend Data Sync (user_data Document Store)"]
    P2 --> P7["Phase 7: Flutter Client Sync (LWW Drift Migration)"]
    P6 --> P7
    P5 --> P7
    P3 --> P8["Phase 8: Encrypted Local Backups (/var/backups)"]
    P4 --> P8
    P7 --> P9["Phase 9: Integrity, Anti-Tamper & Request Signing"]
    P8 --> P9
    P9 --> P10["Phase 10: Server Migration, Hardening & Production Release"]
```

---

## Phase 0: Host & Container Infrastructure Setup

**Depends on:** Nothing.  
**Objective:** Prepare the local machine as a sovereign server capable of running Postgres, Node.js API, Nginx, and YouPI-PG with strict port isolation.

### 1. File Structure Setup
Create the dedicated backend directory outside the Flutter app:
```bash
mkdir -p /home/journalkenobi/projects/inventory-saas-backend/{src/{config,db/migrations,middleware,routes,services,utils},tests}
sudo mkdir -p /var/backups/inventory-saas/{users,server}
sudo chown -R $USER:$USER /var/backups/inventory-saas
```

### 2. Configuration & Files to Create
- `/home/journalkenobi/projects/inventory-saas-backend/docker-compose.yml`:
  ```yaml
  version: '3.8'

  networks:
    saas_net:
      driver: bridge

  volumes:
    postgres_data:
      driver: local

  services:
    postgres:
      image: postgres:16-alpine
      container_name: saas_postgres
      restart: always
      environment:
        POSTGRES_DB: inventory_saas
        POSTGRES_USER: saas_user
        POSTGRES_PASSWORD: ${DB_PASSWORD}
      volumes:
        - postgres_data:/var/lib/postgresql/data
      networks:
        - saas_net
      # Port 5432 is NOT mapped to host — accessible only inside saas_net
      deploy:
        resources:
          limits:
            memory: 512M
            cpus: '0.5'

    saas-api:
      build: .
      container_name: saas_api
      restart: always
      env_file:
        - .env
      depends_on:
        - postgres
      networks:
        - saas_net
      ports:
        - "127.0.0.1:3000:3000" # Bound strictly to localhost loopback
      deploy:
        resources:
          limits:
            memory: 256M
            cpus: '0.5'
  ```
- `/etc/nginx/sites-available/inventory-saas.conf` routing `/api/` to `127.0.0.1:3000` and `/pay/` to `127.0.0.1:7000`.

### 3. Verification & Definition of Done
- [ ] `docker compose up -d` boots PostgreSQL and SaaS API without port collision.
- [ ] Direct connection to host IP on port `5432` or `3000` is blocked by firewall (`ufw`).
- [ ] `curl -k https://localhost/api/health` returns `{"status":"ok","timestamp":"..."}`.

---

## Phase 1: Authentication Engine — Backend

**Depends on:** Phase 0.  
**Objective:** High-security user authentication with Argon2id password hashing and rotating JWTs.

### 1. Database Migrations
Create `/home/journalkenobi/projects/inventory-saas-backend/src/db/migrations/`:
- `001_users.sql`:
  ```sql
  CREATE TABLE users (
      id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
      email TEXT UNIQUE NOT NULL,
      password_hash TEXT NOT NULL,
      display_name TEXT NOT NULL,
      is_active BOOLEAN NOT NULL DEFAULT true,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
      deleted_at TIMESTAMPTZ
  );
  CREATE INDEX idx_users_email ON users(email);
  ```
- `002_refresh_tokens.sql`:
  ```sql
  CREATE TABLE refresh_tokens (
      id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
      user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      token_hash TEXT UNIQUE NOT NULL,
      expires_at TIMESTAMPTZ NOT NULL,
      is_revoked BOOLEAN NOT NULL DEFAULT false,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
  );
  CREATE INDEX idx_refresh_tokens_lookup ON refresh_tokens(user_id, token_hash);
  ```
- `003_devices.sql`:
  ```sql
  CREATE TABLE devices (
      id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
      user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      device_uuid TEXT UNIQUE NOT NULL,
      device_name TEXT,
      platform TEXT,
      device_secret_hash TEXT NOT NULL,
      last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
  );
  CREATE INDEX idx_devices_user ON devices(user_id);
  ```

### 2. Services & Contracts
- `src/services/auth.service.js`:
  - `signup(email, password, displayName)`: Hashes password via `argon2id`, seeds initial `free` subscription row, emits token pair.
  - `login(email, password)`: Validates active status, verifies hash, generates access token (15m) and rotating refresh token (30d).
  - `refresh(refreshToken)`: Hashes input, confirms active non-revoked token, revokes old token atomically, issues new token pair. If a revoked token is presented, invalidates ALL user refresh tokens (theft prevention).
  - `logout(refreshToken)`: Flags token `is_revoked = true`.
  - `registerDevice(userId, { deviceUuid, deviceName, platform, deviceSecretHash })`.

### 3. Tests & Definition of Done
- [ ] Test: Duplicate email signup rejected with HTTP 409 `EMAIL_EXISTS`.
- [ ] Test: Argon2id verification succeeds with valid password, fails with wrong password.
- [ ] Test: Expired access token rejected with HTTP 401 `TOKEN_EXPIRED`.
- [ ] Test: Replaying an already-used refresh token triggers lineage revocation.
- [ ] Test: Rate limiter blocks after 5 failed login attempts in 10 minutes.

---

## Phase 2: Authentication Feature — Flutter Client

**Depends on:** Phase 1.  
**Objective:** Embed authentication screens and secure credential storage into the Flutter app.

### 1. Files Created in Flutter App
- `lib/core/api/api_client.dart`: Wraps HTTP requests, injects Bearer token, intercepts 401 to execute silent token refresh before failing.
- `lib/core/api/api_config.dart`: Holds `apiBaseUrl` and timeouts.
- `lib/core/api/api_exceptions.dart`: `AuthException`, `NetworkException`, `ServerException`.
- `lib/features/auth/`:
  - `auth.dart`: Public export.
  - `models/app_user.dart`: Plain Dart model `{ id, email, displayName, createdAt }`.
  - `repositories/interfaces/auth_repository.dart`.
  - `repositories/api/api_auth_repository.dart`.
  - `services/auth_service.dart`: Interacts with `flutter_secure_storage`.
  - `providers/auth_provider.dart`: Riverpod `AsyncNotifier<AppUser?>`.
  - `screens/login_screen.dart`, `signup_screen.dart`.

### 2. Startup Guard Flow
Update `lib/main.dart`:
```dart
// Check auth state on launch
final authState = ref.watch(authProvider);

return authState.when(
  data: (user) => user != null 
      ? const MainNavigationShell() 
      : const LoginScreen(),
  loading: () => const SplashScreen(),
  error: (_, __) => const LoginScreen(),
);
```

### 3. Tests & Definition of Done
- [ ] Flutter unit test: `AuthService.login()` persists tokens into `FlutterSecureStorage`.
- [ ] Flutter unit test: 401 triggers `ApiClient` to call `/api/auth/refresh` and retry original request.
- [ ] App launches into `LoginScreen` on fresh install; transitions into `MainNavigationShell` upon successful sign in.
- [ ] `flutter analyze` passes with 0 warnings.

---

## Phase 3: Subscription & YouPI-PG Engine — Backend

**Depends on:** Phase 1.  
**Objective:** Authoritative subscription tracking and webhook integration with sovereign YouPI-PG.

### 1. Database Migrations
- `004_subscriptions.sql`:
  ```sql
  CREATE TABLE subscriptions (
      id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
      user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      tier TEXT NOT NULL DEFAULT 'free' CHECK (tier IN ('free', 'pro', 'business')),
      status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'expired', 'cancelled', 'grace_period')),
      starts_at TIMESTAMPTZ NOT NULL DEFAULT now(),
      expires_at TIMESTAMPTZ,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
  );
  CREATE INDEX idx_subscriptions_user ON subscriptions(user_id);
  ```
- `005_subscription_payments.sql`:
  ```sql
  CREATE TABLE subscription_payments (
      id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
      subscription_id UUID NOT NULL REFERENCES subscriptions(id) ON DELETE CASCADE,
      youpi_order_id TEXT UNIQUE NOT NULL,
      youpi_payment_id TEXT,
      amount_paise INTEGER NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'paid', 'failed', 'expired')),
      utr TEXT,
      paid_at TIMESTAMPTZ,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
  );
  ```

### 2. Services & Webhook Engine
- `src/services/subscription.service.js`:
  - `createCheckoutSession(userId, tier)`: 
    1. Looks up plan pricing (Pro: ₹299 = 29900 paise, Business: ₹599 = 59900 paise).
    2. Generates deterministic `orderId = 'SUB-' + uuid()`.
    3. Calls YouPI-PG internal API: `POST http://127.0.0.1:6100/api/v1/payments`.
    4. Records pending row in `subscription_payments`.
    5. Returns hosted checkout URL: `https://api.yourdomain.com/pay/checkout/...`.
  - `handleYouPIWebhook(rawBody, signatureHeader)`:
    1. Computes `HMAC-SHA256(YOUPI_WEBHOOK_SECRET, rawBody)`.
    2. Uses constant-time comparison (`crypto.timingSafeEqual`) to verify signature.
    3. If event is `OBSERVED_SUCCESS` or `RECONCILED`, atomically marks payment `paid`, sets `subscriptions.tier = targetTier`, and extends `expires_at = now() + interval '30 days'`.

### 3. Tests & Definition of Done
- [ ] Test: `createCheckoutSession` communicates with YouPI-PG port 6100 and returns valid session.
- [ ] Test: Webhook with forged or missing HMAC signature rejected with HTTP 401.
- [ ] Test: Webhook with valid HMAC updates subscription status to `active` and tier to `pro`.

---

## Phase 4: Subscription UI & Payment Flow — Flutter Client

**Depends on:** Phase 2, Phase 3.  
**Objective:** In-app paywall screen and embedded WebView for YouPI-PG checkout.

### 1. Files Created in Flutter App
- `lib/features/subscription/`:
  - `subscription.dart`: Public export.
  - `models/subscription_status.dart`: `{ tier, status, expiresAt, isGracePeriod }`.
  - `repositories/api/api_subscription_repository.dart`.
  - `services/subscription_service.dart`: Caches subscription status locally; re-verifies on launch.
  - `providers/subscription_provider.dart`.
  - `screens/paywall_screen.dart`: Plan comparison and "Subscribe" button.
  - `screens/checkout_webview_screen.dart`: Embedded WebView pointing to `/pay/checkout/...`.

### 2. WebView Flow
When customer taps "Subscribe with UPI":
1. Flutter app fetches checkout URL from `/api/subscription/checkout`.
2. App opens `CheckoutWebViewScreen`.
3. Customer completes WhatsApp OTP and scans UPI QR or opens external UPI app.
4. On redirect to return URL (or webview dismissal), Flutter calls `SubscriptionService.refreshStatus()`.

### 3. Definition of Done
- [ ] Paywall correctly renders Free, Pro, and Business feature breakdown.
- [ ] Triggering subscription launches WebView; successful payment reflects new tier upon return.
- [ ] Subscription status is cached for offline operation.

---

## Phase 5: Triple-Layer Feature Gating

**Depends on:** Phase 4.  
**Objective:** Enforce subscription entitlements simultaneously across UI, Flutter Services, and Server Middleware.

### 1. Implementation
- `lib/core/feature_gate/`:
  - `feature_key.dart`: Enum of all locked capabilities.
  - `feature_matrix.dart`: Static mapping of `SubscriptionTier` to `Set<FeatureKey>`.
  - `feature_gate_service.dart`: Method `Future<bool> isUnlocked(FeatureKey key)`.
  - `feature_gated_widget.dart`: Wraps widgets with a locked badge / tap-to-upgrade overlay.
- **Service Layer Gating:** Add checks in existing services:
  ```dart
  // In ReportService.dart
  if (!await featureGate.isUnlocked(FeatureKey.advancedReports)) {
    throw FeatureGatedException('Advanced reports require a Pro or Business subscription.');
  }

  // In PartService.dart
  if (!await featureGate.isUnlocked(FeatureKey.unlimitedParts)) {
    final count = await partRepository.countParts();
    if (count >= FeatureMatrix.freePartLimit) {
      throw FeatureGatedException('Free tier is limited to 50 parts.');
    }
  }
  ```
- **Server Middleware Gating (`src/middleware/subscription-check.js`):** Intercepts API routes and checks user's active tier in Postgres. Rejects gated calls with HTTP 403 `SUBSCRIPTION_REQUIRED`.

### 2. Tests & Definition of Done
- [ ] UI Test: `FeatureGatedWidget` masks reports screen for Free users.
- [ ] Service Test: Calling `ReportService` on Free tier throws `FeatureGatedException`.
- [ ] Service Test: Adding 51st part on Free tier throws `FeatureGatedException`.
- [ ] API Test: Free tier user calling `/api/sync/push` receives HTTP 403.

---

## Phase 6: Multi-Device Sync Engine — Backend

**Depends on:** Phase 1.  
**Objective:** Relational JSONB document store for multi-tenant data sync.

### 1. Database Migration
- `006_user_data.sql`:
  ```sql
  CREATE TABLE user_data (
      id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
      user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      table_name TEXT NOT NULL,
      row_id TEXT NOT NULL,
      data JSONB NOT NULL,
      updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
      is_deleted BOOLEAN NOT NULL DEFAULT false,
      sync_version BIGINT NOT NULL DEFAULT 0,
      CONSTRAINT uq_user_table_row UNIQUE (user_id, table_name, row_id)
  );
  CREATE INDEX idx_user_data_sync ON user_data(user_id, updated_at);
  ```

### 2. Sync Routes & Endpoints
- `POST /api/sync/push`: Accepts array of changed rows. For each row:
  - If server has no existing record $\rightarrow$ `INSERT`.
  - If client's `updated_at` $\ge$ server's `updated_at` $\rightarrow$ `UPDATE data, updated_at, is_deleted`.
  - If server's `updated_at` is newer $\rightarrow$ mark as conflict (server state retained).
- `GET /api/sync/pull?since=<timestamp>`: Returns all rows for `user_id` where `updated_at > since`.

### 3. Tests & Definition of Done
- [ ] Test: Pushing customer, part, and invoice rows saves properly in `user_data`.
- [ ] Test: Cross-tenant isolation verified — User A cannot pull User B's rows.
- [ ] Test: Last-Write-Wins logic resolves conflicting updates correctly.

---

## Phase 7: Multi-Device Sync Feature — Flutter Client

**Depends on:** Phase 2, Phase 5, Phase 6.  
**Objective:** Schema evolution in Drift (SQLite) and background push/pull sync orchestration.

### 1. Drift Schema Migration (lib/database/app_database.dart)
Increment `schemaVersion` to 2. Add columns to all synchronized tables:
```dart
TextColumn get updatedAt => text().withDefault(Constant(DateTime.now().toIso8601String()))();
BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
IntColumn get syncVersion => integer().withDefault(const Constant(0))();
```
Update all existing repositories:
- Create & Update methods automatically update `updatedAt`.
- Delete methods execute soft delete (`isDeleted = true`) instead of hard deletion.
- Queries add filter `WHERE is_deleted = 0`.

### 2. Sync Service Implementation
- `lib/features/sync/services/sync_service.dart`:
  - `syncAll()`:
    1. Checks if `FeatureKey.dataSync` is unlocked.
    2. Gathers local records modified since `last_push_at`.
    3. Calls `POST /api/sync/push`.
    4. Calls `GET /api/sync/pull?since=last_pull_at`.
    5. Upserts incoming rows into local Drift database inside a single transaction.

### 3. Tests & Definition of Done
- [ ] Drift migration test: Existing database upgrades to version 2 without loss of records.
- [ ] Soft deletion test: Deleted customer is hidden from UI but retains `is_deleted = true` in DB.
- [ ] End-to-end sync test: Mutation on Device 1 appears on Device 2 following sync cycle.

---

## Phase 8: Encrypted Local Backup Engine

**Depends on:** Phase 3, Phase 4.  
**Objective:** Tenant-triggered encrypted backups stored on the local server filesystem.

### 1. Server Implementation
- Directory: `/var/backups/inventory-saas/users/<user_id>/`.
- Database Table `user_backups`:
  ```sql
  CREATE TABLE user_backups (
      id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
      user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      file_path TEXT NOT NULL,
      size_bytes BIGINT NOT NULL,
      checksum_sha256 TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
  );
  ```
- `POST /api/backup/upload`: Receives JSON payload, encrypts with AES-256-GCM using `HKDF(SERVER_MASTER_KEY, user_id)`, writes to disk, enforces retention limit (retains latest 5, removes older).
- `GET /api/backup/download/:id`: Decrypts on the fly and streams backup archive to client.

### 2. Flutter Client Implementation
- Updates to `BackupService`: Adds methods `uploadCloudBackup()` and `restoreFromCloud(backupId)`.
- Updates to `BackupScreen`: Displays list of cloud backups stored on user's server with timestamp and size.

### 3. Tests & Definition of Done
- [ ] Backup upload creates AES-256-GCM file on server disk.
- [ ] Storing a 6th backup automatically removes the oldest backup from disk and database.
- [ ] Full round-trip test: Backup created on client $\rightarrow$ uploaded $\rightarrow$ local DB cleared $\rightarrow$ downloaded $\rightarrow$ restored $\rightarrow$ data verified.

---

## Phase 9: App Integrity, Anti-Tamper & Request Signing

**Depends on:** Phases 1–8.  
**Objective:** Hardware-bound request signing and cryptographic data validation.

### 1. Device Registration & HMAC Signing
- Flutter `ApiClient` generates 256-bit `device_secret` on install and stores in secure storage.
- On every API call, computes header:
  `X-Request-Signature: HMAC-SHA256(device_secret, method + path + timestamp + body)`
- Server middleware `src/middleware/signature-verify.js` validates signature and prevents replay attacks ($>120$s drift).

### 2. Local Data Consistency Engine
- `lib/core/integrity/services/integrity_service.dart`:
  - `verifyStockConsistency()`: Validates `currentStock == sum(purchases) - sum(service_parts)`.
  - `verifyInvoiceMath()`: Validates invoice totals match component sums.
  - Automatically runs on application startup.

### 3. Definition of Done
- [ ] Tampered API request body causes HMAC signature mismatch and HTTP 401 rejection.
- [ ] Replayed request with old timestamp is rejected by server.
- [ ] `IntegrityService` passes on clean database and flags deliberate stock discrepancies.

---

## Phase 10: Server Migration, Hardening & Production Release

**Depends on:** All previous phases.  
**Objective:** Final production hardening, migration validation, and maintenance automation.

### 1. Automated Host Maintenance Scripts
- `/opt/scripts/server-backup.sh`: Daily cron script generating encrypted PostgreSQL dump and YouPI SQLite dump into `/var/backups/inventory-saas/server/`.
- `/opt/scripts/server-monitor.sh`: Hourly cron checking disk utilization and sending alert if $>80\%$.

### 2. Migration Trial Run
- Execute complete migration runbook (from `SaaS_Architecture.md` section 14):
  1. Dump databases and package backup directories.
  2. Simulate transfer and restore on a test directory / secondary environment.
  3. Verify data integrity post-restoration.

### 3. Definition of Done
- [ ] Host firewall strictly configured (`ufw` allows 80, 443, 2222 only).
- [ ] Automated backup rotation verified (7 daily, 4 weekly, 6 monthly).
- [ ] Migration dry-run completed with zero data loss.
- [ ] Full Flutter regression suite (`flutter test`) and backend test suite (`npm test`) pass cleanly.
