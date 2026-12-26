package e2e

import (
	"bytes"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/pem"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/config"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/status"
)

var (
	buildDir  string
	buildOnce sync.Once
	buildErr  error
	runnerBin string
	selfBin   string
)

func TestMain(m *testing.M) {
	if os.Getenv(fakeUVMEnv) == "1" {
		os.Exit(fakeUVM(os.Args[1:]))
	}
	code := m.Run()
	if buildDir != "" {
		os.RemoveAll(buildDir)
	}
	os.Exit(code)
}

// Runs inside m.Run so that go test's cache sees the sources it opens.
func build(t *testing.T) {
	t.Helper()
	buildOnce.Do(func() {
		for _, dir := range []string{"../cmd", "../internal", "../go.mod"} {
			filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
				if err == nil && !d.IsDir() {
					if f, err := os.Open(p); err == nil {
						f.Close()
					}
				}
				return nil
			})
		}
		if selfBin, buildErr = os.Executable(); buildErr != nil {
			return
		}
		if buildDir, buildErr = os.MkdirTemp("", "uvm-runner-e2e-"); buildErr != nil {
			return
		}
		runnerBin = filepath.Join(buildDir, "uvm-runner")
		args := []string{"build", "-o", runnerBin}
		if raceEnabled {
			args = append(args, "-race")
		}
		cmd := exec.Command("go", append(args, "./cmd/uvm-runner")...)
		cmd.Dir = ".."
		if out, err := cmd.CombinedOutput(); err != nil {
			buildErr = fmt.Errorf("building uvm-runner: %v\n%s", err, out)
		}
	})
	if buildErr != nil {
		t.Fatal(buildErr)
	}
}

type syncBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuffer) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}

func (s *syncBuffer) String() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.String()
}

type harness struct {
	t    *testing.T
	gh   *fakeGitHub
	home string
	logs string
	cfg  *config.Config
	cmd  *exec.Cmd
	out  *syncBuffer
	done chan struct{}
	err  error
}

func newHarness(t *testing.T, gh *fakeGitHub, edit func(*config.Config)) *harness {
	t.Helper()
	build(t)
	tmp := t.TempDir()
	h := &harness{t: t, gh: gh, home: filepath.Join(tmp, "home"), logs: filepath.Join(tmp, "logs"), out: &syncBuffer{}}
	h.cfg = &config.Config{
		GitHub:          config.GitHub{APIURL: gh.srv.URL, Org: "acme", Auth: "token"},
		UVMPath:         selfBin,
		CredentialStore: "file",
		HostID:          "ci1",
		Pools: []config.Pool{{
			Name: "default", Image: "ghcr.io/acme/macos-runner:latest", Size: 1,
			Labels:      []string{"macos-uvm", "e2e"},
			BootTimeout: config.Duration{Duration: 20 * time.Second},
			MaxLifetime: config.Duration{Duration: 40 * time.Second},
		}},
	}
	if edit != nil {
		edit(h.cfg)
	}
	if err := config.Save(filepath.Join(h.home, "config.json"), h.cfg); err != nil {
		t.Fatal(err)
	}
	if h.cfg.GitHub.Auth == "token" {
		h.cli(gh.token+"\n", "credentials", "set-token")
	}
	t.Cleanup(func() {
		if h.cmd != nil && !h.exited() {
			_ = h.cmd.Process.Kill()
			<-h.done
		}
		if t.Failed() {
			t.Logf("uvm-runner log:\n%s", h.out.String())
			for _, e := range gh.snapshot() {
				t.Logf("event %d %s %s %d %s", e.Seq, e.Kind, e.Name, e.ID, e.Detail)
			}
		}
	})
	return h
}

func (h *harness) env() []string {
	return append(os.Environ(),
		"HOME="+filepath.Dir(h.home),
		"UVM_RUNNER_HOME="+h.home,
		"UVM_RUNNER_LOGS="+h.logs,
		"UVM_RUNNER_CONFIG=",
		"UVM_RUNNER_POLL_INTERVAL=50ms",
		fakeUVMEnv+"=1",
		"E2E_API="+h.gh.srv.URL,
		"GORACE=atexit_sleep_ms=0 "+os.Getenv("GORACE"),
	)
}

func (h *harness) cli(stdin string, args ...string) string {
	h.t.Helper()
	cmd := exec.Command(runnerBin, args...)
	cmd.Env = h.env()
	cmd.Stdin = strings.NewReader(stdin)
	out, err := cmd.CombinedOutput()
	if err != nil {
		h.t.Fatalf("uvm-runner %s: %v\n%s", strings.Join(args, " "), err, out)
	}
	return string(out)
}

func (h *harness) start() {
	h.t.Helper()
	h.cmd = exec.Command(runnerBin, "run")
	h.cmd.Env = h.env()
	h.cmd.Stdout, h.cmd.Stderr = h.out, h.out
	if err := h.cmd.Start(); err != nil {
		h.t.Fatal(err)
	}
	h.done = make(chan struct{})
	go func() {
		h.err = h.cmd.Wait()
		close(h.done)
	}()
}

func (h *harness) exited() bool {
	select {
	case <-h.done:
		return true
	default:
		return false
	}
}

func (h *harness) stop() {
	h.t.Helper()
	if err := h.cmd.Process.Signal(syscall.SIGTERM); err != nil {
		h.t.Fatal(err)
	}
	select {
	case <-h.done:
	case <-time.After(20 * time.Second):
		h.t.Fatal("uvm-runner did not exit within 20s of SIGTERM")
	}
	if h.err != nil {
		h.t.Fatalf("uvm-runner exited with %v", h.err)
	}
}

func (h *harness) slotsDir() string { return filepath.Join(h.home, "state", "slots") }

func (h *harness) slotDirs() []string {
	entries, _ := os.ReadDir(h.slotsDir())
	var out []string
	for _, e := range entries {
		out = append(out, e.Name())
	}
	return out
}

func (h *harness) status() *status.Status {
	h.t.Helper()
	st, err := status.Read(filepath.Join(h.home, "state", "status.json"))
	if err != nil {
		h.t.Fatal(err)
	}
	return st
}

func (h *harness) waitFor(what string, cond func() bool) {
	h.t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for !cond() {
		if h.cmd != nil && h.exited() {
			h.t.Fatalf("uvm-runner exited while waiting for %s", what)
		}
		for _, kind := range []string{"vm-error", "vm-bad-args", "vm-no-jit", "unexpected"} {
			if e, ok := h.gh.find(kind, ""); ok {
				h.t.Fatalf("%s %s while waiting for %s: %s", kind, e.Name, what, e.Detail)
			}
		}
		if time.Now().After(deadline) {
			h.t.Fatalf("timed out waiting for %s", what)
		}
		time.Sleep(20 * time.Millisecond)
	}
}

func (h *harness) waitEvent(kind, name string) event {
	h.t.Helper()
	var e event
	h.waitFor(kind+" "+name, func() bool {
		var ok bool
		e, ok = h.gh.find(kind, name)
		return ok
	})
	return e
}

func (h *harness) waitEvents(kind string, n int) []event {
	h.t.Helper()
	h.waitFor(fmt.Sprintf("%d %s events", n, kind), func() bool { return len(h.gh.all(kind)) >= n })
	return h.gh.all(kind)
}

func (h *harness) checkClean() {
	h.t.Helper()
	if bad := h.gh.badAuthCalls(); len(bad) > 0 {
		h.t.Errorf("calls without valid credentials: %v", bad)
	}
	if e, ok := h.gh.find("unexpected", ""); ok {
		h.t.Errorf("unexpected API call: %s", e.Name)
	}
	if e, ok := h.gh.find("vm-bad-args", ""); ok {
		h.t.Errorf("uvm run got bad arguments: %s", e.Detail)
	}
	if e, ok := h.gh.find("vm-error", ""); ok {
		h.t.Errorf("fake VM %s failed: %s", e.Name, e.Detail)
	}
	secrets := []string{h.gh.token}
	h.gh.mu.Lock()
	if h.gh.appToken != "" {
		secrets = append(secrets, h.gh.appToken)
	}
	for _, r := range h.gh.issued {
		if r.JIT != "" {
			secrets = append(secrets, r.JIT)
		}
	}
	h.gh.mu.Unlock()
	texts := map[string]string{"service log": h.out.String()}
	filepath.Walk(h.logs, func(p string, fi os.FileInfo, err error) error {
		if err == nil && !fi.IsDir() {
			b, _ := os.ReadFile(p)
			texts[p] = string(b)
		}
		return nil
	})
	if b, err := os.ReadFile(filepath.Join(h.home, "state", "status.json")); err == nil {
		texts["status.json"] = string(b)
	}
	for where, text := range texts {
		if strings.Contains(text, "WARNING: DATA RACE") {
			h.t.Errorf("%s reports a data race", where)
		}
		for _, s := range secrets {
			if strings.Contains(text, s) {
				h.t.Errorf("%s contains a credential or JIT config", where)
			}
		}
	}
}

func TestOneJob(t *testing.T) {
	t.Parallel()
	gh := newFakeGitHub(t)
	h := newHarness(t, gh, nil)
	if out := h.cli("", "doctor"); !strings.Contains(out, "Everything uvm-runner needs is in place") {
		t.Fatalf("doctor:\n%s", out)
	}
	h.start()

	reg := h.waitEvent("register", "")
	r := gh.issuedRunner(reg.ID)
	if !strings.HasPrefix(r.Name, "uvm-ci1-default-") {
		t.Errorf("runner name %q", r.Name)
	}
	if r.GroupID != 1 || r.WorkFolder != "_work" || strings.Join(r.labelNames, ",") != "macos-uvm,e2e" {
		t.Errorf("registration: group %d, work folder %q, labels %v", r.GroupID, r.WorkFolder, r.labelNames)
	}
	start := h.waitEvent("vm-start", r.Name)
	if start.ID != reg.ID {
		t.Errorf("VM %s read the config of runner %d, want %d", r.Name, start.ID, reg.ID)
	}
	h.waitEvent("vm-jit-removed", r.Name)
	h.waitEvent("vm-exit", r.Name)
	h.waitFor("slot folder removed", func() bool {
		_, err := os.Stat(filepath.Join(h.slotsDir(), r.Name))
		return errors.Is(err, os.ErrNotExist)
	})
	h.waitFor("first job counted", func() bool { return h.status().Slots[0].JobsRun >= 1 })
	if _, ok := gh.runner(reg.ID); ok {
		t.Errorf("runner %d is still registered after its job", reg.ID)
	}
	if pulls := gh.all("uvm-pull"); len(pulls) != 1 || pulls[0].Name != "ghcr.io/acme/macos-runner:latest" {
		t.Errorf("pulls: %+v", pulls)
	}
	h.waitEvents("vm-start", 2)
	h.stop()

	if st := h.status(); st.Slots[0].Failures != 0 || st.Slots[0].State != status.Stopped {
		t.Errorf("slot after shutdown: %+v", st.Slots[0])
	}
	if left := gh.registered(); len(left) != 0 {
		t.Errorf("registrations left: %+v", left)
	}
	if vms := gh.runningVMs(); len(vms) != 0 {
		t.Errorf("VMs left running: %v", vms)
	}
	if d := h.slotDirs(); len(d) != 0 {
		t.Errorf("slot folders left: %v", d)
	}
	h.checkClean()
}

func TestVMDiesMidJob(t *testing.T) {
	t.Parallel()
	gh := newFakeGitHub(t)
	gh.plan("die", "normal")
	h := newHarness(t, gh, nil)
	h.start()

	starts := h.waitEvents("vm-start", 2)
	first, second := starts[0], starts[1]
	if first.Name == second.Name || first.ID == second.ID {
		t.Fatalf("second VM reused the first one's runner: %+v %+v", first, second)
	}
	if e, ok := gh.find("vm-exit", first.Name); !ok || e.Detail != "2" {
		t.Fatalf("first VM did not die with exit 2: %+v", e)
	}
	del, ok := gh.find("delete", first.Name)
	if !ok {
		t.Fatalf("registration %d of the VM that died was not deleted", first.ID)
	}
	if del.Seq > second.Seq {
		t.Errorf("registration of the dead VM was deleted after the next VM started")
	}
	h.waitEvent("vm-exit", second.Name)
	h.waitFor("both VMs counted", func() bool { return h.status().Slots[0].JobsRun >= 2 })
	h.stop()
	if left := gh.registered(); len(left) != 0 {
		t.Errorf("registrations left: %+v", left)
	}
	if d := h.slotDirs(); len(d) != 0 {
		t.Errorf("slot folders left: %v", d)
	}
	h.checkClean()
}

func TestJobHangs(t *testing.T) {
	t.Parallel()
	gh := newFakeGitHub(t)
	gh.plan("hang")
	h := newHarness(t, gh, func(c *config.Config) {
		c.Pools[0].MaxLifetime = config.Duration{Duration: 1500 * time.Millisecond}
	})
	h.start()

	start := h.waitEvent("vm-start", "")
	h.waitEvent("state-busy", start.Name)
	term := h.waitEvent("vm-sigterm", start.Name)
	if term.Seq < start.Seq {
		t.Fatal("events out of order")
	}
	del := h.waitEvent("delete", start.Name)
	if del.ID != start.ID {
		t.Errorf("deleted runner %d, want %d", del.ID, start.ID)
	}
	h.waitFor("slot folder removed", func() bool { return len(h.slotDirs()) == 0 })
	h.waitFor("failure recorded", func() bool {
		s := h.status().Slots[0]
		return s.Failures == 1 && strings.Contains(s.LastError, "maximum lifetime")
	})
	if len(gh.runningVMs()) != 0 {
		t.Errorf("VMs still running: %v", gh.runningVMs())
	}
	h.stop()
	if left := gh.registered(); len(left) != 0 {
		t.Errorf("registrations left: %+v", left)
	}
	h.checkClean()
}

func TestNeverOnline(t *testing.T) {
	t.Parallel()
	gh := newFakeGitHub(t)
	gh.plan("never")
	h := newHarness(t, gh, func(c *config.Config) {
		c.Pools[0].BootTimeout = config.Duration{Duration: time.Second}
	})
	h.start()

	start := h.waitEvent("vm-start", "")
	h.waitEvent("vm-sigterm", start.Name)
	h.waitEvent("delete", start.Name)
	h.waitFor("failure recorded", func() bool {
		s := h.status().Slots[0]
		return s.Failures == 1 && strings.Contains(s.LastError, "did not come online")
	})
	if len(h.slotDirs()) != 0 {
		t.Errorf("slot folders left: %v", h.slotDirs())
	}
	h.stop()
	if left := gh.registered(); len(left) != 0 {
		t.Errorf("registrations left: %+v", left)
	}
	h.checkClean()
}

func TestTwoJobsAtOnce(t *testing.T) {
	t.Parallel()
	gh := newFakeGitHub(t)
	gh.plan("barrier2", "barrier2")
	h := newHarness(t, gh, func(c *config.Config) { c.Pools[0].Size = 2 })
	h.start()

	starts := h.waitEvents("vm-start", 2)
	for _, s := range starts[:2] {
		h.waitEvent("vm-exit", s.Name)
	}
	h.waitFor("two jobs counted", func() bool {
		st := h.status()
		return len(st.Slots) == 2 && st.Slots[0].JobsRun == 1 && st.Slots[1].JobsRun == 1
	})
	if got := len(gh.all("uvm-pull")); got != 1 {
		t.Errorf("%d pulls for one image, want 1", got)
	}
	h.stop()
	if left := gh.registered(); len(left) != 0 {
		t.Errorf("registrations left: %+v", left)
	}
	h.checkClean()
}

func TestShutdownRemovesEverything(t *testing.T) {
	t.Parallel()
	gh := newFakeGitHub(t)
	gh.plan("hang", "hang")
	h := newHarness(t, gh, func(c *config.Config) { c.Pools[0].Size = 2 })
	h.start()

	starts := h.waitEvents("vm-start", 2)
	for _, s := range starts {
		h.waitEvent("state-busy", s.Name)
	}
	h.waitFor("both VMs running", func() bool { return len(gh.runningVMs()) == 2 })
	h.stop()

	for _, s := range starts {
		if _, ok := gh.find("delete", s.Name); !ok {
			t.Errorf("registration of %s was not deleted", s.Name)
		}
		term, ok := gh.find("vm-sigterm", s.Name)
		if !ok {
			t.Errorf("VM %s was not sent SIGTERM", s.Name)
			continue
		}
		first, ok := gh.find("delete-refused", s.Name)
		if !ok {
			first, _ = gh.find("delete", s.Name)
		}
		if first.Seq > term.Seq {
			t.Errorf("VM %s was stopped before uvm-runner tried to remove its registration", s.Name)
		}
	}
	if left := gh.registered(); len(left) != 0 {
		t.Errorf("registrations left: %+v", left)
	}
	if vms := gh.runningVMs(); len(vms) != 0 {
		t.Errorf("VMs left running: %v", vms)
	}
	if d := h.slotDirs(); len(d) != 0 {
		t.Errorf("slot folders left: %v", d)
	}
	for _, s := range h.status().Slots {
		if s.State != status.Stopped || s.Failures != 0 {
			t.Errorf("slot after shutdown: %+v", s)
		}
	}
	h.checkClean()
}

func TestCleansUpLeftovers(t *testing.T) {
	t.Parallel()
	gh := newFakeGitHub(t)
	mine := gh.seedRunner("uvm-ci1-default-dead00")
	other := gh.seedRunner("uvm-ci2-default-beef00")
	gh.seedVM("uvm-ci1-default-dead00")
	gh.seedVM("someone-elses-vm")
	h := newHarness(t, gh, nil)
	if err := os.MkdirAll(filepath.Join(h.slotsDir(), "uvm-ci1-default-dead00"), 0o700); err != nil {
		t.Fatal(err)
	}
	h.start()

	start := h.waitEvent("vm-start", "")
	if _, ok := gh.runner(mine); ok {
		t.Error("leftover registration of this host was not removed")
	}
	if _, ok := gh.runner(other); !ok {
		t.Error("registration of another host was removed")
	}
	if _, ok := gh.find("uvm-rm", "uvm-ci1-default-dead00"); !ok {
		t.Error("leftover VM of this host was not removed")
	}
	if _, ok := gh.find("uvm-rm", "someone-elses-vm"); ok {
		t.Error("a VM that is not uvm-runner's was removed")
	}
	if _, err := os.Stat(filepath.Join(h.slotsDir(), "uvm-ci1-default-dead00")); !errors.Is(err, os.ErrNotExist) {
		t.Error("leftover slot folder was not removed")
	}
	h.waitEvent("vm-exit", start.Name)
	h.stop()
	h.checkClean()
}

func TestGitHubAppAuth(t *testing.T) {
	t.Parallel()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	gh := newFakeGitHub(t)
	gh.useApp("123456", &key.PublicKey)
	h := newHarness(t, gh, func(c *config.Config) {
		c.GitHub.Auth, c.GitHub.AppID = "app", "123456"
	})
	pemKey := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)})
	h.cli(string(pemKey), "credentials", "set-app-key", "--file", "-")
	if out := h.cli("", "credentials", "test"); !strings.Contains(out, "runner group 1") {
		t.Fatalf("credentials test:\n%s", out)
	}
	h.start()

	start := h.waitEvent("vm-start", "")
	h.waitEvent("vm-exit", start.Name)
	h.stop()
	if _, ok := gh.find("installation", ""); !ok {
		t.Error("the installation was not looked up")
	}
	if n := len(gh.all("access_token")); n < 1 || n > 2 {
		t.Errorf("%d installation tokens minted, want the cached one reused", n)
	}
	if left := gh.registered(); len(left) != 0 {
		t.Errorf("registrations left: %+v", left)
	}
	h.checkClean()
}

func TestShutdownWhileRegistering(t *testing.T) {
	t.Parallel()
	gh := newFakeGitHub(t)
	gh.slowJIT = 500 * time.Millisecond
	h := newHarness(t, gh, nil)
	h.start()

	h.waitEvent("register", "")
	h.stop()
	if left := gh.registered(); len(left) != 0 {
		t.Errorf("registrations left: %+v", left)
	}
	if vms := gh.all("vm-start"); len(vms) != 0 {
		t.Errorf("VMs started during shutdown: %+v", vms)
	}
	h.checkClean()
}
