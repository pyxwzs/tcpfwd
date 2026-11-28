package main

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"io/fs"
	"net/http"
	"strings"
	"sync"
	"time"
)

type WebServer struct {
	store *Store
	mgr   *Manager
	mux   *http.ServeMux

	mu       sync.Mutex
	tokens   map[string]time.Time
	tokenTTL time.Duration
}

func NewWebServer(store *Store, mgr *Manager, static fs.FS) *WebServer {
	w := &WebServer{
		store:    store,
		mgr:      mgr,
		mux:      http.NewServeMux(),
		tokens:   map[string]time.Time{},
		tokenTTL: 24 * time.Hour,
	}
	w.mux.HandleFunc("/api/login", w.handleLogin)
	w.mux.HandleFunc("/api/logout", w.handleLogout)
	w.mux.HandleFunc("/api/auth", w.handleAuth)
	w.mux.HandleFunc("/api/setup", w.handleSetup)
	w.mux.HandleFunc("/api/password", w.auth(w.handlePassword))
	w.mux.HandleFunc("/api/rules", w.auth(w.handleRules))
	w.mux.HandleFunc("/api/rules/", w.auth(w.handleRule))
	w.mux.Handle("/", http.FileServer(http.FS(static)))
	return w
}

func (w *WebServer) Handler() http.Handler { return w.mux }

func newID() string {
	b := make([]byte, 4)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func newToken() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (w *WebServer) issueToken() string {
	tok := newToken()
	w.mu.Lock()
	w.tokens[tok] = time.Now().Add(w.tokenTTL)
	w.mu.Unlock()
	return tok
}

func (w *WebServer) validToken(tok string) bool {
	if tok == "" {
		return false
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	exp, ok := w.tokens[tok]
	if !ok {
		return false
	}
	if time.Now().After(exp) {
		delete(w.tokens, tok)
		return false
	}
	return true
}

func (w *WebServer) revokeToken(tok string) {
	w.mu.Lock()
	delete(w.tokens, tok)
	w.mu.Unlock()
}

func (w *WebServer) revokeAll() {
	w.mu.Lock()
	w.tokens = map[string]time.Time{}
	w.mu.Unlock()
}

func (w *WebServer) tokenFrom(r *http.Request) string {
	if c, err := r.Cookie("tcpfwd_token"); err == nil {
		return c.Value
	}
	auth := r.Header.Get("Authorization")
	if strings.HasPrefix(auth, "Bearer ") {
		return strings.TrimPrefix(auth, "Bearer ")
	}
	return ""
}

func (w *WebServer) setTokenCookie(rw http.ResponseWriter, tok string) {
	http.SetCookie(rw, &http.Cookie{
		Name:     "tcpfwd_token",
		Value:    tok,
		Path:     "/",
		HttpOnly: true,
		SameSite: http.SameSiteLaxMode,
		MaxAge:   int(w.tokenTTL.Seconds()),
	})
}

func (w *WebServer) clearTokenCookie(rw http.ResponseWriter) {
	http.SetCookie(rw, &http.Cookie{
		Name:     "tcpfwd_token",
		Value:    "",
		Path:     "/",
		HttpOnly: true,
		MaxAge:   -1,
	})
}

func (w *WebServer) auth(next http.HandlerFunc) http.HandlerFunc {
	return func(rw http.ResponseWriter, r *http.Request) {
		if !w.store.HasPassword() {
			writeJSON(rw, 401, map[string]string{"error": "请先设置密码"})
			return
		}
		if !w.validToken(w.tokenFrom(r)) {
			writeJSON(rw, 401, map[string]string{"error": "unauthorized"})
			return
		}
		next(rw, r)
	}
}

func checkPass(a, b string) bool {
	if len(a) != len(b) {
		// still compare to reduce timing leak on length
		subtle.ConstantTimeCompare([]byte(a), []byte(a))
		return false
	}
	return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1
}

func (w *WebServer) handleAuth(rw http.ResponseWriter, r *http.Request) {
	needSetup := !w.store.HasPassword()
	ok := !needSetup && w.validToken(w.tokenFrom(r))
	writeJSON(rw, 200, map[string]any{
		"ok":         ok,
		"need_setup": needSetup,
	})
}

func (w *WebServer) handleSetup(rw http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		rw.WriteHeader(405)
		return
	}
	if w.store.HasPassword() {
		writeJSON(rw, 400, map[string]string{"error": "密码已设置，请登录"})
		return
	}
	var body struct {
		Password string `json:"password"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeJSON(rw, 400, map[string]string{"error": "bad request"})
		return
	}
	body.Password = strings.TrimSpace(body.Password)
	if len(body.Password) < 4 {
		writeJSON(rw, 400, map[string]string{"error": "密码至少 4 位"})
		return
	}
	w.store.SetPassword(body.Password)
	_ = w.store.Save()
	tok := w.issueToken()
	w.setTokenCookie(rw, tok)
	writeJSON(rw, 200, map[string]string{"ok": "ok"})
}

func (w *WebServer) handleLogin(rw http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		rw.WriteHeader(405)
		return
	}
	if !w.store.HasPassword() {
		writeJSON(rw, 400, map[string]string{"error": "请先设置密码"})
		return
	}
	var body struct {
		Password string `json:"password"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeJSON(rw, 400, map[string]string{"error": "bad request"})
		return
	}
	if !checkPass(body.Password, w.store.GetPassword()) {
		writeJSON(rw, 401, map[string]string{"error": "密码错误"})
		return
	}
	tok := w.issueToken()
	w.setTokenCookie(rw, tok)
	writeJSON(rw, 200, map[string]string{"ok": "ok"})
}

func (w *WebServer) handleLogout(rw http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		rw.WriteHeader(405)
		return
	}
	w.revokeToken(w.tokenFrom(r))
	w.clearTokenCookie(rw)
	writeJSON(rw, 200, map[string]string{"ok": "ok"})
}

func (w *WebServer) handlePassword(rw http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		rw.WriteHeader(405)
		return
	}
	var body struct {
		Old string `json:"old"`
		New string `json:"new"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeJSON(rw, 400, map[string]string{"error": "bad request"})
		return
	}
	body.New = strings.TrimSpace(body.New)
	if !checkPass(body.Old, w.store.GetPassword()) {
		writeJSON(rw, 401, map[string]string{"error": "原密码错误"})
		return
	}
	if len(body.New) < 4 {
		writeJSON(rw, 400, map[string]string{"error": "新密码至少 4 位"})
		return
	}
	w.store.SetPassword(body.New)
	_ = w.store.Save()
	w.revokeAll()
	tok := w.issueToken()
	w.setTokenCookie(rw, tok)
	writeJSON(rw, 200, map[string]string{"ok": "ok"})
}

type ruleView struct {
	Rule
	Running bool  `json:"running"`
	Stats   Stats `json:"stats"`
}

func (w *WebServer) views() []ruleView {
	rules := w.store.List()
	out := make([]ruleView, 0, len(rules))
	for _, r := range rules {
		out = append(out, ruleView{
			Rule:    r,
			Running: w.mgr.IsRunning(r.ID),
			Stats:   w.mgr.Stats(r.ID),
		})
	}
	return out
}

// normalizeListen 允许只传端口号（如 "2222"），自动补成 ":2222"。
func normalizeListen(s string) string {
	s = strings.TrimSpace(s)
	if s == "" {
		return ""
	}
	if !strings.Contains(s, ":") {
		return ":" + s
	}
	return s
}

func writeJSON(rw http.ResponseWriter, code int, v any) {
	rw.Header().Set("Content-Type", "application/json")
	rw.WriteHeader(code)
	_ = json.NewEncoder(rw).Encode(v)
}

func (w *WebServer) handleRules(rw http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(rw, 200, w.views())
	case http.MethodPost:
		var rule Rule
		if err := json.NewDecoder(r.Body).Decode(&rule); err != nil {
			writeJSON(rw, 400, map[string]string{"error": err.Error()})
			return
		}
		rule.Protocol = strings.ToLower(strings.TrimSpace(rule.Protocol))
		if rule.Protocol != "tcp" && rule.Protocol != "udp" {
			writeJSON(rw, 400, map[string]string{"error": "protocol must be tcp or udp"})
			return
		}
		rule.Listen = normalizeListen(rule.Listen)
		rule.Target = strings.TrimSpace(rule.Target)
		if rule.Listen == "" || rule.Target == "" {
			writeJSON(rw, 400, map[string]string{"error": "listen and target required"})
			return
		}
		if rule.Name == "" {
			rule.Name = rule.Listen + " -> " + rule.Target
		}
		if rule.ID == "" {
			rule.ID = newID()
		}
		rule.Enabled = true
		if err := w.mgr.Start(rule); err != nil {
			writeJSON(rw, 400, map[string]string{"error": err.Error()})
			return
		}
		w.store.Upsert(rule)
		_ = w.store.Save()
		writeJSON(rw, 200, ruleView{Rule: rule, Running: true, Stats: w.mgr.Stats(rule.ID)})
	default:
		rw.WriteHeader(405)
	}
}

func (w *WebServer) handleRule(rw http.ResponseWriter, r *http.Request) {
	path := strings.TrimPrefix(r.URL.Path, "/api/rules/")
	parts := strings.Split(strings.Trim(path, "/"), "/")
	id := parts[0]
	action := ""
	if len(parts) > 1 {
		action = parts[1]
	}

	rule, ok := w.store.Get(id)
	if !ok {
		writeJSON(rw, 404, map[string]string{"error": "not found"})
		return
	}

	switch {
	case r.Method == http.MethodDelete:
		w.mgr.Stop(id)
		w.store.Delete(id)
		_ = w.store.Save()
		writeJSON(rw, 200, map[string]string{"ok": "deleted"})
	case r.Method == http.MethodPost && action == "start":
		if err := w.mgr.Start(rule); err != nil {
			writeJSON(rw, 400, map[string]string{"error": err.Error()})
			return
		}
		rule.Enabled = true
		w.store.Upsert(rule)
		_ = w.store.Save()
		writeJSON(rw, 200, ruleView{Rule: rule, Running: true, Stats: w.mgr.Stats(id)})
	case r.Method == http.MethodPost && action == "stop":
		w.mgr.Stop(id)
		rule.Enabled = false
		w.store.Upsert(rule)
		_ = w.store.Save()
		writeJSON(rw, 200, ruleView{Rule: rule, Running: false})
	case r.Method == http.MethodPut:
		var upd Rule
		if err := json.NewDecoder(r.Body).Decode(&upd); err != nil {
			writeJSON(rw, 400, map[string]string{"error": err.Error()})
			return
		}
		upd.ID = id
		upd.Protocol = strings.ToLower(strings.TrimSpace(upd.Protocol))
		if upd.Protocol != "tcp" && upd.Protocol != "udp" {
			upd.Protocol = rule.Protocol
		}
		upd.Listen = normalizeListen(upd.Listen)
		upd.Target = strings.TrimSpace(upd.Target)
		if upd.Listen == "" || upd.Target == "" {
			writeJSON(rw, 400, map[string]string{"error": "listen and target required"})
			return
		}
		upd.Name = strings.TrimSpace(upd.Name)
		if upd.Name == "" {
			upd.Name = upd.Listen + " -> " + upd.Target
		}
		wasRunning := w.mgr.IsRunning(id)
		upd.Enabled = wasRunning
		w.mgr.Stop(id)
		if wasRunning {
			if err := w.mgr.Start(upd); err != nil {
				// 新配置启动失败，恢复旧规则
				_ = w.mgr.Start(rule)
				writeJSON(rw, 400, map[string]string{"error": err.Error()})
				return
			}
		}
		w.store.Upsert(upd)
		_ = w.store.Save()
		writeJSON(rw, 200, ruleView{Rule: upd, Running: wasRunning, Stats: w.mgr.Stats(id)})
	default:
		rw.WriteHeader(405)
	}
}

func (w *WebServer) Serve(addr string) error {
	srv := &http.Server{
		Addr:              addr,
		Handler:           w.Handler(),
		ReadHeaderTimeout: 5 * time.Second,
	}
	return srv.ListenAndServe()
}
