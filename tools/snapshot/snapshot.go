package main

import (
	"context"
	"os"
	"path/filepath"
	"time"
)

// Config is snapshot.json. Everything but machines has a default.
type Config struct {
	Listen         string       `json:"listen"`         // HTTP mode address, default 127.0.0.1:8777
	Token          string       `json:"token"`          // optional bearer token for HTTP mode; required off loopback
	RefreshSeconds int          `json:"refreshSeconds"` // how often to sample, default 30
	TimeoutSeconds int          `json:"timeoutSeconds"` // per machine, default 25
	Machines       []MachineCfg `json:"machines"`
	UsageFile      string       `json:"usageFile"` // JSON fragment merged into "claude"
	CodexDir       string       `json:"codexDir"`  // default ~/.codex/sessions; "off" turns Codex off
}

func (c *Config) defaults() {
	if c.Listen == "" {
		c.Listen = "127.0.0.1:8777"
	}
	if c.RefreshSeconds < 5 {
		c.RefreshSeconds = 30
	}
	if c.TimeoutSeconds <= 0 {
		c.TimeoutSeconds = 25
	}
	if c.CodexDir == "" {
		if home, err := os.UserHomeDir(); err == nil {
			c.CodexDir = filepath.Join(home, ".codex", "sessions")
		}
	}
}

// buildSnapshot samples every machine and the usage sources. The result is the document the app reads
// (docs/SNAPSHOT.md). Usage sections are best effort: a source that is missing leaves its section out, and a source
// that is present but unreadable puts the reason in the section's own error field.
func buildSnapshot(ctx context.Context, cfg Config, run runner, now func() time.Time) map[string]any {
	doc := map[string]any{
		"asOf":     now().UnixMilli(),
		"machines": collectAll(ctx, run, cfg.Machines, time.Duration(cfg.TimeoutSeconds)*time.Second, now),
	}
	claude := map[string]any{}
	if cfg.UsageFile != "" {
		frag, err := readUsageFile(cfg.UsageFile)
		if err != nil {
			claude["error"] = "usageFile: " + err.Error()
		}
		for k, v := range frag {
			claude[k] = v
		}
	}
	if cfg.CodexDir != "off" && cfg.CodexDir != "" {
		// A machine with no Codex install has no sessions dir: that is absence, not an error.
		if _, err := os.Stat(cfg.CodexDir); err == nil {
			if l, err := readCodexLimits(cfg.CodexDir); err != nil {
				claude["codexError"] = err.Error()
			} else if l.blocked != nil {
				claude["codexBlocked"] = l.blocked
			} else {
				claude["codex"] = &Codex{l.fiveHour, l.weekly, l.at}
			}
		}
	}
	if len(claude) > 0 {
		if _, ok := claude["asOf"]; !ok {
			claude["asOf"] = now().UnixMilli()
		}
		doc["claude"] = claude
	}
	return doc
}
