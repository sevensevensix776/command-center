package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"
)

var update = flag.Bool("update", false, "rewrite testdata/snapshot.golden.json")

var fixedNow = func() time.Time { return time.UnixMilli(1800000000000) }

func sample(t *testing.T) string {
	t.Helper()
	b, err := os.ReadFile("testdata/batch.sample.txt")
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// The numbers below are worked out by hand from testdata/batch.sample.txt.
func TestParseBatch(t *testing.T) {
	m := parseBatch("a", 1, sample(t))
	if !m.Reachable || m.Error != "" {
		t.Fatalf("not reachable: %+v", m)
	}
	eq := func(name string, got *float64, want float64) {
		t.Helper()
		if got == nil || *got != want {
			t.Errorf("%s = %v, want %v", name, got, want)
		}
	}
	eq("cpuPct (100 - last idle 82)", m.CPUPct, 18)
	eq("memFreePct", m.MemFreePct, 38)
	// (300000+200000+10000+150000+100000-40000-120000) pages * 16384 B / 32 GiB = 600000*16384/2^35 = 28.6%
	eq("memUsedPct", m.MemUsedPct, 28.6)
	eq("swapGB (1228.8 MB)", m.SwapGB, 1.2)
	eq("diskUsedPct (1 - 325/500)", m.DiskUsedPct, 35)
	eq("diskFreeGB (325000000 KB)", m.DiskFreeGB, 309.9)
	if m.UptimeS == nil || *m.UptimeS != 13*86400+14*3600+30*60 {
		t.Errorf("uptimeS = %v", m.UptimeS)
	}
	if m.Cores == nil || *m.Cores != 8 {
		t.Errorf("cores = %v, want 8", m.Cores)
	}
	if len(m.Load) != 3 || m.Load[0] != 1.2 || m.Load[2] != 1.4 {
		t.Errorf("load = %v", m.Load)
	}
	// Programs are summed by executable name: the two renderer helpers are one entry of about 1.91 GB.
	if m.Top[0].Name != "Xcode" || m.Top[0].RSSGB != 6.2 {
		t.Errorf("top[0] = %+v", m.Top[0])
	}
	var found bool
	for _, p := range m.Top {
		if p.Name == "Browser Helper (Renderer)" && p.RSSGB == 1.91 && p.CPUPct == 4 {
			found = true
		}
	}
	if !found {
		t.Errorf("renderer helpers not summed: %+v", m.Top)
	}
	if len(m.Top) != topN || m.TopCPU[0].Name != "Browser Helper (Renderer)" {
		t.Errorf("top lists: %+v / %+v", m.Top, m.TopCPU)
	}
}

// A machine that does not answer carries an error and no numbers, never zeros.
func TestUnreachableMachine(t *testing.T) {
	run := func(ctx context.Context, m MachineCfg, script string) (string, error) {
		if m.ID == "down" {
			return "", errors.New("exit status 255: ssh: connect to host down port 22: Operation timed out")
		}
		return sample(t), nil
	}
	ms := collectAll(context.Background(), run, []MachineCfg{{ID: "up"}, {ID: "down", SSH: "down"}, {ID: "cut", SSH: "cut"}}, time.Second, fixedNow)
	if !ms[0].Reachable {
		t.Errorf("up: %+v", ms[0])
	}
	b, _ := json.Marshal(ms[1])
	if ms[1].Reachable || !strings.Contains(ms[1].Error, "timed out") {
		t.Errorf("down: %s", b)
	}
	for _, k := range []string{"cpuPct", "memUsedPct", "diskFreeGB", "load", "top"} {
		if strings.Contains(string(b), `"`+k+`"`) {
			t.Errorf("unreachable machine carries %s: %s", k, b)
		}
	}
	// A batch cut off before @@end (ssh dropped) is an error too, not a half-filled machine.
	cut := collectOne(context.Background(), func(context.Context, MachineCfg, string) (string, error) {
		return strings.SplitN(sample(t), "@@df", 2)[0], nil
	}, MachineCfg{ID: "cut"}, time.Second, fixedNow)
	if cut.Reachable || cut.Error == "" || cut.CPUPct != nil {
		t.Errorf("cut: %+v", cut)
	}
}

// A hung machine hits its own timeout and the others still answer.
func TestTimeout(t *testing.T) {
	run := func(ctx context.Context, m MachineCfg, script string) (string, error) {
		if m.ID == "hung" {
			<-ctx.Done()
			return "", errors.New("timed out")
		}
		return sample(t), nil
	}
	start := time.Now()
	ms := collectAll(context.Background(), run, []MachineCfg{{ID: "hung"}, {ID: "ok"}}, 100*time.Millisecond, fixedNow)
	if ms[0].Reachable || !ms[1].Reachable || time.Since(start) > 2*time.Second {
		t.Errorf("hung=%+v ok=%v after %v", ms[0], ms[1].Reachable, time.Since(start))
	}
}

// The produced document is pinned to testdata/snapshot.golden.json, and Tests/run.sh decodes that same file with the
// app's own Swift decoder, so a change that the app cannot read fails there. Regenerate: go test ./tools/snapshot -update
func TestContractGolden(t *testing.T) {
	run := func(ctx context.Context, m MachineCfg, script string) (string, error) {
		if m.ID == "down" {
			return "", errors.New("exit status 255: connection timed out")
		}
		return sample(t), nil
	}
	cfg := Config{Machines: []MachineCfg{{ID: "this"}, {ID: "down", SSH: "down"}}, CodexDir: "off", UsageFile: "testdata/usage.fragment.json"}
	cfg.defaults()
	doc := buildSnapshot(context.Background(), cfg, run, fixedNow)
	got, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		t.Fatal(err)
	}
	got = append(got, '\n')
	if *update {
		if err := os.WriteFile("testdata/snapshot.golden.json", got, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	want, err := os.ReadFile("testdata/snapshot.golden.json")
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != string(want) {
		t.Errorf("snapshot differs from testdata/snapshot.golden.json (run with -update if intended):\n%s", got)
	}
}

// No usage source: the claude section is absent (the app hides it), not an error and not zeros.
func TestNoUsageSourceOmitsSection(t *testing.T) {
	cfg := Config{Machines: []MachineCfg{{ID: "this"}}, CodexDir: "off", UsageFile: "testdata/does-not-exist.json"}
	cfg.defaults()
	doc := buildSnapshot(context.Background(), cfg, func(context.Context, MachineCfg, string) (string, error) { return sample(t), nil }, fixedNow)
	if _, ok := doc["claude"]; ok {
		t.Errorf("claude present: %v", doc["claude"])
	}
}

func TestCodexRollout(t *testing.T) {
	c, err := readCodexLimits("testdata/codex")
	if err != nil || c.fiveHour == nil || c.weekly == nil || c.blocked != nil {
		t.Fatalf("%v %+v", err, c)
	}
	// The LAST rate_limits event wins; resets_at is seconds, the snapshot wants ms.
	if c.fiveHour.Pct != 14 || c.weekly.Pct != 22 || c.weekly.ResetsAt != 1800345600000 {
		t.Errorf("%+v %+v", c.fiveHour, c.weekly)
	}
}

func TestServerToken(t *testing.T) {
	s := &store{}
	h := handler(s, "secret")
	do := func(path, auth string) int {
		r := httptest.NewRequest("GET", path, nil)
		if auth != "" {
			r.Header.Set("Authorization", auth)
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w.Code
	}
	if do("/command-center", "") != http.StatusUnauthorized || do("/command-center", "Bearer wrong") != http.StatusUnauthorized {
		t.Error("a request without the token got through")
	}
	if do("/command-center", "Bearer secret") != http.StatusServiceUnavailable {
		t.Error("before the first sample the server should say 503")
	}
	s.set(map[string]any{"asOf": 1})
	if do("/command-center", "Bearer secret") != 200 || do("/healthz", "") != 200 {
		t.Error("served snapshot and healthz should both be 200")
	}
}

func TestListenNeedsToken(t *testing.T) {
	for addr, want := range map[string]bool{"127.0.0.1:8777": true, "localhost:1": true, "[::1]:1": true, "0.0.0.0:8777": false, ":8777": false} {
		if isLoopback(addr) != want {
			t.Errorf("isLoopback(%s) != %v", addr, want)
		}
	}
}
