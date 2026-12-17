package main

// batchScript is the one read-only command batch. It is fed to `sh -s` on stdin, locally or over ssh, so nothing is
// quoted on an ssh command line and nothing is installed on the other Mac. Every command only reads: uptime, top
// (two samples, no process list), vm_stat, memory_pressure (prints and exits), sysctl reads, df, ps. No sudo, no
// writes. Each section starts with an "@@name" marker; "@@end" proves the batch ran to the end.
const batchScript = `LC_ALL=C; export LC_ALL
echo '@@uptime'; uptime
echo '@@top'; top -l 2 -n 0 -s 1 2>/dev/null | grep -E '^(CPU usage|PhysMem)'
echo '@@vm_stat'; vm_stat
echo '@@memory_pressure'; memory_pressure 2>/dev/null | grep 'free percentage'
echo '@@swap'; sysctl vm.swapusage hw.memsize hw.ncpu
echo '@@df'; df -k /
echo '@@ps'; ps -axo rss=,pcpu=,comm=
echo '@@end'
`
