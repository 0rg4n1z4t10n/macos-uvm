// Package config loads and validates uvm-runner's JSON configuration.
package config

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

// MacOSVMLimit is the number of macOS guests macOS lets one host run at once.
const MacOSVMLimit = 2

// Duration is a time.Duration written as a Go duration string ("6h", "90s").
type Duration struct{ time.Duration }

func (d Duration) MarshalJSON() ([]byte, error) { return json.Marshal(d.String()) }

func (d *Duration) UnmarshalJSON(b []byte) error {
	var s string
	if err := json.Unmarshal(b, &s); err != nil {
		return fmt.Errorf("duration must be a string like \"6h\": %w", err)
	}
	if s == "" || s == "0" {
		d.Duration = 0
		return nil
	}
	v, err := time.ParseDuration(s)
	if err != nil {
		return err
	}
	d.Duration = v
	return nil
}

// Config is the whole configuration file.
type Config struct {
	GitHub GitHub `json:"github"`
	// MaxVMs caps how many VMs run at once across all pools (1 or 2).
	MaxVMs int `json:"maxVMs,omitempty"`
	// UVMPath is the VM tool binary. Default: /usr/local/bin/uvm, then PATH.
	UVMPath string `json:"uvmPath,omitempty"`
	// CredentialStore is "keychain" (default on macOS) or "file".
	CredentialStore string `json:"credentialStore,omitempty"`
	// HostID is put in every runner and VM name so several hosts can share an
	// organization without touching each other's runners. Default: hostname.
	HostID string `json:"hostID,omitempty"`
	Pools  []Pool `json:"pools"`
}

// GitHub says where runners register and how uvm-runner authenticates.
type GitHub struct {
	APIURL string `json:"apiURL,omitempty"`
	// Exactly one of Org or Repo ("owner/name").
	Org  string `json:"org,omitempty"`
	Repo string `json:"repo,omitempty"`
	// RunnerGroup is an organization runner group's name (default "Default").
	RunnerGroup string `json:"runnerGroup,omitempty"`
	// Auth is "app" (GitHub App, recommended) or "token" (personal access token).
	Auth string `json:"auth"`
	// AppID is the GitHub App's ID or client ID.
	AppID string `json:"appID,omitempty"`
	// InstallationID is optional; it is looked up from Org or Repo when 0.
	InstallationID int64 `json:"installationID,omitempty"`
}

// Pool is a set of identical runners built from one image.
type Pool struct {
	Name       string   `json:"name"`
	Image      string   `json:"image"`
	Size       int      `json:"size"`
	Labels     []string `json:"labels,omitempty"`
	CPUs       int      `json:"cpus,omitempty"`
	Memory     string   `json:"memory,omitempty"`
	ExtraArgs  []string `json:"extraArgs,omitempty"`
	WorkFolder string   `json:"workFolder,omitempty"`
	// Command runs in the guest through `uvm run IMAGE -- COMMAND`, for images whose
	// runner starts from a layer (the fast-boot base). Empty for images that start
	// the runner from their own boot hook (runner/guest/install-runner.sh).
	Command []string `json:"command,omitempty"`
	// MaxLifetime stops a VM that has run this long, job or not (default 24h).
	MaxLifetime Duration `json:"maxLifetime,omitempty"`
	// BootTimeout is how long a VM may take to come online with GitHub (default 5m).
	BootTimeout Duration `json:"bootTimeout,omitempty"`
	// RecycleIdleAfter replaces a runner that has waited this long without a
	// job, so idle runners pick up image updates (default 12h, "0" disables).
	RecycleIdleAfter *Duration `json:"recycleIdleAfter,omitempty"`
	// PullInterval is how often the image is checked for updates (default 1h).
	PullInterval Duration `json:"pullInterval,omitempty"`
}

var (
	nameRE  = regexp.MustCompile(`^[a-z0-9]([a-z0-9-]{0,14}[a-z0-9])?$`)
	labelRE = regexp.MustCompile(`^[A-Za-z0-9._-]{1,100}$`)
	repoRE  = regexp.MustCompile(`^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$`)
)

// Load reads, defaults and validates the file at path.
func Load(path string) (*Config, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil, fmt.Errorf("no configuration at %s; run `uvm-runner init` first", path)
		}
		return nil, err
	}
	return Parse(b)
}

// Parse decodes, defaults and validates a configuration.
func Parse(b []byte) (*Config, error) {
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.DisallowUnknownFields()
	var c Config
	if err := dec.Decode(&c); err != nil {
		return nil, fmt.Errorf("config: %w", err)
	}
	c.ApplyDefaults()
	if err := c.Validate(); err != nil {
		return nil, err
	}
	return &c, nil
}

// ApplyDefaults fills in every optional field.
func (c *Config) ApplyDefaults() {
	if c.GitHub.APIURL == "" {
		c.GitHub.APIURL = "https://api.github.com"
	}
	c.GitHub.APIURL = strings.TrimRight(c.GitHub.APIURL, "/")
	if c.GitHub.Org != "" && c.GitHub.RunnerGroup == "" {
		c.GitHub.RunnerGroup = "Default"
	}
	if c.MaxVMs == 0 {
		c.MaxVMs = MacOSVMLimit
	}
	if c.HostID == "" {
		h, _ := os.Hostname()
		c.HostID = SanitizeHostID(h)
	}
	for i := range c.Pools {
		p := &c.Pools[i]
		if p.Size == 0 {
			p.Size = 1
		}
		if len(p.Labels) == 0 {
			p.Labels = []string{"macos-uvm"}
		}
		if p.WorkFolder == "" {
			p.WorkFolder = "_work"
		}
		if p.MaxLifetime.Duration == 0 {
			p.MaxLifetime.Duration = 24 * time.Hour
		}
		if p.BootTimeout.Duration == 0 {
			p.BootTimeout.Duration = 5 * time.Minute
		}
		if p.RecycleIdleAfter == nil {
			p.RecycleIdleAfter = &Duration{12 * time.Hour}
		}
		if p.PullInterval.Duration == 0 {
			p.PullInterval.Duration = time.Hour
		}
	}
}

// Validate reports every problem it finds, not just the first.
func (c *Config) Validate() error {
	var errs []string
	add := func(f string, a ...any) { errs = append(errs, fmt.Sprintf(f, a...)) }

	g := c.GitHub
	switch {
	case g.Org == "" && g.Repo == "":
		add("github: set either org or repo")
	case g.Org != "" && g.Repo != "":
		add("github: set org or repo, not both")
	case g.Repo != "" && !repoRE.MatchString(g.Repo):
		add("github.repo must look like owner/name, got %q", g.Repo)
	}
	if g.Repo != "" && g.RunnerGroup != "" {
		add("github.runnerGroup only applies to org runners")
	}
	switch g.Auth {
	case "app":
		if g.AppID == "" {
			add("github.appID is required when auth is \"app\"")
		}
	case "token":
	default:
		add("github.auth must be \"app\" or \"token\", got %q", g.Auth)
	}
	if !strings.HasPrefix(g.APIURL, "https://") && !strings.HasPrefix(g.APIURL, "http://") {
		add("github.apiURL must be an http(s) URL")
	}

	if c.MaxVMs < 1 || c.MaxVMs > MacOSVMLimit {
		add("maxVMs must be 1 or 2; macOS runs at most %d macOS VMs per host", MacOSVMLimit)
	}
	switch c.CredentialStore {
	case "", "keychain", "file":
	default:
		add("credentialStore must be \"keychain\" or \"file\"")
	}
	if !nameRE.MatchString(c.HostID) {
		add("hostID %q must be 1-16 lowercase letters, digits or dashes", c.HostID)
	}

	if len(c.Pools) == 0 {
		add("pools: add at least one pool")
	}
	seen := map[string]bool{}
	total := 0
	for i, p := range c.Pools {
		where := fmt.Sprintf("pools[%d]", i)
		if !nameRE.MatchString(p.Name) {
			add("%s.name %q must be 1-16 lowercase letters, digits or dashes", where, p.Name)
		}
		if seen[p.Name] {
			add("%s.name %q is used twice", where, p.Name)
		}
		seen[p.Name] = true
		if p.Image == "" {
			add("%s.image is required", where)
		}
		if p.Size < 1 {
			add("%s.size must be at least 1", where)
		}
		total += p.Size
		for _, l := range p.Labels {
			if !labelRE.MatchString(l) {
				add("%s.labels: %q is not a valid label", where, l)
			}
		}
		if p.CPUs < 0 {
			add("%s.cpus must be positive", where)
		}
		if filepath.IsAbs(p.WorkFolder) || strings.Contains(p.WorkFolder, "..") {
			add("%s.workFolder must be relative to the runner directory", where)
		}
	}
	if total > c.MaxVMs {
		add("pools ask for %d runners in total but maxVMs is %d", total, c.MaxVMs)
	}
	if len(errs) > 0 {
		return errors.New("invalid configuration:\n  - " + strings.Join(errs, "\n  - "))
	}
	return nil
}

// Scope returns the owner and repository name. Repo is empty for org scope.
func (g GitHub) Scope() (owner, repo string) {
	if g.Org != "" {
		return g.Org, ""
	}
	owner, repo, _ = strings.Cut(g.Repo, "/")
	return owner, repo
}

// SanitizeHostID turns a hostname into a short name-safe identifier.
func SanitizeHostID(h string) string {
	h = strings.ToLower(h)
	h, _, _ = strings.Cut(h, ".")
	var b strings.Builder
	for _, r := range h {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9':
			b.WriteRune(r)
		case b.Len() > 0:
			b.WriteRune('-')
		}
	}
	s := strings.Trim(b.String(), "-")
	for strings.Contains(s, "--") {
		s = strings.ReplaceAll(s, "--", "-")
	}
	if len(s) > 16 {
		s = strings.TrimRight(s[:16], "-")
	}
	if s == "" {
		s = "host"
	}
	return s
}

// Save writes the configuration with 0600 permissions, atomically.
func Save(path string, c *Config) error {
	b, err := json.MarshalIndent(c, "", "  ")
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, append(b, '\n'), 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
