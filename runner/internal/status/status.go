// Package status records what the service is doing in a JSON file that
// `uvm-runner status` reads.
package status

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"
)

// Slot states.
const (
	Starting = "starting" // asking GitHub for a runner config
	Pulling  = "pulling"  // checking the image for updates
	Booting  = "booting"  // VM started, runner not online yet
	Idle     = "idle"     // online, waiting for a job
	Busy     = "busy"     // running a job
	Stopping = "stopping"
	Backoff  = "backoff" // waiting after a failure
	Stopped  = "stopped"
)

type Slot struct {
	Key         string    `json:"key"`
	Pool        string    `json:"pool"`
	Image       string    `json:"image"`
	State       string    `json:"state"`
	Since       time.Time `json:"since"`
	RunnerName  string    `json:"runnerName,omitempty"`
	RunnerID    int64     `json:"runnerID,omitempty"`
	VMStartedAt time.Time `json:"vmStartedAt,omitempty"`
	JobsRun     int       `json:"jobsRun"`
	Failures    int       `json:"failures"`
	LastError   string    `json:"lastError,omitempty"`
}

type Status struct {
	PID       int       `json:"pid"`
	Version   string    `json:"version"`
	HostID    string    `json:"hostID"`
	StartedAt time.Time `json:"startedAt"`
	UpdatedAt time.Time `json:"updatedAt"`
	Slots     []Slot    `json:"slots"`
}

type Recorder struct {
	Path string
	mu   sync.Mutex
	st   Status
	byID map[string]*Slot
}

func NewRecorder(path, version, hostID string) *Recorder {
	return &Recorder{Path: path, byID: map[string]*Slot{},
		st: Status{PID: os.Getpid(), Version: version, HostID: hostID, StartedAt: time.Now()}}
}

// Update changes one slot and rewrites the file.
func (r *Recorder) Update(key string, f func(*Slot)) {
	r.mu.Lock()
	defer r.mu.Unlock()
	s, ok := r.byID[key]
	if !ok {
		s = &Slot{Key: key}
		r.byID[key] = s
	}
	prev := s.State
	f(s)
	if s.State != prev {
		s.Since = time.Now()
	}
	r.writeLocked()
}

func (r *Recorder) Get(key string) Slot {
	r.mu.Lock()
	defer r.mu.Unlock()
	if s, ok := r.byID[key]; ok {
		return *s
	}
	return Slot{}
}

func (r *Recorder) writeLocked() {
	if r.Path == "" {
		return
	}
	r.st.UpdatedAt = time.Now()
	r.st.Slots = r.st.Slots[:0]
	for _, s := range r.byID {
		r.st.Slots = append(r.st.Slots, *s)
	}
	sort.Slice(r.st.Slots, func(i, j int) bool { return r.st.Slots[i].Key < r.st.Slots[j].Key })
	b, err := json.MarshalIndent(r.st, "", "  ")
	if err != nil {
		return
	}
	_ = os.MkdirAll(filepath.Dir(r.Path), 0o700)
	tmp := r.Path + ".tmp"
	if os.WriteFile(tmp, b, 0o600) == nil {
		_ = os.Rename(tmp, r.Path)
	}
}

// Read loads a status file written by a running service.
func Read(path string) (*Status, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var s Status
	return &s, json.Unmarshal(b, &s)
}
