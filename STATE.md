# STATE (handoff)
Updated: 2026-12-22. Read `AGENTS.md`, `tasker/AGENTS.md`, `tasker/docs/history-and-plan.md`, and `tasker/DESIGN.md` first.

## Current Goal
Deployed API key source attribution (`createdByKeyId` / `createdByKeyName`) across Go backend (REST + MCP), Drift v3 schema, PocketBase sync, and Flutter `TaskItemTile` (`via <keyName>` chip next to `From <givenByName>`) to OCI (`134.98.150.83`), ran live startup backfill (`backfilled=0 unknown=37 already_tagged=0`, 3 taskgiver-owned `task_*` rows skipped), verified live MCP create/get/delete attribution (`Antigravity Chocomel`), and pushed to `main` for signed CI release artifacts. Keep **dish-calendar-sync** running as is.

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

- **API Key Source Attribution (2026-12-22)**: `tasks` stores `createdByKeyId` + `createdByKeyName` (non-secret identity only) on REST `POST /api/v1/tasks` and MCP `create_task`; Drift bumped to `schemaVersion = 3`; `TaskItemTile` shows `via <keyName>` chip styled alongside `From <givenByName>`; `BackfillTaskAPIKeyAttribution` runs idempotently at startup and only tags legacy `task_*` rows when a single write key active window matches (leaves ambiguous rows untagged).
- **Files modified (2026-12-22)**: `backend/internal/schema/bootstrap.go`, `backend/internal/integrations/agent_api.go`, `backend/internal/integrations/agent_api_test.go`, `backend/main.go`, `lib/domain/models/task_item.dart`, `lib/data/local/app_database.dart`, `lib/data/local/app_database.g.dart`, `lib/data/repositories/task_repository.dart`, `lib/data/services/database_service.dart`, `lib/ui/screens/home/widgets/task_item_tile.dart`, `test/unit/api_key_attribution_test.dart` (new).

- **Live Deploy & Test (2026-12-22)**: Deployed ARM64 `tasker-server` + Flutter Web release (`TASKER_API_URL=https://tasker.taile7916b.ts.net`) to `ubuntu@134.98.150.83` (DB backup at `/home/ubuntu/data.db.bak-20261222`). Startup log: `API key task attribution backfill: backfilled=0 unknown=37 already_tagged=0` (3 `givenById != ''` `task_*` rows skipped; 37 overlapping `Gemini`/`Tasker` window rows left untagged rather than guessing). Live MCP smoke test (`task_qePeQ5erQEY`) stored `createdByKeyId=e0aryc7a1fjy4rk` + `createdByKeyName=Antigravity Chocomel` with no secret/prefix exposed, verified via `get_task` and SQLite, then soft-deleted. Public & local HTTP returned `200`.

## Immediate Next Step
1. Confirm GitHub Actions CI run (`main`) finishes green and publishes signed Android APK + Windows x64 release artifacts (and refresh local `dist/Tasker-Windows-x64` if desired once `Tasker.exe` is closed).
2. Add `https://tasker.taile7916b.ts.net` OAuth redirect URIs in Google Cloud Console and Microsoft Entra ID, and confirm deleting the 5 leftover untracked Docker files.
