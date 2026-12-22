package integrations

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/KidOBricks/tasker/backend/internal/crypto"
	"github.com/KidOBricks/tasker/backend/internal/llm"
	"github.com/KidOBricks/tasker/backend/internal/schema"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tests"
	"golang.org/x/oauth2"
)

func TestMultiAccountGoogleAndAgentMCP(t *testing.T) {
	app, err := tests.NewTestApp()
	if err != nil {
		t.Fatalf("NewTestApp failed: %v", err)
	}
	defer app.Cleanup()

	if err := schema.EnsureSchema(app); err != nil {
		t.Fatalf("EnsureSchema failed: %v", err)
	}

	usersCol, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(usersCol)
	user.SetEmail("owner@example.com")
	user.SetPassword("StrongPass123!")
	user.Set("displayName", "Owner")
	user.Set("role", "user")
	if err := app.Save(user); err != nil {
		t.Fatal(err)
	}

	key, _ := crypto.ParseKey("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	svc := &Service{
		App:       app,
		PublicURL: "https://tasker.example.ts.net",
		EncKey:    key,
		Extractor: &llm.HeuristicExtractor{},
	}

	// 1. Multi-account Google: two Gmail accounts coexist under one user
	tok := &oauth2.Token{AccessToken: "a1", RefreshToken: "r1", Expiry: time.Now().Add(time.Hour)}
	if err := svc.saveConnectionTokens(user.Id, "google", "personal@gmail.com", "Personal", tok, "calendar.readonly gmail.readonly"); err != nil {
		t.Fatalf("save google #1 failed: %v", err)
	}
	if err := svc.saveConnectionTokens(user.Id, "google", "work@gmail.com", "Work", tok, "calendar.readonly gmail.readonly"); err != nil {
		t.Fatalf("save google #2 failed: %v", err)
	}
	conns, err := app.FindRecordsByFilter("oauth_connections", "user = {:uid} && provider = 'google'", "", 10, 0, map[string]any{"uid": user.Id})
	if err != nil || len(conns) != 2 {
		t.Fatalf("expected 2 google accounts, got %d (err=%v)", len(conns), err)
	}

	// 2. Owner MCP tool calls: write key creates & updates task; read key cannot write
	writeAuth := &apiKeyAuth{UserID: user.Id, Scope: "write"}
	readAuth := &apiKeyAuth{UserID: user.Id, Scope: "read"}

	createdAny, err := svc.callOwnerMCPTool(writeAuth, "create_task", json.RawMessage(`{"title":"Private Owner Task","categoryId":"work","importance":3}`))
	if err != nil {
		t.Fatalf("create_task failed: %v", err)
	}
	createdMap := createdAny.(map[string]any)
	taskID := createdMap["id"].(string)

	if _, err := svc.callOwnerMCPTool(readAuth, "create_task", json.RawMessage(`{"title":"Should Fail"}`)); err == nil {
		t.Fatal("expected read-only key to reject create_task")
	}

	statusArgs, _ := json.Marshal(map[string]string{"id": taskID, "status": "in_progress"})
	updatedAny, err := svc.callOwnerMCPTool(writeAuth, "set_task_status", statusArgs)
	if err != nil {
		t.Fatalf("set_task_status failed: %v", err)
	}
	if updatedAny.(map[string]any)["status"] != "in_progress" {
		t.Fatalf("expected in_progress status, got %+v", updatedAny)
	}

	// 3. Trusted Taskgiver isolation: assigned task visible to giver, private owner task is NOT
	tgCol, _ := app.FindCollectionByNameOrId("trusted_taskgivers")
	giver := core.NewRecord(tgCol)
	giver.Set("user", user.Id)
	giver.Set("name", "Bob")
	giver.Set("token", "tg_tok_test_123")
	giver.Set("isActive", true)
	if err := app.Save(giver); err != nil {
		t.Fatal(err)
	}

	title := "Assigned by Bob"
	if _, err := svc.createUserTask(user.Id, taskWriteInput{Title: &title}, giver, nil); err != nil {
		t.Fatalf("taskgiver createUserTask failed: %v", err)
	}
	giverTasks, err := app.FindRecordsByFilter(
		"tasks",
		"user = {:uid} && givenById = {:gid} && deletedAt = ''",
		"",
		50,
		0,
		map[string]any{"uid": user.Id, "gid": giver.Id},
	)
	if err != nil || len(giverTasks) != 1 || giverTasks[0].GetString("title") != "Assigned by Bob" {
		t.Fatalf("expected only Bob's 1 task, got %d (err=%v)", len(giverTasks), err)
	}
}

func TestAgentAPIAndMCPHTTP_EndToEnd(t *testing.T) {
	app, err := tests.NewTestApp()
	if err != nil {
		t.Fatalf("NewTestApp failed: %v", err)
	}
	defer app.Cleanup()

	if err := schema.EnsureSchema(app); err != nil {
		t.Fatalf("EnsureSchema failed: %v", err)
	}

	usersCol, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(usersCol)
	user.SetEmail("httpowner@example.com")
	user.SetPassword("StrongPass123!")
	user.Set("displayName", "HTTP Owner")
	user.Set("role", "user")
	if err := app.Save(user); err != nil {
		t.Fatal(err)
	}
	userAuthToken, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}

	key, _ := crypto.ParseKey("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	svc := &Service{
		App:       app,
		PublicURL: "https://tasker.example.ts.net",
		EncKey:    key,
		Extractor: &llm.HeuristicExtractor{},
	}

	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	se := &core.ServeEvent{App: app, Router: router}
	svc.RegisterRoutes(se)
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}

	doJSON := func(method, path, auth string, body any) *httptest.ResponseRecorder {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		if auth != "" {
			req.Header.Set("Authorization", auth)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}

	// 1. Create a write API key via real HTTP POST /api/v1/keys
	keyRes := doJSON(http.MethodPost, "/api/v1/keys", userAuthToken, map[string]string{
		"name":  "antigravity",
		"scope": "write",
	})
	if keyRes.Code != http.StatusCreated {
		t.Fatalf("POST /api/v1/keys status=%d body=%s", keyRes.Code, keyRes.Body.String())
	}
	var keyBody map[string]any
	_ = json.Unmarshal(keyRes.Body.Bytes(), &keyBody)
	apiKey := keyBody["apiKey"].(string)
	apiKeyID := keyBody["id"].(string)
	if !strings.HasPrefix(apiKey, "tsk_") {
		t.Fatalf("expected tsk_ prefix, got %q", apiKey)
	}

	// 2. REST API: POST /api/v1/tasks -> GET /api/v1/tasks -> PATCH -> DELETE
	createRes := doJSON(http.MethodPost, "/api/v1/tasks", "Bearer "+apiKey, map[string]any{
		"title":      "Ship REST + MCP",
		"categoryId": "work",
		"importance": 3,
	})
	if createRes.Code != http.StatusCreated {
		t.Fatalf("POST /api/v1/tasks status=%d body=%s", createRes.Code, createRes.Body.String())
	}
	var createdTask map[string]any
	_ = json.Unmarshal(createRes.Body.Bytes(), &createdTask)
	taskID := createdTask["id"].(string)

	listRes := doJSON(http.MethodGet, "/api/v1/tasks?categoryId=work", "Bearer "+apiKey, nil)
	if listRes.Code != http.StatusOK || !strings.Contains(listRes.Body.String(), "Ship REST + MCP") {
		t.Fatalf("GET /api/v1/tasks failed status=%d body=%s", listRes.Code, listRes.Body.String())
	}

	patchRes := doJSON(http.MethodPatch, "/api/v1/tasks/"+taskID, "Bearer "+apiKey, map[string]any{"status": "completed"})
	if patchRes.Code != http.StatusOK || !strings.Contains(patchRes.Body.String(), `"completed"`) {
		t.Fatalf("PATCH /api/v1/tasks failed status=%d body=%s", patchRes.Code, patchRes.Body.String())
	}

	// 3. Owner Streamable HTTP MCP: initialize -> tools/list -> tools/call(create_task)
	initRes := doJSON(http.MethodPost, "/api/mcp", "Bearer "+apiKey, map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "initialize",
	})
	if initRes.Code != http.StatusOK || !strings.Contains(initRes.Body.String(), `"tasker-mcp"`) {
		t.Fatalf("MCP initialize failed status=%d body=%s", initRes.Code, initRes.Body.String())
	}

	toolsRes := doJSON(http.MethodPost, "/api/mcp", "Bearer "+apiKey, map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "tools/list",
	})
	if toolsRes.Code != http.StatusOK || !strings.Contains(toolsRes.Body.String(), `"create_task"`) {
		t.Fatalf("MCP tools/list failed status=%d body=%s", toolsRes.Code, toolsRes.Body.String())
	}

	callRes := doJSON(http.MethodPost, "/api/mcp", "Bearer "+apiKey, map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "tools/call",
		"params": map[string]any{
			"name":      "create_task",
			"arguments": map[string]any{"title": "Created via MCP HTTP", "importance": 2},
		},
	})
	if callRes.Code != http.StatusOK || !strings.Contains(callRes.Body.String(), "Created via MCP HTTP") {
		t.Fatalf("MCP tools/call failed status=%d body=%s", callRes.Code, callRes.Body.String())
	}

	// 4. Taskgiver MCP over HTTP: isolated to its own assigned tasks
	tgCol, _ := app.FindCollectionByNameOrId("trusted_taskgivers")
	giver := core.NewRecord(tgCol)
	giver.Set("user", user.Id)
	giver.Set("name", "Charlie")
	giver.Set("token", "tg_http_tok_999")
	giver.Set("isActive", true)
	if err := app.Save(giver); err != nil {
		t.Fatal(err)
	}

	tgCreate := doJSON(http.MethodPost, "/api/mcp/give/tg_http_tok_999", "", map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "tools/call",
		"params": map[string]any{
			"name":      "create_task_for_user",
			"arguments": map[string]any{"title": "Charlie HTTP Task", "importance": 2},
		},
	})
	if tgCreate.Code != http.StatusOK || !strings.Contains(tgCreate.Body.String(), "Charlie HTTP Task") {
		t.Fatalf("Taskgiver MCP create failed status=%d body=%s", tgCreate.Code, tgCreate.Body.String())
	}

	tgList := doJSON(http.MethodPost, "/api/mcp/give/tg_http_tok_999", "", map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "tools/call",
		"params": map[string]any{"name": "list_my_assigned_tasks", "arguments": map[string]any{}},
	})
	if tgList.Code != http.StatusOK ||
		!strings.Contains(tgList.Body.String(), "Charlie HTTP Task") ||
		strings.Contains(tgList.Body.String(), "Created via MCP HTTP") {
		t.Fatalf("Taskgiver MCP isolation failed status=%d body=%s", tgList.Code, tgList.Body.String())
	}

	// 5. Revoke API key -> subsequent request must return 401
	revRes := doJSON(http.MethodDelete, "/api/v1/keys/"+apiKeyID, userAuthToken, nil)
	if revRes.Code != http.StatusOK {
		t.Fatalf("DELETE /api/v1/keys failed status=%d", revRes.Code)
	}
	afterRev := doJSON(http.MethodGet, "/api/v1/tasks", "Bearer "+apiKey, nil)
	if afterRev.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 after key revoke, got %d", afterRev.Code)
	}
}

func TestAPIKeyAttributionAndBackfill(t *testing.T) {
	app, err := tests.NewTestApp()
	if err != nil {
		t.Fatalf("NewTestApp failed: %v", err)
	}
	defer app.Cleanup()

	if err := schema.EnsureSchema(app); err != nil {
		t.Fatalf("EnsureSchema failed: %v", err)
	}

	usersCol, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(usersCol)
	user.SetEmail("attr@example.com")
	user.SetPassword("StrongPass123!")
	user.Set("displayName", "Attr Owner")
	user.Set("role", "user")
	if err := app.Save(user); err != nil {
		t.Fatal(err)
	}
	userAuthToken, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}

	key, _ := crypto.ParseKey("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	svc := &Service{
		App:       app,
		PublicURL: "https://tasker.example.ts.net",
		EncKey:    key,
		Extractor: &llm.HeuristicExtractor{},
	}

	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	se := &core.ServeEvent{App: app, Router: router}
	svc.RegisterRoutes(se)
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}

	doJSON := func(method, path, auth string, body any) *httptest.ResponseRecorder {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		if auth != "" {
			req.Header.Set("Authorization", auth)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}

	// Create write API key "muse"
	keyRes := doJSON(http.MethodPost, "/api/v1/keys", userAuthToken, map[string]string{
		"name":  "muse",
		"scope": "write",
	})
	if keyRes.Code != http.StatusCreated {
		t.Fatalf("POST /api/v1/keys status=%d body=%s", keyRes.Code, keyRes.Body.String())
	}
	var keyBody map[string]any
	_ = json.Unmarshal(keyRes.Body.Bytes(), &keyBody)
	museKey := keyBody["apiKey"].(string)
	museKeyID := keyBody["id"].(string)

	// 1. REST POST /api/v1/tasks stores key attribution and never exposes raw key/hash/prefix
	restRes := doJSON(http.MethodPost, "/api/v1/tasks", "Bearer "+museKey, map[string]any{
		"title": "Created via REST",
	})
	if restRes.Code != http.StatusCreated {
		t.Fatalf("REST create failed: %d %s", restRes.Code, restRes.Body.String())
	}
	if strings.Contains(restRes.Body.String(), museKey) || strings.Contains(restRes.Body.String(), museKey[:12]) {
		t.Fatalf("REST response leaked secret or prefix: %s", restRes.Body.String())
	}
	var restTask map[string]any
	_ = json.Unmarshal(restRes.Body.Bytes(), &restTask)
	if restTask["createdByKeyName"] != "muse" {
		t.Fatalf("expected createdByKeyName=muse on REST task, got %+v", restTask)
	}

	// 2. MCP POST /api/mcp/k/{key} create_task stores key attribution and never leaks key
	mcpRes := doJSON(http.MethodPost, "/api/mcp/k/"+museKey, "", map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "tools/call",
		"params": map[string]any{
			"name":      "create_task",
			"arguments": map[string]any{"title": "Created via MCP"},
		},
	})
	if mcpRes.Code != http.StatusOK {
		t.Fatalf("MCP create failed: %d %s", mcpRes.Code, mcpRes.Body.String())
	}
	var mcpPayload struct {
		Result struct {
			Content []struct {
				Text string `json:"text"`
			} `json:"content"`
		} `json:"result"`
	}
	if err := json.Unmarshal(mcpRes.Body.Bytes(), &mcpPayload); err != nil || len(mcpPayload.Result.Content) == 0 {
		t.Fatalf("unexpected MCP response: %s", mcpRes.Body.String())
	}
	var mcpTask map[string]any
	if err := json.Unmarshal([]byte(mcpPayload.Result.Content[0].Text), &mcpTask); err != nil {
		t.Fatalf("failed to parse MCP task text: %v (%s)", err, mcpPayload.Result.Content[0].Text)
	}
	if mcpTask["createdByKeyName"] != "muse" {
		t.Fatalf("expected createdByKeyName=muse on MCP task, got %+v", mcpTask)
	}
	if strings.Contains(mcpRes.Body.String(), museKey) || strings.Contains(mcpRes.Body.String(), museKey[:12]) {
		t.Fatalf("MCP response leaked secret or prefix: %s", mcpRes.Body.String())
	}

	// 2b. MCP POST /api/mcp with Authorization Bearer header also stores key attribution
	mcpBearerRes := doJSON(http.MethodPost, "/api/mcp", "Bearer "+museKey, map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "tools/call",
		"params": map[string]any{
			"name":      "create_task",
			"arguments": map[string]any{"title": "Created via Bearer MCP"},
		},
	})
	if mcpBearerRes.Code != http.StatusOK || !strings.Contains(mcpBearerRes.Body.String(), `\"createdByKeyName\": \"muse\"`) {
		t.Fatalf("Bearer MCP create failed: %d %s", mcpBearerRes.Code, mcpBearerRes.Body.String())
	}

	// Verify DB record stores createdByKeyId + createdByKeyName
	restRec, err := svc.findUserTask(user.Id, restTask["id"].(string))
	if err != nil {
		t.Fatal(err)
	}
	if restRec.GetString("createdByKeyId") != museKeyID || restRec.GetString("createdByKeyName") != "muse" {
		t.Fatalf("expected createdByKeyId=%s createdByKeyName=muse, got id=%q name=%q",
			museKeyID, restRec.GetString("createdByKeyId"), restRec.GetString("createdByKeyName"))
	}

	// 3. Backfill test:
	// - Legacy API task created when only "muse" existed -> deterministic backfill
	// - Legacy UI task (UUID clientId) -> untouched
	// - Second overlapping write key added; legacy API task created after both exist -> left unknown
	tasksCol, _ := app.FindCollectionByNameOrId("tasks")
	tDeterminable := core.NewRecord(tasksCol)
	tDeterminable.Set("user", user.Id)
	tDeterminable.Set("clientId", "task_legacy_1")
	tDeterminable.Set("title", "Legacy API task 1")
	tDeterminable.Set("categoryId", "all")
	tDeterminable.Set("baseImportance", 2)
	tDeterminable.Set("effectiveImportance", 2)
	tDeterminable.Set("status", "pending")
	tDeterminable.Set("clientCreatedAt", time.Now().UTC().Format(time.RFC3339))
	tDeterminable.Set("clientUpdatedAt", time.Now().UTC().Format(time.RFC3339))
	if err := app.Save(tDeterminable); err != nil {
		t.Fatal(err)
	}

	tUITask := core.NewRecord(tasksCol)
	tUITask.Set("user", user.Id)
	tUITask.Set("clientId", "550e8400-e29b-41d4-a716-446655440000")
	tUITask.Set("title", "Manual UI task")
	tUITask.Set("categoryId", "all")
	tUITask.Set("baseImportance", 1)
	tUITask.Set("effectiveImportance", 1)
	tUITask.Set("status", "pending")
	tUITask.Set("clientCreatedAt", time.Now().UTC().Format(time.RFC3339))
	tUITask.Set("clientUpdatedAt", time.Now().UTC().Format(time.RFC3339))
	if err := app.Save(tUITask); err != nil {
		t.Fatal(err)
	}

	report1, err := BackfillTaskAPIKeyAttribution(app)
	if err != nil {
		t.Fatalf("backfill 1 failed: %v", err)
	}
	if report1.Backfilled != 1 || report1.Unknown != 0 || report1.AlreadyTagged != 3 {
		t.Fatalf("unexpected report1: %+v", report1)
	}
	refetched1, _ := app.FindRecordById("tasks", tDeterminable.Id)
	if refetched1.GetString("createdByKeyName") != "muse" || refetched1.GetString("createdByKeyId") != museKeyID {
		t.Fatalf("expected legacy task backfilled to muse, got id=%q name=%q",
			refetched1.GetString("createdByKeyId"), refetched1.GetString("createdByKeyName"))
	}

	// Now create and use a second write key -> new legacy untagged task cannot be disambiguated
	key2Res := doJSON(http.MethodPost, "/api/v1/keys", userAuthToken, map[string]string{
		"name":  "antigravity",
		"scope": "write",
	})
	var key2Body map[string]any
	_ = json.Unmarshal(key2Res.Body.Bytes(), &key2Body)
	agKey := key2Body["apiKey"].(string)
	_ = doJSON(http.MethodGet, "/api/v1/tasks", "Bearer "+agKey, nil)
	_ = doJSON(http.MethodGet, "/api/v1/tasks", "Bearer "+museKey, nil)

	tAmbiguous := core.NewRecord(tasksCol)
	tAmbiguous.Set("user", user.Id)
	tAmbiguous.Set("clientId", "task_legacy_ambiguous")
	tAmbiguous.Set("title", "Ambiguous legacy API task")
	tAmbiguous.Set("categoryId", "all")
	tAmbiguous.Set("baseImportance", 2)
	tAmbiguous.Set("effectiveImportance", 2)
	tAmbiguous.Set("status", "pending")
	tAmbiguous.Set("clientCreatedAt", time.Now().UTC().Format(time.RFC3339))
	tAmbiguous.Set("clientUpdatedAt", time.Now().UTC().Format(time.RFC3339))
	if err := app.Save(tAmbiguous); err != nil {
		t.Fatal(err)
	}

	report2, err := BackfillTaskAPIKeyAttribution(app)
	if err != nil {
		t.Fatalf("backfill 2 failed: %v", err)
	}
	if report2.Backfilled != 0 || report2.Unknown != 1 || report2.AlreadyTagged != 4 {
		t.Fatalf("unexpected report2: %+v", report2)
	}
	refetchedAmb, _ := app.FindRecordById("tasks", tAmbiguous.Id)
	if refetchedAmb.GetString("createdByKeyName") != "" || refetchedAmb.GetString("createdByKeyId") != "" {
		t.Fatalf("expected ambiguous task left untagged, got name=%q", refetchedAmb.GetString("createdByKeyName"))
	}
}
