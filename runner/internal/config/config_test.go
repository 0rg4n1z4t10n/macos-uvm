package config

import (
	"strings"
	"testing"
	"time"
)

func TestParseDefaults(t *testing.T) {
	c, err := Parse([]byte(`{
	  "github": {"org": "0rg4n1z4t10n", "auth": "app", "appID": "123"},
	  "hostID": "mini-1",
	  "pools": [{"name": "default", "image": "ghcr.io/0rg4n1z4t10n/macos:15", "size": 2}]
	}`))
	if err != nil {
		t.Fatal(err)
	}
	p := c.Pools[0]
	if c.MaxVMs != 2 || c.GitHub.RunnerGroup != "Default" || c.GitHub.APIURL != "https://api.github.com" {
		t.Fatalf("bad defaults: %+v", c)
	}
	if p.Labels[0] != "macos-uvm" || p.WorkFolder != "_work" || p.MaxLifetime.Duration != 24*time.Hour ||
		p.RecycleIdleAfter.Duration != 12*time.Hour || p.BootTimeout.Duration != 10*time.Minute {
		t.Fatalf("bad pool defaults: %+v", p)
	}
}

func TestRecycleCanBeDisabled(t *testing.T) {
	c, err := Parse([]byte(`{"github":{"repo":"a/b","auth":"token"},"hostID":"h",
	  "pools":[{"name":"p","image":"i","recycleIdleAfter":"0"}]}`))
	if err != nil {
		t.Fatal(err)
	}
	if c.Pools[0].RecycleIdleAfter.Duration != 0 {
		t.Fatal("recycle should be disabled")
	}
	if c.GitHub.RunnerGroup != "" {
		t.Fatal("repo scope has no runner group")
	}
}

func TestValidateCollectsErrors(t *testing.T) {
	_, err := Parse([]byte(`{"github":{"org":"o","repo":"x","auth":"app"},"hostID":"h","maxVMs":3,
	  "pools":[{"name":"A","image":"","size":2},{"name":"b","image":"i","size":2}]}`))
	if err == nil {
		t.Fatal("expected error")
	}
	for _, want := range []string{"not both", "appID", "maxVMs", "pools[0].name", "pools[0].image", "in total"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("error missing %q:\n%v", want, err)
		}
	}
}

func TestUnknownFieldRejected(t *testing.T) {
	_, err := Parse([]byte(`{"github":{"repo":"a/b","auth":"token"},"pools":[],"poolz":1}`))
	if err == nil || !strings.Contains(err.Error(), "poolz") {
		t.Fatalf("want unknown field error, got %v", err)
	}
}

func TestSanitizeHostID(t *testing.T) {
	cases := map[string]string{
		"Pedros-Mac-mini.local":       "pedros-mac-mini",
		"BUILD_HOST__01":              "build-host-01",
		"a-very-long-hostname-indeed": "a-very-long-host",
		"...":                         "host",
	}
	for in, want := range cases {
		if got := SanitizeHostID(in); got != want {
			t.Errorf("SanitizeHostID(%q) = %q, want %q", in, got, want)
		}
	}
}
