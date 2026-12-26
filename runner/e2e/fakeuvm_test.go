package e2e

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const fakeUVMEnv = "E2E_FAKE_UVM"

type fakeVM struct {
	api     string
	name    string
	share   string
	jit     string
	sigterm chan os.Signal
	ppid    int
}

var errStopped = errors.New("stopped")

// errDeleted: the runner's registration is gone, as when uvm-runner removes it while the VM starts; a real runner exits.
var errDeleted = errors.New("registration deleted")

func fakeUVM(args []string) int {
	api := os.Getenv("E2E_API")
	if len(args) == 0 {
		return 2
	}
	switch args[0] {
	case "pull", "rm":
		var out struct {
			Code int `json:"code"`
		}
		if err := call(api, "POST", "/_test/uvm", vmReport{Args: args}, &out); err != nil {
			fmt.Fprintln(os.Stderr, err)
			return 1
		}
		return out.Code
	case "ls":
		resp, err := http.Get(api + "/_test/vms")
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			return 1
		}
		defer resp.Body.Close()
		_, _ = io.Copy(os.Stdout, resp.Body)
		return 0
	case "run":
		return fakeRun(api, args[1:])
	}
	fmt.Fprintf(os.Stderr, "fake uvm: unknown command %q\n", args[0])
	return 2
}

func call(api, method, path string, in, out any) error {
	b, _ := json.Marshal(in)
	req, err := http.NewRequest(method, api+path, bytes.NewReader(b))
	if err != nil {
		return err
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("%s %s: HTTP %d", method, path, resp.StatusCode)
	}
	if out != nil {
		return json.NewDecoder(resp.Body).Decode(out)
	}
	return nil
}

func fakeRun(api string, args []string) int {
	v := &fakeVM{api: api, sigterm: make(chan os.Signal, 1), ppid: os.Getppid()}
	signal.Notify(v.sigterm, syscall.SIGTERM)
	rm, image := false, ""
	var problems []string
	for i := 0; i < len(args); i++ {
		switch a := args[i]; a {
		case "--rm":
			rm = true
		case "--headless":
		case "--name", "--cpus", "--memory", "-v":
			if i+1 >= len(args) {
				problems = append(problems, a+" without a value")
				break
			}
			i++
			switch a {
			case "--name":
				v.name = args[i]
			case "-v":
				parts := strings.Split(args[i], ":")
				if len(parts) == 3 && parts[1] == "uvm-runner" && parts[2] == "ro" {
					v.share = parts[0]
				} else {
					problems = append(problems, "share is not uvm-runner read-only: "+args[i])
				}
			}
		case "--":
			i = len(args)
		default:
			if strings.HasPrefix(a, "-") || image != "" {
				problems = append(problems, "unexpected argument "+a)
			}
			image = a
		}
	}
	switch {
	case !rm:
		problems = append(problems, "missing --rm")
	case v.name == "":
		problems = append(problems, "missing --name")
	case v.share == "":
		problems = append(problems, "missing read-only uvm-runner share")
	case image == "":
		problems = append(problems, "missing image")
	}
	if len(problems) > 0 {
		v.report("bad-args", strings.Join(problems, "; "))
		return 64
	}
	b, err := os.ReadFile(filepath.Join(v.share, "jitconfig"))
	if err != nil {
		v.report("no-jit", err.Error())
		return 1
	}
	v.jit = string(b)

	var start struct {
		Mode string `json:"mode"`
	}
	if err := call(api, "POST", "/_test/vm", vmReport{Name: v.name, Event: "start", JIT: v.jit, Args: args}, &start); err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	code, err := v.play(start.Mode)
	if errors.Is(err, errStopped) {
		v.report("sigterm", "")
		return 0
	}
	if errors.Is(err, errDeleted) {
		v.report("deleted", "")
		return 1
	}
	if err != nil {
		v.report("error", err.Error())
		return 1
	}
	v.report("exit", strconv.Itoa(code))
	return code
}

func (v *fakeVM) report(ev, detail string) {
	_ = call(v.api, "POST", "/_test/vm", vmReport{Name: v.name, Event: ev, JIT: v.jit, Detail: detail}, nil)
}

func (v *fakeVM) state(s string) error {
	err := call(v.api, "POST", "/_test/state", map[string]string{"jit": v.jit, "state": s}, nil)
	if err != nil && strings.HasSuffix(err.Error(), "HTTP 404") {
		return errDeleted
	}
	return err
}

func (v *fakeVM) sleep(d time.Duration) error {
	select {
	case <-v.sigterm:
		return errStopped
	case <-time.After(d):
	}
	if os.Getppid() != v.ppid {
		return errors.New("uvm-runner went away")
	}
	return nil
}

func (v *fakeVM) until(cond func() (bool, error)) error {
	for {
		ok, err := cond()
		if err != nil || ok {
			return err
		}
		if err := v.sleep(10 * time.Millisecond); err != nil {
			return err
		}
	}
}

func (v *fakeVM) seen(what string) func() (bool, error) {
	return func() (bool, error) {
		var s map[string]bool
		err := call(v.api, "GET", "/_test/seen?jit="+v.jit, nil, &s)
		return s[what], err
	}
}

func (v *fakeVM) online() error {
	if err := v.sleep(50 * time.Millisecond); err != nil {
		return err
	}
	if err := v.state("online"); err != nil {
		return err
	}
	jit := filepath.Join(v.share, "jitconfig")
	deadline := time.Now().Add(10 * time.Second)
	err := v.until(func() (bool, error) {
		_, err := os.Stat(jit)
		if errors.Is(err, os.ErrNotExist) {
			return true, nil
		}
		if time.Now().After(deadline) {
			return false, errors.New("jitconfig still there after the runner came online")
		}
		return false, nil
	})
	if err == nil {
		v.report("jit-removed", "")
	}
	return err
}

func (v *fakeVM) busy() error {
	if err := v.state("busy"); err != nil {
		return err
	}
	return v.until(v.seen("busy"))
}

func (v *fakeVM) play(mode string) (int, error) {
	switch {
	case mode == "normal":
		if err := v.online(); err != nil {
			return 0, err
		}
		if err := v.busy(); err != nil {
			return 0, err
		}
		if err := v.state("gone"); err != nil {
			return 0, err
		}
		return 0, v.sleep(50 * time.Millisecond)
	case mode == "die":
		if err := v.online(); err != nil {
			return 0, err
		}
		if err := v.busy(); err != nil {
			return 0, err
		}
		return 2, nil
	case mode == "hang":
		if err := v.online(); err != nil {
			return 0, err
		}
		if err := v.busy(); err != nil {
			return 0, err
		}
		return 0, v.until(func() (bool, error) { return false, nil })
	case mode == "never":
		return 0, v.until(func() (bool, error) { return false, nil })
	case strings.HasPrefix(mode, "barrier"):
		n, _ := strconv.Atoi(strings.TrimPrefix(mode, "barrier"))
		if err := v.online(); err != nil {
			return 0, err
		}
		if err := v.busy(); err != nil {
			return 0, err
		}
		if err := v.until(func() (bool, error) {
			var m map[string]int
			err := call(v.api, "GET", "/_test/maxbusy", nil, &m)
			return m["max"] >= n, err
		}); err != nil {
			return 0, err
		}
		if err := v.state("gone"); err != nil {
			return 0, err
		}
		return 0, v.sleep(50 * time.Millisecond)
	case mode == "reject":
		return 0, errors.New("the API does not know this VM's jitconfig")
	}
	return 0, fmt.Errorf("unknown mode %q", mode)
}
