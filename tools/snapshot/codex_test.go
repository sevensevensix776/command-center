package main

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestCodexBlockedNamesTheLimitAndWhenItEnds(t *testing.T) {
	at := func(clock string) time.Time {
		v, err := time.Parse("15:04", clock)
		if err != nil {
			t.Fatal(err)
		}
		return time.Date(2026, 12, 21, v.Hour(), v.Minute(), 0, 0, time.UTC)
	}
	good := func(clock string, five, week float64, fiveResets, weekResets time.Time) string {
		return fmt.Sprintf(`{"timestamp":%q,"payload":{"rate_limits":{"primary":{"used_percent":%v,"window_minutes":300,"resets_at":%d},"secondary":{"used_percent":%v,"window_minutes":10080,"resets_at":%d}}}}`,
			at(clock).Format(time.RFC3339), five, fiveResets.Unix(), week, weekResets.Unix())
	}
	refused := func(clock string) string {
		return fmt.Sprintf(`{"timestamp":%q,"payload":{"rate_limits":{"primary":null,"secondary":null,"rate_limit_reached_type":"workspace_member_credits_depleted"}}}`, at(clock).Format(time.RFC3339))
	}
	sat := at("12:00").AddDate(0, 0, 5)
	for _, c := range []struct {
		name    string
		files   []string // oldest first
		reason  string   // "" = not blocked
		since   time.Time
		clears  time.Time
		exact   bool
		weekPct float64
	}{
		{"the open window is known", []string{good("10:00", 99, 37, at("13:00"), sat) + "\n" + refused("10:05"), refused("11:00")}, "5-hour limit", at("10:05"), at("13:00"), true, 37},
		{"the last reading's window has ended", []string{good("08:00", 0, 37, at("09:00"), sat), refused("16:00")}, "5-hour limit", at("16:00"), at("21:00"), false, 37},
		{"the week is used up", []string{good("10:00", 60, 100, at("13:00"), sat), refused("10:05")}, "weekly limit", at("10:05"), sat, true, 100},
		{"it works again", []string{refused("10:05"), good("13:10", 1, 38, at("18:10"), sat)}, "", time.Time{}, time.Time{}, false, 38},
	} {
		dir := t.TempDir()
		for i, body := range c.files {
			if err := os.WriteFile(filepath.Join(dir, fmt.Sprintf("rollout-%d.jsonl", i)), []byte(body+"\n"), 0o644); err != nil {
				t.Fatal(err)
			}
		}
		l, err := readCodexLimits(dir)
		if err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		if l.weekly == nil || l.weekly.Pct != c.weekPct {
			t.Errorf("%s: weekly %+v, want %v", c.name, l.weekly, c.weekPct)
		}
		if b := l.blocked; c.reason == "" {
			if b != nil {
				t.Errorf("%s: blocked %+v", c.name, b)
			}
		} else if b == nil || b.Reason != c.reason || b.Since != c.since.UnixMilli() || b.ClearsBy != c.clears.UnixMilli() || b.Exact != c.exact {
			t.Errorf("%s: %+v, want %s since %v by %v exact %v", c.name, b, c.reason, c.since, c.clears, c.exact)
		}
	}
}
