# STATE (handoff)
Updated: 2026-12-21. Read `AGENTS.md`, `tasker/AGENTS.md`, `tasker/docs/history-and-plan.md`, and `tasker/DESIGN.md` first.

## Current Goal
Tasker overhaul deployed to OCI ARM64 VM and live on **Tailscale Funnel** at `https://tasker.taile7916b.ts.net` (core priority/category fixes, Impeccable Warm Graphite polish, visual Day/Week/Month Calendar grid, multi-account Google sync + strict spam filter, Owner & Taskgiver REST API + Streamable HTTP MCP). Remaining: update Google & Microsoft OAuth redirect URIs to `https://tasker.taile7916b.ts.net` and confirm deleting the 5 unused Docker files. Keep **dish-calendar-sync** running as is.

## Key Decisions & Constraints
- Stack: Flutter client (Drift offline sync) + Go PocketBase backend (`tasker/backend/`), deployed via systemd on OCI ARM64 (Docker rollout dropped 2026-12-21).
- Networking: **Tailscale Funnel** live at `https://tasker.taile7916b.ts.net` (`tailscale funnel --bg 8090`, `/opt/tasker/pb_public -> /opt/tasker/web`, `TASKER_PUBLIC_URL` + GitHub Actions `TASKER_API_URL` updated). Public HTTPS — client devices do not need Tailscale. Local SSH key `oci_tasker_rsa` authorized on `ubuntu@134.98.150.83`.
- Design: Warm Graphite (`DESIGN.md`), WCAG AA muted text (`#9B968E`), distinct 5-level priority colors/icons, 44–48px mobile touch targets, Reduce Motion honored, account chrome in Settings only.
- Multi-account: Unlimited Google accounts (per-account Calendar/sub-calendar & Gmail toggles; `idx_oauth_user_provider_email`), Outlook single-account Calendar-only.
- Email spam filter: Gmail `category:primary` only, `IsLikelyNoiseEmail` pre-filter (`List-Unsubscribe`, bulk, marketing `noreply`, OTPs, shipping, user `ignoredEmailSenders`), strict LLM `isActionable` gate with no heuristic spam fallback.
- API & MCP: Zero-dep Go JSON-RPC 2.0 Streamable HTTP MCP (`/api/mcp` with named hashed `read`/`write` keys `tsk_...`, `/api/mcp/give/{token}` strictly 3 tools) + `/api/v1/*` REST API.
- Secrets live in `/opt/tasker/.env` and local `.env`. Never commit them.

## Files Modified
- **Backend (Go)**: `backend/internal/schema/bootstrap.go`, `backend/internal/llm/extractor.go`, `backend/internal/llm/extractor_test.go`, `backend/internal/integrations/providers.go`, `backend/internal/integrations/service.go`, `backend/internal/integrations/agent_api.go` (new), `backend/internal/integrations/agent_api_test.go` (new).
- **Frontend (Flutter)**: `lib/domain/models/user_profile.dart`, `lib/domain/engine/priority_engine.dart`, `lib/data/services/database_service.dart`, `lib/data/services/calendar_integration_service.dart`, `lib/state/app_state.dart`, `lib/state/integration_state.dart`, `lib/ui/theme/app_theme.dart`, `lib/ui/widgets/duration_wheel_picker.dart`, `lib/ui/widgets/celebration_confetti.dart`, `lib/ui/screens/home/home_screen.dart`, `lib/ui/screens/home/widgets/add_edit_task_dialog.dart`, `lib/ui/screens/home/widgets/task_item_tile.dart`, `lib/ui/screens/calendar/calendar_screen.dart`, `lib/ui/screens/ideas/ideas_screen.dart`, `lib/ui/screens/settings/settings_screen.dart`, `test/unit/overhaul_fixes_test.dart` (new).
- **Docs & Deploy**: `DESIGN.md` (new), `deploy/tailscale-funnel-setup.sh` (new), `docs/history-and-plan.md`, `STATE.md`.

## Immediate Next Step
1. Add `https://tasker.taile7916b.ts.net` OAuth redirect URIs in Google Cloud Console and Microsoft Entra ID.
2. Confirm deleting the 5 leftover untracked Docker files (`tasker/.dockerignore`, `deploy/Dockerfile`, `deploy/docker-compose.yml`, `deploy/Caddyfile.container.template`, `deploy/docker-rollout.md`).
