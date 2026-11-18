# AGENTS.md

This file is the single source of truth for how this codebase must be
built. Any AI tool, or human, working on this repo must follow these
rules regardless of which tool is used. If a rule here conflicts with a
convenience shortcut, this file wins.

Reference docs (read the relevant one before touching a module):
- `/docs/design_doc.md` — original product/feature spec
- `/docs/build_plan.md` — phases, schema, testing strategy
- `/docs/module_plan.md` — per-module file breakdown and method signatures
- `/docs/schema.sql` — canonical database schema, do not redesign tables ad hoc

---

## Architecture rules — do not violate

1. **Layering is one-directional:**
   `Screens/Widgets → Providers → Services → Repository Interfaces → SQLite Repositories → Drift/SQLite`
   A layer may only call the layer directly below it. Screens never import
   anything from `database/` or `repositories/sqlite/` directly.

2. **All business logic lives in `services/`.** Validation, money math,
   stock math, transaction sequencing (e.g. billing: check stock → deduct
   → snapshot price → generate invoice) — all of it belongs in a Service
   method, never in a Screen, Widget, or Provider.

3. **Repository interfaces return plain model classes from `models/`,
   never Drift-generated row classes.** The SQLite repository implementation
   converts Drift rows ↔ models internally. This is what keeps a future
   server/API repository a drop-in replacement instead of a rewrite.

4. **Every repository method returns `Future<T>`**, even though SQLite is
   effectively synchronous-fast. This keeps the interface identical when
   an API-based repository (inherently async) replaces it later.

5. **No SQL or Drift query objects outside `repositories/sqlite/`.**
   Filtering/searching needs are named interface methods
   (e.g. `getExpensesByDateRange(start, end)`), not raw queries built in a
   Service or Screen.

6. **Errors are custom exception types**, defined in `core/errors/`
   (e.g. `InsufficientStockException`, `DuplicatePartNumberException`,
   `ValidationException`) — never raw SQLite/Drift exceptions surfaced
   upward.

7. **IDs are UUID strings.** Never let SQLite autoincrement integer IDs
   leak into models, method signatures, or the UI.

8. **One feature = one folder under `features/`, with exactly one public
   export file** (e.g. `features/customers/customers.dart`). Code outside
   a feature imports only that file — never reaches into a feature's
   internal `services/`, `repositories/`, or `models/` subfolders directly.

9. **Cross-feature interaction happens only through another feature's
   Service, via its public export.** E.g. Billing calls `PartService` and
   `CustomerService` — never another feature's repository or model directly.

10. **Prices/amounts are snapshotted at transaction time.** E.g. when
    billing a service, `price_each` on `service_parts` is copied from the
    part's current `sellingPrice` at that moment and never recalculated
    later — historical invoices must never change when today's prices change.

11. **Money-affecting or stock-affecting multi-step operations run inside
    a single DB transaction.** Partial writes (e.g. stock deducted but
    invoice not created) are not acceptable under any failure path.

---

## Before writing code for a module

1. Read the relevant section of `/docs/module_plan.md` for that module's
   file list and method signatures.
2. Check `/docs/schema.sql` for the exact tables/columns involved — do not
   invent new columns or tables without updating that file first.
3. Follow the build order in `/docs/build_plan.md` — do not build Billing
   (Module 4) logic before Customers/Parts/Purchases (Modules 1–3) exist
   and are tested.

## Every change must

- Pass `flutter analyze` with zero warnings.
- Pass `flutter test` (full suite).
- Include or update unit tests for any Service method that touches money,
  stock, or invoice numbering — no exceptions, even for "small" changes.
- Not violate the layering/import rules above — this is checked
  automatically in CI (see `scripts/check_architecture.sh`), and a CI
  failure here blocks the merge regardless of what generated the code.

## What NOT to do, even if asked

- Do not "simplify" the Repository pattern by having a Screen or Provider
  call Drift/SQLite directly, even temporarily "to save time."
- Do not recompute historical invoice totals from current part prices.
- Do not add a new top-level architecture layer or restructure
  `features/` without updating this file and `/docs/module_plan.md` first.
- Do not introduce a second source of truth for these rules (e.g. a
  tool-specific rules file with different/additional instructions). If a
  tool requires its own config file, it should reference this file rather
  than duplicate or override it.

---

## SaaS Layer Rules — do not violate

(These extend the existing rules above. If a SaaS rule conflicts with an
existing rule, the existing rule wins for existing features; the SaaS rule
applies only to SaaS-specific code.)

Reference docs for SaaS work:
- `/docs/SaaS_Architecture.md` — master architecture, security, protocols
- `/docs/SaaS_Build_Plan.md` — phased build order for SaaS features

12. **The SaaS backend is a SEPARATE project** running alongside the Flutter
    app. It is a Node.js API server with Postgres, located at
    `/home/journalkenobi/projects/inventory-saas-backend/`. The Flutter app
    communicates with it over HTTPS. Never put server-side logic into the
    Flutter app. Never put Flutter/Drift code into the backend.

13. **Everything runs on the user's own server.** No external cloud services
    (no AWS, no Supabase, no Firebase, no S3, no Backblaze). Postgres runs
    locally. Backups stored locally at `/var/backups/inventory-saas/`.
    YouPI-PG runs locally. The only external dependency allowed is a domain
    registrar and optional Cloudflare for DNS/SSL.

14. **YouPI-PG is the ONLY payment gateway.** Located at
    `/home/journalkenobi/YouPI-PG`. Subscription payments go through
    YouPI-PG's payment API (port 6100). The SaaS backend creates payment
    sessions and receives HMAC-signed webhooks. Never integrate Razorpay,
    Stripe, RevenueCat, or any other payment provider without updating
    this file first.

15. **Feature gating is enforced at THREE levels**, all checking the same
    feature matrix:
    a) **UI**: `FeatureGatedWidget` shows lock/paywall overlay.
    b) **Service**: `FeatureGateService.isUnlocked()` check at the top of
       gated methods; throws `FeatureGatedException` if locked.
    c) **Server API**: middleware rejects requests from users whose
       subscription tier lacks the required feature (HTTP 403).
    Never gate a feature only in the UI — that can be bypassed.

16. **The feature matrix is a SINGLE source of truth.** It lives in one
    file on each side: `core/feature_gate/feature_matrix.dart` (Flutter)
    and `src/middleware/subscription-check.js` (server). Both must stay in
    sync. Never scatter tier-checks across random files.

17. **Subscription status is cached locally but server-verified.** The app
    caches the user's subscription tier and expiry date in
    `flutter_secure_storage`. On every launch (if online), it re-verifies
    with the server. If the cached status is older than 7 days AND the
    server is unreachable, the app falls back to free tier. Never trust
    cached subscription status indefinitely.

18. **Synced tables require `updated_at`, `is_deleted`, and `sync_version`
    columns.** Every table that participates in multi-device sync must have
    these columns. `updated_at` is set on every write (insert or update).
    Deletes are soft deletes (`is_deleted = true`), never hard deletes.
    `sync_version` is a monotonically increasing counter used for conflict
    detection.

19. **Sync uses last-write-wins conflict resolution.** When the same row is
    modified on two devices, the row with the later `updated_at` wins.
    This is simple and correct for a single-business-owner app. Do not
    implement custom merge logic unless explicitly asked.

20. **All API responses follow a standard envelope format:**
    ```json
    { "success": true, "data": { ... }, "error": null }
    { "success": false, "data": null, "error": { "code": "ERROR_CODE", "message": "..." } }
    ```
    Never return raw data or inconsistent error formats from the SaaS
    backend.

21. **Server backups are local and encrypted.** Per-user backups at
    `/var/backups/inventory-saas/users/<user_id>/`. Server-wide backups at
    `/var/backups/inventory-saas/server/`. All encrypted with AES-256-GCM.
    Retention: 5 per user, 7 daily + 4 weekly + 6 monthly for server.
    Never store backups unencrypted. Never use external storage.

22. **JWT tokens have SHORT expiry.** Access tokens: 15 minutes. Refresh
    tokens: 30 days. Store in `flutter_secure_storage`, never in
    `SharedPreferences` or plain files. Refresh tokens are single-use
    (rotation) — using a refresh token invalidates it and issues a new
    pair.

23. **Server security is non-negotiable.** The server exposes ONLY ports 80
    and 443 via Nginx. All internal services (Postgres 5432, SaaS API
    3000, YouPI-PG ports 5000–8090) are bound to localhost or Docker
    internal network only. Never expose internal service ports to the
    internet.

24. **Request integrity: every authenticated API request is signed.** The
    Flutter app includes `X-Device-Id` and `X-Request-Signature`
    (HMAC-SHA256 of request body using device secret) headers. The server
    verifies both. This prevents request forgery even if a JWT is stolen.

25. **Data isolation is mandatory.** Every row in every Postgres table that
    holds user data MUST have a `user_id` column. Every query on user data
    MUST filter by `user_id`. This is enforced at the repository/query
    level, never left to "the caller remembers to add the WHERE clause."

---

## Before writing SaaS code

1. Read `/docs/SaaS_Architecture.md` for the full system design.
2. Read `/docs/SaaS_Build_Plan.md` for the build order and phase dependencies.
3. Follow the SaaS build phases in order — do not build sync (Phases 6–7)
   before auth (Phases 1–2) and subscriptions (Phases 3–4) are working.
4. For server-side code, follow the same testing discipline as Flutter code:
   every endpoint and service method must have tests.

## What NOT to do with SaaS code

- Do not use any external cloud service (AWS, GCP, Azure, Firebase,
  Supabase, S3) for storage, auth, or payments.
- Do not expose internal service ports (Postgres, SaaS API, YouPI-PG)
  directly to the internet.
- Do not store subscription status only on the client — the server is
  always the source of truth.
- Do not implement feature gating only in the UI — always enforce in the
  Service layer and server API too.
- Do not hard-delete synced rows — use soft deletes with `is_deleted` flag.
- Do not store JWT tokens or secrets in `SharedPreferences`, localStorage,
  or plain files.
- Do not skip HMAC verification on YouPI-PG webhooks — ever.
- Do not build server-side code inside the Flutter project directory.
  The SaaS backend is its own separate project.
