package e2e

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/vm"
)

type event struct {
	Seq    int
	Kind   string
	Name   string
	ID     int64
	Detail string
}

type fakeRunner struct {
	ID         int64   `json:"id"`
	Name       string  `json:"name"`
	OS         string  `json:"os"`
	Status     string  `json:"status"`
	Busy       bool    `json:"busy"`
	Ephemeral  bool    `json:"ephemeral"`
	Labels     []label `json:"labels"`
	GroupID    int64   `json:"-"`
	WorkFolder string  `json:"-"`
	JIT        string  `json:"-"`
	labelNames []string
	seenOnline bool
	seenBusy   bool
}

type label struct {
	Name string `json:"name"`
}

type fakeGitHub struct {
	t   *testing.T
	srv *httptest.Server

	token    string
	appID    string
	appKey   *rsa.PublicKey
	instID   int64
	appToken string

	mu          sync.Mutex
	seq         int
	nextID      int64
	runners     map[int64]*fakeRunner
	issued      map[int64]*fakeRunner
	byJIT       map[string]int64
	events      []event
	plans       []string
	defaultPlan string
	vms         map[string]string
	badAuth     []string
	maxBusy     int
	slowJIT     time.Duration
}

func newFakeGitHub(t *testing.T) *fakeGitHub {
	g := &fakeGitHub{
		t:           t,
		token:       "ghp_" + randHex(16),
		nextID:      1000,
		runners:     map[int64]*fakeRunner{},
		issued:      map[int64]*fakeRunner{},
		byJIT:       map[string]int64{},
		vms:         map[string]string{},
		defaultPlan: "normal",
	}
	mux := http.NewServeMux()
	api := "/orgs/acme"
	mux.HandleFunc("GET "+api+"/installation", g.appJWT(g.installation))
	mux.HandleFunc("POST /app/installations/{inst}/access_tokens", g.appJWT(g.accessToken))
	mux.HandleFunc("GET "+api+"/actions/runner-groups", g.auth(g.runnerGroups))
	mux.HandleFunc("GET "+api+"/actions/runners", g.auth(g.listRunners))
	mux.HandleFunc("POST "+api+"/actions/runners/generate-jitconfig", g.auth(g.generateJIT))
	mux.HandleFunc("GET "+api+"/actions/runners/{id}", g.auth(g.getRunner))
	mux.HandleFunc("DELETE "+api+"/actions/runners/{id}", g.auth(g.deleteRunner))
	mux.HandleFunc("POST /_test/vm", g.testVM)
	mux.HandleFunc("POST /_test/state", g.testState)
	mux.HandleFunc("GET /_test/seen", g.testSeen)
	mux.HandleFunc("GET /_test/maxbusy", g.testMaxBusy)
	mux.HandleFunc("GET /_test/vms", g.testListVMs)
	mux.HandleFunc("POST /_test/uvm", g.testUVM)
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		g.record("unexpected", r.Method+" "+r.URL.Path, 0, "")
		http.Error(w, `{"message":"Not Found"}`, http.StatusNotFound)
	})
	g.srv = httptest.NewServer(mux)
	t.Cleanup(g.srv.Close)
	return g
}

func randHex(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (g *fakeGitHub) useApp(appID string, key *rsa.PublicKey) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.appID, g.appKey, g.instID = appID, key, 4242
	g.appToken = "ghs_" + randHex(16)
}

func (g *fakeGitHub) record(kind, name string, id int64, detail string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.recordLocked(kind, name, id, detail)
}

func (g *fakeGitHub) recordLocked(kind, name string, id int64, detail string) {
	g.seq++
	g.events = append(g.events, event{Seq: g.seq, Kind: kind, Name: name, ID: id, Detail: detail})
}

func (g *fakeGitHub) snapshot() []event {
	g.mu.Lock()
	defer g.mu.Unlock()
	return append([]event(nil), g.events...)
}

func (g *fakeGitHub) find(kind, name string) (event, bool) {
	for _, e := range g.snapshot() {
		if e.Kind == kind && (name == "" || e.Name == name) {
			return e, true
		}
	}
	return event{}, false
}

func (g *fakeGitHub) all(kind string) []event {
	var out []event
	for _, e := range g.snapshot() {
		if e.Kind == kind {
			out = append(out, e)
		}
	}
	return out
}

func (g *fakeGitHub) plan(modes ...string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.plans = append(g.plans, modes...)
}

func (g *fakeGitHub) seedRunner(name string) int64 {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.nextID++
	r := &fakeRunner{ID: g.nextID, Name: name, OS: "macOS", Status: "offline", Ephemeral: true}
	g.runners[r.ID], g.issued[r.ID] = r, r
	return r.ID
}

func (g *fakeGitHub) seedVM(name string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.vms[name] = "stopped"
}

func (g *fakeGitHub) runner(id int64) (fakeRunner, bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	r, ok := g.runners[id]
	if !ok {
		return fakeRunner{}, false
	}
	return *r, true
}

func (g *fakeGitHub) registered() []fakeRunner {
	g.mu.Lock()
	defer g.mu.Unlock()
	var out []fakeRunner
	for _, r := range g.runners {
		out = append(out, *r)
	}
	return out
}

func (g *fakeGitHub) issuedRunner(id int64) fakeRunner {
	g.mu.Lock()
	defer g.mu.Unlock()
	return *g.issued[id]
}

func (g *fakeGitHub) runningVMs() []string {
	g.mu.Lock()
	defer g.mu.Unlock()
	var out []string
	for n, s := range g.vms {
		if s == "running" {
			out = append(out, n)
		}
	}
	return out
}

func (g *fakeGitHub) badAuthCalls() []string {
	g.mu.Lock()
	defer g.mu.Unlock()
	return append([]string(nil), g.badAuth...)
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func notFound(w http.ResponseWriter) {
	writeJSON(w, http.StatusNotFound, map[string]string{"message": "Not Found"})
}

func (g *fakeGitHub) auth(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		g.mu.Lock()
		want := g.token
		if g.appKey != nil {
			want = g.appToken
		}
		g.mu.Unlock()
		if r.Header.Get("Authorization") != "Bearer "+want || r.Header.Get("X-GitHub-Api-Version") == "" || r.Header.Get("User-Agent") == "" {
			g.mu.Lock()
			g.badAuth = append(g.badAuth, r.Method+" "+r.URL.Path)
			g.mu.Unlock()
			writeJSON(w, http.StatusUnauthorized, map[string]string{"message": "Bad credentials"})
			return
		}
		h(w, r)
	}
}

func (g *fakeGitHub) appJWT(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		g.mu.Lock()
		key, appID := g.appKey, g.appID
		g.mu.Unlock()
		tok, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if key == nil || !ok || verifyJWT(tok, key, appID) != nil {
			g.mu.Lock()
			g.badAuth = append(g.badAuth, r.Method+" "+r.URL.Path)
			g.mu.Unlock()
			writeJSON(w, http.StatusUnauthorized, map[string]string{"message": "A JSON web token could not be decoded"})
			return
		}
		h(w, r)
	}
}

func verifyJWT(tok string, key *rsa.PublicKey, appID string) error {
	parts := strings.Split(tok, ".")
	if len(parts) != 3 {
		return fmt.Errorf("not a JWT")
	}
	enc := base64.RawURLEncoding
	sig, err := enc.DecodeString(parts[2])
	if err != nil {
		return err
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if err := rsa.VerifyPKCS1v15(key, crypto.SHA256, sum[:], sig); err != nil {
		return err
	}
	b, err := enc.DecodeString(parts[1])
	if err != nil {
		return err
	}
	var c struct {
		Iss string `json:"iss"`
		Iat int64  `json:"iat"`
		Exp int64  `json:"exp"`
	}
	if err := json.Unmarshal(b, &c); err != nil {
		return err
	}
	now := time.Now().Unix()
	if c.Iss != appID || c.Iat > now || c.Exp < now || c.Exp-c.Iat > 600 {
		return fmt.Errorf("bad claims")
	}
	return nil
}

func (g *fakeGitHub) installation(w http.ResponseWriter, r *http.Request) {
	g.record("installation", "", 0, "")
	writeJSON(w, http.StatusOK, map[string]int64{"id": g.instID})
}

func (g *fakeGitHub) accessToken(w http.ResponseWriter, r *http.Request) {
	if r.PathValue("inst") != strconv.FormatInt(g.instID, 10) {
		notFound(w)
		return
	}
	g.record("access_token", "", 0, "")
	g.mu.Lock()
	tok := g.appToken
	g.mu.Unlock()
	writeJSON(w, http.StatusCreated, map[string]any{"token": tok, "expires_at": time.Now().Add(time.Hour).UTC().Format(time.RFC3339)})
}

func (g *fakeGitHub) runnerGroups(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"total_count": 2, "runner_groups": []map[string]any{
		{"id": 1, "name": "Default"}, {"id": 7, "name": "macOS"},
	}})
}

func (g *fakeGitHub) listRunners(w http.ResponseWriter, r *http.Request) {
	g.mu.Lock()
	defer g.mu.Unlock()
	list := []*fakeRunner{}
	for _, x := range g.runners {
		list = append(list, x)
	}
	writeJSON(w, http.StatusOK, map[string]any{"total_count": len(list), "runners": list})
}

func (g *fakeGitHub) generateJIT(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Name       string   `json:"name"`
		GroupID    int64    `json:"runner_group_id"`
		Labels     []string `json:"labels"`
		WorkFolder string   `json:"work_folder"`
	}
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil || in.Name == "" || in.GroupID == 0 || len(in.Labels) == 0 {
		writeJSON(w, http.StatusUnprocessableEntity, map[string]string{"message": "Validation Failed"})
		return
	}
	g.mu.Lock()
	defer g.mu.Unlock()
	for _, x := range g.runners {
		if x.Name == in.Name {
			writeJSON(w, http.StatusConflict, map[string]string{"message": "Already exists"})
			return
		}
	}
	g.nextID++
	x := &fakeRunner{
		ID: g.nextID, Name: in.Name, OS: "macOS", Status: "offline", Ephemeral: true,
		GroupID: in.GroupID, WorkFolder: in.WorkFolder, labelNames: in.Labels,
		JIT: "jit-" + strconv.FormatInt(g.nextID, 10) + "-" + randHex(24),
	}
	for _, l := range in.Labels {
		x.Labels = append(x.Labels, label{l})
	}
	g.runners[x.ID], g.issued[x.ID], g.byJIT[x.JIT] = x, x, x.ID
	g.recordLocked("register", x.Name, x.ID, "")
	body := map[string]any{"runner": *x, "encoded_jit_config": x.JIT}
	if d := g.slowJIT; d > 0 {
		g.mu.Unlock()
		time.Sleep(d)
		g.mu.Lock()
	}
	writeJSON(w, http.StatusCreated, body)
}

func (g *fakeGitHub) getRunner(w http.ResponseWriter, r *http.Request) {
	id, _ := strconv.ParseInt(r.PathValue("id"), 10, 64)
	g.mu.Lock()
	defer g.mu.Unlock()
	x, ok := g.runners[id]
	if !ok {
		notFound(w)
		return
	}
	if x.Status == "online" {
		x.seenOnline = true
		if x.Busy {
			x.seenBusy = true
		}
	}
	writeJSON(w, http.StatusOK, x)
}

func (g *fakeGitHub) deleteRunner(w http.ResponseWriter, r *http.Request) {
	id, _ := strconv.ParseInt(r.PathValue("id"), 10, 64)
	g.mu.Lock()
	defer g.mu.Unlock()
	x, ok := g.runners[id]
	if !ok {
		g.recordLocked("delete-missing", "", id, "")
		notFound(w)
		return
	}
	if x.Busy && g.vms[x.Name] == "running" {
		g.recordLocked("delete-refused", x.Name, id, "")
		writeJSON(w, http.StatusUnprocessableEntity, map[string]string{"message": "Bad request - Runner \"" + x.Name + "\" is still running a job\""})
		return
	}
	delete(g.runners, id)
	g.recordLocked("delete", x.Name, id, "")
	w.WriteHeader(http.StatusNoContent)
}

func (g *fakeGitHub) busyCountLocked() int {
	n := 0
	for _, x := range g.runners {
		if x.Busy {
			n++
		}
	}
	return n
}

type vmReport struct {
	Name   string   `json:"name"`
	Event  string   `json:"event"`
	JIT    string   `json:"jit"`
	Detail string   `json:"detail"`
	Args   []string `json:"args"`
}

func (g *fakeGitHub) testVM(w http.ResponseWriter, r *http.Request) {
	var in vmReport
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	g.mu.Lock()
	defer g.mu.Unlock()
	id := g.byJIT[in.JIT]
	g.recordLocked("vm-"+in.Event, in.Name, id, in.Detail)
	switch in.Event {
	case "start":
		if id == 0 || g.issued[id].Name != in.Name {
			writeJSON(w, http.StatusOK, map[string]string{"mode": "reject"})
			return
		}
		g.vms[in.Name] = "running"
		mode := g.defaultPlan
		if len(g.plans) > 0 {
			mode, g.plans = g.plans[0], g.plans[1:]
		}
		g.recordLocked("vm-mode", in.Name, id, mode)
		writeJSON(w, http.StatusOK, map[string]string{"mode": mode})
		return
	case "exit", "sigterm", "deleted":
		delete(g.vms, in.Name)
		if x, ok := g.runners[id]; ok {
			x.Status, x.Busy = "offline", false
		}
	}
	writeJSON(w, http.StatusOK, map[string]string{})
}

func (g *fakeGitHub) testState(w http.ResponseWriter, r *http.Request) {
	var in struct {
		JIT   string `json:"jit"`
		State string `json:"state"`
	}
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	g.mu.Lock()
	defer g.mu.Unlock()
	x, ok := g.runners[g.byJIT[in.JIT]]
	if !ok {
		notFound(w)
		return
	}
	switch in.State {
	case "online":
		x.Status = "online"
	case "busy":
		x.Status, x.Busy = "online", true
		g.maxBusy = max(g.maxBusy, g.busyCountLocked())
	case "offline":
		x.Status = "offline"
	case "gone":
		delete(g.runners, x.ID)
	default:
		http.Error(w, "unknown state", http.StatusBadRequest)
		return
	}
	g.recordLocked("state-"+in.State, x.Name, x.ID, "")
	writeJSON(w, http.StatusOK, map[string]string{})
}

func (g *fakeGitHub) testSeen(w http.ResponseWriter, r *http.Request) {
	g.mu.Lock()
	defer g.mu.Unlock()
	x, ok := g.issued[g.byJIT[r.URL.Query().Get("jit")]]
	if !ok {
		notFound(w)
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"online": x.seenOnline, "busy": x.seenBusy})
}

func (g *fakeGitHub) testMaxBusy(w http.ResponseWriter, r *http.Request) {
	g.mu.Lock()
	defer g.mu.Unlock()
	writeJSON(w, http.StatusOK, map[string]int{"max": g.maxBusy})
}

func (g *fakeGitHub) testListVMs(w http.ResponseWriter, r *http.Request) {
	g.mu.Lock()
	defer g.mu.Unlock()
	list := []vm.Instance{}
	for n, s := range g.vms {
		list = append(list, vm.Instance{Name: n, Image: "ghcr.io/acme/macos-runner:latest", State: s})
	}
	writeJSON(w, http.StatusOK, list)
}

func (g *fakeGitHub) testUVM(w http.ResponseWriter, r *http.Request) {
	var in vmReport
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil || len(in.Args) == 0 {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	g.mu.Lock()
	defer g.mu.Unlock()
	name := in.Args[len(in.Args)-1]
	g.recordLocked("uvm-"+in.Args[0], name, 0, strings.Join(in.Args, " "))
	code := 0
	if in.Args[0] == "rm" {
		if _, ok := g.vms[name]; ok {
			delete(g.vms, name)
		} else {
			code = vm.ExitNotFound
		}
	}
	writeJSON(w, http.StatusOK, map[string]int{"code": code})
}
