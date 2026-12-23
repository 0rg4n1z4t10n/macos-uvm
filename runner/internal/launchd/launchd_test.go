package launchd

import (
	"encoding/xml"
	"strings"
	"testing"
)

func TestPlistIsValidXML(t *testing.T) {
	p := Agent{Binary: "/usr/local/bin/uvm-runner", ConfigPath: "/Users/a b/Library/Application Support/macos-uvm/runner/config.json", LogDir: "/Users/a&b/Library/Logs/macos-uvm"}.Plist()
	d := xml.NewDecoder(strings.NewReader(p))
	d.Strict = false
	for {
		if _, err := d.Token(); err != nil {
			if err.Error() == "EOF" {
				break
			}
			t.Fatalf("invalid plist: %v\n%s", err, p)
		}
	}
	for _, want := range []string{Label, "<string>run</string>", "a&amp;b", "LimitLoadToSessionType", "Aqua"} {
		if !strings.Contains(p, want) {
			t.Errorf("plist missing %q", want)
		}
	}
}
