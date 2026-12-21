package llm

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"
)

type EmailInput struct {
	ID      string
	Sender  string
	Subject string
	Snippet string
	Headers map[string]string
}

type Suggestion struct {
	IsActionable *bool  `json:"isActionable,omitempty"`
	Title        string `json:"title"`
	Description  string `json:"description"`
	CategoryID   string `json:"categoryId"`
	Importance   int    `json:"importance"`
	DaysUntilDue *int   `json:"daysUntilDue"`
}

func (s Suggestion) IsTaskActionable() bool {
	if s.IsActionable != nil && !*s.IsActionable {
		return false
	}
	return strings.TrimSpace(s.Title) != ""
}

// IsLikelyNoiseEmail drops bulk, promotional, newsletter, OTP, shipping, and user-ignored
// emails before spending LLM calls or creating noisy task suggestions.
func IsLikelyNoiseEmail(sender, subject, snippet string, headers map[string]string, ignoredSenders []string) bool {
	sLower := strings.ToLower(strings.TrimSpace(sender))
	subjLower := strings.ToLower(strings.TrimSpace(subject))
	textLower := subjLower + " " + strings.ToLower(strings.TrimSpace(snippet))

	for _, ignored := range ignoredSenders {
		norm := strings.ToLower(strings.TrimSpace(ignored))
		if norm != "" && strings.Contains(sLower, norm) {
			return true
		}
	}

	if headers != nil {
		if strings.TrimSpace(headers["list-unsubscribe"]) != "" {
			return true
		}
		prec := strings.ToLower(strings.TrimSpace(headers["precedence"]))
		if prec == "bulk" || prec == "list" || prec == "junk" {
			return true
		}
		autoSub := strings.ToLower(strings.TrimSpace(headers["auto-submitted"]))
		if autoSub != "" && autoSub != "no" {
			return true
		}
	}

	noiseSenderPatterns := []string{
		"newsletter", "marketing@", "promo@", "promotions@", "deals@",
		"offers@", "digest@", "news@", "campaign@", "mailchimp",
		"sendgrid", "substack.com", "notifications@github.com",
	}
	for _, pat := range noiseSenderPatterns {
		if strings.Contains(sLower, pat) {
			return true
		}
	}

	// Automated noreply senders are dropped unless the subject clearly signals a deadline/payment/action.
	if strings.Contains(sLower, "noreply") || strings.Contains(sLower, "no-reply") || strings.Contains(sLower, "donotreply") {
		actionSignals := []string{"invoice", "payment due", "action required", "deadline", "overdue", "assignment", "exam", "appointment"}
		hasSignal := false
		for _, sig := range actionSignals {
			if strings.Contains(subjLower, sig) {
				hasSignal = true
				break
			}
		}
		if !hasSignal {
			return true
		}
	}

	noiseSubjectPatterns := []string{
		"unsubscribe", "% off", "sale ends", "flash sale", "black friday",
		"cyber monday", "weekly digest", "daily digest", "top stories",
		"verification code", "security code", "one-time password", "login code",
		"sign-in code", "2fa code", "your order has shipped", "out for delivery",
		"has been delivered", "track your package", "order confirmation",
		"receipt for your", "new sign-in", "new login", "password reset",
	}
	for _, pat := range noiseSubjectPatterns {
		if strings.Contains(textLower, pat) {
			return true
		}
	}
	return false
}

type BulkTaskDraft struct {
	Title       string `json:"title"`
	Description string `json:"description"`
	CategoryID  string `json:"categoryId"`
	Importance  int    `json:"importance"`
}

type ExtractorProvider interface {
	Extract(ctx context.Context, email EmailInput) (Suggestion, error)
	ExtractBulk(ctx context.Context, rawText string) ([]BulkTaskDraft, error)
}

type Config struct {
	Provider string
	APIKey   string
	BaseURL  string
	Model    string
}

func ConfigFromEnv() Config {
	return Config{
		Provider: strings.ToLower(strings.TrimSpace(os.Getenv("LLM_PROVIDER"))),
		APIKey:   strings.TrimSpace(os.Getenv("LLM_API_KEY")),
		BaseURL:  strings.TrimRight(strings.TrimSpace(os.Getenv("LLM_BASE_URL")), "/"),
		Model:    strings.TrimSpace(os.Getenv("LLM_MODEL")),
	}
}

func NewExtractorFromConfig(cfg Config, client *http.Client) ExtractorProvider {
	if client == nil {
		client = &http.Client{Timeout: 15 * time.Second}
	}
	heuristic := &HeuristicExtractor{}

	if cfg.APIKey == "" && cfg.Provider != "openai_compat" {
		return heuristic
	}

	var primary ExtractorProvider
	switch cfg.Provider {
	case "gemini", "":
		if cfg.APIKey == "" {
			return heuristic
		}
		model := cfg.Model
		if model == "" {
			model = "gemini-3.5-flash-lite"
		}
		baseURL := cfg.BaseURL
		if baseURL == "" {
			baseURL = "https://generativelanguage.googleapis.com"
		}
		primary = &GeminiExtractor{
			APIKey:  cfg.APIKey,
			BaseURL: baseURL,
			Model:   model,
			Client:  client,
		}
	case "openai_compat", "openai", "groq", "openrouter":
		if cfg.BaseURL == "" {
			switch cfg.Provider {
			case "groq":
				cfg.BaseURL = "https://api.groq.com/openai/v1"
			case "openrouter":
				cfg.BaseURL = "https://openrouter.ai/api/v1"
			default:
				cfg.BaseURL = "https://api.openai.com/v1"
			}
		}
		if cfg.Model == "" {
			switch cfg.Provider {
			case "groq":
				cfg.Model = "llama-3.1-8b-instant"
			case "openrouter":
				cfg.Model = "meta-llama/llama-3.1-8b-instruct:free"
			default:
				cfg.Model = "gpt-4o-mini"
			}
		}
		if cfg.APIKey == "" && !strings.Contains(cfg.BaseURL, "localhost") && !strings.Contains(cfg.BaseURL, "127.0.0.1") {
			return heuristic
		}
		primary = &OpenAICompatExtractor{
			APIKey:  cfg.APIKey,
			BaseURL: cfg.BaseURL,
			Model:   cfg.Model,
			Client:  client,
		}
	case "heuristic":
		return heuristic
	default:
		return heuristic
	}

	return &ResilientExtractor{
		Primary:  primary,
		Fallback: heuristic,
	}
}

type ResilientExtractor struct {
	Primary  ExtractorProvider
	Fallback ExtractorProvider
}

func (r *ResilientExtractor) Extract(ctx context.Context, email EmailInput) (Suggestion, error) {
	if r.Primary != nil {
		s, err := r.Primary.Extract(ctx, email)
		if err == nil {
			// Respect explicit non-actionable decision; never invent spam via heuristic fallback.
			if !s.IsTaskActionable() {
				return s, nil
			}
			return normalizeSuggestion(s, email), nil
		}
	}
	return r.Fallback.Extract(ctx, email)
}

func (r *ResilientExtractor) ExtractBulk(ctx context.Context, rawText string) ([]BulkTaskDraft, error) {
	if r.Primary != nil {
		if drafts, err := r.Primary.ExtractBulk(ctx, rawText); err == nil && len(drafts) > 0 {
			return normalizeBulkDrafts(drafts), nil
		}
	}
	return r.Fallback.ExtractBulk(ctx, rawText)
}

func buildPrompt(email EmailInput) string {
	return fmt.Sprintf(`You are a strict executive assistant filtering emails for real user tasks.
Analyze this email:
Sender: %s
Subject: %s
Content: %s

STRICT RULES:
- Set "isActionable": false for newsletters, promotions, marketing, social notifications, shipping updates, receipts, OTP/security codes, automated alerts, or FYI-only emails that require NO concrete action from the user.
- Only set "isActionable": true when a real person or organization requires the user to DO something specific (reply, submit, pay, review, attend/prep, complete a task).

Return ONLY valid raw JSON (no markdown fences) with these keys:
- "isActionable": boolean (true or false)
- "title": concise action-oriented task title (max 10 words, or "" if isActionable is false)
- "description": brief contextual details (or "" if isActionable is false)
- "categoryId": one of ["work", "personal", "study"]
- "importance": integer 1 (low), 2 (medium), or 3 (urgent)
- "daysUntilDue": integer days until due (e.g. 1 for tomorrow) or null`, email.Sender, email.Subject, email.Snippet)
}

func stripJSONFences(raw string) string {
	clean := strings.TrimSpace(raw)
	clean = strings.TrimPrefix(clean, "```json")
	clean = strings.TrimPrefix(clean, "```")
	clean = strings.TrimSuffix(clean, "```")
	return strings.TrimSpace(clean)
}

func parseSuggestionJSON(raw string, email EmailInput) (Suggestion, error) {
	var s Suggestion
	if err := json.Unmarshal([]byte(stripJSONFences(raw)), &s); err != nil {
		return Suggestion{}, err
	}
	if s.IsActionable != nil && !*s.IsActionable {
		return Suggestion{IsActionable: s.IsActionable}, nil
	}
	return normalizeSuggestion(s, email), nil
}

func buildBulkPrompt(rawText string) string {
	return fmt.Sprintf(`Split and organize the following pasted notes/text into discrete actionable tasks.
Input text:
%s

Return ONLY a valid raw JSON array (no markdown fences) where each item has:
- "title": concise actionable task title (max 12 words)
- "description": brief extra detail or empty string ""
- "categoryId": one of ["work", "personal", "study"]
- "importance": integer 1 (low), 2 (medium), or 3 (urgent)`, rawText)
}

func normalizeCategory(cat string) string {
	switch strings.ToLower(strings.TrimSpace(cat)) {
	case "work", "personal", "study":
		return strings.ToLower(strings.TrimSpace(cat))
	default:
		return "work"
	}
}

func normalizeImportance(imp int) int {
	if imp < 1 || imp > 3 {
		return 2
	}
	return imp
}

func normalizeBulkDrafts(items []BulkTaskDraft) []BulkTaskDraft {
	out := make([]BulkTaskDraft, 0, len(items))
	for _, item := range items {
		title := strings.TrimSpace(item.Title)
		if title == "" {
			continue
		}
		out = append(out, BulkTaskDraft{
			Title:       title,
			Description: strings.TrimSpace(item.Description),
			CategoryID:  normalizeCategory(item.CategoryID),
			Importance:  normalizeImportance(item.Importance),
		})
	}
	return out
}

func parseBulkJSON(raw string) ([]BulkTaskDraft, error) {
	var items []BulkTaskDraft
	if err := json.Unmarshal([]byte(stripJSONFences(raw)), &items); err != nil {
		return nil, err
	}
	normalized := normalizeBulkDrafts(items)
	if len(normalized) == 0 {
		return nil, fmt.Errorf("empty bulk task list")
	}
	return normalized, nil
}

func normalizeSuggestion(s Suggestion, email EmailInput) Suggestion {
	if strings.TrimSpace(s.Title) == "" {
		s.Title = email.Subject
	}
	if strings.TrimSpace(s.Description) == "" {
		s.Description = email.Snippet
	}
	switch s.CategoryID {
	case "work", "personal", "study":
	default:
		s.CategoryID = "work"
	}
	if s.Importance < 1 || s.Importance > 3 {
		s.Importance = 2
	}
	return s
}

type GeminiExtractor struct {
	APIKey  string
	BaseURL string
	Model   string
	Client  *http.Client
}

func (g *GeminiExtractor) callText(ctx context.Context, prompt string) (string, error) {
	url := fmt.Sprintf("%s/v1beta/models/%s:generateContent?key=%s", g.BaseURL, g.Model, g.APIKey)
	body := map[string]any{
		"contents": []map[string]any{
			{"parts": []map[string]string{{"text": prompt}}},
		},
		"generationConfig": map[string]any{
			"responseMimeType": "application/json",
		},
	}
	payload, err := json.Marshal(body)
	if err != nil {
		return "", err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(payload))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")

	resp, err := g.Client.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	respBytes, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return "", err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", fmt.Errorf("gemini status %d: %s", resp.StatusCode, string(respBytes))
	}

	var parsed struct {
		Candidates []struct {
			Content struct {
				Parts []struct {
					Text string `json:"text"`
				} `json:"parts"`
			} `json:"content"`
		} `json:"candidates"`
	}
	if err := json.Unmarshal(respBytes, &parsed); err != nil {
		return "", err
	}
	if len(parsed.Candidates) == 0 || len(parsed.Candidates[0].Content.Parts) == 0 {
		return "", fmt.Errorf("gemini returned empty candidates")
	}
	return parsed.Candidates[0].Content.Parts[0].Text, nil
}

func (g *GeminiExtractor) Extract(ctx context.Context, email EmailInput) (Suggestion, error) {
	raw, err := g.callText(ctx, buildPrompt(email))
	if err != nil {
		return Suggestion{}, err
	}
	return parseSuggestionJSON(raw, email)
}

func (g *GeminiExtractor) ExtractBulk(ctx context.Context, rawText string) ([]BulkTaskDraft, error) {
	raw, err := g.callText(ctx, buildBulkPrompt(rawText))
	if err != nil {
		return nil, err
	}
	return parseBulkJSON(raw)
}

type OpenAICompatExtractor struct {
	APIKey  string
	BaseURL string
	Model   string
	Client  *http.Client
}

func (o *OpenAICompatExtractor) callText(ctx context.Context, sysPrompt, userPrompt string) (string, error) {
	url := fmt.Sprintf("%s/chat/completions", o.BaseURL)
	body := map[string]any{
		"model": o.Model,
		"messages": []map[string]string{
			{"role": "system", "content": sysPrompt},
			{"role": "user", "content": userPrompt},
		},
		"temperature": 0.1,
	}
	payload, err := json.Marshal(body)
	if err != nil {
		return "", err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(payload))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	if o.APIKey != "" {
		req.Header.Set("Authorization", "Bearer "+o.APIKey)
	}

	resp, err := o.Client.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	respBytes, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return "", err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", fmt.Errorf("openai_compat status %d: %s", resp.StatusCode, string(respBytes))
	}

	var parsed struct {
		Choices []struct {
			Message struct {
				Content string `json:"content"`
			} `json:"message"`
		} `json:"choices"`
	}
	if err := json.Unmarshal(respBytes, &parsed); err != nil {
		return "", err
	}
	if len(parsed.Choices) == 0 {
		return "", fmt.Errorf("openai_compat returned empty choices")
	}
	return parsed.Choices[0].Message.Content, nil
}

func (o *OpenAICompatExtractor) Extract(ctx context.Context, email EmailInput) (Suggestion, error) {
	raw, err := o.callText(ctx, "Extract structured task JSON from emails. Return raw JSON only.", buildPrompt(email))
	if err != nil {
		return Suggestion{}, err
	}
	return parseSuggestionJSON(raw, email)
}

func (o *OpenAICompatExtractor) ExtractBulk(ctx context.Context, rawText string) ([]BulkTaskDraft, error) {
	raw, err := o.callText(ctx, "Extract structured task JSON array from pasted text. Return raw JSON only.", buildBulkPrompt(rawText))
	if err != nil {
		return nil, err
	}
	return parseBulkJSON(raw)
}

type HeuristicExtractor struct{}

func inferCategoryAndImportance(raw string) (string, int) {
	lower := strings.ToLower(raw)
	importance := 1
	category := "personal"

	if strings.Contains(lower, "urgent") ||
		strings.Contains(lower, "asap") ||
		strings.Contains(lower, "immediately") ||
		strings.Contains(lower, "invoice") ||
		strings.Contains(lower, "penalty") ||
		strings.Contains(lower, "due") {
		importance = 3
	} else if strings.Contains(lower, "review") ||
		strings.Contains(lower, "check-in") ||
		strings.Contains(lower, "reminder") {
		importance = 2
	}

	if strings.Contains(lower, "invoice") ||
		strings.Contains(lower, "sprint") ||
		strings.Contains(lower, "meeting") ||
		strings.Contains(lower, "client") ||
		strings.Contains(lower, "payment") {
		category = "work"
	} else if strings.Contains(lower, "assignment") ||
		strings.Contains(lower, "lab") ||
		strings.Contains(lower, "university") ||
		strings.Contains(lower, "exam") ||
		strings.Contains(lower, "homework") {
		category = "study"
	}
	return category, importance
}

func (h *HeuristicExtractor) Extract(_ context.Context, email EmailInput) (Suggestion, error) {
	if IsLikelyNoiseEmail(email.Sender, email.Subject, email.Snippet, email.Headers, nil) {
		notActionable := false
		return Suggestion{IsActionable: &notActionable}, nil
	}
	lower := strings.ToLower(email.Subject + " " + email.Snippet)
	category, importance := inferCategoryAndImportance(lower)
	days := 2

	if strings.Contains(lower, "tomorrow") || strings.Contains(lower, "24 hours") {
		days = 1
	} else if strings.Contains(lower, "friday") {
		days = 3
	}

	title := strings.TrimSpace(email.Subject)
	for _, prefix := range []string{"Re: ", "RE: ", "Fwd: ", "FWD: "} {
		title = strings.TrimPrefix(title, prefix)
	}
	if title == "" {
		title = "Follow up on email from " + email.Sender
	}

	return Suggestion{
		Title:        title,
		Description:  fmt.Sprintf("Extracted from email from %s:\n%q", email.Sender, email.Snippet),
		CategoryID:   category,
		Importance:   importance,
		DaysUntilDue: &days,
	}, nil
}

func (h *HeuristicExtractor) ExtractBulk(_ context.Context, rawText string) ([]BulkTaskDraft, error) {
	lines := strings.Split(strings.ReplaceAll(rawText, "\r\n", "\n"), "\n")
	drafts := make([]BulkTaskDraft, 0, len(lines))
	for _, line := range lines {
		clean := strings.TrimSpace(line)
		for _, prefix := range []string{"- [ ] ", "- [x] ", "- ", "* ", "• "} {
			clean = strings.TrimPrefix(clean, prefix)
		}
		clean = strings.TrimSpace(clean)
		// Strip leading numbered bullets like "1. " or "2) "
		if dot := strings.IndexAny(clean, ".)"); dot > 0 && dot <= 3 {
			allDigits := true
			for _, r := range clean[:dot] {
				if r < '0' || r > '9' {
					allDigits = false
					break
				}
			}
			if allDigits && dot+1 < len(clean) && clean[dot+1] == ' ' {
				clean = strings.TrimSpace(clean[dot+2:])
			}
		}
		if clean == "" {
			continue
		}
		category, importance := inferCategoryAndImportance(clean)
		drafts = append(drafts, BulkTaskDraft{
			Title:      clean,
			CategoryID: category,
			Importance: importance,
		})
	}
	return drafts, nil
}
