// Package launchd installs uvm-runner as a LaunchAgent in the logged-in
// user's session. It is an agent, not a root LaunchDaemon, because
// Virtualization.framework needs a user session to run macOS guests.
package launchd

import (
	"bytes"
	"encoding/xml"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
)

const Label = "dev.0rg4n1z4t10n.macos-uvm.runner"

type Agent struct {
	Binary     string
	ConfigPath string
	LogDir     string
}

func esc(s string) string {
	var b bytes.Buffer
	_ = xml.EscapeText(&b, []byte(s))
	return b.String()
}

// Plist is the LaunchAgent property list.
func (a Agent) Plist() string {
	args := []string{a.Binary, "run", "--config", a.ConfigPath}
	var argXML strings.Builder
	for _, s := range args {
		fmt.Fprintf(&argXML, "\t\t<string>%s</string>\n", esc(s))
	}
	log := esc(filepath.Join(a.LogDir, "runner.log"))
	return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>` + Label + `</string>
	<key>ProgramArguments</key>
	<array>
` + argXML.String() + `	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>ThrottleInterval</key>
	<integer>30</integer>
	<key>LimitLoadToSessionType</key>
	<string>Aqua</string>
	<key>ProcessType</key>
	<string>Interactive</string>
	<key>ExitTimeOut</key>
	<integer>150</integer>
	<key>EnvironmentVariables</key>
	<dict>
		<key>PATH</key>
		<string>/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
	</dict>
	<key>StandardOutPath</key>
	<string>` + log + `</string>
	<key>StandardErrorPath</key>
	<string>` + log + `</string>
</dict>
</plist>
`
}

// PlistPath is where the agent is installed for the current user.
func PlistPath() (string, error) {
	h, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(h, "Library", "LaunchAgents", Label+".plist"), nil
}

func domain() string { return "gui/" + strconv.Itoa(os.Getuid()) }

func launchctl(args ...string) (string, error) {
	out, err := exec.Command("/bin/launchctl", args...).CombinedOutput()
	return strings.TrimSpace(string(out)), err
}

func requireMac() error {
	if runtime.GOOS != "darwin" {
		return errors.New("the service can only be installed on macOS")
	}
	if os.Getuid() == 0 {
		return errors.New("install the service as the user who runs the VMs, not with sudo")
	}
	return nil
}

// Install writes the plist and (re)loads it in the user's GUI session.
func Install(a Agent) (string, error) {
	if err := requireMac(); err != nil {
		return "", err
	}
	p, err := PlistPath()
	if err != nil {
		return "", err
	}
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		return "", err
	}
	if err := os.MkdirAll(a.LogDir, 0o700); err != nil {
		return "", err
	}
	if err := os.WriteFile(p, []byte(a.Plist()), 0o644); err != nil {
		return "", err
	}
	_, _ = launchctl("bootout", domain()+"/"+Label)
	if out, err := launchctl("bootstrap", domain(), p); err != nil {
		return "", fmt.Errorf("launchctl bootstrap failed (is this user logged in at the console?): %s", out)
	}
	return p, nil
}

func Uninstall() error {
	if err := requireMac(); err != nil {
		return err
	}
	_, _ = launchctl("bootout", domain()+"/"+Label)
	p, err := PlistPath()
	if err != nil {
		return err
	}
	if err := os.Remove(p); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return nil
}

func Restart() error {
	if err := requireMac(); err != nil {
		return err
	}
	if out, err := launchctl("kickstart", "-k", domain()+"/"+Label); err != nil {
		return fmt.Errorf("launchctl kickstart failed: %s", out)
	}
	return nil
}

// Loaded reports whether launchd knows the agent.
func Loaded() bool {
	if runtime.GOOS != "darwin" {
		return false
	}
	_, err := launchctl("print", domain()+"/"+Label)
	return err == nil
}

// AutoLoginUser is the account macOS logs in at boot, if any.
func AutoLoginUser() string {
	if runtime.GOOS != "darwin" {
		return ""
	}
	out, err := exec.Command("/usr/bin/defaults", "read", "/Library/Preferences/com.apple.loginwindow", "autoLoginUser").Output()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}
