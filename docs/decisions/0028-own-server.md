# 0028 — Own server instead of Render

Status: accepted (L1). Alternative to the free Render setup in `docs/decisions/0022`; Render files stay.

## Context

Render kept suspending the owner's free account. Oracle Cloud's Always Free tier gives a Frankfurt ARM server (Ampere A1, a few CPUs and several GB of memory), far more than Render's free 512 MB, and it doesn't sleep. The rest of the setup (Supabase, R2, Resend, Cloudflare DNS) doesn't depend on Render.

## Decision

- **Same image, run with Docker Compose** (`deploy/vps/compose.yml`): the free image (`deploy/free/Dockerfile` and `start.sh`: migrations, then web and worker) with bigger memory shares (`WEB_MEMORY_MB` 1536, `WORKER_MEMORY_MB` 768). It restarts on its own after crashes and reboots. Architecture rule 1 still holds.
- **Cloudflare Tunnel** (`cloudflared` container, `CLOUDFLARE_TUNNEL_TOKEN`) carries all traffic. The server opens no ports, and Cloudflare provides the certificates for `fulcra.online` and `*.fulcra.online`. `@`, `*` and `www` become proxied CNAMEs to the tunnel, and the app listens only on `127.0.0.1:3000`. Client IPs come from `cf-connecting-ip`, which the rate limiter already reads.
- **Settings in one `.env`** on the server (`env.template`, mode 600). The owner types the values in; `ENCRYPTION_KEY` and `META_WEBHOOK_VERIFY_TOKEN` are copied from Render.
- **Updates are manual**: `update.sh` pulls, builds (the old version keeps running until the new image is built), restarts and waits for `/api/health?deep=1`. The pre-push check stays the quality gate.
- **Oracle account on Pay As You Go** (still free within Always Free limits), so idle free servers aren't taken back. A budget alert warns before any charge.

## Consequences

- No automatic deploys on push: run `update.sh` after merging.
- One server: if Oracle reclaims or loses it, rebuild from `setup.sh` and `.env` (data lives in Supabase and R2). Keep a copy of `.env` somewhere private.
- Going back to Render means pointing the three DNS records back at Render and resuming the service.
