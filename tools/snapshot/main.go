// snapshot builds the JSON document Command Center reads (docs/SNAPSHOT.md), so you can see your other Macs.
// It runs on one Mac. For each machine in snapshot.json it runs one read-only shell batch (locally, or over ssh with
// key login), parses it, adds Codex usage and an optional Claude usage fragment, then either serves the result at
// GET /command-center or writes it to a file.
//
//	go run ./tools/snapshot -config snapshot.json            serve on the configured address
//	go run ./tools/snapshot -config snapshot.json -out f.json write f.json every refreshSeconds
//	go run ./tools/snapshot -config snapshot.json -out f.json -once   write once and exit
//
// See the README section "See your other Macs". This is the reference implementation of the contract.
package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// loadConfig reads and checks snapshot.json.
func loadConfig(path string) (Config, error) {
	var cfg Config
	b, err := os.ReadFile(path)
	if err != nil {
		return cfg, err
	}
	if err := json.Unmarshal(b, &cfg); err != nil {
		return cfg, fmt.Errorf("%s: %w", path, err)
	}
	cfg.defaults()
	if len(cfg.Machines) == 0 {
		return cfg, errors.New("snapshot.json has no machines")
	}
	seen := map[string]bool{}
	for _, m := range cfg.Machines {
		if m.ID == "" || seen[m.ID] {
			return cfg, fmt.Errorf("machine id %q is empty or repeated", m.ID)
		}
		seen[m.ID] = true
		// An alias that starts with "-" would be read by ssh as an option.
		if strings.HasPrefix(m.SSH, "-") || strings.ContainsAny(m.SSH, " \t\n") {
			return cfg, fmt.Errorf("machine %q: ssh must be a host alias, got %q", m.ID, m.SSH)
		}
	}
	return cfg, nil
}

// isLoopback reports whether a listen address is reachable from this Mac only.
func isLoopback(addr string) bool {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return false
	}
	if host == "localhost" {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

// store holds the newest snapshot as encoded JSON. The server answers from it, so a request never waits on ssh.
type store struct {
	mu   sync.RWMutex
	body []byte
	at   time.Time
}

func (s *store) set(doc map[string]any) error {
	b, err := json.Marshal(doc)
	if err != nil {
		return err
	}
	s.mu.Lock()
	s.body, s.at = b, time.Now()
	s.mu.Unlock()
	return nil
}

func (s *store) get() ([]byte, time.Time) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.body, s.at
}

// handler serves GET /command-center (token-checked when one is set) and GET /healthz (open: it carries no data).
func handler(s *store, token string) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) {
		_, at := s.get()
		if at.IsZero() {
			http.Error(w, "no snapshot yet", http.StatusServiceUnavailable)
			return
		}
		fmt.Fprintf(w, "ok, snapshot %ds old\n", int(time.Since(at).Seconds()))
	})
	mux.HandleFunc("/command-center", func(w http.ResponseWriter, r *http.Request) {
		if token != "" {
			got := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
			if subtle.ConstantTimeCompare([]byte(got), []byte(token)) != 1 {
				http.Error(w, "unauthorized", http.StatusUnauthorized)
				return
			}
		}
		body, _ := s.get()
		if body == nil {
			http.Error(w, "no snapshot yet", http.StatusServiceUnavailable)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Write(body)
	})
	return mux
}

// writeAtomic writes through a temp file in the same directory, then renames, so a reader never sees half a file.
func writeAtomic(path string, b []byte) error {
	tmp, err := os.CreateTemp(filepath.Dir(path), ".snapshot-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err := tmp.Write(b); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}

func main() {
	cfgPath := flag.String("config", "snapshot.json", "config file")
	out := flag.String("out", "", "write the snapshot to this file instead of serving it")
	once := flag.Bool("once", false, "with -out: write once and exit")
	flag.Parse()

	cfg, err := loadConfig(*cfgPath)
	if err != nil {
		log.Fatal(err)
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	st := &store{}
	refresh := func() {
		doc := buildSnapshot(ctx, cfg, execRunner, time.Now)
		b, _ := json.Marshal(doc)
		if *out != "" {
			if err := writeAtomic(*out, b); err != nil {
				log.Printf("write %s: %v", *out, err)
			}
			return
		}
		if err := st.set(doc); err != nil {
			log.Printf("encode: %v", err)
		}
	}

	if *out != "" {
		refresh()
		if *once {
			return
		}
		log.Printf("writing %s every %ds", *out, cfg.RefreshSeconds)
		for tick := time.NewTicker(time.Duration(cfg.RefreshSeconds) * time.Second); ; {
			select {
			case <-ctx.Done():
				return
			case <-tick.C:
				refresh()
			}
		}
	}

	// The snapshot is the machines' process lists and load. Off this Mac it needs a token.
	if !isLoopback(cfg.Listen) && cfg.Token == "" {
		log.Fatalf("listen %s is not loopback: set \"token\" in %s, or listen on 127.0.0.1", cfg.Listen, *cfgPath)
	}
	go func() {
		refresh()
		for tick := time.NewTicker(time.Duration(cfg.RefreshSeconds) * time.Second); ; {
			select {
			case <-ctx.Done():
				return
			case <-tick.C:
				refresh()
			}
		}
	}()
	srv := &http.Server{Addr: cfg.Listen, Handler: handler(st, cfg.Token), ReadHeaderTimeout: 5 * time.Second}
	go func() { <-ctx.Done(); srv.Close() }()
	log.Printf("serving http://%s/command-center (%d machines, every %ds)", cfg.Listen, len(cfg.Machines), cfg.RefreshSeconds)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}
