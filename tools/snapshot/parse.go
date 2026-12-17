package main

import (
	"math"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

// Machine is one entry of the snapshot's machines array (docs/SNAPSHOT.md). A pointer is nil when the batch did not
// report that number: the field is then left out, never written as zero.
type Machine struct {
	Name        string    `json:"name"`
	Reachable   bool      `json:"reachable"`
	Error       string    `json:"error,omitempty"`
	AsOf        int64     `json:"asOf"`
	CPUPct      *float64  `json:"cpuPct,omitempty"`
	MemUsedPct  *float64  `json:"memUsedPct,omitempty"`
	MemFreePct  *float64  `json:"memFreePct,omitempty"`
	SwapGB      *float64  `json:"swapGB,omitempty"`
	DiskUsedPct *float64  `json:"diskUsedPct,omitempty"`
	DiskFreeGB  *float64  `json:"diskFreeGB,omitempty"`
	UptimeS     *int64    `json:"uptimeS,omitempty"`
	Load        []float64 `json:"load,omitempty"`
	Cores       *int      `json:"cores,omitempty"`
	Top         []TopProc `json:"top,omitempty"`
	TopCPU      []TopProc `json:"topCpu,omitempty"`
}

// TopProc is one program: every process with that name, summed.
type TopProc struct {
	Name   string  `json:"name"`
	RSSGB  float64 `json:"rssGB"`
	CPUPct float64 `json:"cpuPct"`
}

const topN = 5

var (
	loadRE    = regexp.MustCompile(`load averages?:\s*([\d.]+)[ ,]+([\d.]+)[ ,]+([\d.]+)`)
	idleRE    = regexp.MustCompile(`([\d.]+)% idle`)
	pageRE    = regexp.MustCompile(`page size of (\d+) bytes`)
	pressRE   = regexp.MustCompile(`free percentage:\s*(\d+)%`)
	swapRE    = regexp.MustCompile(`used = ([\d.]+)M`)
	memsizeRE = regexp.MustCompile(`hw\.memsize:\s*(\d+)`)
	ncpuRE    = regexp.MustCompile(`hw\.ncpu:\s*(\d+)`)
	upRE      = regexp.MustCompile(`\bup\s+(.*?),\s+\d+\s+users?`)
)

func fp(v float64) *float64    { return &v }
func round1(v float64) float64 { return math.Round(v*10) / 10 }

func num(s string) (float64, bool) {
	f, err := strconv.ParseFloat(s, 64)
	if err != nil || math.IsNaN(f) || math.IsInf(f, 0) {
		return 0, false
	}
	return f, true
}

// sections splits the batch output at its "@@name" marker lines.
func sections(out string) map[string]string {
	m := map[string]string{}
	name := ""
	var b strings.Builder
	flush := func() {
		if name != "" {
			m[name] = b.String()
		}
		b.Reset()
	}
	for _, line := range strings.Split(out, "\n") {
		if strings.HasPrefix(line, "@@") {
			flush()
			name = strings.TrimSpace(line[2:])
			continue
		}
		if name != "" {
			b.WriteString(line)
			b.WriteByte('\n')
		}
	}
	flush()
	return m
}

// complete reports whether the batch ran to its end marker. A cut-off batch (ssh dropped mid-run) must not pass.
func complete(out string) bool {
	_, ok := sections(out)["end"]
	return ok
}

// parseBatch turns one machine's batch output into a Machine. It is lenient: a section that is missing or
// unreadable leaves its fields nil. A batch that yields no number at all is unreachable, not zeros.
func parseBatch(name string, atMS int64, out string) Machine {
	m := Machine{Name: name, AsOf: atMS}
	sec := sections(out)
	got := 0
	if mm := loadRE.FindStringSubmatch(sec["uptime"]); mm != nil {
		a, ok1 := num(mm[1])
		b, ok2 := num(mm[2])
		c, ok3 := num(mm[3])
		if ok1 && ok2 && ok3 {
			m.Load = []float64{a, b, c}
			got++
		}
	}
	if secs, ok := parseUptime(sec["uptime"]); ok {
		m.UptimeS = &secs
		got++
	}
	// top prints the CPU line twice (since boot, then over the interval); the last one is the live one.
	if all := idleRE.FindAllStringSubmatch(sec["top"], -1); len(all) > 0 {
		if v, ok := num(all[len(all)-1][1]); ok {
			m.CPUPct = fp(round1(100 - v))
			got++
		}
	}
	if mm := pressRE.FindStringSubmatch(sec["memory_pressure"]); mm != nil {
		if v, ok := num(mm[1]); ok {
			m.MemFreePct = fp(v)
			got++
		}
	}
	totalMB := 0.0
	if mm := ncpuRE.FindStringSubmatch(sec["swap"]); mm != nil {
		if n, err := strconv.Atoi(mm[1]); err == nil && n > 0 {
			m.Cores = &n
		}
	}
	if mm := memsizeRE.FindStringSubmatch(sec["swap"]); mm != nil {
		if v, ok := num(mm[1]); ok {
			totalMB = v / 1048576
		}
	}
	if mm := swapRE.FindStringSubmatch(sec["swap"]); mm != nil {
		if v, ok := num(mm[1]); ok {
			m.SwapGB = fp(round1(v / 1024))
			got++
		}
	}
	if used, ok := memUsedPct(sec["vm_stat"], totalMB); ok {
		m.MemUsedPct = fp(used)
		got++
	} else if m.MemFreePct != nil {
		m.MemUsedPct = fp(100 - *m.MemFreePct)
	}
	if used, free, ok := parseDisk(sec["df"]); ok {
		m.DiskUsedPct, m.DiskFreeGB = fp(used), fp(free)
		got++
	}
	if top, topCPU, ok := parsePS(sec["ps"]); ok {
		m.Top, m.TopCPU = top, topCPU
		got++
	}
	m.Reachable = got > 0
	if !m.Reachable {
		m.Error = "the batch gave no readable numbers"
	}
	return m
}

// memUsedPct is used memory the way the Stats app counts it: active + inactive + speculative + wired + compressor
// - purgeable - file-backed, over total RAM. It needs the page size and total RAM.
func memUsedPct(vm string, totalMB float64) (float64, bool) {
	p := pageRE.FindStringSubmatch(vm)
	if p == nil || totalMB <= 0 {
		return 0, false
	}
	size, ok := num(p[1])
	if !ok {
		return 0, false
	}
	pg := func(label string) float64 {
		if m := regexp.MustCompile(label + `:\s+(\d+)`).FindStringSubmatch(vm); m != nil {
			v, _ := num(m[1])
			return v
		}
		return 0
	}
	used := pg("Pages active") + pg("Pages inactive") + pg("Pages speculative") + pg("Pages wired down") +
		pg("Pages occupied by compressor") - pg("Pages purgeable") - pg("File-backed pages")
	if used <= 0 {
		return 0, false
	}
	return round1(math.Min(100, used*size/1048576/totalMB*100)), true
}

// parseDisk reads the last line of `df -k /`. On APFS the Used column counts one volume only, so used percent is
// 1 - available/total, which is what a person expects ("how full is the disk").
func parseDisk(df string) (usedPct, freeGB float64, ok bool) {
	lines := strings.Split(strings.TrimSpace(df), "\n")
	if len(lines) < 2 {
		return 0, 0, false
	}
	f := strings.Fields(lines[len(lines)-1])
	if len(f) < 4 {
		return 0, 0, false
	}
	total, ok1 := num(f[1])
	avail, ok2 := num(f[3])
	if !ok1 || !ok2 || total <= 0 {
		return 0, 0, false
	}
	return round1((1 - avail/total) * 100), round1(avail / 1048576), true
}

// parseUptime reads uptime's "up 13 days, 14:30," / "up 11:19," / "up 45 mins," into seconds.
func parseUptime(text string) (int64, bool) {
	m := upRE.FindStringSubmatch(text)
	if m == nil {
		return 0, false
	}
	var secs int64
	found := false
	for _, part := range strings.Split(m[1], ",") {
		part = strings.TrimSpace(part)
		if h, mm, isClock := strings.Cut(part, ":"); isClock {
			hh, e1 := strconv.ParseInt(h, 10, 64)
			mi, e2 := strconv.ParseInt(mm, 10, 64)
			if e1 != nil || e2 != nil {
				return 0, false
			}
			secs += hh*3600 + mi*60
			found = true
			continue
		}
		fields := strings.Fields(part)
		if len(fields) != 2 {
			return 0, false
		}
		n, err := strconv.ParseInt(fields[0], 10, 64)
		if err != nil {
			return 0, false
		}
		switch {
		case strings.HasPrefix(fields[1], "day"):
			secs += n * 86400
		case strings.HasPrefix(fields[1], "hr"), strings.HasPrefix(fields[1], "hour"):
			secs += n * 3600
		case strings.HasPrefix(fields[1], "min"):
			secs += n * 60
		case strings.HasPrefix(fields[1], "sec"):
			secs += n
		default:
			return 0, false
		}
		found = true
	}
	return secs, found
}

// programName is the executable name of one ps "comm" value: a path gives its last element (which may hold spaces,
// "Google Chrome Helper (Renderer)"); a process that rewrote its title gives its first word.
func programName(comm string) string {
	comm = strings.TrimSpace(comm)
	if strings.HasPrefix(comm, "/") {
		if i := strings.LastIndex(comm, "/"); i >= 0 && i < len(comm)-1 {
			return comm[i+1:]
		}
		return comm
	}
	if f := strings.Fields(comm); len(f) > 0 {
		return f[0]
	}
	return ""
}

// parsePS groups "rss pcpu comm" lines by program and returns the top programs by RAM and by CPU.
func parsePS(text string) (byRAM, byCPU []TopProc, ok bool) {
	type acc struct{ kb, cpu float64 }
	by := map[string]*acc{}
	for _, line := range strings.Split(text, "\n") {
		f := strings.Fields(line)
		if len(f) < 3 {
			continue
		}
		kb, ok1 := num(f[0])
		cpu, ok2 := num(f[1])
		name := programName(strings.Join(f[2:], " "))
		if !ok1 || !ok2 || name == "" {
			continue
		}
		ok = true
		a := by[name]
		if a == nil {
			a = &acc{}
			by[name] = a
		}
		a.kb += kb
		a.cpu += cpu
	}
	var all []TopProc
	for name, a := range by {
		all = append(all, TopProc{Name: name, RSSGB: round2(a.kb / 1048576), CPUPct: round1(a.cpu)})
	}
	cut := func(less func(a, b TopProc) bool) []TopProc {
		s := append([]TopProc(nil), all...)
		sort.Slice(s, func(i, j int) bool {
			if less(s[i], s[j]) != less(s[j], s[i]) {
				return less(s[i], s[j])
			}
			return s[i].Name < s[j].Name
		})
		if len(s) > topN {
			s = s[:topN]
		}
		return s
	}
	return cut(func(a, b TopProc) bool { return a.RSSGB > b.RSSGB }),
		cut(func(a, b TopProc) bool { return a.CPUPct > b.CPUPct }), ok
}

func round2(v float64) float64 { return math.Round(v*100) / 100 }
