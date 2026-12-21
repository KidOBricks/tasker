# Tasker REST API & MCP Server (AI Agent Setup Guide)

Tasker exposes a **REST API** and a stateless **Streamable HTTP MCP** server (JSON-RPC 2.0, `protocolVersion: "2025-03-26"`) directly from its Go PocketBase backend—no separate local MCP server process is required.

- **Owner MCP endpoint:** `https://<your-tasker-host>/api/mcp`
- **Trusted Taskgiver MCP endpoint:** `https://<your-tasker-host>/api/mcp/give/<TOKEN>`

---

## 1. Security First: How to Safely Add API Keys

Never paste a live `tsk_...` API key or `/give/<TOKEN>` URL into an AI chat prompt, public repo, or shared terminal log.

### Safe Setup Workflow (Recommended)
1. **Generate the key** in **Tasker → Settings → AI Agent API & MCP Access → New API key** (only a SHA-256 hash is stored on the server; the plaintext is shown once).
2. **Write the config with a placeholder first** (either yourself or via your AI agent):
   - Put `"Authorization": "Bearer tsk_PASTE_KEY_HERE"` into your local MCP config file.
3. **Paste the real key directly into the local file** in your editor and save—so the key never enters a chat transcript.
4. **For shell / `curl` testing**, load the key into an environment variable instead of typing it inline (keeps it out of shell history):
   - **PowerShell:** `$env:TASKER_API_KEY = Read-Host -MaskInput "Tasker API key"`
   - **bash / zsh:** `read -rsp "Tasker API key: " TASKER_API_KEY; echo; export TASKER_API_KEY`
5. **Scope & rotate cleanly:** Use `read` scope for read-only assistants, create one named key per agent (e.g. `antigravity`, `claude`, `muse`), and revoke compromised or unused keys anytime in **Settings → AI Agent API & MCP Access**.

---

## 2. Owner Setup (Your Own AI Agents)

### Step A — Create a Key in Tasker
1. Open **Tasker → Settings → AI Agent API & MCP Access → New API key**.
2. Name the key after the agent (`antigravity`, `muse`, `gemini`, `claude`, `cursor`, etc.) and pick a scope:
   - **`write`** (Read & Write): read, create, edit, change status, and soft-delete tasks.
   - **`read`** (Read-Only): read tasks, categories, priority settings, and calendar events only.
3. Copy the generated `tsk_...` key.

### Copy This Prompt Into Your AI (One-Shot Owner Setup)
You can also click **Copy AI prompt** in **Settings → AI Agent API & MCP Access** to copy this pre-filled with your live URL. Paste it into Gemini, Muse, Antigravity, Claude, or Cursor — it sets everything up safely without ever putting your key into chat:

```text
Connect yourself to my Tasker app so you can read, create, update, and complete my tasks (and read my categories, priority settings, and calendar events).
1. Do NOT ask me to paste my API key into chat. Instead, add this placeholder entry to my local MCP config file (e.g. ~/.gemini/config/mcp_config.json, Cursor, Windsurf, Claude, or your agent config):
{
  "mcpServers": {
    "tasker": {
      "serverUrl": "https://<your-tasker-host>/api/mcp",
      "url": "https://<your-tasker-host>/api/mcp",
      "headers": {
        "Authorization": "Bearer tsk_PASTE_KEY_HERE"
      }
    }
  }
}
2. Tell me the exact file path and line number so I can paste my tsk_... key locally in place of tsk_PASTE_KEY_HERE (keeping the "Bearer " prefix) and save.
3. Once I confirm it is saved, verify the connection WITHOUT printing my key by calling JSON-RPC 2.0 POST https://<your-tasker-host>/api/mcp with {"jsonrpc":"2.0","id":1,"method":"tools/list"} and confirm all 9 tools are live:
   - Read: list_tasks, get_task, list_categories, get_priority_settings, list_calendar_events
   - Write: create_task, update_task, set_task_status, delete_task
4. If your runtime does not support MCP, use the REST API with header "Authorization: Bearer $TASKER_API_KEY" (loaded from env/secrets, never hardcoded):
   - GET/POST https://<your-tasker-host>/api/v1/tasks, PATCH/DELETE https://<your-tasker-host>/api/v1/tasks/{id}
   - GET https://<your-tasker-host>/api/v1/categories, /api/v1/profile, /api/v1/events
5. Confirm when everything is verified and ready to use.
```

### Step B — Connect Your MCP Client

#### Antigravity (`~/.gemini/config/mcp_config.json`)
Add `"tasker"` under `mcpServers` with a placeholder, save, then replace `tsk_PASTE_KEY_HERE` locally in your editor:
```json
{
  "mcpServers": {
    "tasker": {
      "serverUrl": "https://<your-tasker-host>/api/mcp",
      "url": "https://<your-tasker-host>/api/mcp",
      "headers": {
        "Authorization": "Bearer tsk_PASTE_KEY_HERE"
      }
    }
  }
}
```
Restart or reload Antigravity's MCP servers so the `tasker` tools appear.

#### Gemini, ChatGPT & Claude.ai (Web / Mobile Custom Connectors)
Web and mobile AI apps that accept a Streamable HTTP MCP Server URL without custom HTTP headers can connect using the path-key URL (leave OAuth / authentication blank, and create a separate revocable key per app):
```text
https://<your-tasker-host>/api/mcp/k/<YOUR_TSK_KEY>
```
- **Gemini Web & Mobile:** Settings → Connected Apps → Custom apps → Add a custom app
- **ChatGPT:** Settings → Connectors / Apps (Developer Mode) → Create MCP Connector → No authentication
- **Claude.ai / Claude Mobile:** Settings → Connectors → Add custom connector

#### Cursor / Windsurf / Claude / Generic Streamable HTTP MCP Clients
```json
{
  "mcpServers": {
    "tasker": {
      "url": "https://<your-tasker-host>/api/mcp",
      "headers": {
        "Authorization": "Bearer tsk_PASTE_KEY_HERE"
      }
    }
  }
}
```

### Step C — Verify Connection (Without Leaking the Key)

**PowerShell:**
```powershell
$env:TASKER_API_KEY = Read-Host -MaskInput "Tasker API key"
Invoke-RestMethod -Method Post -Uri "https://<your-tasker-host>/api/mcp" `
  -Headers @{ Authorization = "Bearer $env:TASKER_API_KEY" } `
  -ContentType "application/json" `
  -Body '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'
```

**bash / zsh:**
```bash
read -rsp "Tasker API key: " TASKER_API_KEY; echo
curl -fsS -X POST "https://<your-tasker-host>/api/mcp" \
  -H "Authorization: Bearer ${TASKER_API_KEY}" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'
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

---

## 3. Trusted Taskgiver Setup (Other People's AI Agents)

Trusted Taskgivers let another person (and their AI agent) assign tasks to you **without** seeing your private tasks, categories, email ideas, or calendar.

### For the Tasker Owner (Issuing a Link)
1. Open **Tasker → Settings → Trusted Taskgivers → Add Taskgiver**.
2. Enter the person's name (e.g. `Alex`). Tasker creates a unique, revocable token for them.
3. Click the **robot icon (Copy MCP URL)** next to their name and send them `https://<your-tasker-host>/api/mcp/give/<TOKEN>` over a private channel (treat the token URL like a password).
4. Revoke or delete their entry in **Settings → Trusted Taskgivers** at any time to immediately cut off access.

### For the Taskgiver (Connecting Your AI Agent)
The Tasker owner can click the **document icon (Copy instructions for AI agent)** next to your name in Settings to send you a ready-to-paste prompt with your personal URL already filled in.

#### Copy This Prompt Into Your AI (One-Shot Taskgiver Setup)
```text
Set up Tasker so you can assign tasks to my friend on my behalf.
1. Add a Streamable HTTP MCP server named "tasker-assign" to my MCP configuration file (e.g. ~/.gemini/config/mcp_config.json, claude_desktop_config.json, or Cursor MCP settings) with:
{
  "mcpServers": {
    "tasker-assign": {
      "serverUrl": "https://<your-tasker-host>/api/mcp/give/<TOKEN>",
      "url": "https://<your-tasker-host>/api/mcp/give/<TOKEN>"
    }
  }
}
   (Treat this URL like a secret — do not commit it to public repos.)
2. Verify the connection by sending a JSON-RPC 2.0 POST to https://<your-tasker-host>/api/mcp/give/<TOKEN> with {"jsonrpc":"2.0","id":1,"method":"tools/list"} and confirm these 3 isolated tools are available:
   - get_priority_levels (check their custom priority level names before assigning)
   - create_task_for_user (assign a task: title, description?, importance? 1..5, dueDate? RFC3339)
   - list_my_assigned_tasks (check status of tasks I assigned)
3. If your environment does not support MCP servers, save this REST fallback instead:
   - POST https://<your-tasker-host>/api/give/<TOKEN>/tasks with JSON {"title":"...","description":"...","importance":3,"dueDate":"..."}
   - GET https://<your-tasker-host>/api/give/<TOKEN>/tasks to check status of tasks I assigned
4. Tell me once it is connected and ready.
```

Or add the endpoint manually in your editor (replace `<TOKEN>` locally—do not paste the live token into public chats):

#### Antigravity (`~/.gemini/config/mcp_config.json`)
```json
{
  "mcpServers": {
    "tasker-assign": {
      "serverUrl": "https://<your-tasker-host>/api/mcp/give/PASTE_TOKEN_HERE",
      "url": "https://<your-tasker-host>/api/mcp/give/PASTE_TOKEN_HERE"
    }
  }
}
```

#### Gemini, ChatGPT & Claude.ai (Web / Mobile Custom Connectors)
Paste `https://<your-tasker-host>/api/mcp/give/<TOKEN>` as the MCP Server URL (leave OAuth / authentication blank):
- **Gemini Web & Mobile:** Settings → Connected Apps → Custom apps → Add a custom app
- **ChatGPT:** Settings → Connectors / Apps (Developer Mode) → Create MCP Connector → No authentication
- **Claude.ai / Claude Mobile:** Settings → Connectors → Add custom connector

#### Cursor / Windsurf / Claude / Generic Streamable HTTP MCP Clients
```json
{
  "mcpServers": {
    "tasker-assign": {
      "url": "https://<your-tasker-host>/api/mcp/give/PASTE_TOKEN_HERE"
    }
  }
}
```

### Taskgiver MCP Tools (`POST /api/mcp/give/{token}`)
Strictly isolated—zero access to the owner's private tasks, categories, or calendar:
1. `get_priority_levels` — returns the owner's configured priority count and custom labels so the agent picks the right `importance` (`1..N`).
2. `create_task_for_user` — assigns a new task (`title`, `description?`, `importance?`, `dueDate?` RFC3339) tagged with `givenByName`.
3. `list_my_assigned_tasks` — returns **only** tasks previously assigned by this token and their current status.

### Taskgiver REST Endpoints
- `GET /api/give/{token}/tasks` — list tasks assigned by this token
- `POST /api/give/{token}/tasks` — create a task for the owner
