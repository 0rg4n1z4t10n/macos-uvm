// Package vm drives the uvm command line tool. uvm-runner never links the VM
// code; it starts `uvm run` as a child process, one per VM.
package vm

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

// Exit codes from uvm's contract.
const (
	ExitNotFound = 3
	ExitNameUsed = 4
	ExitVMLimit  = 75
)

// Share is a host directory given to the guest as a virtio-fs share.
type Share struct {
	HostDir  string
	Tag      string
	ReadOnly bool
}

type RunSpec struct {
	Name      string
	Image     string
	CPUs      int
	Memory    string
	Shares    []Share
	ExtraArgs []string
	Command   []string
}

// Instance is one row of `uvm ls --format json`.
type Instance struct {
	Name  string `json:"name"`
	Image string `json:"image"`
	State string `json:"state"`
	PID   int    `json:"pid"`
}

// ExitError carries uvm's exit code and the end of its stderr.
type ExitError struct {
	Cmd    string
	Code   int
	Stderr string
}

func (e *ExitError) Error() string {
	msg := strings.TrimSpace(e.Stderr)
	if i := strings.LastIndexByte(msg, '\n'); i >= 0 {
		msg = msg[i+1:]
	}
	return fmt.Sprintf("uvm %s exited %d: %s", e.Cmd, e.Code, msg)
}

// IsVMLimit reports whether uvm refused to boot because macOS's VM limit is reached.
func IsVMLimit(err error) bool {
	var ee *ExitError
	return errors.As(err, &ee) && (ee.Code == ExitVMLimit || strings.Contains(ee.Stderr, "vm-limit-reached"))
}

type Backend interface {
	Pull(ctx context.Context, image string) error
	// Run boots a fresh clone and blocks until the guest powers off. When ctx
	// is cancelled it stops the VM, waits for uvm to clean up and returns.
	Run(ctx context.Context, spec RunSpec, log io.Writer) error
	Remove(ctx context.Context, name string) error
	List(ctx context.Context) ([]Instance, error)
}

// CLI is the Backend backed by the uvm binary.
type CLI struct {
	Path string
	// KillAfter is how long uvm gets to stop the VM after SIGTERM before it is
	// killed. uvm itself forces the VM off after 30 s.
	KillAfter time.Duration
}

// FindUVM returns the configured path, /usr/local/bin/uvm, or uvm on PATH.
func FindUVM(configured string) (string, error) {
	if configured != "" {
		return configured, nil
	}
	if _, err := os.Stat("/usr/local/bin/uvm"); err == nil {
		return "/usr/local/bin/uvm", nil
	}
	p, err := exec.LookPath("uvm")
	if err != nil {
		return "", errors.New("cannot find the uvm tool; install the macos-uvm package or set uvmPath")
	}
	return p, nil
}

// RunEnv is the environment of `uvm run`: a runner VM reaches GitHub through gvproxy, as the user (NET=user).
func RunEnv(env []string) []string {
	out := make([]string, 0, len(env)+1)
	for _, e := range env {
		if !strings.HasPrefix(e, "NET=") {
			out = append(out, e)
		}
	}
	return append(out, "NET=user")
}

// RunArgs is the `uvm run` command line for spec.
func RunArgs(spec RunSpec) []string {
	args := []string{"run", "--rm", "--headless", "--name", spec.Name}
	if spec.CPUs > 0 {
		args = append(args, "--cpus", strconv.Itoa(spec.CPUs))
	}
	if spec.Memory != "" {
		args = append(args, "--memory", spec.Memory)
	}
	for _, s := range spec.Shares {
		v := s.HostDir + ":" + s.Tag
		if s.ReadOnly {
			v += ":ro"
		}
		args = append(args, "-v", v)
	}
	args = append(args, spec.ExtraArgs...)
	args = append(args, spec.Image)
	if len(spec.Command) > 0 {
		args = append(append(args, "--"), spec.Command...)
	}
	return args
}

func (c *CLI) output(ctx context.Context, args ...string) ([]byte, error) {
	var out, stderr bytes.Buffer
	cmd := exec.CommandContext(ctx, c.Path, args...)
	cmd.Stdout, cmd.Stderr = &out, &stderr
	if err := cmd.Run(); err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) {
			return nil, &ExitError{Cmd: args[0], Code: ee.ExitCode(), Stderr: stderr.String()}
		}
		return nil, err
	}
	return out.Bytes(), nil
}

func (c *CLI) Pull(ctx context.Context, image string) error {
	_, err := c.output(ctx, "pull", image)
	return err
}

func (c *CLI) Remove(ctx context.Context, name string) error {
	_, err := c.output(ctx, "rm", "-f", name)
	var ee *ExitError
	if errors.As(err, &ee) && ee.Code == ExitNotFound {
		return nil
	}
	return err
}

func (c *CLI) List(ctx context.Context) ([]Instance, error) {
	out, err := c.output(ctx, "ls", "--all", "--format", "json")
	if err != nil {
		return nil, err
	}
	var list []Instance
	if len(bytes.TrimSpace(out)) == 0 {
		return nil, nil
	}
	if err := json.Unmarshal(out, &list); err != nil {
		return nil, fmt.Errorf("uvm ls returned unexpected output: %w", err)
	}
	return list, nil
}

func (c *CLI) Run(ctx context.Context, spec RunSpec, log io.Writer) error {
	var tail tailBuffer
	out := &syncWriter{w: log}
	cmd := exec.Command(c.Path, RunArgs(spec)...)
	cmd.Env = RunEnv(os.Environ())
	cmd.Stdout = out
	cmd.Stderr = io.MultiWriter(out, &tail)
	if err := cmd.Start(); err != nil {
		return err
	}
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()

	var err error
	select {
	case err = <-done:
	case <-ctx.Done():
		_ = cmd.Process.Signal(syscall.SIGTERM)
		killAfter := c.KillAfter
		if killAfter == 0 {
			killAfter = 60 * time.Second
		}
		select {
		case err = <-done:
		case <-time.After(killAfter):
			_ = cmd.Process.Kill()
			err = <-done
			// uvm was killed before it could clean up; remove what it left.
			rmCtx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
			_ = c.Remove(rmCtx, spec.Name)
			cancel()
		}
		if err == nil {
			return ctx.Err()
		}
		return fmt.Errorf("stopped: %w", ctx.Err())
	}
	if err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) {
			return &ExitError{Cmd: "run", Code: ee.ExitCode(), Stderr: tail.String()}
		}
		return err
	}
	return nil
}

// syncWriter serialises writes from uvm's stdout and stderr.
type syncWriter struct {
	mu sync.Mutex
	w  io.Writer
}

func (s *syncWriter) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.w.Write(p)
}

// tailBuffer keeps the last few KB written to it.
type tailBuffer struct{ b []byte }

func (t *tailBuffer) Write(p []byte) (int, error) {
	t.b = append(t.b, p...)
	if len(t.b) > 8192 {
		t.b = t.b[len(t.b)-8192:]
	}
	return len(p), nil
}

func (t *tailBuffer) String() string { return string(t.b) }
