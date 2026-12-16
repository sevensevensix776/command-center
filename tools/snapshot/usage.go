package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// Window is one usage window: percent used and when it resets (unix ms).
type Window struct {
	Pct      float64 `json:"pct"`
	ResetsAt int64   `json:"resetsAt,omitempty"`
}

// Codex is the Codex usage section: { fiveHour?, weekly? }.
type Codex struct {
	FiveHour *Window `json:"fiveHour,omitempty"`
	Weekly   *Window `json:"weekly,omitempty"`
}

type codexWin struct {
	Used    float64 `json:"used_percent"`
	Minutes int     `json:"window_minutes"`
	Resets  int64   `json:"resets_at"`
}

// readCodex finds the newest Codex rollout files under dir (normally ~/.codex/sessions) and takes the last
// rate_limits event that carries a window (window_minutes 300 = 5-hour, 10080 = weekly). It looks at the 20 newest
// files, since a fresh session may not have logged a limit yet.
func readCodex(dir string) (*Codex, error) {
	var files []string
	_ = filepath.WalkDir(dir, func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() && strings.HasPrefix(d.Name(), "rollout-") && strings.HasSuffix(d.Name(), ".jsonl") {
			files = append(files, p)
		}
		return nil
	})
	if len(files) == 0 {
		return nil, errors.New("no Codex rollout files in " + dir)
	}
	// Rollout names start with a timestamp, so reverse name order is newest first.
	sort.Sort(sort.Reverse(sort.StringSlice(files)))
	for i, p := range files {
		if i == 20 {
			break
		}
		if c, ok := lastCodexLimits(p); ok {
			return c, nil
		}
	}
	return nil, errors.New("no rate_limits window in the 20 newest Codex rollouts")
}

func lastCodexLimits(path string) (*Codex, bool) {
	f, err := os.Open(path)
	if err != nil {
		return nil, false
	}
	defer f.Close()
	var best *Codex
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 1<<20), 16<<20)
	for sc.Scan() {
		line := sc.Bytes()
		if !strings.Contains(string(line), `"rate_limits"`) {
			continue
		}
		var e struct {
			Payload struct {
				RL *struct {
					Primary   *codexWin `json:"primary"`
					Secondary *codexWin `json:"secondary"`
				} `json:"rate_limits"`
			} `json:"payload"`
		}
		if json.Unmarshal(line, &e) != nil || e.Payload.RL == nil {
			continue
		}
		var c Codex
		for _, w := range []*codexWin{e.Payload.RL.Primary, e.Payload.RL.Secondary} {
			if w == nil {
				continue
			}
			win := &Window{Pct: w.Used, ResetsAt: w.Resets * 1000}
			switch w.Minutes {
			case 300:
				c.FiveHour = win
			case 10080:
				c.Weekly = win
			}
		}
		if c.FiveHour != nil || c.Weekly != nil {
			best = &c
		}
	}
	return best, best != nil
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
