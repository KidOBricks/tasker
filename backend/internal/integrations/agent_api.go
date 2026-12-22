package integrations

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

func hashAPIKey(raw string) string {
	sum := sha256.Sum256([]byte(strings.TrimSpace(raw)))
	return hex.EncodeToString(sum[:])
}

func (s *Service) registerAgentAPIRoutes(se *core.ServeEvent) {
	// API Key management (authenticated PocketBase user)
	se.Router.GET("/api/v1/keys", s.handleListAPIKeys).Bind(apis.RequireAuth("users"))
	se.Router.POST("/api/v1/keys", s.handleCreateAPIKey).Bind(apis.RequireAuth("users"))
	se.Router.DELETE("/api/v1/keys/{id}", s.handleRevokeAPIKey).Bind(apis.RequireAuth("users"))

	// Owner REST API (Bearer tsk_... API key auth)
	se.Router.GET("/api/v1/tasks", s.handleAPIListTasks)
	se.Router.GET("/api/v1/tasks/{id}", s.handleAPIGetTask)
	se.Router.POST("/api/v1/tasks", s.handleAPICreateTask)
	se.Router.PATCH("/api/v1/tasks/{id}", s.handleAPIUpdateTask)
	se.Router.DELETE("/api/v1/tasks/{id}", s.handleAPIDeleteTask)
	se.Router.GET("/api/v1/categories", s.handleAPIListCategories)
	se.Router.GET("/api/v1/profile", s.handleAPIGetProfile)
	se.Router.GET("/api/v1/events", s.handleAPIListEvents)

	// Owner Streamable HTTP MCP endpoint (Bearer header or path-key for headerless web connectors like Gemini Custom Apps)
	se.Router.POST("/api/mcp", s.handleOwnerMCP)
	se.Router.POST("/api/mcp/k/{key}", s.handleOwnerMCP)
	se.Router.GET("/api/mcp", handleMCPMethodNotAllowed)
	se.Router.GET("/api/mcp/k/{key}", handleMCPMethodNotAllowed)

	// Scoped Trusted Taskgiver REST list + Streamable HTTP MCP endpoint
	se.Router.GET("/api/give/{token}/tasks", s.handleTaskgiverListTasks)
	se.Router.POST("/api/mcp/give/{token}", s.handleTaskgiverMCP)
	se.Router.GET("/api/mcp/give/{token}", handleMCPMethodNotAllowed)
}

func handleMCPMethodNotAllowed(e *core.RequestEvent) error {
	return e.NoContent(http.StatusMethodNotAllowed)
}

type apiKeyAuth struct {
	UserID string
	Scope  string
	KeyRec *core.Record
}

func (s *Service) authenticateAPIKey(e *core.RequestEvent, requireWrite bool) (*apiKeyAuth, error) {
	authHeader := strings.TrimSpace(e.Request.Header.Get("Authorization"))
	rawKey := ""
	if strings.HasPrefix(strings.ToLower(authHeader), "bearer ") {
		rawKey = strings.TrimSpace(authHeader[7:])
	} else if hdr := strings.TrimSpace(e.Request.Header.Get("X-API-Key")); hdr != "" {
		rawKey = hdr
	} else if pathKey := strings.TrimSpace(e.Request.PathValue("key")); pathKey != "" {
		rawKey = pathKey
	}
	if rawKey == "" {
		return nil, errors.New("missing Bearer API key")
	}

	rec, err := s.App.FindFirstRecordByFilter(
		"api_keys",
		"keyHash = {:h} && revokedAt = ''",
		map[string]any{"h": hashAPIKey(rawKey)},
	)
	if err != nil || rec == nil {
		return nil, errors.New("invalid or revoked API key")
	}

	scope := rec.GetString("scope")
	if requireWrite && scope != "write" {
		return nil, errors.New("insufficient API key scope (write required)")
	}

	rec.Set("lastUsedAt", time.Now().UTC().Format(time.RFC3339))
	_ = s.App.Save(rec)

	return &apiKeyAuth{
		UserID: rec.GetString("user"),
		Scope:  scope,
		KeyRec: rec,
	}, nil
}

func (s *Service) handleListAPIKeys(e *core.RequestEvent) error {
	records, err := s.App.FindRecordsByFilter(
		"api_keys",
		"user = {:uid}",
		"-created",
		50,
		0,
		map[string]any{"uid": e.Auth.Id},
	)
	if err != nil {
		return e.InternalServerError("failed to list api keys", err)
	}
	items := make([]map[string]any, 0, len(records))
	for _, r := range records {
		items = append(items, map[string]any{
			"id":         r.Id,
			"name":       r.GetString("name"),
			"keyPrefix":  r.GetString("keyPrefix"),
			"scope":      r.GetString("scope"),
			"lastUsedAt": r.GetString("lastUsedAt"),
			"revokedAt":  r.GetString("revokedAt"),
			"created":    r.GetString("created"),
		})
	}
	return e.JSON(http.StatusOK, map[string]any{
		"keys":   items,
		"mcpUrl": s.PublicURL + "/api/mcp",
	})
}

func (s *Service) handleCreateAPIKey(e *core.RequestEvent) error {
	var body struct {
		Name  string `json:"name"`
		Scope string `json:"scope"`
	}
	if err := e.BindBody(&body); err != nil {
		return e.BadRequestError("invalid request body", err)
	}
	name := strings.TrimSpace(body.Name)
	if name == "" {
		return e.BadRequestError("name is required", nil)
	}
	scope := strings.ToLower(strings.TrimSpace(body.Scope))
	if scope != "read" && scope != "write" {
		scope = "write"
	}

	secretPart, err := generateSecureToken(24)
	if err != nil {
		return e.InternalServerError("failed to generate key", err)
	}
	plaintext := "tsk_" + secretPart
	prefix := plaintext
	if len(prefix) > 12 {
		prefix = prefix[:12] + "..."
	}

	col, err := s.App.FindCollectionByNameOrId("api_keys")
	if err != nil {
		return e.InternalServerError("api_keys collection missing", err)
	}
	rec := core.NewRecord(col)
	rec.Set("user", e.Auth.Id)
	rec.Set("name", name)
	rec.Set("keyPrefix", prefix)
	rec.Set("keyHash", hashAPIKey(plaintext))
	rec.Set("scope", scope)
	rec.Set("revokedAt", "")
	if err := s.App.Save(rec); err != nil {
		return e.InternalServerError("failed to save api key", err)
	}

	mcpUrl := s.PublicURL + "/api/mcp"
	return e.JSON(http.StatusCreated, map[string]any{
		"id":        rec.Id,
		"name":      name,
		"keyPrefix": prefix,
		"scope":     scope,
		"apiKey":    plaintext,
		"mcpUrl":    mcpUrl,
		"mcpConfig": map[string]any{
			"mcpServers": map[string]any{
				"tasker": map[string]any{
					"url": mcpUrl,
					"headers": map[string]string{
						"Authorization": "Bearer " + plaintext,
					},
				},
			},
		},
	})
}

func (s *Service) handleRevokeAPIKey(e *core.RequestEvent) error {
	rec, err := s.App.FindRecordById("api_keys", e.Request.PathValue("id"))
	if err != nil || rec == nil || rec.GetString("user") != e.Auth.Id {
		return e.NotFoundError("api key not found", err)
	}
	rec.Set("revokedAt", time.Now().UTC().Format(time.RFC3339))
	if err := s.App.Save(rec); err != nil {
		return e.InternalServerError("failed to revoke api key", err)
	}
	return e.JSON(http.StatusOK, map[string]bool{"revoked": true})
}

// --- Shared Task / Domain Helpers ---

func taskRecordToMap(r *core.Record) map[string]any {
	return map[string]any{
		"id":                  r.GetString("clientId"),
		"recordId":            r.Id,
		"title":               r.GetString("title"),
		"description":         r.GetString("description"),
		"categoryId":          r.GetString("categoryId"),
		"baseImportance":      r.GetInt("baseImportance"),
		"effectiveImportance": r.GetInt("effectiveImportance"),
		"dueDate":             r.GetString("dueDate"),
		"status":              r.GetString("status"),
		"isOverdue":           r.GetBool("isOverdue"),
		"givenByName":         r.GetString("givenByName"),
		"createdByKeyName":    r.GetString("createdByKeyName"),
		"subtasks":            r.Get("subtasks"),
		"createdAt":           r.GetString("clientCreatedAt"),
		"updatedAt":           r.GetString("clientUpdatedAt"),
	}
}

func (s *Service) listUserTasks(userID, statusFilter, categoryFilter string, onlyOverdue bool) ([]map[string]any, error) {
	filter := "user = {:uid} && deletedAt = ''"
	params := map[string]any{"uid": userID}
	if statusFilter != "" {
		filter += " && status = {:st}"
		params["st"] = statusFilter
	}
	if categoryFilter != "" && categoryFilter != "all" {
		filter += " && (categoryId = {:cat} || categoryId = 'all')"
		params["cat"] = categoryFilter
	}
	if onlyOverdue {
		filter += " && isOverdue = true"
	}

	records, err := s.App.FindRecordsByFilter("tasks", filter, "-effectiveImportance,dueDate", 200, 0, params)
	if err != nil {
		return nil, err
	}
	out := make([]map[string]any, 0, len(records))
	for _, r := range records {
		out = append(out, taskRecordToMap(r))
	}
	return out, nil
}

func (s *Service) findUserTask(userID, idOrClientID string) (*core.Record, error) {
	rec, err := s.App.FindFirstRecordByFilter(
		"tasks",
		"user = {:uid} && deletedAt = '' && (clientId = {:tid} || id = {:tid})",
		map[string]any{"uid": userID, "tid": strings.TrimSpace(idOrClientID)},
	)
	if err != nil || rec == nil {
		return nil, errors.New("task not found")
	}
	return rec, nil
}

type taskWriteInput struct {
	Title       *string `json:"title"`
	Description *string `json:"description"`
	CategoryID  *string `json:"categoryId"`
	Importance  *int    `json:"importance"`
	DueDate     *string `json:"dueDate"`
	Status      *string `json:"status"`
}

func (s *Service) createUserTask(userID string, in taskWriteInput, giver *core.Record, apiKey *core.Record) (map[string]any, error) {
	title := ""
	if in.Title != nil {
		title = strings.TrimSpace(*in.Title)
	}
	if title == "" {
		return nil, errors.New("title is required")
	}

	numLevels, _ := loadOwnerPriorityConfig(s.App, userID)
	imp := 2
	if in.Importance != nil && *in.Importance >= 1 {
		imp = *in.Importance
	}
	if imp > numLevels {
		imp = numLevels
	}

	catID := "all"
	if in.CategoryID != nil && strings.TrimSpace(*in.CategoryID) != "" {
		catID = strings.TrimSpace(*in.CategoryID)
	}

	status := "pending"
	if in.Status != nil {
		st := normalizeTaskStatus(*in.Status)
		if st != "" {
			status = st
		}
	}

	col, err := s.App.FindCollectionByNameOrId("tasks")
	if err != nil {
		return nil, err
	}
	nowIso := time.Now().UTC().Format(time.RFC3339)
	tok, _ := generateSecureToken(8)
	clientID := "task_" + tok

	rec := core.NewRecord(col)
	rec.Set("user", userID)
	rec.Set("clientId", clientID)
	rec.Set("title", title)
	if in.Description != nil {
		rec.Set("description", strings.TrimSpace(*in.Description))
	}
	rec.Set("categoryId", catID)
	rec.Set("baseImportance", imp)
	rec.Set("effectiveImportance", imp)
	if in.DueDate != nil && strings.TrimSpace(*in.DueDate) != "" {
		rec.Set("dueDate", strings.TrimSpace(*in.DueDate))
	}
	rec.Set("status", status)
	rec.Set("isOverdue", false)
	rec.Set("clientCreatedAt", nowIso)
	rec.Set("clientUpdatedAt", nowIso)
	rec.Set("deletedAt", "")
	if giver != nil {
		rec.Set("givenById", giver.Id)
		rec.Set("givenByName", giver.GetString("name"))
	}
	if apiKey != nil {
		rec.Set("createdByKeyId", apiKey.Id)
		rec.Set("createdByKeyName", apiKey.GetString("name"))
	}
	if err := s.App.Save(rec); err != nil {
		return nil, err
	}
	return taskRecordToMap(rec), nil
}

func (s *Service) updateUserTask(userID, idOrClientID string, in taskWriteInput) (map[string]any, error) {
	rec, err := s.findUserTask(userID, idOrClientID)
	if err != nil {
		return nil, err
	}
	numLevels, _ := loadOwnerPriorityConfig(s.App, userID)
	nowIso := time.Now().UTC().Format(time.RFC3339)

	if in.Title != nil && strings.TrimSpace(*in.Title) != "" {
		rec.Set("title", strings.TrimSpace(*in.Title))
	}
	if in.Description != nil {
		rec.Set("description", strings.TrimSpace(*in.Description))
	}
	if in.CategoryID != nil && strings.TrimSpace(*in.CategoryID) != "" {
		rec.Set("categoryId", strings.TrimSpace(*in.CategoryID))
	}
	if in.Importance != nil && *in.Importance >= 1 {
		imp := *in.Importance
		if imp > numLevels {
			imp = numLevels
		}
		rec.Set("baseImportance", imp)
		rec.Set("effectiveImportance", imp)
	}
	if in.DueDate != nil {
		rec.Set("dueDate", strings.TrimSpace(*in.DueDate))
	}
	if in.Status != nil {
		st := normalizeTaskStatus(*in.Status)
		if st == "" {
			return nil, errors.New("invalid status (use pending, in_progress, completed, or ignored)")
		}
		rec.Set("status", st)
		switch st {
		case "completed":
			rec.Set("completedAt", nowIso)
			rec.Set("inProgressAt", "")
		case "in_progress":
			rec.Set("inProgressAt", nowIso)
		case "ignored":
			rec.Set("ignoredAt", nowIso)
			rec.Set("inProgressAt", "")
		case "pending":
			rec.Set("completedAt", "")
			rec.Set("ignoredAt", "")
			rec.Set("inProgressAt", "")
		}
	}
	rec.Set("clientUpdatedAt", nowIso)
	if err := s.App.Save(rec); err != nil {
		return nil, err
	}
	return taskRecordToMap(rec), nil
}

func (s *Service) softDeleteUserTask(userID, idOrClientID string) error {
	rec, err := s.findUserTask(userID, idOrClientID)
	if err != nil {
		return err
	}
	nowIso := time.Now().UTC().Format(time.RFC3339)
	rec.Set("deletedAt", nowIso)
	rec.Set("clientUpdatedAt", nowIso)
	return s.App.Save(rec)
}

func normalizeTaskStatus(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "todo", "pending", "open":
		return "pending"
	case "in_progress", "inprogress", "active":
		return "in_progress"
	case "done", "completed", "complete":
		return "completed"
	case "ignored", "dismissed", "skipped":
		return "ignored"
	default:
		return ""
	}
}

// --- Owner REST Handlers ---

func (s *Service) handleAPIListTasks(e *core.RequestEvent) error {
	auth, err := s.authenticateAPIKey(e, false)
	if err != nil {
		return e.UnauthorizedError(err.Error(), nil)
	}
	q := e.Request.URL.Query()
	items, err := s.listUserTasks(auth.UserID, q.Get("status"), q.Get("categoryId"), q.Get("overdue") == "true")
	if err != nil {
		return e.InternalServerError("failed to list tasks", err)
	}
	return e.JSON(http.StatusOK, map[string]any{"tasks": items})
}

func (s *Service) handleAPIGetTask(e *core.RequestEvent) error {
	auth, err := s.authenticateAPIKey(e, false)
	if err != nil {
		return e.UnauthorizedError(err.Error(), nil)
	}
	rec, err := s.findUserTask(auth.UserID, e.Request.PathValue("id"))
	if err != nil {
		return e.NotFoundError("task not found", err)
	}
	return e.JSON(http.StatusOK, taskRecordToMap(rec))
}

func (s *Service) handleAPICreateTask(e *core.RequestEvent) error {
	auth, err := s.authenticateAPIKey(e, true)
	if err != nil {
		if strings.Contains(err.Error(), "scope") {
			return e.ForbiddenError(err.Error(), nil)
		}
		return e.UnauthorizedError(err.Error(), nil)
	}
	var in taskWriteInput
	if err := e.BindBody(&in); err != nil {
		return e.BadRequestError("invalid body", err)
	}
	created, err := s.createUserTask(auth.UserID, in, nil, auth.KeyRec)
	if err != nil {
		return e.BadRequestError(err.Error(), err)
	}
	return e.JSON(http.StatusCreated, created)
}

func (s *Service) handleAPIUpdateTask(e *core.RequestEvent) error {
	auth, err := s.authenticateAPIKey(e, true)
	if err != nil {
		if strings.Contains(err.Error(), "scope") {
			return e.ForbiddenError(err.Error(), nil)
		}
		return e.UnauthorizedError(err.Error(), nil)
	}
	var in taskWriteInput
	if err := e.BindBody(&in); err != nil {
		return e.BadRequestError("invalid body", err)
	}
	updated, err := s.updateUserTask(auth.UserID, e.Request.PathValue("id"), in)
	if err != nil {
		return e.BadRequestError(err.Error(), err)
	}
	return e.JSON(http.StatusOK, updated)
}

func (s *Service) handleAPIDeleteTask(e *core.RequestEvent) error {
	auth, err := s.authenticateAPIKey(e, true)
	if err != nil {
		if strings.Contains(err.Error(), "scope") {
			return e.ForbiddenError(err.Error(), nil)
		}
		return e.UnauthorizedError(err.Error(), nil)
	}
	if err := s.softDeleteUserTask(auth.UserID, e.Request.PathValue("id")); err != nil {
		return e.NotFoundError(err.Error(), err)
	}
	return e.JSON(http.StatusOK, map[string]bool{"deleted": true})
}

func (s *Service) handleAPIListCategories(e *core.RequestEvent) error {
	auth, err := s.authenticateAPIKey(e, false)
	if err != nil {
		return e.UnauthorizedError(err.Error(), nil)
	}
	records, err := s.App.FindRecordsByFilter(
		"categories",
		"user = {:uid} && deletedAt = ''",
		"sortOrder",
		100,
		0,
		map[string]any{"uid": auth.UserID},
	)
	if err != nil {
		return e.InternalServerError("failed to list categories", err)
	}
	out := make([]map[string]any, 0, len(records))
	for _, r := range records {
		out = append(out, map[string]any{
			"id":        r.GetString("clientId"),
			"name":      r.GetString("name"),
			"sortOrder": r.GetInt("sortOrder"),
		})
	}
	return e.JSON(http.StatusOK, map[string]any{"categories": out})
}

func (s *Service) handleAPIGetProfile(e *core.RequestEvent) error {
	auth, err := s.authenticateAPIKey(e, false)
	if err != nil {
		return e.UnauthorizedError(err.Error(), nil)
	}
	numLevels, names := loadOwnerPriorityConfig(s.App, auth.UserID)
	levels := make([]map[string]any, 0, numLevels)
	for lvl := 1; lvl <= numLevels; lvl++ {
		levels = append(levels, map[string]any{
			"level": lvl,
			"label": priorityLabelFor(lvl, numLevels, names),
		})
	}
	return e.JSON(http.StatusOK, map[string]any{
		"numImportanceLevels": numLevels,
		"priorityLevels":      levels,
	})
}

func (s *Service) handleAPIListEvents(e *core.RequestEvent) error {
	auth, err := s.authenticateAPIKey(e, false)
	if err != nil {
		return e.UnauthorizedError(err.Error(), nil)
	}
	records, err := s.App.FindRecordsByFilter(
		"external_events",
		"user = {:uid} && deletedAt = ''",
		"startTime",
		100,
		0,
		map[string]any{"uid": auth.UserID},
	)
	if err != nil {
		return e.InternalServerError("failed to list events", err)
	}
	out := make([]map[string]any, 0, len(records))
	for _, r := range records {
		out = append(out, map[string]any{
			"id":           r.GetString("externalId"),
			"source":       r.GetString("source"),
			"calendarName": r.GetString("calendarName"),
			"title":        r.GetString("title"),
			"startTime":    r.GetString("startTime"),
			"endTime":      r.GetString("endTime"),
			"location":     r.GetString("location"),
			"meetingUrl":   r.GetString("meetingUrl"),
		})
	}
	return e.JSON(http.StatusOK, map[string]any{"events": out})
}

func (s *Service) handleTaskgiverListTasks(e *core.RequestEvent) error {
	giver, err := s.findActiveTaskgiverByToken(e.Request.PathValue("token"))
	if err != nil || giver == nil {
		return e.NotFoundError("invalid or inactive taskgiver link", err)
	}
	records, err := s.App.FindRecordsByFilter(
		"tasks",
		"user = {:uid} && givenById = {:gid} && deletedAt = ''",
		"-created",
		100,
		0,
		map[string]any{"uid": giver.GetString("user"), "gid": giver.Id},
	)
	if err != nil {
		return e.InternalServerError("failed to list assigned tasks", err)
	}
	out := make([]map[string]any, 0, len(records))
	for _, r := range records {
		out = append(out, map[string]any{
			"id":         r.GetString("clientId"),
			"title":      r.GetString("title"),
			"status":     r.GetString("status"),
			"importance": r.GetInt("baseImportance"),
			"dueDate":    r.GetString("dueDate"),
		})
	}
	return e.JSON(http.StatusOK, map[string]any{
		"giverName": giver.GetString("name"),
		"tasks":     out,
	})
}

// --- Stateless Streamable HTTP MCP (JSON-RPC 2.0) ---

type mcpRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      any             `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

func mcpResult(e *core.RequestEvent, id any, result any) error {
	return e.JSON(http.StatusOK, map[string]any{
		"jsonrpc": "2.0",
		"id":      id,
		"result":  result,
	})
}

func mcpError(e *core.RequestEvent, id any, code int, msg string) error {
	return e.JSON(http.StatusOK, map[string]any{
		"jsonrpc": "2.0",
		"id":      id,
		"error": map[string]any{
			"code":    code,
			"message": msg,
		},
	})
}

func mcpToolTextResult(payload any) map[string]any {
	b, _ := json.MarshalIndent(payload, "", "  ")
	return map[string]any{
		"content": []map[string]any{
			{"type": "text", "text": string(b)},
		},
	}
}

func (s *Service) handleOwnerMCP(e *core.RequestEvent) error {
	auth, err := s.authenticateAPIKey(e, false)
	if err != nil {
		return e.UnauthorizedError(err.Error(), nil)
	}
	var req mcpRequest
	if err := e.BindBody(&req); err != nil {
		return mcpError(e, nil, -32700, "invalid JSON-RPC payload")
	}

	switch req.Method {
	case "notifications/initialized":
		return e.NoContent(http.StatusAccepted)
	case "ping":
		return mcpResult(e, req.ID, map[string]any{})
	case "initialize":
		return mcpResult(e, req.ID, map[string]any{
			"protocolVersion": "2025-03-26",
			"capabilities":    map[string]any{"tools": map[string]any{}},
			"serverInfo":      map[string]any{"name": "tasker-mcp", "version": "1.0.0"},
		})
	case "tools/list":
		return mcpResult(e, req.ID, map[string]any{"tools": ownerMCPTools(auth.Scope == "write")})
	case "tools/call":
		var params struct {
			Name      string          `json:"name"`
			Arguments json.RawMessage `json:"arguments"`
		}
		if err := json.Unmarshal(req.Params, &params); err != nil {
			return mcpError(e, req.ID, -32602, "invalid tool call params")
		}
		res, callErr := s.callOwnerMCPTool(auth, params.Name, params.Arguments)
		if callErr != nil {
			return mcpResult(e, req.ID, map[string]any{
				"isError": true,
				"content": []map[string]any{{"type": "text", "text": callErr.Error()}},
			})
		}
		return mcpResult(e, req.ID, mcpToolTextResult(res))
	default:
		return mcpError(e, req.ID, -32601, "method not found: "+req.Method)
	}
}

func ownerMCPTools(canWrite bool) []map[string]any {
	tools := []map[string]any{
		{
			"name":        "list_tasks",
			"description": "List the user's tasks, optionally filtered by status, categoryId, or overdue.",
			"inputSchema": map[string]any{
				"type": "object",
				"properties": map[string]any{
					"status":     map[string]any{"type": "string", "enum": []string{"pending", "in_progress", "completed", "ignored"}},
					"categoryId": map[string]any{"type": "string"},
					"overdue":    map[string]any{"type": "boolean"},
				},
			},
		},
		{
			"name":        "get_task",
			"description": "Get full details for a single task by id.",
			"inputSchema": map[string]any{
				"type":       "object",
				"required":   []string{"id"},
				"properties": map[string]any{"id": map[string]any{"type": "string"}},
			},
		},
		{
			"name":        "list_categories",
			"description": "List available task categories.",
			"inputSchema": map[string]any{"type": "object", "properties": map[string]any{}},
		},
		{
			"name":        "get_priority_settings",
			"description": "Get the user's configured priority levels and custom labels.",
			"inputSchema": map[string]any{"type": "object", "properties": map[string]any{}},
		},
		{
			"name":        "list_calendar_events",
			"description": "List synced Google/Outlook calendar events.",
			"inputSchema": map[string]any{"type": "object", "properties": map[string]any{}},
		},
	}
	if canWrite {
		tools = append(tools,
			map[string]any{
				"name":        "create_task",
				"description": "Create a new task in Tasker.",
				"inputSchema": map[string]any{
					"type":     "object",
					"required": []string{"title"},
					"properties": map[string]any{
						"title":       map[string]any{"type": "string"},
						"description": map[string]any{"type": "string"},
						"categoryId":  map[string]any{"type": "string"},
						"importance":  map[string]any{"type": "integer", "minimum": 1, "maximum": 5},
						"dueDate":     map[string]any{"type": "string", "description": "RFC3339 timestamp"},
					},
				},
			},
			map[string]any{
				"name":        "update_task",
				"description": "Edit fields on an existing task.",
				"inputSchema": map[string]any{
					"type":     "object",
					"required": []string{"id"},
					"properties": map[string]any{
						"id":          map[string]any{"type": "string"},
						"title":       map[string]any{"type": "string"},
						"description": map[string]any{"type": "string"},
						"categoryId":  map[string]any{"type": "string"},
						"importance":  map[string]any{"type": "integer", "minimum": 1, "maximum": 5},
						"dueDate":     map[string]any{"type": "string"},
						"status":      map[string]any{"type": "string", "enum": []string{"pending", "in_progress", "completed", "ignored"}},
					},
				},
			},
			map[string]any{
				"name":        "set_task_status",
				"description": "Update a task's status (pending, in_progress, completed, ignored).",
				"inputSchema": map[string]any{
					"type":     "object",
					"required": []string{"id", "status"},
					"properties": map[string]any{
						"id":     map[string]any{"type": "string"},
						"status": map[string]any{"type": "string", "enum": []string{"pending", "in_progress", "completed", "ignored"}},
					},
				},
			},
			map[string]any{
				"name":        "delete_task",
				"description": "Soft-delete a task by id.",
				"inputSchema": map[string]any{
					"type":       "object",
					"required":   []string{"id"},
					"properties": map[string]any{"id": map[string]any{"type": "string"}},
				},
			},
		)
	}
	return tools
}

func (s *Service) callOwnerMCPTool(auth *apiKeyAuth, name string, rawArgs json.RawMessage) (any, error) {
	switch name {
	case "list_tasks":
		var a struct {
			Status     string `json:"status"`
			CategoryID string `json:"categoryId"`
			Overdue    bool   `json:"overdue"`
		}
		_ = json.Unmarshal(rawArgs, &a)
		tasks, err := s.listUserTasks(auth.UserID, a.Status, a.CategoryID, a.Overdue)
		if err != nil {
			return nil, err
		}
		return map[string]any{"tasks": tasks}, nil

	case "get_task":
		var a struct {
			ID string `json:"id"`
		}
		_ = json.Unmarshal(rawArgs, &a)
		rec, err := s.findUserTask(auth.UserID, a.ID)
		if err != nil {
			return nil, err
		}
		return taskRecordToMap(rec), nil

	case "list_categories":
		records, err := s.App.FindRecordsByFilter("categories", "user = {:uid} && deletedAt = ''", "sortOrder", 100, 0, map[string]any{"uid": auth.UserID})
		if err != nil {
			return nil, err
		}
		out := make([]map[string]any, 0, len(records))
		for _, r := range records {
			out = append(out, map[string]any{"id": r.GetString("clientId"), "name": r.GetString("name")})
		}
		return map[string]any{"categories": out}, nil

	case "get_priority_settings":
		numLevels, names := loadOwnerPriorityConfig(s.App, auth.UserID)
		levels := make([]map[string]any, 0, numLevels)
		for lvl := 1; lvl <= numLevels; lvl++ {
			levels = append(levels, map[string]any{"level": lvl, "label": priorityLabelFor(lvl, numLevels, names)})
		}
		return map[string]any{"numImportanceLevels": numLevels, "priorityLevels": levels}, nil

	case "list_calendar_events":
		records, err := s.App.FindRecordsByFilter("external_events", "user = {:uid} && deletedAt = ''", "startTime", 100, 0, map[string]any{"uid": auth.UserID})
		if err != nil {
			return nil, err
		}
		out := make([]map[string]any, 0, len(records))
		for _, r := range records {
			out = append(out, map[string]any{
				"id":        r.GetString("externalId"),
				"title":     r.GetString("title"),
				"startTime": r.GetString("startTime"),
				"endTime":   r.GetString("endTime"),
				"source":    r.GetString("source"),
			})
		}
		return map[string]any{"events": out}, nil

	case "create_task":
		if auth.Scope != "write" {
			return nil, errors.New("API key is read-only")
		}
		var in taskWriteInput
		if err := json.Unmarshal(rawArgs, &in); err != nil {
			return nil, err
		}
		return s.createUserTask(auth.UserID, in, nil, auth.KeyRec)

	case "update_task":
		if auth.Scope != "write" {
			return nil, errors.New("API key is read-only")
		}
		var a struct {
			ID string `json:"id"`
			taskWriteInput
		}
		if err := json.Unmarshal(rawArgs, &a); err != nil {
			return nil, err
		}
		return s.updateUserTask(auth.UserID, a.ID, a.taskWriteInput)

	case "set_task_status":
		if auth.Scope != "write" {
			return nil, errors.New("API key is read-only")
		}
		var a struct {
			ID     string `json:"id"`
			Status string `json:"status"`
		}
		if err := json.Unmarshal(rawArgs, &a); err != nil {
			return nil, err
		}
		return s.updateUserTask(auth.UserID, a.ID, taskWriteInput{Status: &a.Status})

	case "delete_task":
		if auth.Scope != "write" {
			return nil, errors.New("API key is read-only")
		}
		var a struct {
			ID string `json:"id"`
		}
		if err := json.Unmarshal(rawArgs, &a); err != nil {
			return nil, err
		}
		if err := s.softDeleteUserTask(auth.UserID, a.ID); err != nil {
			return nil, err
		}
		return map[string]bool{"deleted": true}, nil

	default:
		return nil, fmt.Errorf("unknown tool: %s", name)
	}
}

func (s *Service) handleTaskgiverMCP(e *core.RequestEvent) error {
	giver, err := s.findActiveTaskgiverByToken(e.Request.PathValue("token"))
	if err != nil || giver == nil {
		return e.NotFoundError("invalid or inactive taskgiver token", err)
	}
	var req mcpRequest
	if err := e.BindBody(&req); err != nil {
		return mcpError(e, nil, -32700, "invalid JSON-RPC payload")
	}

	switch req.Method {
	case "notifications/initialized":
		return e.NoContent(http.StatusAccepted)
	case "ping":
		return mcpResult(e, req.ID, map[string]any{})
	case "initialize":
		return mcpResult(e, req.ID, map[string]any{
			"protocolVersion": "2025-03-26",
			"capabilities":    map[string]any{"tools": map[string]any{}},
			"serverInfo":      map[string]any{"name": "tasker-taskgiver-mcp", "version": "1.0.0"},
		})
	case "tools/list":
		return mcpResult(e, req.ID, map[string]any{
			"tools": []map[string]any{
				{
					"name":        "get_priority_levels",
					"description": "Get the recipient's configured priority levels and labels.",
					"inputSchema": map[string]any{"type": "object", "properties": map[string]any{}},
				},
				{
					"name":        "create_task_for_user",
					"description": "Assign a new task to the recipient.",
					"inputSchema": map[string]any{
						"type":     "object",
						"required": []string{"title"},
						"properties": map[string]any{
							"title":       map[string]any{"type": "string"},
							"description": map[string]any{"type": "string"},
							"importance":  map[string]any{"type": "integer", "minimum": 1, "maximum": 5},
							"dueDate":     map[string]any{"type": "string", "description": "Optional RFC3339 timestamp"},
						},
					},
				},
				{
					"name":        "list_my_assigned_tasks",
					"description": "List tasks you previously assigned to this recipient and their status.",
					"inputSchema": map[string]any{"type": "object", "properties": map[string]any{}},
				},
			},
		})
	case "tools/call":
		var params struct {
			Name      string          `json:"name"`
			Arguments json.RawMessage `json:"arguments"`
		}
		if err := json.Unmarshal(req.Params, &params); err != nil {
			return mcpError(e, req.ID, -32602, "invalid tool call params")
		}
		ownerID := giver.GetString("user")
		switch params.Name {
		case "get_priority_levels":
			numLevels, names := loadOwnerPriorityConfig(s.App, ownerID)
			levels := make([]map[string]any, 0, numLevels)
			for lvl := 1; lvl <= numLevels; lvl++ {
				levels = append(levels, map[string]any{"level": lvl, "label": priorityLabelFor(lvl, numLevels, names)})
			}
			return mcpResult(e, req.ID, mcpToolTextResult(map[string]any{
				"numImportanceLevels": numLevels,
				"priorityLevels":      levels,
			}))
		case "create_task_for_user":
			var in taskWriteInput
			if err := json.Unmarshal(params.Arguments, &in); err != nil {
				return mcpError(e, req.ID, -32602, "invalid arguments")
			}
			created, err := s.createUserTask(ownerID, in, giver, nil)
			if err != nil {
				return mcpResult(e, req.ID, map[string]any{
					"isError": true,
					"content": []map[string]any{{"type": "text", "text": err.Error()}},
				})
			}
			return mcpResult(e, req.ID, mcpToolTextResult(created))
		case "list_my_assigned_tasks":
			records, err := s.App.FindRecordsByFilter(
				"tasks",
				"user = {:uid} && givenById = {:gid} && deletedAt = ''",
				"-created",
				100,
				0,
				map[string]any{"uid": ownerID, "gid": giver.Id},
			)
			if err != nil {
				return mcpResult(e, req.ID, map[string]any{
					"isError": true,
					"content": []map[string]any{{"type": "text", "text": err.Error()}},
				})
			}
			out := make([]map[string]any, 0, len(records))
			for _, r := range records {
				out = append(out, map[string]any{
					"id":         r.GetString("clientId"),
					"title":      r.GetString("title"),
					"status":     r.GetString("status"),
					"importance": r.GetInt("baseImportance"),
					"dueDate":    r.GetString("dueDate"),
				})
			}
			return mcpResult(e, req.ID, mcpToolTextResult(map[string]any{"tasks": out}))
		default:
			return mcpError(e, req.ID, -32601, "unknown tool: "+params.Name)
		}
	default:
		return mcpError(e, req.ID, -32601, "method not found: "+req.Method)
	}
}

// BackfillReport summarizes retroactive API key attribution on existing tasks.
type BackfillReport struct {
	AlreadyTagged int `json:"alreadyTagged"`
	Backfilled    int `json:"backfilled"`
	Unknown       int `json:"unknown"`
}

func parseTaskerTimestamp(raw string) time.Time {
	s := strings.TrimSpace(raw)
	if s == "" {
		return time.Time{}
	}
	for _, layout := range []string{
		time.RFC3339Nano,
		time.RFC3339,
		"2006-01-02 15:04:05.000Z",
		"2006-01-02 15:04:05Z",
		"2006-01-02 15:04:05",
	} {
		if t, err := time.Parse(layout, s); err == nil {
			return t.UTC()
		}
	}
	return time.Time{}
}

// BackfillTaskAPIKeyAttribution deterministically assigns createdByKeyId and
// createdByKeyName on legacy API-created tasks ("task_*") when exactly one
// write-scoped API key could have created the task. Ambiguous tasks are left
// untagged rather than guessing.
func BackfillTaskAPIKeyAttribution(app core.App) (BackfillReport, error) {
	var report BackfillReport
	tasks, err := app.FindAllRecords("tasks")
	if err != nil {
		return report, err
	}

	keysByUser := map[string][]*core.Record{}
	for _, t := range tasks {
		if strings.TrimSpace(t.GetString("givenById")) != "" {
			continue
		}
		if !strings.HasPrefix(t.GetString("clientId"), "task_") {
			continue
		}
		if strings.TrimSpace(t.GetString("createdByKeyId")) != "" ||
			strings.TrimSpace(t.GetString("createdByKeyName")) != "" {
			report.AlreadyTagged++
			continue
		}

		uid := t.GetString("user")
		keys, cached := keysByUser[uid]
		if !cached {
			keys, err = app.FindRecordsByFilter(
				"api_keys",
				"user = {:uid}",
				"created",
				200,
				0,
				map[string]any{"uid": uid},
			)
			if err != nil {
				return report, err
			}
			keysByUser[uid] = keys
		}

		taskTime := t.GetDateTime("created").Time().UTC()
		clientTime := parseTaskerTimestamp(t.GetString("clientCreatedAt"))
		usedClientPrecision := false
		if taskTime.IsZero() {
			taskTime = clientTime
			usedClientPrecision = true
		} else if !clientTime.IsZero() && taskTime.Sub(clientTime) > 5*time.Second {
			taskTime = clientTime
			usedClientPrecision = true
		}
		if taskTime.IsZero() {
			report.Unknown++
			continue
		}

		anyWriteKeyUsed := false
		for _, k := range keys {
			if k.GetString("scope") == "write" && strings.TrimSpace(k.GetString("lastUsedAt")) != "" {
				anyWriteKeyUsed = true
				break
			}
		}

		var candidates []*core.Record
		for _, k := range keys {
			if k.GetString("scope") != "write" {
				continue
			}
			keyCreated := k.GetDateTime("created").Time().UTC()
			if !keyCreated.IsZero() {
				cutoff := taskTime
				if usedClientPrecision {
					cutoff = cutoff.Add(time.Second)
				}
				if keyCreated.After(cutoff) {
					continue
				}
			}
			if rev := parseTaskerTimestamp(k.GetString("revokedAt")); !rev.IsZero() && rev.Before(taskTime) {
				continue
			}
			if anyWriteKeyUsed {
				lastUsed := parseTaskerTimestamp(k.GetString("lastUsedAt"))
				if lastUsed.IsZero() || lastUsed.Before(taskTime.Add(-2*time.Second)) {
					continue
				}
			}
			candidates = append(candidates, k)
		}

		if len(candidates) != 1 {
			report.Unknown++
			continue
		}

		chosen := candidates[0]
		t.Set("createdByKeyId", chosen.Id)
		t.Set("createdByKeyName", chosen.GetString("name"))
		if err := app.Save(t); err != nil {
			return report, err
		}
		report.Backfilled++
	}

	return report, nil
}
