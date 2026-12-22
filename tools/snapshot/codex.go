package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

// CodexBlocked is the state while Codex refuses runs. Its error always says "workspace out of credits", also when only
// the 5-hour window is used up and no credits were ever bought, so the reason comes from the readings before it.
type CodexBlocked struct {
	Reason string `json:"reason"` // "5-hour limit" or "weekly limit"
	Since  int64  `json:"since"`  // first refusal since the last good reading, unix ms
	// ClearsBy is when runs should work again, unix ms. Exact is false when no reading names the open window: then it is
	// the latest it can be, 5 hours after the first refusal.
	ClearsBy int64   `json:"clearsBy"`
	Exact    bool    `json:"exact"`
	Weekly   *Window `json:"weekly,omitempty"` // the last good reading
	AsOf     int64   `json:"asOf,omitempty"`   // when that was read, unix ms
}

type codexLimits struct {
	fiveHour, weekly *Window
	at               int64
	blocked          *CodexBlocked
}

const fiveHoursMS = 5 * 3600 * 1000

// readCodexLimits walks the newest Codex rollout files back to the last reading that carries a window
// (window_minutes 300 = 5-hour, 10080 = weekly). Refusals logged after that reading mean Codex is blocked now.
func readCodexLimits(dir string) (codexLimits, error) {
	var files []string
	_ = filepath.WalkDir(dir, func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() && strings.HasPrefix(d.Name(), "rollout-") && strings.HasSuffix(d.Name(), ".jsonl") {
			files = append(files, p)
		}
		return nil
	})
	if len(files) == 0 {
		return codexLimits{}, errors.New("no Codex rollout files")
	}
	// Rollout names start with a timestamp, so reverse name order is newest first. A fresh file may hold no limits yet.
	slices.SortFunc(files, func(a, b string) int { return strings.Compare(filepath.Base(b), filepath.Base(a)) })
	var since int64
	for _, p := range files[:min(20, len(files))] {
		b, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		lines := strings.Split(string(b), "\n")
		for i := len(lines) - 1; i >= 0; i-- {
			l, refused, ok := codexEvent(lines[i])
			switch {
			case !ok:
			case refused:
				since = l.at
			default:
				if since > 0 {
					l.blocked = whyBlocked(l, since)
				}
				return l, nil
			}
		}
	}
	if since > 0 {
		return codexLimits{blocked: whyBlocked(codexLimits{}, since)}, nil
	}
	return codexLimits{}, errors.New("no rate_limits window in the 20 newest Codex rollouts")
}

func whyBlocked(last codexLimits, since int64) *CodexBlocked {
	b := &CodexBlocked{Reason: "5-hour limit", Since: since, ClearsBy: since + fiveHoursMS, Weekly: last.weekly, AsOf: last.at}
	if w := last.weekly; w != nil && w.Pct >= 99 && w.ResetsAt > since {
		b.Reason, b.ClearsBy, b.Exact = "weekly limit", w.ResetsAt, true
	} else if f := last.fiveHour; f != nil && f.ResetsAt > since {
		b.ClearsBy, b.Exact = f.ResetsAt, true
	}
	return b
}

// codexEvent reads one rollout line. ok is false when the line says nothing about limits.
func codexEvent(line string) (l codexLimits, refused, ok bool) {
	if !strings.Contains(line, `"rate_limits"`) {
		return l, false, false
	}
	type win struct {
		Used    float64 `json:"used_percent"`
		Minutes int     `json:"window_minutes"`
		Resets  int64   `json:"resets_at"`
	}
	var e struct {
		Timestamp time.Time `json:"timestamp"`
		Payload   struct {
			RL *struct {
				Primary   *win   `json:"primary"`
				Secondary *win   `json:"secondary"`
				Reached   string `json:"rate_limit_reached_type"`
			} `json:"rate_limits"`
		} `json:"payload"`
	}
	if json.Unmarshal([]byte(line), &e) != nil || e.Payload.RL == nil {
		return l, false, false
	}
	l.at = e.Timestamp.UnixMilli()
	for _, w := range []*win{e.Payload.RL.Primary, e.Payload.RL.Secondary} {
		if w == nil {
			continue
		}
		got := &Window{Pct: w.Used, ResetsAt: w.Resets * 1000}
		switch w.Minutes {
		case 300:
			l.fiveHour = got
		case 10080:
			l.weekly = got
		}
	}
	if l.fiveHour == nil && l.weekly == nil {
		return l, e.Payload.RL.Reached != "", e.Payload.RL.Reached != ""
	}
	return l, false, true
}
