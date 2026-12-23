package secrets

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestFileStore(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "secrets")
	s := &FileStore{Dir: dir}
	if _, err := s.Get(KeyToken); !errors.Is(err, ErrNotFound) {
		t.Fatalf("want ErrNotFound, got %v", err)
	}
	pem := "-----BEGIN RSA PRIVATE KEY-----\nabc\n-----END RSA PRIVATE KEY-----\n"
	if err := s.Set(KeyAppPrivateKey, pem); err != nil {
		t.Fatal(err)
	}
	got, err := s.Get(KeyAppPrivateKey)
	if err != nil || got != pem {
		t.Fatalf("got %q, %v", got, err)
	}
	st, _ := os.Stat(filepath.Join(dir, KeyAppPrivateKey))
	if st.Mode().Perm() != 0o600 {
		t.Fatalf("mode %v", st.Mode())
	}
	os.Chmod(filepath.Join(dir, KeyAppPrivateKey), 0o644)
	if _, err := s.Get(KeyAppPrivateKey); err == nil {
		t.Fatal("expected a refusal for a world-readable secret")
	}
	if err := s.Delete(KeyAppPrivateKey); err != nil {
		t.Fatal(err)
	}
	if err := s.Delete(KeyAppPrivateKey); err != nil {
		t.Fatal("second delete should be a no-op")
	}
	if err := s.Set("../x", "y"); err == nil {
		t.Fatal("path traversal accepted")
	}
}
