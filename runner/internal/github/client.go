// Package github is the small slice of the GitHub REST API that uvm-runner
// needs: just-in-time runner configs, and looking up and removing runners.
package github

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Client talks to one organization (Repo empty) or one repository.
type Client struct {
	APIURL      string
	Owner, Repo string
	Tokens      TokenSource
	HTTP        *http.Client
	UserAgent   string
}

// APIError is a non-2xx answer.
type APIError struct {
	Status  int
	Message string
	Path    string
}

func (e *APIError) Error() string {
	return fmt.Sprintf("GitHub %s: HTTP %d: %s", e.Path, e.Status, e.Message)
}

// IsNotFound reports whether err is a 404 from GitHub.
func IsNotFound(err error) bool {
	var ae *APIError
	return errors.As(err, &ae) && ae.Status == http.StatusNotFound
}

type Label struct {
	Name string `json:"name"`
}

type Runner struct {
	ID        int64   `json:"id"`
	Name      string  `json:"name"`
	OS        string  `json:"os"`
	Status    string  `json:"status"` // "online" or "offline"
	Busy      bool    `json:"busy"`
	Ephemeral bool    `json:"ephemeral"`
	Labels    []Label `json:"labels"`
}

type JITRunner struct {
	Runner        Runner `json:"runner"`
	EncodedConfig string `json:"encoded_jit_config"`
}

func (c *Client) base() string {
	if c.Repo != "" {
		return "/repos/" + url.PathEscape(c.Owner) + "/" + url.PathEscape(c.Repo)
	}
	return "/orgs/" + url.PathEscape(c.Owner)
}

func (c *Client) do(ctx context.Context, method, path string, in, out any) error {
	var body io.Reader
	if in != nil {
		b, err := json.Marshal(in)
		if err != nil {
			return err
		}
		body = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, strings.TrimRight(c.APIURL, "/")+path, body)
	if err != nil {
		return err
	}
	tok, err := c.Tokens.Token(ctx)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+tok)
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("X-GitHub-Api-Version", "2022-11-28")
	ua := c.UserAgent
	if ua == "" {
		ua = "macos-uvm-runner"
	}
	req.Header.Set("User-Agent", ua)
	if in != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	hc := c.HTTP
	if hc == nil {
		hc = &http.Client{Timeout: 60 * time.Second}
	}
	resp, err := hc.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		var m struct {
			Message string `json:"message"`
		}
		_ = json.Unmarshal(data, &m)
		if m.Message == "" {
			m.Message = strings.TrimSpace(string(data))
		}
		return &APIError{Status: resp.StatusCode, Message: m.Message, Path: method + " " + path}
	}
	if out != nil && len(data) > 0 {
		return json.Unmarshal(data, out)
	}
	return nil
}

// GenerateJIT registers a runner that can take exactly one job and returns its config.
func (c *Client) GenerateJIT(ctx context.Context, name string, groupID int64, labels []string, workFolder string) (*JITRunner, error) {
	in := map[string]any{
		"name":            name,
		"runner_group_id": groupID,
		"labels":          labels,
		"work_folder":     workFolder,
	}
	var out JITRunner
	if err := c.do(ctx, http.MethodPost, c.base()+"/actions/runners/generate-jitconfig", in, &out); err != nil {
		return nil, err
	}
	if out.EncodedConfig == "" || out.Runner.ID == 0 {
		return nil, errors.New("GitHub returned an empty JIT config")
	}
	return &out, nil
}

func (c *Client) GetRunner(ctx context.Context, id int64) (*Runner, error) {
	var r Runner
	if err := c.do(ctx, http.MethodGet, fmt.Sprintf("%s/actions/runners/%d", c.base(), id), nil, &r); err != nil {
		return nil, err
	}
	return &r, nil
}

// DeleteRunner removes a registration. A runner that is already gone is not an error.
func (c *Client) DeleteRunner(ctx context.Context, id int64) error {
	err := c.do(ctx, http.MethodDelete, fmt.Sprintf("%s/actions/runners/%d", c.base(), id), nil, nil)
	if IsNotFound(err) {
		return nil
	}
	return err
}

func (c *Client) ListRunners(ctx context.Context) ([]Runner, error) {
	var all []Runner
	for page := 1; page <= 50; page++ {
		var out struct {
			TotalCount int      `json:"total_count"`
			Runners    []Runner `json:"runners"`
		}
		if err := c.do(ctx, http.MethodGet, fmt.Sprintf("%s/actions/runners?per_page=100&page=%d", c.base(), page), nil, &out); err != nil {
			return nil, err
		}
		all = append(all, out.Runners...)
		if len(out.Runners) < 100 || len(all) >= out.TotalCount {
			break
		}
	}
	return all, nil
}

// RunnerGroupID finds an organization runner group by name. Repository
// runners always use the default group, ID 1.
func (c *Client) RunnerGroupID(ctx context.Context, name string) (int64, error) {
	if c.Repo != "" || name == "" {
		return 1, nil
	}
	for page := 1; page <= 20; page++ {
		var out struct {
			TotalCount   int `json:"total_count"`
			RunnerGroups []struct {
				ID   int64  `json:"id"`
				Name string `json:"name"`
			} `json:"runner_groups"`
		}
		if err := c.do(ctx, http.MethodGet, fmt.Sprintf("%s/actions/runner-groups?per_page=100&page=%d", c.base(), page), nil, &out); err != nil {
			return 0, err
		}
		for _, g := range out.RunnerGroups {
			if strings.EqualFold(g.Name, name) {
				return g.ID, nil
			}
		}
		if len(out.RunnerGroups) < 100 {
			break
		}
	}
	return 0, fmt.Errorf("no runner group named %q in %s", name, c.Owner)
}
