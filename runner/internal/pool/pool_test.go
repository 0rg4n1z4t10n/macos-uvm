package pool

import (
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/config"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/github"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/status"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/vm"
)

type fakeGH struct {
	mu      sync.Mutex
	next    int64
	runners map[int64]*github.Runner
	deleted []int64
	labels  [][]string
}

func newGH() *fakeGH { return &fakeGH{next: 100, runners: map[int64]*github.Runner{}} }

func (g *fakeGH) GenerateJIT(_ context.Context, name string, _ int64, labels []string, _ string) (*github.JITRunner, error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.next++
	r := &github.Runner{ID: g.next, Name: name, Status: "offline"}
	g.runners[r.ID] = r
	g.labels = append(g.labels, labels)
	return &github.JITRunner{Runner: *r, EncodedConfig: "secret-" + name}, nil
}

func (g *fakeGH) GetRunner(_ context.Context, id int64) (*github.Runner, error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	r, ok := g.runners[id]
	if !ok {
		return nil, &github.APIError{Status: 404, Message: "Not Found"}
	}
	c := *r
	return &c, nil
}

func (g *fakeGH) DeleteRunner(_ context.Context, id int64) error {
	g.mu.Lock()
	defer g.mu.Unlock()
	delete(g.runners, id)
	g.deleted = append(g.deleted, id)
	return nil
}

func (g *fakeGH) ListRunners(context.Context) ([]github.Runner, error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	var out []github.Runner
	for _, r := range g.runners {
		out = append(out, *r)
	}
	return out, nil
}

func (g *fakeGH) set(name string, f func(*github.Runner)) {
	g.mu.Lock()
	defer g.mu.Unlock()
	for _, r := range g.runners {
		if r.Name == name {
			f(r)
		}
	}
}

func (g *fakeGH) remove(name string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	for id, r := range g.runners {
		if r.Name == name {
			delete(g.runners, id)
		}
	}
}

// fakeVM runs a scenario per VM in place of booting one.
type fakeVM struct {
	mu        sync.Mutex
	runs      []vm.RunSpec
	pulls     int
	leftovers []vm.Instance
	removed   []string
	scenario  func(ctx context.Context, spec vm.RunSpec) error
}

func (f *fakeVM) Pull(context.Context, string) error {
	f.mu.Lock()
	f.pulls++
	f.mu.Unlock()
	return nil
}

func (f *fakeVM) Run(ctx context.Context, spec vm.RunSpec, _ io.Writer) error {
	f.mu.Lock()
	f.runs = append(f.runs, spec)
	f.mu.Unlock()
	return f.scenario(ctx, spec)
}

func (f *fakeVM) Remove(_ context.Context, name string) error {
	f.mu.Lock()
	f.removed = append(f.removed, name)
	f.mu.Unlock()
	return nil
}

func (f *fakeVM) List(context.Context) ([]vm.Instance, error) { return f.leftovers, nil }

func (f *fakeVM) runCount() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.runs)
}

func testConfig(t *testing.T, size int, edit func(*config.Pool)) *config.Config {
	t.Helper()
	c := &config.Config{
		GitHub: config.GitHub{Org: "acme", Auth: "token"},
		HostID: "mini",
		Pools:  []config.Pool{{Name: "default", Image: "ghcr.io/acme/macos:15", Size: size, Labels: []string{"macos-uvm"}}},
	}
	c.ApplyDefaults()
	if edit != nil {
		edit(&c.Pools[0])
	}
	if err := c.Validate(); err != nil {
		t.Fatal(err)
	}
	return c
}

func newSupervisor(t *testing.T, c *config.Config, gh *fakeGH, v *fakeVM) *Supervisor {
	dir := t.TempDir()
	return &Supervisor{
		Cfg: c, GH: gh, VM: v, SlotsDir: filepath.Join(dir, "slots"), VMLogDir: filepath.Join(dir, "logs"),
		Status:       status.NewRecorder(filepath.Join(dir, "status.json"), "test", c.HostID),
		GroupID:      1,
		PollInterval: 10 * time.Millisecond, BackoffMin: 10 * time.Millisecond, BackoffMax: 20 * time.Millisecond,
		GoneGrace: 200 * time.Millisecond,
	}
}

func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !cond() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for %s", what)
		}
		time.Sleep(5 * time.Millisecond)
	}
}

// A normal job: the guest reads its config, comes online, runs a job, GitHub
// drops the ephemeral runner and the guest powers off.
func TestJobLifecycle(t *testing.T) {
	gh, v := newGH(), &fakeVM{}
	sawSecret, jitGoneWhileBusy := true, true
	var mu sync.Mutex
	v.scenario = func(ctx context.Context, spec vm.RunSpec) error {
		share := spec.Shares[0]
		if share.Tag != ShareTag || !share.ReadOnly {
			t.Errorf("share %+v", share)
		}
		b, err := os.ReadFile(filepath.Join(share.HostDir, JITFile))
		mu.Lock()
		sawSecret = sawSecret && err == nil && string(b) == "secret-"+spec.Name
		mu.Unlock()
		gh.set(spec.Name, func(r *github.Runner) { r.Status = "online" })
		gone := false
		for deadline := time.Now().Add(2 * time.Second); !gone && ctx.Err() == nil && time.Now().Before(deadline); {
			time.Sleep(5 * time.Millisecond)
			_, err = os.Stat(filepath.Join(share.HostDir, JITFile))
			gone = os.IsNotExist(err)
		}
		mu.Lock()
		if ctx.Err() == nil { // runs cut short by shutdown are never polled
			jitGoneWhileBusy = jitGoneWhileBusy && gone
		}
		mu.Unlock()
		gh.set(spec.Name, func(r *github.Runner) { r.Busy = true })
		time.Sleep(40 * time.Millisecond)
		gh.remove(spec.Name)
		time.Sleep(20 * time.Millisecond)
		return nil
	}
	c := testConfig(t, 2, nil)
	s := newSupervisor(t, c, gh, v)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { s.Run(ctx); close(done) }()

	waitFor(t, "four finished jobs across two slots", func() bool {
		return s.Status.Get("default/0").JobsRun+s.Status.Get("default/1").JobsRun >= 4
	})
	cancel()
	<-done

	mu.Lock()
	defer mu.Unlock()
	if !sawSecret {
		t.Error("guest could not read its JIT config")
	}
	if !jitGoneWhileBusy {
		t.Error("JIT config was not removed once the runner was online")
	}
	st, _ := status.Read(s.Status.Path)
	jobs := 0
	for _, sl := range st.Slots {
		jobs += sl.JobsRun
		if sl.State != status.Stopped {
			t.Errorf("slot %s ended %s", sl.Key, sl.State)
		}
	}
	if jobs < 4 {
		t.Errorf("counted %d jobs", jobs)
	}
	if v.pulls != 1 {
		t.Errorf("pulled %d times, want once per interval", v.pulls)
	}
	entries, _ := os.ReadDir(s.SlotsDir)
	if len(entries) != 0 {
		t.Errorf("slot dirs left behind: %v", entries)
	}
	if len(gh.runners) != 0 {
		t.Errorf("registrations left behind: %v", gh.runners)
	}
	for _, spec := range v.runs {
		if !strings.HasPrefix(spec.Name, "uvm-mini-default-") {
			t.Errorf("bad name %s", spec.Name)
		}
	}
}

// A job that starts and ends between two looks at GitHub still counts as run, not as a VM that never came online.
func TestJobBetweenTwoLooks(t *testing.T) {
	gh, v := newGH(), &fakeVM{}
	v.scenario = func(ctx context.Context, spec vm.RunSpec) error {
		gh.remove(spec.Name)
		return nil
	}
	c := testConfig(t, 1, nil)
	s := newSupervisor(t, c, gh, v)
	s.PollInterval = time.Hour
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { s.Run(ctx); close(done) }()
	waitFor(t, "two finished jobs", func() bool { return s.Status.Get("default/0").JobsRun >= 2 })
	cancel()
	<-done
	if sl := s.Status.Get("default/0"); sl.Failures != 0 {
		t.Errorf("%d failures (%s)", sl.Failures, sl.LastError)
	}
}

// A VM that never comes online is stopped at the boot timeout, its
// registration removed, and the slot backs off before trying again.
func TestBootTimeout(t *testing.T) {
	gh, v := newGH(), &fakeVM{}
	v.scenario = func(ctx context.Context, spec vm.RunSpec) error {
		<-ctx.Done()
		return ctx.Err()
	}
	c := testConfig(t, 1, func(p *config.Pool) { p.BootTimeout.Duration = 50 * time.Millisecond })
	s := newSupervisor(t, c, gh, v)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { s.Run(ctx); close(done) }()
	waitFor(t, "a retry", func() bool { return v.runCount() >= 2 })
	waitFor(t, "a recorded failure", func() bool {
		sl := s.Status.Get("default/0")
		return sl.Failures >= 1 && strings.Contains(sl.LastError, "did not come online")
	})
	cancel()
	<-done
	gh.mu.Lock()
	defer gh.mu.Unlock()
	if len(gh.runners) != 0 {
		t.Errorf("registrations left behind: %v", gh.runners)
	}
}

// An idle runner is deregistered before its VM is stopped and replaced.
func TestRecycleIdle(t *testing.T) {
	gh, v := newGH(), &fakeVM{}
	var order []string
	var mu sync.Mutex
	v.scenario = func(ctx context.Context, spec vm.RunSpec) error {
		gh.set(spec.Name, func(r *github.Runner) { r.Status = "online" })
		<-ctx.Done()
		_, err := gh.GetRunner(context.Background(), 0)
		_ = err
		gh.mu.Lock()
		registered := false
		for _, r := range gh.runners {
			if r.Name == spec.Name {
				registered = true
			}
		}
		gh.mu.Unlock()
		mu.Lock()
		order = append(order, map[bool]string{true: "still-registered", false: "deregistered-first"}[registered])
		mu.Unlock()
		return nil
	}
	c := testConfig(t, 1, func(p *config.Pool) { p.RecycleIdleAfter = &config.Duration{Duration: 50 * time.Millisecond} })
	s := newSupervisor(t, c, gh, v)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { s.Run(ctx); close(done) }()
	waitFor(t, "a recycled runner", func() bool { return v.runCount() >= 2 })
	cancel()
	<-done
	mu.Lock()
	defer mu.Unlock()
	for _, o := range order {
		if o != "deregistered-first" {
			t.Fatalf("VM stopped while still registered: %v", order)
		}
	}
	if s.Status.Get("default/0").Failures != 0 {
		t.Error("recycling counted as a failure")
	}
}

// On startup, VMs and registrations from this host are removed, others kept.
func TestCleanupOnlyTouchesThisHost(t *testing.T) {
	gh, v := newGH(), &fakeVM{}
	gh.runners[1] = &github.Runner{ID: 1, Name: "uvm-mini-default-aaaaaa"}
	gh.runners[2] = &github.Runner{ID: 2, Name: "uvm-other-default-bbbbbb"}
	gh.runners[3] = &github.Runner{ID: 3, Name: "someone-elses-runner"}
	v.leftovers = []vm.Instance{{Name: "uvm-mini-default-aaaaaa"}, {Name: "my-dev-vm"}}
	c := testConfig(t, 1, nil)
	s := newSupervisor(t, c, gh, v)
	s.defaults()
	os.MkdirAll(filepath.Join(s.SlotsDir, "uvm-mini-default-aaaaaa"), 0o700)
	if err := s.Cleanup(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(v.removed) != 1 || v.removed[0] != "uvm-mini-default-aaaaaa" {
		t.Errorf("removed VMs %v", v.removed)
	}
	if _, ok := gh.runners[1]; ok {
		t.Error("own leftover runner kept")
	}
	if len(gh.runners) != 2 {
		t.Errorf("other runners touched: %v", gh.runners)
	}
	if e, _ := os.ReadDir(s.SlotsDir); len(e) != 0 {
		t.Error("slot dir kept")
	}
}

// The VM limit error is reported clearly and retried.
func TestVMLimitBacksOff(t *testing.T) {
	gh, v := newGH(), &fakeVM{}
	v.scenario = func(context.Context, vm.RunSpec) error {
		return &vm.ExitError{Cmd: "run", Code: vm.ExitVMLimit, Stderr: "uvm: error: vm-limit-reached: 2 VMs"}
	}
	s := newSupervisor(t, testConfig(t, 1, nil), gh, v)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { s.Run(ctx); close(done) }()
	waitFor(t, "a VM limit error", func() bool {
		return strings.Contains(s.Status.Get("default/0").LastError, "VM limit")
	})
	cancel()
	<-done
	if errors.Is(ctx.Err(), context.Canceled) && len(gh.runners) != 0 {
		t.Errorf("registrations left behind after VM limit: %v", gh.runners)
	}
}
