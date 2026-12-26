package vm

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

// fakeUVM writes a shell script standing in for the uvm binary.
func fakeUVM(t *testing.T, body string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "uvm")
	if err := os.WriteFile(p, []byte("#!/bin/sh\n"+body), 0o755); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestRunArgs(t *testing.T) {
	got := RunArgs(RunSpec{Name: "n", Image: "img:1", CPUs: 4, Memory: "8G",
		Shares: []Share{{HostDir: "/h", Tag: "uvm-runner", ReadOnly: true}}, ExtraArgs: []string{"--x"}})
	want := []string{"run", "--rm", "--headless", "--name", "n", "--cpus", "4", "--memory", "8G", "-v", "/h:uvm-runner:ro", "--x", "img:1"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v", got)
	}
}

func TestRunArgsWithCommand(t *testing.T) {
	got := RunArgs(RunSpec{Name: "n", Image: "img", Command: []string{"/Volumes/actions-runner/uvm-run.sh"}})
	want := []string{"run", "--rm", "--headless", "--name", "n", "img", "--", "/Volumes/actions-runner/uvm-run.sh"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v", got)
	}
}

func TestRunExitCodes(t *testing.T) {
	c := &CLI{Path: fakeUVM(t, "echo booting\necho 'uvm: error: vm-limit-reached: 2 running' >&2\nexit 75\n")}
	var log bytes.Buffer
	err := c.Run(context.Background(), RunSpec{Name: "n", Image: "i"}, &log)
	if !IsVMLimit(err) {
		t.Fatalf("want vm limit, got %v", err)
	}
	if !strings.Contains(log.String(), "booting") {
		t.Fatalf("log %q", log.String())
	}
}

func TestRunCancelSendsSIGTERM(t *testing.T) {
	marker := filepath.Join(t.TempDir(), "got-term")
	c := &CLI{Path: fakeUVM(t, "trap 'touch "+marker+"; exit 143' TERM\nwhile :; do sleep 0.05; done\n"), KillAfter: 5 * time.Second}
	ctx, cancel := context.WithCancel(context.Background())
	go func() { time.Sleep(200 * time.Millisecond); cancel() }()
	err := c.Run(ctx, RunSpec{Name: "n", Image: "i"}, &bytes.Buffer{})
	if err == nil {
		t.Fatal("expected an error after cancel")
	}
	if _, statErr := os.Stat(marker); statErr != nil {
		t.Fatal("uvm did not get SIGTERM")
	}
}

func TestListAndRemove(t *testing.T) {
	c := &CLI{Path: fakeUVM(t, `case "$1" in
ls) echo '[{"name":"uvm-h-p-abc","image":"i","state":"running","pid":5}]';;
rm) [ "$3" = gone ] && exit 3; exit 0;;
esac
`)}
	l, err := c.List(context.Background())
	if err != nil || len(l) != 1 || l[0].Name != "uvm-h-p-abc" || l[0].State != "running" {
		t.Fatalf("%v %v", l, err)
	}
	if err := c.Remove(context.Background(), "gone"); err != nil {
		t.Fatalf("not-found remove should be ok: %v", err)
	}
}

func TestRunEnvGivesANetworkCard(t *testing.T) {
	got := RunEnv([]string{"HOME=/h", "NET=0", "PATH=/bin"})
	want := []string{"HOME=/h", "PATH=/bin", "NET=user"}
	if strings.Join(got, " ") != strings.Join(want, " ") {
		t.Fatalf("RunEnv = %v, want %v", got, want)
	}
}
