package systest

import "core:fmt"
import "core:slice"
import "core:sync"
import "core:time"
import sys "../sys"

main :: proc() {
	sys.start(nil, nil)
	time.sleep(1100 * time.Millisecond)
	sync.lock(&sys.shared.lock)
	s := sys.shared.snap
	fmt.printfln("cpu user %.1f sys %.1f cores %d (P %d E %d)", s.cpu_user, s.cpu_sys, len(s.cores), s.p_cores, s.e_cores)
	for c, i in s.cores do fmt.printf("%d:%.0f/%.0f ", i, c.user, c.sys)
	fmt.println()
	fmt.printfln("mem %+v", s.mem)
	fmt.printfln("net down %.0f up %.0f main %s %s gw %s dns %s", s.down_bps, s.up_bps, s.main_iface, s.main_addr, s.gateway, s.dns)
	for f in s.ifaces do fmt.printfln("  %s %s up=%v lo=%v %.0f/%.0f", f.name, f.addr, f.up, f.loopback, f.down_bps, f.up_bps)
	fmt.printfln("disk r %.0f w %.0f used %d / %d", s.disk_read, s.disk_write, s.disk_used/1e9, s.disk_total/1e9)
	procs := slice.clone(s.procs)
	slice.sort_by(procs, proc(a, b: sys.Proc) -> bool { return a.cpu > b.cpu })
	restricted := 0
	for p in procs do if p.restricted do restricted += 1
	fmt.printfln("procs %d restricted %d conns %d", len(procs), restricted, len(s.conns))
	for p in procs[:25] do fmt.printfln("  %6d %-28s %-10s cpu %6.1f mem %5dM thr %3d ports %v  | %.60s", p.pid, p.name, p.user, p.cpu, p.mem >> 20, p.threads, p.ports, p.args)
	for p in procs do if len(p.ports) > 0 do fmt.printfln("  PORTS %d %s %v conns %d", p.pid, p.name, p.ports, p.conns)
	for c in s.conns[:min(15, len(s.conns))] do fmt.printfln("  conn %d tcp=%v %s:%d -> %s:%d st %d", c.pid, c.tcp, c.local, c.lport, c.remote, c.rport, c.state)
	sync.unlock(&sys.shared.lock)
}
