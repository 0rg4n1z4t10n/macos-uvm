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
	"errors"
	"fmt"
	"net/http"
	"strings"
	"sync"
	"time"
)

// TokenSource hands out a bearer token for the REST API.
type TokenSource interface {
	Token(ctx context.Context) (string, error)
}

// StaticToken is a personal access token.
type StaticToken string

func (s StaticToken) Token(context.Context) (string, error) {
	if s == "" {
		return "", errors.New("empty GitHub token")
	}
	return string(s), nil
}

// ParsePrivateKey reads a GitHub App private key in PKCS#1 or PKCS#8 PEM.
func ParsePrivateKey(b []byte) (*rsa.PrivateKey, error) {
	block, _ := pem.Decode(b)
	if block == nil {
		return nil, errors.New("the GitHub App private key is not PEM")
	}
	if k, err := x509.ParsePKCS1PrivateKey(block.Bytes); err == nil {
		return k, nil
	}
	k, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, fmt.Errorf("cannot parse the GitHub App private key: %w", err)
	}
	rk, ok := k.(*rsa.PrivateKey)
	if !ok {
		return nil, errors.New("the GitHub App private key is not an RSA key")
	}
	return rk, nil
}

// AppJWT signs the short-lived JWT a GitHub App uses to ask for installation tokens.
func AppJWT(appID string, key *rsa.PrivateKey, now time.Time) (string, error) {
	enc := base64.RawURLEncoding
	header := enc.EncodeToString([]byte(`{"alg":"RS256","typ":"JWT"}`))
	claims, _ := json.Marshal(map[string]any{
		"iat": now.Add(-60 * time.Second).Unix(), // allow for clock drift
		"exp": now.Add(9 * time.Minute).Unix(),   // GitHub allows at most 10 minutes
		"iss": appID,
	})
	signing := header + "." + enc.EncodeToString(claims)
	sum := sha256.Sum256([]byte(signing))
	sig, err := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, sum[:])
	if err != nil {
		return "", err
	}
	return signing + "." + enc.EncodeToString(sig), nil
}

// AppTokenSource mints and caches GitHub App installation tokens.
type AppTokenSource struct {
	APIURL         string
	AppID          string
	Key            *rsa.PrivateKey
	InstallationID int64
	// Owner and Repo find the installation when InstallationID is 0.
	Owner, Repo string
	HTTP        *http.Client
	Now         func() time.Time

	mu      sync.Mutex
	token   string
	expires time.Time
}

func (a *AppTokenSource) now() time.Time {
	if a.Now != nil {
		return a.Now()
	}
	return time.Now()
}

func (a *AppTokenSource) Token(ctx context.Context) (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.token != "" && a.now().Before(a.expires.Add(-5*time.Minute)) {
		return a.token, nil
	}
	jwt, err := AppJWT(a.AppID, a.Key, a.now())
	if err != nil {
		return "", err
	}
	c := &Client{APIURL: a.APIURL, HTTP: a.HTTP, Tokens: StaticToken(jwt)}
	if a.InstallationID == 0 {
		path := "/orgs/" + a.Owner + "/installation"
		if a.Repo != "" {
			path = "/repos/" + a.Owner + "/" + a.Repo + "/installation"
		}
		var inst struct {
			ID int64 `json:"id"`
		}
		if err := c.do(ctx, http.MethodGet, path, nil, &inst); err != nil {
			return "", fmt.Errorf("finding the GitHub App installation for %s: %w", strings.TrimPrefix(path, "/"), err)
		}
		a.InstallationID = inst.ID
	}
	var tok struct {
		Token     string    `json:"token"`
		ExpiresAt time.Time `json:"expires_at"`
	}
	path := fmt.Sprintf("/app/installations/%d/access_tokens", a.InstallationID)
	if err := c.do(ctx, http.MethodPost, path, struct{}{}, &tok); err != nil {
		return "", fmt.Errorf("minting an installation token: %w", err)
	}
	a.token, a.expires = tok.Token, tok.ExpiresAt
	return a.token, nil
}
