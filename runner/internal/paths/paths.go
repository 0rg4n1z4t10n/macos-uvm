// Package paths gives the app-specific locations uvm-runner uses for its
// configuration, state, secrets and logs. Everything lives under
// ~/Library/Application Support/macos-uvm/runner and ~/Library/Logs/macos-uvm,
// never in generic home-directory dotfiles.
package paths

import (
	"os"
	"path/filepath"
)

func homeDir() string {
	if h, err := os.UserHomeDir(); err == nil && h != "" {
		return h
	}
	return "/var/tmp"
}

// Home is the runner's own directory. UVM_RUNNER_HOME overrides it.
func Home() string {
	if v := os.Getenv("UVM_RUNNER_HOME"); v != "" {
		return v
	}
	return filepath.Join(homeDir(), "Library", "Application Support", "macos-uvm", "runner")
}

// ConfigFile is the JSON configuration. UVM_RUNNER_CONFIG overrides it.
func ConfigFile() string {
	if v := os.Getenv("UVM_RUNNER_CONFIG"); v != "" {
		return v
	}
	return filepath.Join(Home(), "config.json")
}

func StateDir() string   { return filepath.Join(Home(), "state") }
func SlotsDir() string   { return filepath.Join(StateDir(), "slots") }
func StatusFile() string { return filepath.Join(StateDir(), "status.json") }
func SecretsDir() string { return filepath.Join(Home(), "secrets") }

// LogDir holds the service log and one log per VM. UVM_RUNNER_LOGS overrides it.
func LogDir() string {
	if v := os.Getenv("UVM_RUNNER_LOGS"); v != "" {
		return v
	}
	return filepath.Join(homeDir(), "Library", "Logs", "macos-uvm")
}

func VMLogDir() string { return filepath.Join(LogDir(), "vms") }
