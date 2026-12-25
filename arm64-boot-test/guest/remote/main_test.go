package main

import (
	"crypto/ed25519"
	"net"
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
