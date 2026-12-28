// uvm-remote is an SSH server for one connection on its standard input and output. It lets one key in and runs commands, nothing else:
// no forwarding, no passwords. It runs inside the VM, started by the agent for each connection that comes through the tunnel, or, with a folder, on the Mac
// itself in the sandbox of src/lab.c. There each command is logged, so a shell that reads them from the connection isn't given.
//
//	uvm-remote "PUBLIC KEY" [FOLDER [NOTE]], NOTE for the standard error of each command
package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"io"
	"log"
	"net"
	"os"
	"os/exec"
	"syscall"
	"time"

	"golang.org/x/crypto/ssh"
)

const seedFile = "/private/var/run/uvm-remote.seed"

var (
	folder = "/"
	vars   = []string{"HOME=/var/root", "PATH=/Volumes/layer-1/bin:/usr/bin:/bin:/usr/sbin:/sbin"}
	shells = true
	note   string
)

type stdio struct{}

func (stdio) Read(b []byte) (int, error)       { return os.Stdin.Read(b) }
func (stdio) Write(b []byte) (int, error)      { return os.Stdout.Write(b) }
func (stdio) Close() error                     { return errors.Join(os.Stdin.Close(), os.Stdout.Close()) }
func (stdio) LocalAddr() net.Addr              { return &net.UnixAddr{Name: "vm", Net: "unix"} }
func (stdio) RemoteAddr() net.Addr             { return &net.UnixAddr{Name: "tunnel", Net: "unix"} }
func (stdio) SetDeadline(time.Time) error      { return nil }
func (stdio) SetReadDeadline(time.Time) error  { return nil }
func (stdio) SetWriteDeadline(time.Time) error { return nil }

// hostKey is the same for all connections to one VM and gone with it.
func hostKey(file string) (ssh.Signer, error) {
	seed, err := os.ReadFile(file)
	if err != nil {
		_, key, err := ed25519.GenerateKey(nil)
		if err != nil {
			return nil, err
		}
		seed = key.Seed()
		if err := os.WriteFile(file, seed, 0o600); err != nil {
			return nil, err
		}
	}
	sum := sha256.Sum256(seed)
	return ssh.NewSignerFromKey(ed25519.NewKeyFromSeed(sum[:]))
}

func run(ch ssh.Channel, line string, env []string) {
	defer ch.Close()
	if note != "" {
		io.WriteString(ch.Stderr(), note+"\n")
	}
	c := exec.Command("/bin/sh", "-c", line)
	c.Env = append(append(os.Environ(), vars...), env...)
	c.Dir = folder
	c.Stdout, c.Stderr = ch, ch.Stderr()
	c.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	c.WaitDelay = time.Second
	in, err := c.StdinPipe()
	if err == nil {
		err = c.Start()
	}
	status := uint32(127)
	if err == nil {
		go func() {
			io.Copy(in, ch)
			in.Close()
		}()
		err = c.Wait()
		status = 0
	}
	var ended *exec.ExitError
	if errors.As(err, &ended) {
		status = uint32(ended.ExitCode())
		if ended.ExitCode() < 0 {
			status = 128
		}
	}
	ch.SendRequest("exit-status", false, binary.BigEndian.AppendUint32(nil, status))
}

func session(ch ssh.Channel, asks <-chan *ssh.Request) {
	var env []string
	for r := range asks {
		var one struct{ Line string }
		var pair struct{ Name, Value string }
		switch {
		case r.Type == "env" && ssh.Unmarshal(r.Payload, &pair) == nil:
			env = append(env, pair.Name+"="+pair.Value)
			r.Reply(true, nil)
		case r.Type == "exec" && ssh.Unmarshal(r.Payload, &one) == nil:
			r.Reply(true, nil)
			log.Print(one.Line)
			go run(ch, one.Line, env)
		case r.Type == "shell" && shells:
			r.Reply(true, nil)
			log.Print("a shell")
			go run(ch, "exec /bin/sh", env)
		default:
			r.Reply(false, nil)
		}
	}
}

func serve(c net.Conn, allowed ssh.PublicKey, host ssh.Signer) error {
	conf := &ssh.ServerConfig{PublicKeyCallback: func(_ ssh.ConnMetadata, k ssh.PublicKey) (*ssh.Permissions, error) {
		if !bytes.Equal(k.Marshal(), allowed.Marshal()) {
			return nil, errors.New("not the key of this session")
		}
		return nil, nil
	}}
	conf.AddHostKey(host)
	conn, channels, asks, err := ssh.NewServerConn(c, conf)
	if err != nil {
		return err
	}
	go ssh.DiscardRequests(asks)
	for n := range channels {
		if n.ChannelType() != "session" {
			n.Reject(ssh.Prohibited, "only commands")
			continue
		}
		if ch, r, err := n.Accept(); err == nil {
			go session(ch, r)
		}
	}
	conn.Wait()
	return nil
}

func main() {
	log.SetFlags(0)
	seed := seedFile
	switch len(os.Args) {
	case 2:
	case 3, 4:
		folder, shells = os.Args[2], false
		if len(os.Args) == 4 {
			note = os.Args[3]
		}
		vars = []string{"PATH=" + folder + "/bin:/usr/bin:/bin:/usr/sbin:/sbin"}
		seed = folder + "/.uvm-remote.seed"
	default:
		log.Fatal(`usage: uvm-remote "PUBLIC KEY" [FOLDER [NOTE]]`)
	}
	allowed, _, _, _, err := ssh.ParseAuthorizedKey([]byte(os.Args[1]))
	if err != nil {
		log.Fatal("the public key can't be read: ", err)
	}
	host, err := hostKey(seed)
	if err != nil {
		log.Fatal(err)
	}
	if err := serve(stdio{}, allowed, host); err != nil {
		log.Fatal(err)
	}
}
