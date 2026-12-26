// Package pool keeps each runner slot filled with a fresh VM that has
// registered with GitHub for exactly one job, and throws the VM away after.
package pool

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/config"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/github"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/status"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/vm"
)

// ShareTag is the virtio-fs tag the guest bootstrap looks for. The guest sees
// the runner config at /Volumes/My Shared Files/uvm-runner/jitconfig.
const ShareTag = "uvm-runner"

// JITFile is the name of the one-time runner config inside the share.
const JITFile = "jitconfig"

type GitHub interface {
	GenerateJIT(ctx context.Context, name string, groupID int64, labels []string, workFolder string) (*github.JITRunner, error)
	GetRunner(ctx context.Context, id int64) (*github.Runner, error)
	DeleteRunner(ctx context.Context, id int64) error
	ListRunners(ctx context.Context) ([]github.Runner, error)
}

type Supervisor struct {
	Cfg      *config.Config
	GH       GitHub
	VM       vm.Backend
	Log      *slog.Logger
	Status   *status.Recorder
	SlotsDir string
	VMLogDir string
	GroupID  int64

	PollInterval time.Duration // how often GitHub is asked about each runner (30s)
	BackoffMin   time.Duration // first wait after a failure (30s)
	BackoffMax   time.Duration // longest wait after repeated failures (5m)
	// GoneGrace is how long a VM may keep running after its runner has
	// finished and left GitHub before it is stopped (5m).
	GoneGrace  time.Duration
	KeepVMLogs int // VM logs kept per pool (50)

	mu       sync.Mutex
	lastPull map[string]time.Time
	pullLock map[string]*sync.Mutex
}

func (s *Supervisor) defaults() {
	if s.PollInterval == 0 {
		s.PollInterval = 30 * time.Second
	}
	if s.BackoffMin == 0 {
		s.BackoffMin = 30 * time.Second
	}
	if s.BackoffMax == 0 {
		s.BackoffMax = 5 * time.Minute
	}
	if s.GoneGrace == 0 {
		s.GoneGrace = 5 * time.Minute
	}
	if s.KeepVMLogs == 0 {
		s.KeepVMLogs = 50
	}
	if s.Log == nil {
		s.Log = slog.New(slog.NewTextHandler(io.Discard, nil))
	}
	if s.Status == nil {
		s.Status = status.NewRecorder("", "", s.Cfg.HostID)
	}
	s.lastPull = map[string]time.Time{}
	s.pullLock = map[string]*sync.Mutex{}
}

// Prefix starts the name of every runner and VM this host creates.
func Prefix(hostID string) string { return "uvm-" + hostID + "-" }

// Run fills every slot until ctx is cancelled, then stops all VMs and
// removes their registrations.
func (s *Supervisor) Run(ctx context.Context) error {
	s.defaults()
	if err := os.MkdirAll(s.SlotsDir, 0o700); err != nil {
		return err
	}
	if s.VMLogDir != "" {
		if err := os.MkdirAll(s.VMLogDir, 0o700); err != nil {
			return err
		}
	}
	if err := s.Cleanup(ctx); err != nil {
		s.Log.Warn("cleanup of leftovers was incomplete", "err", err)
	}
	var wg sync.WaitGroup
	for _, p := range s.Cfg.Pools {
		for i := 0; i < p.Size; i++ {
			p, key := p, fmt.Sprintf("%s/%d", p.Name, i)
			wg.Add(1)
			go func() {
				defer wg.Done()
				s.slot(ctx, p, key)
			}()
		}
	}
	wg.Wait()
	return nil
}

// Cleanup removes VMs, runner registrations and config files left behind by
// an earlier run of this host that crashed or was killed.
func (s *Supervisor) Cleanup(ctx context.Context) error {
	prefix := Prefix(s.Cfg.HostID)
	var errs []error
	if list, err := s.VM.List(ctx); err != nil {
		errs = append(errs, fmt.Errorf("listing VMs: %w", err))
	} else {
		for _, in := range list {
			if strings.HasPrefix(in.Name, prefix) {
				s.Log.Info("removing leftover VM", "vm", in.Name)
				if err := s.VM.Remove(ctx, in.Name); err != nil {
					errs = append(errs, err)
				}
			}
		}
	}
	if runners, err := s.GH.ListRunners(ctx); err != nil {
		errs = append(errs, fmt.Errorf("listing runners: %w", err))
	} else {
		for _, r := range runners {
			if strings.HasPrefix(r.Name, prefix) {
				s.Log.Info("removing leftover runner registration", "runner", r.Name, "id", r.ID)
				if err := s.GH.DeleteRunner(ctx, r.ID); err != nil {
					errs = append(errs, err)
				}
			}
		}
	}
	entries, _ := os.ReadDir(s.SlotsDir)
	for _, e := range entries {
		_ = os.RemoveAll(filepath.Join(s.SlotsDir, e.Name()))
	}
	return errors.Join(errs...)
}

func (s *Supervisor) slot(ctx context.Context, p config.Pool, key string) {
	log := s.Log.With("slot", key)
	s.Status.Update(key, func(st *status.Slot) { st.Pool, st.Image, st.State = p.Name, p.Image, status.Starting })
	wait := time.Duration(0)
	for ctx.Err() == nil {
		started := time.Now()
		err := s.cycle(ctx, p, key, log)
		if ctx.Err() != nil {
			break
		}
		if err == nil || time.Since(started) > 10*time.Minute {
			wait = 0
		}
		if err == nil {
			continue
		}
		if wait == 0 {
			wait = s.BackoffMin
		} else if wait *= 2; wait > s.BackoffMax {
			wait = s.BackoffMax
		}
		msg := err.Error()
		if vm.IsVMLimit(err) {
			msg = "macOS VM limit reached; is another VM running on this Mac? " + msg
		}
		log.Error("runner cycle failed", "err", msg, "retry_in", wait)
		s.Status.Update(key, func(st *status.Slot) {
			st.State, st.LastError, st.RunnerName, st.RunnerID = status.Backoff, msg, "", 0
			st.Failures++
		})
		select {
		case <-ctx.Done():
		case <-time.After(wait):
		}
	}
	s.Status.Update(key, func(st *status.Slot) { st.State, st.RunnerName, st.RunnerID = status.Stopped, "", 0 })
}

func (s *Supervisor) pull(ctx context.Context, p config.Pool, key string, log *slog.Logger) {
	s.mu.Lock()
	l, ok := s.pullLock[p.Image]
	if !ok {
		l = &sync.Mutex{}
		s.pullLock[p.Image] = l
	}
	s.mu.Unlock()
	l.Lock()
	defer l.Unlock()
	s.mu.Lock()
	last := s.lastPull[p.Image]
	s.mu.Unlock()
	if !last.IsZero() && time.Since(last) < p.PullInterval.Duration {
		return
	}
	s.Status.Update(key, func(st *status.Slot) { st.State = status.Pulling })
	if err := s.VM.Pull(ctx, p.Image); err != nil {
		// A local copy may still be usable; `uvm run` will say if it is not.
		log.Warn("image pull failed", "image", p.Image, "err", err)
	} else {
		log.Info("image is up to date", "image", p.Image)
	}
	s.mu.Lock()
	s.lastPull[p.Image] = time.Now()
	s.mu.Unlock()
}

func randomSuffix() string {
	b := make([]byte, 3)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// cycle runs one VM from registration to teardown.
func (s *Supervisor) cycle(ctx context.Context, p config.Pool, key string, log *slog.Logger) error {
	s.pull(ctx, p, key, log)
	if ctx.Err() != nil {
		return nil
	}

	name := Prefix(s.Cfg.HostID) + p.Name + "-" + randomSuffix()
	log = log.With("runner", name)
	s.Status.Update(key, func(st *status.Slot) {
		st.State, st.RunnerName, st.RunnerID, st.VMStartedAt = status.Starting, name, 0, time.Time{}
	})
	// A shutdown must not cut off a registration GitHub has already made.
	rctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), time.Minute)
	jit, err := s.GH.GenerateJIT(rctx, name, s.GroupID, p.Labels, p.WorkFolder)
	cancel()
	if err != nil {
		return fmt.Errorf("registering runner: %w", err)
	}
	id := jit.Runner.ID
	deregistered := false
	deregister := func() {
		if deregistered {
			return
		}
		dctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		if err := s.GH.DeleteRunner(dctx, id); err != nil {
			log.Warn("could not remove runner registration", "id", id, "err", err)
			return
		}
		deregistered = true
	}
	defer deregister()
	if ctx.Err() != nil {
		return nil
	}

	dir := filepath.Join(s.SlotsDir, name)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	jitPath := filepath.Join(dir, JITFile)
	if err := os.WriteFile(jitPath, []byte(jit.EncodedConfig), 0o600); err != nil {
		return err
	}

	vmLog := io.Discard
	if s.VMLogDir != "" {
		f, err := os.OpenFile(filepath.Join(s.VMLogDir, name+".log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
		if err == nil {
			defer f.Close()
			vmLog = f
			fmt.Fprintf(f, "%s uvm-runner: starting %s from %s for pool %s\n", time.Now().Format(time.RFC3339), name, p.Image, p.Name)
		}
		s.pruneLogs(p.Name)
	}

	spec := vm.RunSpec{
		Name: name, Image: p.Image, CPUs: p.CPUs, Memory: p.Memory, ExtraArgs: p.ExtraArgs, Command: p.Command,
		Shares: []vm.Share{{HostDir: dir, Tag: ShareTag, ReadOnly: true}},
	}
	// The VM's context is not ctx: on shutdown the registration goes first,
	// so GitHub can't hand the runner a job while its VM is being stopped.
	vmCtx, stopVM := context.WithCancel(context.Background())
	defer stopVM()
	done := make(chan error, 1)
	start := time.Now()
	go func() { done <- s.VM.Run(vmCtx, spec, vmLog) }()
	s.Status.Update(key, func(st *status.Slot) {
		st.State, st.RunnerID, st.VMStartedAt, st.LastError = status.Booting, id, start, ""
	})
	log.Info("VM started", "id", id, "image", p.Image)

	var (
		reason            string // why uvm-runner stopped the VM, if it did
		failed            bool   // whether that stop counts as a failure
		online, ranJob    bool
		idleSince, goneAt time.Time
		offlineSince      time.Time
	)
	stop := func(why string, isFailure bool) {
		if reason == "" {
			reason, failed = why, isFailure
			log.Info("stopping VM", "reason", why)
			s.Status.Update(key, func(st *status.Slot) { st.State = status.Stopping })
			stopVM()
		}
	}
	tick := time.NewTicker(s.PollInterval)
	defer tick.Stop()

	var runErr error
loop:
	for {
		select {
		case runErr = <-done:
			break loop
		case <-ctx.Done():
			deregister()
			stop("service is shutting down", false)
			runErr = <-done
			break loop
		case <-tick.C:
		}
		if reason != "" {
			continue
		}
		now := time.Now()
		if now.Sub(start) > p.MaxLifetime.Duration {
			stop(fmt.Sprintf("VM reached its maximum lifetime of %s", p.MaxLifetime), true)
			continue
		}
		if !goneAt.IsZero() {
			if now.Sub(goneAt) > s.GoneGrace {
				stop("runner finished but the VM did not power off", false)
			}
			continue
		}
		r, err := s.GH.GetRunner(ctx, id)
		switch {
		case github.IsNotFound(err):
			// GitHub removes an ephemeral runner once its job is done.
			goneAt = now
			if online {
				ranJob = true
				s.Status.Update(key, func(st *status.Slot) { st.State = status.Stopping })
			} else {
				stop("runner registration disappeared before the VM came online", true)
			}
			continue
		case err != nil:
			log.Warn("could not check runner", "err", err)
			continue
		}
		if r.Status != "online" {
			switch {
			case !online && now.Sub(start) > p.BootTimeout.Duration:
				stop(fmt.Sprintf("runner did not come online within %s", p.BootTimeout), true)
			case online:
				if offlineSince.IsZero() {
					offlineSince = now
				} else if now.Sub(offlineSince) > s.GoneGrace {
					stop("runner went offline", !ranJob)
				}
			}
			continue
		}
		offlineSince = time.Time{}
		if !online {
			online, idleSince = true, now
			// The guest has read its config; nothing else needs it.
			_ = os.Remove(jitPath)
			log.Info("runner is online", "boot", now.Sub(start).Round(time.Second))
		}
		if r.Busy {
			ranJob, idleSince = true, time.Time{}
			s.Status.Update(key, func(st *status.Slot) { st.State = status.Busy })
			continue
		}
		if idleSince.IsZero() {
			idleSince = now
		}
		s.Status.Update(key, func(st *status.Slot) { st.State = status.Idle })
		if recycle := p.RecycleIdleAfter.Duration; !ranJob && recycle > 0 && now.Sub(idleSince) > recycle {
			// Remove the registration first; only stop the VM once GitHub
			// can no longer give it a job.
			if err := s.GH.DeleteRunner(ctx, id); err != nil {
				log.Warn("could not remove idle runner for recycling", "err", err)
				continue
			}
			deregistered = true
			stop(fmt.Sprintf("replacing a runner that was idle for %s", recycle), false)
		}
	}

	if reason == "" && runErr == nil && !online {
		// A short job can come and go between two looks: its ephemeral registration is gone once the job is done.
		if _, err := s.GH.GetRunner(ctx, id); github.IsNotFound(err) {
			online, ranJob = true, true
		}
	}
	deregister()
	s.Status.Update(key, func(st *status.Slot) {
		if ranJob {
			st.JobsRun++
		}
		st.RunnerID = 0
	})
	log.Info("VM finished", "ran_job", ranJob, "lifetime", time.Since(start).Round(time.Second), "err", runErr)
	switch {
	case reason != "" && failed:
		return errors.New(reason)
	case reason != "":
		return nil
	case runErr != nil && !ranJob:
		return runErr
	case !online:
		return errors.New("VM powered off before its runner came online; check the VM log")
	}
	return nil
}

// pruneLogs keeps the newest KeepVMLogs logs of a pool.
func (s *Supervisor) pruneLogs(pool string) {
	matches, _ := filepath.Glob(filepath.Join(s.VMLogDir, Prefix(s.Cfg.HostID)+pool+"-*.log"))
	if len(matches) <= s.KeepVMLogs {
		return
	}
	type f struct {
		path string
		mod  time.Time
	}
	var fs []f
	for _, m := range matches {
		if st, err := os.Stat(m); err == nil {
			fs = append(fs, f{m, st.ModTime()})
		}
	}
	sort.Slice(fs, func(i, j int) bool { return fs[i].mod.After(fs[j].mod) })
	for _, x := range fs[min(len(fs), s.KeepVMLogs):] {
		_ = os.Remove(x.path)
	}
}
