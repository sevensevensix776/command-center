package main

import (
	"encoding/json"
	"errors"
	"os"
)

// Window is one usage window: percent used and when it resets (unix ms).
type Window struct {
	Pct      float64 `json:"pct"`
	ResetsAt int64   `json:"resetsAt,omitempty"`
}

// Codex is the Codex usage section. AsOf is when Codex last reported it (unix ms).
type Codex struct {
	FiveHour *Window `json:"fiveHour,omitempty"`
	Weekly   *Window `json:"weekly,omitempty"`
	AsOf     int64   `json:"asOf,omitempty"`
}

// readUsageFile reads a JSON object that is merged into the snapshot's "claude" section. It is how Claude Code usage
// gets in: Anthropic publishes no usage API, so some tool of yours writes the numbers (fiveHour, weekly, asOf,
// history) and this program passes them on. A missing file is not an error: the section is simply left out.
func readUsageFile(path string) (map[string]any, error) {
	b, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var frag map[string]any
	if err := json.Unmarshal(b, &frag); err != nil {
		return nil, err
	}
	return frag, nil
}
