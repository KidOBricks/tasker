# Tasker REST API & MCP Server (Agent Guide)

Tasker exposes both a **REST API** and a stateless **Streamable HTTP MCP** (JSON-RPC 2.0, `protocolVersion: "2025-03-26"`) directly from its Go PocketBase backend—no separate MCP server process required.

---

## 1. Owner Access (Your AI Agents)

### Create an API Key
1. Open **Tasker → Settings → AI Agent API & MCP Access → New API key**.
2. Name the key (e.g. `antigravity`, `muse`, `claude`) and pick a scope:
   - **`write`** (Read & Write): read, create, edit, update status, and soft-delete tasks.
   - **`read`** (Read-Only): read tasks, categories, priority settings, and calendar events only.
3. Copy the plaintext `tsk_...` key or the generated **MCP JSON config** (only a SHA-256 hash is stored on the server; revoke anytime in Settings).

### Connect Any MCP Client
```json
{
  "mcpServers": {
    "tasker": {
      "url": "https://<your-tasker-host>/api/mcp",
      "headers": {
        "Authorization": "Bearer tsk_YOUR_KEY_HERE"
      }
    }
  }
}
```

### Owner MCP Tools (`POST /api/mcp`)
| Tool | Scope | Parameters |
|---|---|---|
| `list_tasks` | `read` | `status?` (`pending`\|`in_progress`\|`completed`\|`ignored`), `categoryId?`, `overdue?` |
| `get_task` | `read` | `id` (required) |
| `list_categories` | `read` | — |
| `get_priority_settings` | `read` | — |
| `list_calendar_events` | `read` | — |
| `create_task` | `write` | `title` (required), `description?`, `categoryId?`, `importance?` (`1..5`), `dueDate?` (RFC3339) |
| `update_task` | `write` | `id` (required), `title?`, `description?`, `categoryId?`, `importance?`, `dueDate?`, `status?` |
| `set_task_status` | `write` | `id` (required), `status` (`pending`\|`in_progress`\|`completed`\|`ignored`) |
| `delete_task` | `write` | `id` (required, soft-deletes via `deletedAt`) |

### Owner REST Endpoints (`Authorization: Bearer tsk_...`)
- `GET /api/v1/tasks?status=pending&categoryId=work&overdue=true`
- `GET /api/v1/tasks/{id}`
- `POST /api/v1/tasks` — body: `{"title":"...","description":"...","categoryId":"work","importance":3,"dueDate":"2026-12-22T18:00:00Z"}`
- `PATCH /api/v1/tasks/{id}` — body: any subset of `title`, `description`, `categoryId`, `importance`, `dueDate`, `status`
- `DELETE /api/v1/tasks/{id}` — soft-delete
- `GET /api/v1/categories`
- `GET /api/v1/profile` — returns `numImportanceLevels` and custom `priorityLevels` labels
- `GET /api/v1/events` — synced Google/Outlook calendar events

**Quick `curl` test:**
```bash
curl -s -X POST https://<your-tasker-host>/api/mcp \
  -H "Authorization: Bearer tsk_YOUR_KEY" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'
```

---

## 2. Trusted Taskgiver Access (Other People's AI Agents)

Each person you add under **Settings → Trusted Taskgivers** gets their own revocable token (`/give/{token}`). Click the robot icon (**Copy MCP URL**) to share their scoped MCP endpoint:

```json
{
  "mcpServers": {
    "tasker-assign": {
      "url": "https://<your-tasker-host>/api/mcp/give/<TOKEN>"
    }
  }
}
```

### Taskgiver MCP Tools (`POST /api/mcp/give/{token}`)
Strictly isolated — zero access to your private tasks, categories, or calendar:
1. `get_priority_levels` — returns your configured priority count and custom labels.
2. `create_task_for_user` — assigns a new task (`title`, `description?`, `importance?`, `dueDate?`) tagged with `givenByName`.
3. `list_my_assigned_tasks` — returns only tasks *that* taskgiver previously assigned and their current status.

### Taskgiver REST Endpoints
- `GET /api/give/{token}/tasks` — list tasks assigned by this token
- `POST /api/give/{token}/tasks` — create a task for the owner
