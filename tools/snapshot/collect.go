package main

import (
	"bytes"
	"context"
	"fmt"
	"os/exec"
	"strings"
	"sync"
	"time"
)

// MachineCfg is one entry of "machines" in snapshot.json. SSH is "" for the Mac the program runs on, else an ssh
// host alias from ~/.ssh/config (key login only).
type MachineCfg struct {
	ID    string `json:"id"`
	Label string `json:"label"`
	SSH   string `json:"ssh"`
}

// runner runs the batch for one machine and returns its stdout. Tests replace it; the real one is execRunner.
type runner func(ctx context.Context, m MachineCfg, script string) (string, error)

// execRunner runs the script with `sh -s` here, or through ssh. BatchMode makes ssh fail at once instead of asking
// for a password, and ConnectTimeout bounds a dead host. The script goes on stdin: nothing is quoted or installed.
func execRunner(ctx context.Context, m MachineCfg, script string) (string, error) {
	var cmd *exec.Cmd
	if m.SSH == "" {
		cmd = exec.CommandContext(ctx, "/bin/sh", "-s")
	} else {
		// "--" stops an alias that starts with "-" from being read as an ssh option.
		cmd = exec.CommandContext(ctx, "ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
			"-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2", "--", m.SSH, "sh", "-s")
	}
	cmd.Stdin = strings.NewReader(script)
	var out, errb bytes.Buffer
	cmd.Stdout, cmd.Stderr = &out, &errb
	err := cmd.Run()
	if ctx.Err() != nil {
		return "", fmt.Errorf("timed out")
	}
	if err != nil {
		return "", fmt.Errorf("%v: %s", err, shortText(errb.String()))
	}
	return out.String(), nil
}

// shortText keeps an error to one short line (ssh stderr can hold a banner).
func shortText(s string) string {
	s = strings.Join(strings.Fields(s), " ")
	if r := []rune(s); len(r) > 160 {
		s = string(r[:160])
	}
	return s
}

// collectOne samples one machine. It never fails: a machine that does not answer is a Machine with
// reachable=false and the reason in error, with no numbers.
func collectOne(ctx context.Context, run runner, m MachineCfg, timeout time.Duration, now func() time.Time) Machine {
	at := now().UnixMilli()
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	out, err := run(ctx, m, batchScript)
	switch {
	case err != nil:
		return Machine{Name: m.ID, AsOf: at, Error: err.Error()}
	case !complete(out):
		return Machine{Name: m.ID, AsOf: at, Error: "incomplete output (the connection dropped mid-batch)"}
	}
	return parseBatch(m.ID, at, out)
}

// collectAll samples every machine at once, so one dead host costs one timeout, not one per host. Order is kept.
func collectAll(ctx context.Context, run runner, ms []MachineCfg, timeout time.Duration, now func() time.Time) []Machine {
	out := make([]Machine, len(ms))
	var wg sync.WaitGroup
	for i, m := range ms {
		wg.Add(1)
		go func() {
			defer wg.Done()
			out[i] = collectOne(ctx, run, m, timeout, now)
		}()
	}
	wg.Wait()
	return out
}
