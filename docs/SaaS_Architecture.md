# SaaS Architecture & Engineering Specification

> **Sovereign, Self-Hosted Multi-Tenant SaaS Extension for Inventory & Garage Management**  
> **Status:** Canonical Specification (v2.0)  
> **Infrastructure Target:** Single-Host Dedicated / VPS / Local Server • Zero External Cloud Dependencies  
> **Payment Rails:** Sovereign YouPI-PG (Peer-to-Peer Indian UPI)  
> **Client Runtime:** Flutter (Offline-First SQLite / Drift)  
> **Backend Runtime:** Node.js (ESM Native) + PostgreSQL + Nginx Reverse Proxy  

---

## 1. Executive Summary

This architecture transforms the standalone offline Flutter Inventory Management System into a sovereign, subscription-based Software-as-a-Service (SaaS) platform while preserving its core operational advantages:

1. **Offline-First Resilience Unbroken:** The primary database for billing, parts inventory, and customers remains the local on-device SQLite database. Operations never stall due to internet drops.
2. **Zero Third-Party Cloud Leaks:** All server workloads—identity, subscriptions, multi-device sync, and encrypted backups—run exclusively on the owner's self-hosted server. No AWS, Supabase, Firebase, S3, or Backblaze.
3. **Zero Intermediary Payment Fees:** In-app subscriptions are billed via **YouPI-PG**, an in-house P2P UPI gateway located on the host machine. No transaction cuts (0% fees) and instant bank settlement.
4. **Complete Server Portability:** All backend services, configurations, and state engines are containerized via Docker with named volumes. The entire platform can migrate to any new physical or virtual server within 30 minutes with zero data loss.
5. **Triple-Layer Feature Gating:** Tier restrictions (Free vs. Pro vs. Business) are guarded at the UI widget layer, validated inside Flutter business services, and enforced authoritatively at the server API layer.

---

## 2. High-Level System Architecture

```mermaid
flowchart TB
    subgraph ClientLayer["Client Layer (User Mobile & Desktop Devices)"]
        FlutterApp["Flutter Inventory App<br/>(Offline-First UI & Riverpod)"]
        LocalDrift[("Local SQLite (Drift)<br/>• customers, parts, invoices<br/>• sync tracking columns")]
        FlutterApp <--> LocalDrift
    end

    subgraph HostServer["Host Server (Single Machine / VPS / Dedicated)"]
        subgraph Ingress["Public Ingress & Security"]
            Nginx["Nginx Reverse Proxy (Ports 80/443)<br/>• SSL Termination (Let's Encrypt / Cloudflare)<br/>• IP & User Rate Limiting<br/>• Strict Firewall (UFW)"]
        end

        subgraph CoreBackend["SaaS Backend Engine (/home/.../inventory-saas-backend)"]
            NodeAPI["Node.js SaaS REST API (Port 3000 Internal)<br/>• Auth & Token Rotation (Argon2id + JWT)<br/>• Request Signature Verifier (HMAC-SHA256)<br/>• Tier Enforcement Middleware<br/>• Incremental Sync Engine<br/>• Local Encrypted Backup Manager"]
            PostgresDB[("PostgreSQL 16 (Port 5432 Internal)<br/>• users, devices, subscriptions<br/>• user_data (JSONB Sync Rows)<br/>• user_backups & audit logs")]
            NodeAPI <--> PostgresDB
        end

        subgraph PaymentGateway["Sovereign Payment Gateway (/home/journalkenobi/YouPI-PG)"]
            YouPI_API["Payment API (Port 6100 Internal)<br/>• Single-Slot FIFO Queue Engine<br/>• Dual Server Timers"]
            YouPI_Portal["Checkout Portal (Port 7000 Internal)<br/>• Dynamic Vector SVG QR<br/>• WhatsApp OTP Verification"]
            YouPI_DB[("YouPI SQLite WAL<br/>data/youpi_pg.sqlite")]
            Observers["Tri-Channel Observation Mesh<br/>• Android APK (HMAC Signed SMS/Push)<br/>• Gmail & Messages Poller"]
            YouPI_API <--> YouPI_DB
            Observers --> YouPI_API
            YouPI_Portal <--> YouPI_API
        end

        subgraph LocalStorage["Local Persistent File System"]
            BackupDir[("/var/backups/inventory-saas/<br/>• users/<user_id>/*.enc (User Backups)<br/>• server/*.dump (Daily Server Backups)")]
        end

        Nginx -->|/api/*| NodeAPI
        Nginx -->|/pay/*| YouPI_Portal
        NodeAPI -->|Create Session POST /api/v1/payments| YouPI_API
        YouPI_API -->|Signed Webhook POST /api/webhooks/youpi| NodeAPI
        NodeAPI -->|Store & Rotate Backups| BackupDir
    end

    FlutterApp -->|HTTPS /api/*<br/>Signed with X-Request-Signature| Nginx
    FlutterApp -->|In-App WebView /pay/*| Nginx
```

---

## 3. Server Architecture & Port Allocation

### 3.1 Topology & Isolation Rules
- **Public Ingress:** The host firewall (`ufw`) strictly permits **only ports 80 (HTTP redirect), 443 (HTTPS), and an obfuscated SSH port**.
- **Internal Microservices:** All application services communicate through Docker internal bridge networks or localhost loopbacks.
- **No Direct Internet Exposure:** PostgreSQL (`5432`), SaaS Backend (`3000`), and YouPI-PG internal subsystems (`6100`, `6001`, `6002`, `6003`, `8090`) are forbidden from binding to `0.0.0.0`.

### 3.2 Master Port Matrix

| Service | Port | Binding | Exposure | Purpose |
| :--- | :---: | :---: | :---: | :--- |
| **Nginx Ingress** | `80`, `443` | `0.0.0.0` | **Public** | Edge SSL, rate-limiting, reverse routing |
| **SaaS Backend API** | `3000` | `127.0.0.1` / Docker | **Internal** | Application logic, sync, auth, subscriptions |
| **PostgreSQL Database** | `5432` | `127.0.0.1` / Docker | **Internal** | Multi-tenant persistent relational data |
| **YouPI Checkout Portal** | `7000` | `127.0.0.1` / Docker | Proxied (`/pay/`) | Web checkout UI & vector QR codes |
| **YouPI Core Payment API** | `6100` | `127.0.0.1` | **Internal** | REST API for checkout session dispatch |
| **YouPI Merchant Admin** | `6001` | `127.0.0.1` | Loopback / SSH | Payment gateway operator control room |
| **YouPI SMS Observer** | `6002` | `127.0.0.1` | **Internal** | Google Messages headless CDP bridge |
| **YouPI Gmail Observer** | `6003` | `127.0.0.1` | **Internal** | Google Cloud OAuth2 bank alert poller |
| **YouPI Control Center** | `8090` | `127.0.0.1` | Loopback / SSH | Subprocess process supervisor |

### 3.3 Resource Budget & Footprint
The entire SaaS stack is engineered to run within a modest footprint, allowing the host machine to handle 500+ active businesses on under **1.5 GB RAM**:

| Component | Idle RAM | Peak RAM (50 Concurrent) | CPU Target | Disk Storage Strategy |
| :--- | :---: | :---: | :---: | :--- |
| **Nginx** | 15 MB | 45 MB | < 2% | Minimal access/error logs with `logrotate` |
| **SaaS Node.js API** | 80 MB | 220 MB | 5% – 15% | Stateless application logs |
| **PostgreSQL 16** | 120 MB | 450 MB | 5% – 25% | WAL enabled, connection pool max = 30 |
| **YouPI-PG Stack** | 180 MB | 380 MB | 2% – 10% | SQLite WAL mode, periodic vacuum |
| **Host Reserve** | — | ~300 MB | — | OS buffer cache, file descriptors |
| **Total Stack** | **~395 MB** | **~1.1 GB** | **Low-Moderate** | Safe for existing machine & ₹400/mo VPS |

---

## 4. Server Security Hardening & Zero-Cloud Safeguards

### 4.1 Host Firewall Policy (UFW)
```bash
# Default deny all incoming traffic
sudo ufw default deny incoming
sudo ufw default allow outgoing

# Allow standard web traffic
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp

# Hardened SSH (prefer non-standard port e.g. 2222)
sudo ufw allow 2222/tcp comment 'Hardened SSH'

# Enable firewall
sudo ufw enable
```

### 4.2 Fail2ban Intrusion Defense
Install and configure `fail2ban` for both SSH and Nginx API endpoints to prevent credential stuffing and denial of service:
```ini
# /etc/fail2ban/jail.d/saas-api.local
[saas-auth]
enabled = true
port = http,https
filter = saas-auth-filter
logpath = /var/log/nginx/saas_access.log
maxretry = 5
findtime = 600
bantime = 3600
```

### 4.3 Nginx Gateway Configuration
```nginx
# /etc/nginx/sites-available/inventory-saas.conf
limit_req_zone $binary_remote_addr zone=ip_limit:10m rate=10r/s;
limit_req_zone $http_authorization zone=user_limit:10m rate=100r/m;

server {
    listen 80;
    server_name api.yourdomain.com;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl http2;
    server_name api.yourdomain.com;

    ssl_certificate /etc/letsencrypt/live/api.yourdomain.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/api.yourdomain.com/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers HIGH:!aNULL:!MD5;

    # Security Headers
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "DENY" always;
    add_header X-XSS-Protection "1; mode=block" always;
    add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;

    client_max_body_size 25M; # Allows encrypted SQLite backups

    # SaaS Backend API
    location /api/ {
        limit_req zone=ip_limit burst=20 nodelay;
        proxy_pass http://127.0.0.1:3000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    # YouPI-PG Checkout Portal (Reverse proxied for mobile WebViews)
    location /pay/ {
        proxy_pass http://127.0.0.1:7000/;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
```

---

## 5. Authentication & Identity Engine

### 5.1 Architecture & Token Lifecycle
- **Password Security:** Hashes computed strictly using **Argon2id** (`timeCost=3`, `memoryCost=65536` [64 MB], `parallelism=4`).
- **Short-Lived Access Token:** JWT signed with RS256/HS256; lifespan **15 minutes**.
- **Rotating Refresh Token:** Opaque cryptographically random 256-bit token; lifespan **30 days**. 
  - Stored as SHA-256 hash in Postgres `refresh_tokens`.
  - **Single-use rotation:** Any reuse of an old refresh token instantly invalidates the entire token lineage (mitigates token theft).
- **Client Persistence:** Flutter app stores all tokens and device secrets strictly in `flutter_secure_storage` (Android Keystore / iOS Keychain). Never plain `SharedPreferences`.

```mermaid
sequenceDiagram
    participant App as Flutter App
    participant API as SaaS Backend API
    participant DB as PostgreSQL

    Note over App,API: App Startup / Authentication Check
    App->>App: Read accessToken & refreshToken from SecureStorage
    alt accessToken is valid (< 15 min old)
        App->>API: GET /api/auth/me (Bearer accessToken)
        API-->>App: 200 OK { user }
    else accessToken expired
        App->>API: POST /api/auth/refresh { refreshToken }
        API->>DB: Verify token hash & check is_revoked = false
        alt Token valid
            API->>DB: Mark old token is_revoked = true
            API->>DB: Insert new refreshToken
            API-->>App: 200 OK { accessToken, newRefreshToken }
            App->>App: Overwrite storage with new token pair
        else Token invalid or reused
            API->>DB: Revoke all tokens for user_id (Security Alert)
            API-->>App: 401 Unauthorized (TOKEN_REVOKED)
            App->>App: Purge SecureStorage & redirect to LoginScreen
        end
    end
```

---

## 6. Subscription & Sovereign Payment Engine (YouPI-PG)

### 6.1 Tier Definition Matrix

| Capability / Resource | Free Tier (Offline-Only) | Pro Tier (₹299/mo) | Business Tier (₹599/mo) |
| :--- | :---: | :---: | :---: |
| **Max Parts Catalog** | 50 parts | **Unlimited** | **Unlimited** |
| **Max Customer Records** | 20 customers | **Unlimited** | **Unlimited** |
| **Billing & Invoices** | Full (local) | Full (local) | Full (local) |
| **PDF Invoice Generation** | Standard | GST-Ready + Custom Logo | GST-Ready + Custom Logo |
| **Expenses Module** | Basic | Advanced categorization | Advanced categorization |
| **Encrypted Cloud Backups** | ✗ Disabled | **✓ 5 Backups on Server** | **✓ 5 Backups on Server** |
| **Cross-Device Data Sync** | ✗ Disabled | ✗ Disabled | **✓ Multi-Device Sync** |
| **Staff & Salary Module** | ✗ Disabled | ✗ Disabled | **✓ Included** |
| **Offline Grace Period** | Indefinite (local) | 7 Days without verification | 7 Days without verification |

### 6.2 Payment Lifecycle Sequence

```mermaid
sequenceDiagram
    autonumber
    participant App as Flutter Mobile App
    participant API as SaaS Backend API
    participant YouPI as YouPI-PG Gateway (Port 6100/7000)
    participant Bank as Bank Network / UPI Rails

    App->>API: POST /api/subscription/checkout { tier: "pro", period: "monthly" }
    API->>API: Insert pending record in subscription_payments
    API->>YouPI: POST /api/v1/payments { orderId: "SUB-UUID", amount: "299.00", currency: "INR" }
    YouPI-->>API: 201 Created { paymentId, checkoutUrl: "https://api.yourdomain.com/pay/checkout/..." }
    API-->>App: 200 OK { checkoutUrl, orderId }

    App->>App: Launch checkoutUrl in embedded WebView
    Note over App,YouPI: Customer completes WhatsApp OTP verification & scans dynamic UPI Vector QR
    App->>Bank: User pays ₹299.00 via GPay / PhonePe / Paytm / CRED
    Bank-->>YouPI: Cellular Bank SMS / Push Notification / Gmail Alert
    Note over YouPI: YouPI Observers verify amount & account match (OBSERVED_SUCCESS)

    YouPI->>API: POST /api/webhooks/youpi (Header: X-Gateway-Signature: sha256=...)
    API->>API: Verify raw body HMAC-SHA256 with YOUPI_WEBHOOK_SECRET
    alt HMAC Valid & Event == OBSERVED_SUCCESS or RECONCILED
        API->>API: Mark subscription_payment status = 'paid'
        API->>API: Update subscriptions: tier = 'pro', status = 'active', expires_at = now() + 30 days
        API-->>YouPI: 200 OK { received: true }
    else Invalid HMAC or Mismatched Amount
        API-->>YouPI: 401 Unauthorized / 409 Conflict
    end

    App->>API: GET /api/subscription/status (Polled after WebView closes)
    API-->>App: 200 OK { tier: "pro", status: "active", expiresAt: "..." }
    App->>App: Cache status in SecureStorage & update FeatureGate
```

---

## 7. Triple-Layer Feature Gating Architecture

Never trust UI-only gating. An adversary or modified binary can easily bypass client widgets. Feature accessibility is enforced across three distinct structural boundaries:

```mermaid
flowchart TD
    UserAction["User Initiates Gated Action (e.g. Export Cloud Backup or Generate Report)"]
    
    subgraph Layer1["Layer 1: Presentation / UI Layer"]
        UI_Check{"FeatureGatedWidget<br/>isUnlocked(key)?"}
        ShowLock["Render Lock Badge &<br/>Open PaywallScreen"]
        RenderUI["Render Action Widget"]
    end

    subgraph Layer2["Layer 2: Local Flutter Service Layer"]
        Service_Check{"FeatureGateService<br/>isUnlocked(key)?"}
        ThrowError["Throw FeatureGatedException<br/>(Transaction Aborted)"]
        ExecService["Execute Business Logic<br/>(Local SQLite DB)"]
    end

    subgraph Layer3["Layer 3: Authoritative SaaS API Layer"]
        API_Check{"Server Middleware<br/>tierHasFeature(user.tier, key)?"}
        HTTP_403["Reject: HTTP 403 Forbidden<br/>SUBSCRIPTION_REQUIRED"]
        ProcessRequest["Execute Database Sync /<br/>Store Cloud Backup"]
    end

    UserAction --> UI_Check
    UI_Check -- No --> ShowLock
    UI_Check -- Yes --> RenderUI

    RenderUI --> Service_Check
    Service_Check -- No --> ThrowError
    Service_Check -- Yes --> ExecService

    ExecService -->|Network Operation Required| API_Check
    API_Check -- No --> HTTP_403
    API_Check -- Yes --> ProcessRequest
```

### 7.1 Flutter Feature Matrix Contract (`core/feature_gate/feature_matrix.dart`)
```dart
enum FeatureKey {
  unlimitedParts,
  unlimitedCustomers,
  cloudBackup,
  dataSync,
  pdfExport,
  advancedReports,
  expenseTracking,
  salaryManagement,
  multiDevice,
}

class FeatureMatrix {
  static const Map<String, Set<FeatureKey>> tierEntitlements = {
    'free': {
      FeatureKey.expenseTracking,
    },
    'pro': {
      FeatureKey.unlimitedParts,
      FeatureKey.unlimitedCustomers,
      FeatureKey.cloudBackup,
      FeatureKey.pdfExport,
      FeatureKey.advancedReports,
      FeatureKey.expenseTracking,
    },
    'business': {
      FeatureKey.unlimitedParts,
      FeatureKey.unlimitedCustomers,
      FeatureKey.cloudBackup,
      FeatureKey.dataSync,
      FeatureKey.pdfExport,
      FeatureKey.advancedReports,
      FeatureKey.expenseTracking,
      FeatureKey.salaryManagement,
      FeatureKey.multiDevice,
    },
  };

  static const int freePartLimit = 50;
  static const int freeCustomerLimit = 20;
}
```

---

## 8. Multi-Device Data Sync Protocol

### 8.1 Invariants & Offline-First Principles
- **Local SQLite is Master:** Devices read and write to local SQLite. Network latency never degrades app responsiveness.
- **Sync Columns Added to All Synced Tables:**
  ```sql
  updated_at   TEXT NOT NULL DEFAULT (datetime('now')),
  is_deleted   INTEGER NOT NULL DEFAULT 0,
  sync_version INTEGER NOT NULL DEFAULT 0
  ```
- **Soft Deletes Only:** Tables participating in sync never execute SQL `DELETE`. Records are flagged with `is_deleted = 1` and `updated_at = datetime('now')`.
- **Last-Write-Wins (LWW) Resolution:** If device A and device B modify the same entity while offline, the mutation with the later ISO-8601 timestamp prevails upon server reconciliation.

### 8.2 Sync Exchange Lifecycle

```mermaid
sequenceDiagram
    participant App as Flutter App (Device A)
    participant API as SaaS Backend API
    participant PG as PostgreSQL (user_data)

    Note over App,API: Periodic or Manual Push/Pull Trigger
    App->>App: Query local tables WHERE updated_at > last_push_at
    App->>API: POST /api/sync/push { changes: [ { tableName, rowId, data, updatedAt, isDeleted } ] }
    
    loop For Each Changed Row
        API->>PG: SELECT updated_at FROM user_data WHERE user_id = ? AND table_name = ? AND row_id = ?
        alt Server has no row OR client updatedAt >= server updatedAt
            API->>PG: UPSERT INTO user_data (user_id, table_name, row_id, data, updated_at, is_deleted)
        else Server row is strictly newer
            API->>API: Record conflict (Server state retained)
        end
    end
    API-->>App: 200 OK { accepted: count, serverTimestamp: "..." }
    App->>App: Set last_push_at = serverTimestamp

    App->>API: GET /api/sync/pull?since=<last_pull_at>
    API->>PG: SELECT table_name, row_id, data, updated_at, is_deleted FROM user_data WHERE user_id = ? AND updated_at > since
    PG-->>API: Rows matching changes
    API-->>App: 200 OK { changes: [...], serverTimestamp: "..." }
    
    App->>App: Begin local SQLite transaction
    loop For Each Remote Change
        App->>App: Apply upsert or soft delete to local table
    end
    App->>App: Commit SQLite transaction & set last_pull_at = serverTimestamp
```

---

## 9. Encrypted Local Cloud Backup Engine

Backups are kept completely on the owner's server filesystem under strict encryption.

### 9.1 Storage Topology
```text
/var/backups/inventory-saas/
├── users/
│   ├── <user_id_1>/
│   │   ├── backup_20261118_030000.enc
│   │   ├── backup_20261118_030000.meta.json
│   │   └── ... (Strict maximum: 5 rotating archives per user)
│   └── <user_id_2>/
└── server/
    ├── pg_inventory_saas_20261118.dump.enc
    ├── youpi_pg_20261118.sqlite.enc
    └── ... (7 daily, 4 weekly, 6 monthly rotation)
```

### 9.2 Cryptographic Envelope
- **Cipher:** AES-256-GCM with authenticated tags.
- **Key Derivation:** Master server key combined with tenant identity via HKDF:
  $$\text{UserBackupKey} = \text{HKDF-SHA256}(\text{IKM}=\text{SERVER\_MASTER\_KEY}, \text{salt}=\text{user\_id}, \text{info}=\text{"inventory-saas-user-backup"})$$
- **Integrity Guarantee:** SHA-256 hash computed across the cipher payload and stored in `user_backups` table.

---

## 10. App Integrity, Anti-Tamper & Request Signing

To safeguard the server from malicious scripts, spoofed requests, and bypassed clients, authenticated communications implement cryptographic hardware and software binding:

### 10.1 Request Signature Architecture (HMAC-SHA256)
On registration/first login, the client establishes an ephemeral **Device Identity**:
1. App generates a high-entropy 256-bit `device_secret` and saves it in `flutter_secure_storage`.
2. App dispatches `POST /api/auth/register-device` transmitting `{ deviceUuid, deviceName, platform, deviceSecretHash }`.
3. Every subsequent authenticated request requires two validation headers:
   - `X-Device-Id: <device_uuid>`
   - `X-Request-Signature: <hex_digest>`
4. Signature formula:
   $$\text{Signature} = \text{HMAC-SHA256}(\text{Key}=\text{device\_secret}, \text{Message}=\text{Method} + \text{Path} + \text{Timestamp} + \text{RawBody})$$
5. Server rejects any request where signature is invalid or timestamp drifts $> 120$ seconds (anti-replay).

### 10.2 TLS Certificate Pinning
To block hostile Man-In-The-Middle (MITM) proxies and traffic inspection:
- The Flutter `ApiClient` pins the SHA-256 SPKI fingerprint of the server's TLS certificate.
- Untrusted root certs or interception proxies are terminated at socket connection.

---

## 11. Database Schema Specifications (PostgreSQL)

```sql
-- Enable cryptographic extensions
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. Identity & Credentials
-- ============================================================================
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

CREATE TABLE refresh_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash TEXT UNIQUE NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    is_revoked BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_refresh_tokens_lookup ON refresh_tokens(user_id, token_hash) WHERE is_revoked = false;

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

-- ============================================================================
-- 2. Subscriptions & Payment Audits
-- ============================================================================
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
CREATE INDEX idx_subscriptions_status ON subscriptions(status);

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
CREATE INDEX idx_sub_payments_order ON subscription_payments(youpi_order_id);

-- ============================================================================
-- 3. Multi-Tenant Synced Data Rows (JSONB Document Store)
-- ============================================================================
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
CREATE INDEX idx_user_data_lookup ON user_data(user_id, table_name, is_deleted);

-- ============================================================================
-- 4. Backup Catalog & System Auditing
-- ============================================================================
CREATE TABLE user_backups (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    file_path TEXT NOT NULL,
    size_bytes BIGINT NOT NULL,
    checksum_sha256 TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_user_backups_user ON user_backups(user_id, created_at DESC);

CREATE TABLE audit_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    action TEXT NOT NULL,
    details JSONB,
    ip_address TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_audit_logs_user ON audit_logs(user_id, created_at DESC);
```

---

## 12. SaaS Backend REST API Specification

All API endpoints strictly accept and return standardized response envelopes:

```json
// Success Response
{
  "success": true,
  "data": { ... },
  "error": null
}

// Error Response
{
  "success": false,
  "data": null,
  "error": {
    "code": "SUBSCRIPTION_REQUIRED",
    "message": "This feature requires an active Pro or Business subscription."
  }
}
```

### Endpoint Registry

| Module | Method | Endpoint Path | Auth Guard | Minimum Tier | Description |
| :--- | :---: | :--- | :---: | :---: | :--- |
| **Auth** | `POST` | `/api/auth/signup` | Public | None | Create owner account & issue initial tokens |
| **Auth** | `POST` | `/api/auth/login` | Public | None | Authenticate credentials & return token pair |
| **Auth** | `POST` | `/api/auth/refresh` | Public | None | Single-use refresh token exchange |
| **Auth** | `POST` | `/api/auth/logout` | Bearer | None | Invalidate current refresh token |
| **Auth** | `POST` | `/api/auth/register-device` | Bearer | None | Register hardware device ID and secret hash |
| **Auth** | `DELETE`| `/api/auth/account` | Bearer | None | Soft-delete tenant account & revoke all access |
| **Subs** | `GET` | `/api/subscription/plans` | Public | None | List available tiers, features, and pricing |
| **Subs** | `GET` | `/api/subscription/status` | Bearer | None | Check current tier, expiry, and grace status |
| **Subs** | `POST` | `/api/subscription/checkout` | Bearer | None | Dispatch YouPI-PG session & return checkoutUrl |
| **Subs** | `POST` | `/api/webhooks/youpi` | HMAC | None | Authoritative callback from YouPI payment core |
| **Sync** | `POST` | `/api/sync/push` | Signed | Business | Ingest local mutations into `user_data` |
| **Sync** | `GET` | `/api/sync/pull` | Signed | Business | Fetch delta mutations updated since timestamp |
| **Backup**| `POST` | `/api/backup/upload` | Signed | Pro | Upload encrypted SQLite JSON dump |
| **Backup**| `GET` | `/api/backup/list` | Signed | Pro | List user's 5 rotating server backups |
| **Backup**| `GET` | `/api/backup/download/:id` | Signed | Pro | Stream encrypted backup archive to client |
| **System**| `GET` | `/api/health` | Public | None | Host health check (status, uptime, Postgres) |

---

## 13. Flutter Client Modifications

To integrate the SaaS features cleanly, the Flutter application is updated according to the architecture invariants defined in [AGENTS.md](../AGENTS.md):

```
lib/
├── core/
│   ├── api/                           # 🆕 Centralized Network Gateway
│   │   ├── api_client.dart            # HTTP client, token refresh, HMAC signing
│   │   ├── api_config.dart            # Base URLs, timeouts, certificate pinning
│   │   └── api_exceptions.dart        # Error mappings (AppException subclasses)
│   ├── feature_gate/                  # 🆕 Central Feature Gating
│   │   ├── feature_gate.dart          # Barrel export
│   │   ├── feature_key.dart           # Enum of all gating keys
│   │   ├── feature_matrix.dart        # Tier-to-feature mapping
│   │   ├── feature_gate_service.dart  # Business logic verification
│   │   ├── feature_gate_provider.dart # Riverpod state providers
│   │   └── feature_gated_widget.dart  # UI lock & paywall banner wrapper
│   └── integrity/                     # 🆕 Consistency & Anti-Tamper
│       ├── integrity.dart             # Barrel export
│       └── integrity_service.dart     # Stock, invoice math & sync audit tests
├── features/
│   ├── auth/                          # 🆕 Account Management Feature
│   │   ├── auth.dart                  # Public barrel export
│   │   ├── models/app_user.dart       # User domain model
│   │   ├── repositories/              # Interface & API implementation
│   │   ├── services/auth_service.dart # Auth business logic & secure tokens
│   │   ├── providers/auth_provider.dart
│   │   └── screens/                   # Login, Signup, Profile screens
│   ├── subscription/                  # 🆕 Billing & Checkout Feature
│   │   ├── subscription.dart
│   │   ├── models/                    # Tier, status, plan models
│   │   ├── services/subscription_service.dart
│   │   ├── providers/subscription_provider.dart
│   │   └── screens/paywall_screen.dart # In-app WebView checkout wrapper
│   └── sync/                          # 🆕 Multi-Device Sync Feature
│       ├── sync.dart
│       ├── models/sync_state.dart
│       ├── services/sync_service.dart # Push/Pull reconciliation
│       └── providers/sync_provider.dart
```

---

## 14. Server Migration Runbook (Zero Data Loss)

Because no external clouds are utilized, migrating from this local machine to another server (or between VPS instances) is executed via a deterministic, automated procedure:

```mermaid
flowchart LR
    A["Old Server:<br/>Stop Nginx &<br/>Services"] --> B["Dump Postgres &<br/>YouPI SQLite"]
    B --> C["rsync /var/backups<br/>and .env to New Host"]
    C --> D["New Server:<br/>Docker Compose Up"]
    D --> E["Update DNS A Record<br/>(Cloudflare / Domain)"]
```

### Migration Execution Steps
1. **Quiesce Writes on Source Host:**
   ```bash
   sudo systemctl stop nginx
   docker compose down
   ```
2. **Execute Full Host Backup Archive:**
   ```bash
   mkdir -p /tmp/migration_pkg
   pg_dump -U saas -h 127.0.0.1 -Fc inventory_saas > /tmp/migration_pkg/postgres.dump
   sqlite3 /home/journalkenobi/YouPI-PG/data/youpi_pg.sqlite ".backup '/tmp/migration_pkg/youpi.sqlite'"
   tar -czf /tmp/migration_pkg/user_backups.tar.gz /var/backups/inventory-saas/
   cp /home/journalkenobi/projects/inventory-saas-backend/.env /tmp/migration_pkg/backend.env
   cp /home/journalkenobi/YouPI-PG/.env /tmp/migration_pkg/youpi.env
   ```
3. **Transmit to Destination Host via SSH:**
   ```bash
   rsync -avz -e "ssh -p 2222" /tmp/migration_pkg/ user@new-server-ip:/opt/migration/
   ```
4. **Restore State on Destination Host:**
   ```bash
   # Restore PostgreSQL database
   pg_restore -U saas -d inventory_saas -c /opt/migration/postgres.dump
   # Restore YouPI-PG database file
   cp /opt/migration/youpi.sqlite /home/user/YouPI-PG/data/youpi_pg.sqlite
   # Restore user backup directories
   tar -xzf /opt/migration/user_backups.tar.gz -C /
   ```
5. **Start Destination Containers & Cutover DNS:**
   - Launch Docker Compose stack.
   - Point DNS `A` records to the new host IP. Downtime is strictly confined to the ~10 minute data transfer and DNS propagation window.

---

## 15. Operational Monitoring & Disaster Recovery

A single background maintenance cron script (`/opt/scripts/server-maintenance.sh`) runs daily at 03:00 AM:
1. **Database Dump:** Generates `pg_dump` of `inventory_saas` and SQLite `.backup` of `youpi_pg.sqlite`.
2. **Local Rotation:** Keeps exactly 7 daily, 4 weekly, and 6 monthly archives in `/var/backups/inventory-saas/server/`. Older archives are pruned automatically.
3. **Storage Health Verification:** Emits an alert if disk capacity on `/` exceeds 80%.
4. **Integrity Validation:** Validates that all Postgres foreign keys and user backup SHA-256 sums match their catalog records.
