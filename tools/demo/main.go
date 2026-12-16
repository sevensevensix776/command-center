// Demo server: serves docs/snapshot.example.json at /command-center with every timestamp moved so the example's
// asOf becomes "now". Lets you try the app (or take a screenshot) with no real data source.
//
//	go run ./tools/demo [-addr 127.0.0.1:8770] [-file docs/snapshot.example.json]
package main

import (
	"encoding/json"
	"flag"
	"log"
	"net/http"
	"os"
	"time"
)

// Keys whose numbers are unix-millisecond times; the rest of the snapshot is left alone.
var timeKeys = map[string]bool{"asOf": true, "resetsAt": true, "t": true, "startedMs": true, "endedMs": true, "lastActiveMs": true}

func shift(v any, key string, by int64) any {
	switch x := v.(type) {
	case map[string]any:
		for k, e := range x {
			x[k] = shift(e, k, by)
		}
	case []any:
		for i, e := range x {
			x[i] = shift(e, key, by)
		}
	case float64:
		if timeKeys[key] && x > 1e12 {
			return int64(x) + by
		}
	}
	return v
}

func main() {
	addr := flag.String("addr", "127.0.0.1:8770", "listen address")
	file := flag.String("file", "docs/snapshot.example.json", "snapshot to serve")
	flag.Parse()
	http.HandleFunc("/command-center", func(w http.ResponseWriter, r *http.Request) {
		raw, err := os.ReadFile(*file)
		if err != nil {
			http.Error(w, err.Error(), 500)
			return
		}
		var doc map[string]any
		if err := json.Unmarshal(raw, &doc); err != nil {
			http.Error(w, err.Error(), 500)
			return
		}
		base, _ := doc["asOf"].(float64)
		out := shift(doc, "", time.Now().UnixMilli()-int64(base))
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(out)
	})
	log.Printf("serving %s at http://%s/command-center", *file, *addr)
	log.Fatal(http.ListenAndServe(*addr, nil))
}
