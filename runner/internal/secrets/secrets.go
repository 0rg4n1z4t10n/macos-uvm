// Package secrets stores uvm-runner's GitHub credentials, in the macOS login
// keychain by default or in 0600 files under the runner's own directory.
package secrets

import (
	"bytes"
	"encoding/base64"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
)

const (
	KeyAppPrivateKey = "github-app-private-key"
	KeyToken         = "github-token"

	// KeychainService is the service name of every keychain item uvm-runner writes.
	KeychainService = "dev.0rg4n1z4t10n.macos-uvm.runner"
)

var ErrNotFound = errors.New("secret not found")

var keyRE = regexp.MustCompile(`^[a-z0-9-]+$`)

type Store interface {
	Get(key string) (string, error)
	Set(key, value string) error
	Delete(key string) error
	Describe() string
}

// Open returns the store named in the configuration ("" picks the platform default).
func Open(kind, fileDir string) (Store, error) {
	if kind == "" {
		kind = "file"
		if runtime.GOOS == "darwin" {
			kind = "keychain"
		}
	}
	switch kind {
	case "keychain":
		if runtime.GOOS != "darwin" {
			return nil, errors.New("the keychain store only works on macOS; set credentialStore to \"file\"")
		}
		return &Keychain{Service: KeychainService, Security: "/usr/bin/security"}, nil
	case "file":
		return &FileStore{Dir: fileDir}, nil
	}
	return nil, fmt.Errorf("unknown credential store %q", kind)
}

func checkKey(k string) error {
	if !keyRE.MatchString(k) {
		return fmt.Errorf("invalid secret name %q", k)
	}
	return nil
}

// FileStore keeps one file per secret, readable only by the owner.
type FileStore struct{ Dir string }

func (f *FileStore) Describe() string { return "files in " + f.Dir }

func (f *FileStore) Get(key string) (string, error) {
	if err := checkKey(key); err != nil {
		return "", err
	}
	p := filepath.Join(f.Dir, key)
	st, err := os.Stat(p)
	if errors.Is(err, os.ErrNotExist) {
		return "", ErrNotFound
	}
	if err != nil {
		return "", err
	}
	if st.Mode().Perm()&0o077 != 0 {
		return "", fmt.Errorf("%s is readable by other users; run chmod 600 on it", p)
	}
	b, err := os.ReadFile(p)
	return string(b), err
}

func (f *FileStore) Set(key, value string) error {
	if err := checkKey(key); err != nil {
		return err
	}
	if err := os.MkdirAll(f.Dir, 0o700); err != nil {
		return err
	}
	if err := os.Chmod(f.Dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(f.Dir, "."+key+".*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err := tmp.WriteString(value); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), filepath.Join(f.Dir, key))
}

func (f *FileStore) Delete(key string) error {
	if err := checkKey(key); err != nil {
		return err
	}
	err := os.Remove(filepath.Join(f.Dir, key))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	return err
}

// Keychain stores secrets as generic passwords in the user's default
// (login) keychain through /usr/bin/security. Values are base64 encoded so
// multi-line PEM keys survive, and they are written through the tool's
// interactive mode on stdin so they never appear in a process list.
type Keychain struct {
	Service  string
	Security string
}

func (k *Keychain) Describe() string { return "the login keychain (service " + k.Service + ")" }

func (k *Keychain) Get(key string) (string, error) {
	if err := checkKey(key); err != nil {
		return "", err
	}
	var out, stderr bytes.Buffer
	cmd := exec.Command(k.Security, "find-generic-password", "-s", k.Service, "-a", key, "-w")
	cmd.Stdout, cmd.Stderr = &out, &stderr
	if err := cmd.Run(); err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) && ee.ExitCode() == 44 {
			return "", ErrNotFound
		}
		return "", fmt.Errorf("keychain read failed: %v: %s", err, strings.TrimSpace(stderr.String()))
	}
	v, err := base64.StdEncoding.DecodeString(strings.TrimSpace(out.String()))
	if err != nil {
		return "", fmt.Errorf("keychain item %s was not written by uvm-runner", key)
	}
	return string(v), nil
}

func (k *Keychain) Set(key, value string) error {
	if err := checkKey(key); err != nil {
		return err
	}
	enc := base64.StdEncoding.EncodeToString([]byte(value))
	script := fmt.Sprintf("add-generic-password -U -s %s -a %s -l %s -w %s\n",
		k.Service, key, k.Service+"."+key, enc)
	var stderr bytes.Buffer
	cmd := exec.Command(k.Security, "-i")
	cmd.Stdin = strings.NewReader(script)
	cmd.Stderr = &stderr
	cmd.Stdout = &stderr
	if err := cmd.Run(); err != nil || strings.Contains(stderr.String(), "error") {
		return fmt.Errorf("keychain write failed: %v %s", err, strings.TrimSpace(stderr.String()))
	}
	return nil
}

func (k *Keychain) Delete(key string) error {
	if err := checkKey(key); err != nil {
		return err
	}
	cmd := exec.Command(k.Security, "delete-generic-password", "-s", k.Service, "-a", key)
	if err := cmd.Run(); err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) && ee.ExitCode() == 44 {
			return nil
		}
		return fmt.Errorf("keychain delete failed: %w", err)
	}
	return nil
}
