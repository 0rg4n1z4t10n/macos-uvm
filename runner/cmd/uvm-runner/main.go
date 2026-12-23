// Command uvm-runner keeps a small pool of fresh macOS VMs registered as
// ephemeral GitHub Actions runners: one VM per job, thrown away afterwards.
package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"text/tabwriter"
	"time"

	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/config"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/github"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/launchd"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/paths"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/pool"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/secrets"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/status"
	"github.com/0rg4n1z4t10n/macos-uvm/runner/internal/vm"
)

// version is set at build time with -ldflags "-X main.version=1.2.3".
var version = "dev"

const usage = `uvm-runner keeps fresh macOS VMs registered as ephemeral GitHub Actions runners.

Usage:
  uvm-runner init (--org ORG | --repo OWNER/NAME) --image IMAGE [--app-id ID] [flags]
  uvm-runner credentials set-app-key [--file key.pem]   store a GitHub App private key
  uvm-runner credentials set-token                       store a personal access token
  uvm-runner credentials test | clear
  uvm-runner service install | uninstall | restart       run at login as a LaunchAgent
  uvm-runner status [--json]                             what each runner slot is doing
  uvm-runner doctor                                      check the setup end to end
  uvm-runner run                                         run in the foreground (launchd uses this)
  uvm-runner cleanup                                     remove leftover VMs and registrations
  uvm-runner config path | show | validate
  uvm-runner version

Every command takes --config PATH (default: ` + "~/Library/Application Support/macos-uvm/runner/config.json" + `).
`

func main() {
	if len(os.Args) < 2 {
		fmt.Fprint(os.Stderr, usage)
		os.Exit(2)
	}
	cmd, args := os.Args[1], os.Args[2:]
	var err error
	switch cmd {
	case "init":
		err = cmdInit(args)
	case "credentials", "creds":
		err = cmdCredentials(args)
	case "service":
		err = cmdService(args)
	case "status":
		err = cmdStatus(args)
	case "doctor":
		err = cmdDoctor(args)
	case "run":
		err = cmdRun(args)
	case "cleanup":
		err = cmdCleanup(args)
	case "config":
		err = cmdConfig(args)
	case "version", "--version", "-v":
		fmt.Println("uvm-runner", version)
	case "help", "--help", "-h":
		fmt.Print(usage)
	default:
		fmt.Fprintf(os.Stderr, "uvm-runner: unknown command %q\n\n%s", cmd, usage)
		os.Exit(2)
	}
	if err != nil {
		if errors.Is(err, flag.ErrHelp) {
			os.Exit(2)
		}
		fmt.Fprintln(os.Stderr, "uvm-runner:", err)
		os.Exit(1)
	}
}

func newFlags(name string) (*flag.FlagSet, *string) {
	fs := flag.NewFlagSet("uvm-runner "+name, flag.ContinueOnError)
	cfg := fs.String("config", paths.ConfigFile(), "configuration file")
	return fs, cfg
}

func cmdInit(args []string) error {
	fs, cfgPath := newFlags("init")
	org := fs.String("org", "", "register runners in this organization")
	repo := fs.String("repo", "", "register runners in this repository (owner/name)")
	image := fs.String("image", "", "VM image to run, e.g. ghcr.io/OWNER/macos-runner:latest")
	appID := fs.String("app-id", "", "GitHub App ID or client ID (omit to use a personal access token)")
	inst := fs.Int64("installation-id", 0, "GitHub App installation ID (looked up when omitted)")
	group := fs.String("runner-group", "", "organization runner group (default \"Default\")")
	labels := fs.String("labels", "macos-uvm", "comma-separated runner labels")
	size := fs.Int("size", config.MacOSVMLimit, "runners to keep ready (1 or 2)")
	cpus := fs.Int("cpus", 0, "CPUs per VM (uvm's default when 0)")
	memory := fs.String("memory", "", "memory per VM, e.g. 8G (uvm's default when empty)")
	hostID := fs.String("host-id", "", "short name for this Mac in runner names (default: hostname)")
	store := fs.String("credential-store", "", "keychain or file")
	force := fs.Bool("force", false, "overwrite an existing configuration")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if _, err := os.Stat(*cfgPath); err == nil && !*force {
		return fmt.Errorf("%s already exists; use --force to replace it", *cfgPath)
	}
	c := &config.Config{
		GitHub:          config.GitHub{Org: *org, Repo: *repo, RunnerGroup: *group, AppID: *appID, InstallationID: *inst, Auth: "token"},
		HostID:          *hostID,
		CredentialStore: *store,
		Pools: []config.Pool{{
			Name: "default", Image: *image, Size: *size, CPUs: *cpus, Memory: *memory,
			Labels: splitList(*labels),
		}},
	}
	if *appID != "" {
		c.GitHub.Auth = "app"
	}
	check := *c
	check.Pools = append([]config.Pool(nil), c.Pools...)
	check.ApplyDefaults()
	if err := check.Validate(); err != nil {
		return err
	}
	if err := config.Save(*cfgPath, c); err != nil {
		return err
	}
	fmt.Println("Wrote", *cfgPath)
	if c.GitHub.Auth == "app" {
		fmt.Println("Next: uvm-runner credentials set-app-key --file path/to/app-private-key.pem")
	} else {
		fmt.Println("Next: uvm-runner credentials set-token   (paste a token, then press Return)")
	}
	fmt.Println("Then: uvm-runner doctor && uvm-runner service install")
	return nil
}

func splitList(s string) []string {
	var out []string
	for _, p := range strings.Split(s, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func loadAll(cfgPath string) (*config.Config, secrets.Store, error) {
	c, err := config.Load(cfgPath)
	if err != nil {
		return nil, nil, err
	}
	st, err := secrets.Open(c.CredentialStore, paths.SecretsDir())
	return c, st, err
}

func githubClient(c *config.Config, st secrets.Store) (*github.Client, error) {
	owner, repo := c.GitHub.Scope()
	gc := &github.Client{APIURL: c.GitHub.APIURL, Owner: owner, Repo: repo, UserAgent: "macos-uvm-runner/" + version}
	switch c.GitHub.Auth {
	case "app":
		pemText, err := st.Get(secrets.KeyAppPrivateKey)
		if errors.Is(err, secrets.ErrNotFound) {
			return nil, errors.New("no GitHub App private key stored; run `uvm-runner credentials set-app-key --file key.pem`")
		}
		if err != nil {
			return nil, err
		}
		key, err := github.ParsePrivateKey([]byte(pemText))
		if err != nil {
			return nil, err
		}
		gc.Tokens = &github.AppTokenSource{APIURL: c.GitHub.APIURL, AppID: c.GitHub.AppID, Key: key,
			InstallationID: c.GitHub.InstallationID, Owner: owner, Repo: repo}
	default:
		tok, err := st.Get(secrets.KeyToken)
		if errors.Is(err, secrets.ErrNotFound) {
			return nil, errors.New("no GitHub token stored; run `uvm-runner credentials set-token`")
		}
		if err != nil {
			return nil, err
		}
		gc.Tokens = github.StaticToken(strings.TrimSpace(tok))
	}
	return gc, nil
}

func cmdCredentials(args []string) error {
	if len(args) == 0 {
		return errors.New("usage: uvm-runner credentials set-app-key|set-token|test|clear")
	}
	sub := args[0]
	fs, cfgPath := newFlags("credentials " + sub)
	file := fs.String("file", "", "read the key from this file (\"-\" for stdin)")
	if err := fs.Parse(args[1:]); err != nil {
		return err
	}
	c, st, err := loadAll(*cfgPath)
	if err != nil {
		return err
	}
	switch sub {
	case "set-app-key":
		var b []byte
		switch *file {
		case "":
			return errors.New("--file is required (use --file - to read from stdin)")
		case "-":
			b, err = io.ReadAll(os.Stdin)
		default:
			b, err = os.ReadFile(*file)
		}
		if err != nil {
			return err
		}
		if _, err := github.ParsePrivateKey(b); err != nil {
			return err
		}
		if err := st.Set(secrets.KeyAppPrivateKey, string(b)); err != nil {
			return err
		}
		fmt.Println("Stored the GitHub App private key in", st.Describe())
		if *file != "-" {
			fmt.Println("You can delete", *file, "now; uvm-runner keeps its own copy.")
		}
	case "set-token":
		tok, err := readSecretLine("GitHub token: ")
		if err != nil {
			return err
		}
		if tok == "" {
			return errors.New("empty token")
		}
		if err := st.Set(secrets.KeyToken, tok); err != nil {
			return err
		}
		fmt.Println("Stored the GitHub token in", st.Describe())
	case "clear":
		for _, k := range []string{secrets.KeyAppPrivateKey, secrets.KeyToken} {
			if err := st.Delete(k); err != nil {
				return err
			}
		}
		fmt.Println("Removed stored GitHub credentials from", st.Describe())
	case "test":
		gc, err := githubClient(c, st)
		if err != nil {
			return err
		}
		ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
		defer cancel()
		gid, err := gc.RunnerGroupID(ctx, c.GitHub.RunnerGroup)
		if err != nil {
			return err
		}
		rs, err := gc.ListRunners(ctx)
		if err != nil {
			return err
		}
		fmt.Printf("OK: authenticated to %s; runner group %d; %d runners registered there now.\n", scopeName(c), gid, len(rs))
	default:
		return fmt.Errorf("unknown credentials command %q", sub)
	}
	return nil
}

func scopeName(c *config.Config) string {
	if c.GitHub.Org != "" {
		return "organization " + c.GitHub.Org
	}
	return "repository " + c.GitHub.Repo
}

// readSecretLine reads one line from stdin without echo when stdin is a terminal.
func readSecretLine(prompt string) (string, error) {
	tty := false
	if fi, err := os.Stdin.Stat(); err == nil && fi.Mode()&os.ModeCharDevice != 0 {
		tty = true
		fmt.Fprint(os.Stderr, prompt)
		stty := exec.Command("stty", "-echo")
		stty.Stdin = os.Stdin
		if stty.Run() == nil {
			defer func() {
				on := exec.Command("stty", "echo")
				on.Stdin = os.Stdin
				_ = on.Run()
				fmt.Fprintln(os.Stderr)
			}()
		}
	}
	line, err := bufio.NewReader(os.Stdin).ReadString('\n')
	if err != nil && !(errors.Is(err, io.EOF) && line != "") && !(tty && errors.Is(err, io.EOF)) {
		return "", err
	}
	return strings.TrimSpace(line), nil
}

func cmdService(args []string) error {
	if len(args) == 0 {
		return errors.New("usage: uvm-runner service install|uninstall|restart")
	}
	fs, cfgPath := newFlags("service " + args[0])
	if err := fs.Parse(args[1:]); err != nil {
		return err
	}
	switch args[0] {
	case "install":
		if _, err := config.Load(*cfgPath); err != nil {
			return err
		}
		bin, err := os.Executable()
		if err != nil {
			return err
		}
		if resolved, err := filepath.EvalSymlinks(bin); err == nil {
			bin = resolved
		}
		abs, _ := filepath.Abs(*cfgPath)
		p, err := launchd.Install(launchd.Agent{Binary: bin, ConfigPath: abs, LogDir: paths.LogDir()})
		if err != nil {
			return err
		}
		fmt.Println("Installed and started", p)
		fmt.Println("Logs:", filepath.Join(paths.LogDir(), "runner.log"))
		if u := launchd.AutoLoginUser(); u == "" {
			fmt.Println("Note: automatic login is off, so runners start only after someone logs in to this Mac.")
		}
	case "uninstall":
		if err := launchd.Uninstall(); err != nil {
			return err
		}
		fmt.Println("Stopped and removed the uvm-runner service.")
	case "restart":
		if err := launchd.Restart(); err != nil {
			return err
		}
		fmt.Println("Restarted the uvm-runner service.")
	default:
		return fmt.Errorf("unknown service command %q", args[0])
	}
	return nil
}

func processAlive(pid int) bool {
	if pid <= 0 {
		return false
	}
	err := syscall.Kill(pid, 0)
	return err == nil || errors.Is(err, syscall.EPERM)
}

func cmdStatus(args []string) error {
	fs, _ := newFlags("status")
	asJSON := fs.Bool("json", false, "print the raw status as JSON")
	if err := fs.Parse(args); err != nil {
		return err
	}
	st, err := status.Read(paths.StatusFile())
	if errors.Is(err, os.ErrNotExist) {
		fmt.Println("uvm-runner has not run yet. Start it with `uvm-runner service install`.")
		return nil
	}
	if err != nil {
		return err
	}
	running := processAlive(st.PID)
	if *asJSON {
		enc := json.NewEncoder(os.Stdout)
		enc.SetIndent("", "  ")
		return enc.Encode(struct {
			*status.Status
			Running bool `json:"running"`
		}{st, running})
	}
	if running {
		fmt.Printf("uvm-runner %s is running (pid %d) since %s on host %q\n", st.Version, st.PID, st.StartedAt.Local().Format(time.DateTime), st.HostID)
	} else {
		fmt.Printf("uvm-runner is not running; last update %s\n", st.UpdatedAt.Local().Format(time.DateTime))
	}
	w := tabwriter.NewWriter(os.Stdout, 0, 4, 2, ' ', 0)
	fmt.Fprintln(w, "SLOT\tSTATE\tFOR\tRUNNER\tJOBS\tFAILURES\tLAST ERROR")
	for _, s := range st.Slots {
		state := s.State
		if !running {
			state = "stopped"
		}
		fmt.Fprintf(w, "%s\t%s\t%s\t%s\t%d\t%d\t%s\n", s.Key, state, since(s.Since), dash(s.RunnerName), s.JobsRun, s.Failures, dash(trim(s.LastError, 60)))
	}
	return w.Flush()
}

func since(t time.Time) string {
	if t.IsZero() {
		return "-"
	}
	return time.Since(t).Round(time.Second).String()
}

func dash(s string) string {
	if s == "" {
		return "-"
	}
	return s
}

func trim(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:n-1] + "…"
}

func cmdDoctor(args []string) error {
	fs, cfgPath := newFlags("doctor")
	if err := fs.Parse(args); err != nil {
		return err
	}
	bad := 0
	report := func(ok bool, warnOnly bool, what, detail string) {
		mark := "ok  "
		if !ok {
			if warnOnly {
				mark = "warn"
			} else {
				mark = "FAIL"
				bad++
			}
		}
		if detail != "" {
			what += ": " + detail
		}
		fmt.Printf("[%s] %s\n", mark, what)
	}
	c, st, err := loadAll(*cfgPath)
	report(err == nil, false, "configuration "+*cfgPath, errText(err))
	if err != nil {
		return fmt.Errorf("%d problem(s) found", bad)
	}
	uvmPath, err := vm.FindUVM(c.UVMPath)
	report(err == nil, false, "uvm tool", firstNonEmpty(errText(err), uvmPath))
	if err == nil {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		list, lerr := (&vm.CLI{Path: uvmPath}).List(ctx)
		cancel()
		report(lerr == nil, false, "uvm ls", firstNonEmpty(errText(lerr), fmt.Sprintf("%d VMs on this Mac", len(list))))
	}
	gc, err := githubClient(c, st)
	report(err == nil, false, "credentials in "+st.Describe(), errText(err))
	if err == nil {
		ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
		_, gerr := gc.RunnerGroupID(ctx, c.GitHub.RunnerGroup)
		if gerr == nil {
			_, gerr = gc.ListRunners(ctx)
		}
		cancel()
		report(gerr == nil, false, "GitHub access to "+scopeName(c), errText(gerr))
	}
	if runtime.GOOS == "darwin" {
		report(launchd.Loaded(), true, "service", map[bool]string{true: "loaded", false: "not installed; run `uvm-runner service install`"}[launchd.Loaded()])
		u := launchd.AutoLoginUser()
		me := os.Getenv("USER")
		report(u != "" && u == me, true, "automatic login", firstNonEmpty(map[bool]string{true: ""}[u == me && u != ""],
			fmt.Sprintf("turn on automatic login for %s so runners come back after a restart", me)))
		if out, err := exec.Command("/usr/bin/pmset", "-g").Output(); err == nil {
			sleeps := false
			for _, l := range strings.Split(string(out), "\n") {
				f := strings.Fields(l)
				if len(f) >= 2 && f[0] == "sleep" && f[1] != "0" {
					sleeps = true
				}
			}
			report(!sleeps, true, "system sleep", map[bool]string{true: "this Mac goes to sleep when idle; set Energy settings to never sleep"}[sleeps])
		}
	}
	if bad > 0 {
		return fmt.Errorf("%d problem(s) found", bad)
	}
	fmt.Println("Everything uvm-runner needs is in place.")
	return nil
}

func errText(err error) string {
	if err == nil {
		return ""
	}
	return err.Error()
}

func firstNonEmpty(s ...string) string {
	for _, v := range s {
		if v != "" {
			return v
		}
	}
	return ""
}

func newSupervisor(c *config.Config, st secrets.Store, log *slog.Logger) (*pool.Supervisor, *github.Client, error) {
	gc, err := githubClient(c, st)
	if err != nil {
		return nil, nil, err
	}
	uvmPath, err := vm.FindUVM(c.UVMPath)
	if err != nil {
		return nil, nil, err
	}
	return &pool.Supervisor{
		Cfg: c, GH: gc, VM: &vm.CLI{Path: uvmPath}, Log: log,
		Status:   status.NewRecorder(paths.StatusFile(), version, c.HostID),
		SlotsDir: paths.SlotsDir(), VMLogDir: paths.VMLogDir(),
		PollInterval: envDuration("UVM_RUNNER_POLL_INTERVAL"), // for testing; default 30s
	}, gc, nil
}

func envDuration(name string) time.Duration {
	d, _ := time.ParseDuration(os.Getenv(name))
	return d
}

func cmdRun(args []string) error {
	fs, cfgPath := newFlags("run")
	if err := fs.Parse(args); err != nil {
		return err
	}
	log := slog.New(slog.NewTextHandler(os.Stderr, nil))
	c, st, err := loadAll(*cfgPath)
	if err != nil {
		return err
	}
	sup, gc, err := newSupervisor(c, st, log)
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer stop()
	log.Info("uvm-runner starting", "version", version, "host", c.HostID, "scope", scopeName(c), "pools", len(c.Pools))

	// At boot the network may not be up yet, so keep trying.
	wait := 5 * time.Second
	for {
		gid, err := gc.RunnerGroupID(ctx, c.GitHub.RunnerGroup)
		if err == nil {
			sup.GroupID = gid
			break
		}
		var ae *github.APIError
		if errors.As(err, &ae) && (ae.Status == 401 || ae.Status == 403 || ae.Status == 404) {
			return fmt.Errorf("GitHub refused access; check the credentials and the app's permissions: %w", err)
		}
		log.Warn("cannot reach GitHub yet", "err", err, "retry_in", wait)
		select {
		case <-ctx.Done():
			return nil
		case <-time.After(wait):
		}
		if wait < 2*time.Minute {
			wait *= 2
		}
	}
	err = sup.Run(ctx)
	log.Info("uvm-runner stopped")
	return err
}

func cmdCleanup(args []string) error {
	fs, cfgPath := newFlags("cleanup")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if prev, err := status.Read(paths.StatusFile()); err == nil && processAlive(prev.PID) && prev.PID != os.Getpid() {
		return fmt.Errorf("the service is running (pid %d); stop it with `uvm-runner service uninstall` first", prev.PID)
	}
	c, st, err := loadAll(*cfgPath)
	if err != nil {
		return err
	}
	sup, _, err := newSupervisor(c, st, slog.New(slog.NewTextHandler(os.Stdout, nil)))
	if err != nil {
		return err
	}
	sup.SlotsDir = paths.SlotsDir()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	return sup.Cleanup(ctx)
}

func cmdConfig(args []string) error {
	if len(args) == 0 {
		return errors.New("usage: uvm-runner config path|show|validate")
	}
	fs, cfgPath := newFlags("config " + args[0])
	if err := fs.Parse(args[1:]); err != nil {
		return err
	}
	switch args[0] {
	case "path":
		fmt.Println(*cfgPath)
	case "show":
		c, err := config.Load(*cfgPath)
		if err != nil {
			return err
		}
		b, _ := json.MarshalIndent(c, "", "  ")
		fmt.Println(string(b))
	case "validate":
		if _, err := config.Load(*cfgPath); err != nil {
			return err
		}
		fmt.Println("Configuration is valid.")
	default:
		return fmt.Errorf("unknown config command %q", args[0])
	}
	return nil
}
