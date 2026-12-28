package main

import (
	"bufio"
	"bytes"
	"crypto/ed25519"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"golang.org/x/crypto/ssh"
)

func signer(t *testing.T) ssh.Signer {
	_, k, err := ed25519.GenerateKey(nil)
	if err != nil {
		t.Fatal(err)
	}
	s, err := ssh.NewSignerFromKey(k)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func dial(t *testing.T, auth ssh.AuthMethod, allowed ssh.PublicKey) (*ssh.Client, error) {
	host, err := hostKey(filepath.Join(t.TempDir(), "seed"))
	if err != nil {
		t.Fatal(err)
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		c, err := l.Accept()
		if err == nil {
			serve(c, allowed, host)
			c.Close()
		}
	}()
	return ssh.Dial("tcp", l.Addr().String(), &ssh.ClientConfig{User: "root", Auth: []ssh.AuthMethod{auth}, HostKeyCallback: ssh.FixedHostKey(host.PublicKey())})
}

func TestOnlyTheKeyGetsIn(t *testing.T) {
	mine := signer(t)
	if _, err := dial(t, ssh.PublicKeys(signer(t)), mine.PublicKey()); err == nil {
		t.Fatal("another key got in")
	}
	if _, err := dial(t, ssh.Password(""), mine.PublicKey()); err == nil {
		t.Fatal("an empty password got in")
	}
}

func TestCommandsAndNothingElse(t *testing.T) {
	mine := signer(t)
	c, err := dial(t, ssh.PublicKeys(mine), mine.PublicKey())
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	s, _ := c.NewSession()
	s.Stdin = strings.NewReader("some text")
	out, err := s.Output("tr a-z A-Z")
	if string(out) != "SOME TEXT" || err != nil {
		t.Fatalf("%q %v", out, err)
	}
	s, _ = c.NewSession()
	if e, ok := s.Run("exit 7").(*ssh.ExitError); !ok || e.ExitStatus() != 7 {
		t.Fatal("the exit status is lost")
	}
	if _, err := c.Dial("tcp", "127.0.0.1:1"); err == nil || !strings.Contains(err.Error(), "only commands") {
		t.Fatalf("forwarding isn't refused: %v", err)
	}
	if l, err := c.Listen("tcp", "127.0.0.1:0"); err == nil {
		l.Close()
		t.Fatal("remote forwarding isn't refused")
	}
}

// TEST_BRIDGE holds test/test_bridge.c's program and its first two arguments, one per line.
func TestThroughTheBridge(t *testing.T) {
	args := strings.Split(os.Getenv("TEST_BRIDGE"), "\n")
	if len(args) != 3 {
		t.Skip("TEST_BRIDGE isn't set")
	}
	mine := signer(t)
	p := exec.Command(args[0], args[1], args[2], strings.TrimSpace(string(ssh.MarshalAuthorizedKey(mine.PublicKey()))))
	in, _ := p.StdinPipe()
	out, _ := p.StdoutPipe()
	p.Stderr = os.Stderr
	if err := p.Start(); err != nil {
		t.Fatal(err)
	}
	defer p.Wait()
	defer in.Close()
	said := bufio.NewReader(out)
	var port int
	if _, err := fmt.Fscanf(said, "port %d\n", &port); err != nil {
		t.Fatal(err)
	}
	var host ssh.PublicKey
	for i := range 3 {
		c, err := ssh.Dial("tcp", fmt.Sprint("127.0.0.1:", port), &ssh.ClientConfig{User: "root", Auth: []ssh.AuthMethod{ssh.PublicKeys(mine)}, HostKeyCallback: func(_ string, _ net.Addr, k ssh.PublicKey) error {
			if host != nil && !bytes.Equal(host.Marshal(), k.Marshal()) {
				t.Error("the host key changed between connections")
			}
			host = k
			return nil
		}})
		if err != nil {
			t.Fatal(err)
		}
		data := bytes.Repeat([]byte("0123456789abcdef"), 1<<18)
		s, _ := c.NewSession()
		s.Stdin = bytes.NewReader(data)
		got, err := s.Output("cat")
		if err != nil || !bytes.Equal(got, data) {
			t.Fatalf("connection %d: %d of %d bytes came back, %v", i, len(got), len(data), err)
		}
		c.Close()
	}
}

func TestEachCommandIsToldTheNote(t *testing.T) {
	mine := signer(t)
	note = "nearly full"
	defer func() { note = "" }()
	c, err := dial(t, ssh.PublicKeys(mine), mine.PublicKey())
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	s, _ := c.NewSession()
	var out, bad bytes.Buffer
	s.Stdout, s.Stderr = &out, &bad
	if err := s.Run("echo done"); err != nil || out.String() != "done\n" || bad.String() != "nearly full\n" {
		t.Fatalf("%v, output %q, error %q", err, out.String(), bad.String())
	}
}
