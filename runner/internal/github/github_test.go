package github

import (
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func testKey(t *testing.T) (*rsa.PrivateKey, []byte) {
	t.Helper()
	k, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	b := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(k)})
	return k, b
}

func TestParsePKCS8(t *testing.T) {
	k, _ := testKey(t)
	der, _ := x509.MarshalPKCS8PrivateKey(k)
	got, err := ParsePrivateKey(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}))
	if err != nil || !got.Equal(k) {
		t.Fatalf("PKCS8 parse: %v", err)
	}
	if _, err := ParsePrivateKey([]byte("nope")); err == nil {
		t.Fatal("garbage accepted")
	}
}

func TestAppJWTVerifies(t *testing.T) {
	k, _ := testKey(t)
	now := time.Unix(1_800_000_000, 0)
	jwt, err := AppJWT("12345", k, now)
	if err != nil {
		t.Fatal(err)
	}
	parts := strings.Split(jwt, ".")
	if len(parts) != 3 {
		t.Fatal("not a JWT")
	}
	sig, _ := base64.RawURLEncoding.DecodeString(parts[2])
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if err := rsa.VerifyPKCS1v15(&k.PublicKey, crypto.SHA256, sum[:], sig); err != nil {
		t.Fatal(err)
	}
	raw, _ := base64.RawURLEncoding.DecodeString(parts[1])
	var claims map[string]any
	json.Unmarshal(raw, &claims)
	if claims["iss"] != "12345" || int64(claims["iat"].(float64)) != now.Unix()-60 || int64(claims["exp"].(float64)) != now.Unix()+540 {
		t.Fatalf("claims %v", claims)
	}
}

func TestAppTokenSourceDiscoversAndCaches(t *testing.T) {
	k, _ := testKey(t)
	var mints atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		auth := r.Header.Get("Authorization")
		switch {
		case r.Method == "GET" && r.URL.Path == "/orgs/acme/installation":
			if strings.Count(auth, ".") != 2 {
				t.Errorf("installation lookup must use the JWT, got %q", auth)
			}
			io.WriteString(w, `{"id": 77}`)
		case r.Method == "POST" && r.URL.Path == "/app/installations/77/access_tokens":
			mints.Add(1)
			w.WriteHeader(201)
			io.WriteString(w, `{"token":"ghs_abc","expires_at":"`+time.Now().Add(time.Hour).Format(time.RFC3339)+`"}`)
		default:
			t.Errorf("unexpected %s %s", r.Method, r.URL.Path)
			w.WriteHeader(500)
		}
	}))
	defer srv.Close()
	ts := &AppTokenSource{APIURL: srv.URL, AppID: "1", Key: k, Owner: "acme"}
	for i := 0; i < 3; i++ {
		tok, err := ts.Token(context.Background())
		if err != nil || tok != "ghs_abc" {
			t.Fatalf("token %q %v", tok, err)
		}
	}
	if mints.Load() != 1 {
		t.Fatalf("minted %d times, want 1", mints.Load())
	}
}

func TestClientJITAndDelete(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer pat" || r.Header.Get("X-GitHub-Api-Version") == "" {
			t.Errorf("bad headers %v", r.Header)
		}
		switch {
		case r.Method == "POST" && r.URL.Path == "/repos/o/r/actions/runners/generate-jitconfig":
			var in map[string]any
			json.NewDecoder(r.Body).Decode(&in)
			if in["name"] != "uvm-h-p-1" || in["runner_group_id"].(float64) != 1 || in["work_folder"] != "_work" {
				t.Errorf("body %v", in)
			}
			w.WriteHeader(201)
			io.WriteString(w, `{"runner":{"id":9,"name":"uvm-h-p-1"},"encoded_jit_config":"Zm9v"}`)
		case r.Method == "DELETE" && r.URL.Path == "/repos/o/r/actions/runners/9":
			w.WriteHeader(404)
			io.WriteString(w, `{"message":"Not Found"}`)
		case r.Method == "GET" && r.URL.Path == "/repos/o/r/actions/runners/10":
			w.WriteHeader(403)
			io.WriteString(w, `{"message":"Resource not accessible by integration"}`)
		default:
			t.Errorf("unexpected %s %s", r.Method, r.URL)
		}
	}))
	defer srv.Close()
	c := &Client{APIURL: srv.URL, Owner: "o", Repo: "r", Tokens: StaticToken("pat")}
	ctx := context.Background()
	j, err := c.GenerateJIT(ctx, "uvm-h-p-1", 1, []string{"macos-uvm"}, "_work")
	if err != nil || j.Runner.ID != 9 || j.EncodedConfig != "Zm9v" {
		t.Fatalf("%+v %v", j, err)
	}
	if err := c.DeleteRunner(ctx, 9); err != nil {
		t.Fatalf("404 delete should be ok: %v", err)
	}
	_, err = c.GetRunner(ctx, 10)
	if err == nil || !strings.Contains(err.Error(), "not accessible") || IsNotFound(err) {
		t.Fatalf("want 403 APIError, got %v", err)
	}
}

func TestRunnerGroupAndPagination(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/orgs/o/actions/runner-groups":
			io.WriteString(w, `{"total_count":2,"runner_groups":[{"id":1,"name":"Default"},{"id":4,"name":"macOS VMs"}]}`)
		case "/orgs/o/actions/runners":
			page := r.URL.Query().Get("page")
			var rs []string
			n := 100
			if page == "2" {
				n = 5
			}
			for i := 0; i < n; i++ {
				rs = append(rs, `{"id":1,"name":"x"}`)
			}
			io.WriteString(w, `{"total_count":105,"runners":[`+strings.Join(rs, ",")+`]}`)
		}
	}))
	defer srv.Close()
	c := &Client{APIURL: srv.URL, Owner: "o", Tokens: StaticToken("t")}
	id, err := c.RunnerGroupID(context.Background(), "macos vms")
	if err != nil || id != 4 {
		t.Fatalf("group %d %v", id, err)
	}
	if _, err := c.RunnerGroupID(context.Background(), "missing"); err == nil {
		t.Fatal("missing group accepted")
	}
	rs, err := c.ListRunners(context.Background())
	if err != nil || len(rs) != 105 {
		t.Fatalf("listed %d %v", len(rs), err)
	}
}
