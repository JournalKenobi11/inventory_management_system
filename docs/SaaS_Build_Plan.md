# SaaS Build Plan (Deprecated Draft — Superseded)

> **DO NOT IMPLEMENT THIS FILE.**  
> This earlier draft (which assumed a Node.js backend, concurrent multi-device LWW sync, offline soft-deletes, and `schemaVersion: 2`) has been **superseded**.

Please use the canonical v1 specification instead:

- **[Hybrid_SaaS_Architecture.md](file:///c:/Users/aasha/OneDrive/Desktop/inventory_management_system/docs/Hybrid_SaaS_Architecture.md)** — Locked v1 architecture: **FastAPI + PostgreSQL**, **Single-Owner / WhatsApp-Style Single Active Device Lock**, **24-hour offline login grace (read-only on expiry)**, **Single Ed25519 Signed Entitlement Token with `kid` rotation**, **100% online-only Personal Finance & Deletes**, **trigger-based + periodic HTTP REST sync (`POST /sync/push`, `GET /sync/pull`, no WebSockets)**, and **self-hosted Ubuntu server backups**.
