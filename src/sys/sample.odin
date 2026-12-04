package sys

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:mem"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import "core:thread"
import "core:time"
import vmem "core:mem/virtual"
import CF "core:sys/darwin/CoreFoundation"

HIST :: 600

Ring :: struct {
	buf:  [HIST]f32,
	head: int,
	n:    int,
}

ring_push :: proc(r: ^Ring, v: f32) {
	r.buf[r.head] = v
	r.head = (r.head + 1) % HIST
	r.n = min(r.n + 1, HIST)
}

// i = 0 is the oldest of the last `count` values.
ring_get :: proc(r: ^Ring, count, i: int) -> f32 {
	k := min(count, r.n)
	if i < count - k do return 0
	idx := (r.head - count + i + HIST * 2) % HIST
	return r.buf[idx]
}

ring_last :: proc(r: ^Ring) -> f32 {
	if r.n == 0 do return 0
	return r.buf[(r.head - 1 + HIST) % HIST]
}

ring_max :: proc(r: ^Ring, count: int) -> f32 {
	m: f32 = 0
	for i in 0 ..< min(count, r.n) do m = max(m, r.buf[(r.head - 1 - i + HIST * 2) % HIST])
	return m
}

Proc :: struct {
	pid, ppid:  i32,
	uid:        u32,
	user:       string,
	name:       string, // display name, e.g. "node · vite"
	exe:        string, // executable basename
	path:       string,
	args:       string, // whole command line
	start:      i64,
	threads:    i32,
	cpu:        f32,
	mem:        u64,
	ports:      []u16,
	conns:      int,
	restricted: bool,
	exited:     f64, // unix time it was last seen, for processes that are gone
}

Core :: struct {
	user, sys: f32,
}

Mem :: struct {
	total, used, app, wired, compressed, cached, free: u64,
	swap_used, swap_total:                              u64,
}

Iface :: struct {
	name, addr: string,
	up:         bool,
	loopback:   bool,
	down_bps:   f64,
	up_bps:     f64,
	total_in:   u64,
	total_out:  u64,
}

Conn :: struct {
	pid:          i32,
	tcp:          bool,
	v6:           bool,
	local:        string,
	remote:       string,
	lport, rport: u16,
	state:        int,
}

Snapshot :: struct {
	refs:        int,
	arena:       vmem.Arena,
	time:        f64,
	procs:       []Proc,
	cores:       []Core,
	p_cores:     int,
	e_cores:     int,
	cpu_user:    f32,
	cpu_sys:     f32,
	mem:         Mem,
	ifaces:      []Iface,
	main_iface:  string,
	main_addr:   string,
	down_bps:    f64,
	up_bps:      f64,
	disk_read:   f64,
	disk_write:  f64,
	disk_used:   u64,
	disk_total:  u64,
	conns:       []Conn,
	gateway:     string,
	dns:         string,
	session_in:  u64,
	session_out: u64,
}

Hist :: struct {
	cpu:  Ring,
	mem:  Ring,
	seen: u64,
}

// Shared with the UI. Hold `lock` while reading snapshot or history.
Shared :: struct {
	lock:       sync.Mutex,
	snap:       ^Snapshot,
	fresh:      bool, // a new snapshot since the UI last looked
	cpu:        Ring,
	cpu_sys:    Ring,
	net_down:   Ring,
	net_up:     Ring,
	disk_read:  Ring,
	disk_write: Ring,
	procs:      map[i32]^Hist,
	gone:       [dynamic]Proc, // processes that exited in the last minute
	gone_arena: vmem.Arena,
	wake:       proc(data: rawptr),
	wake_data:  rawptr,
	interval:   time.Duration,
	quit:       bool,
}

shared: Shared

@(private)
Static :: struct {
	start:      i64,
	name, exe:  string,
	path, args: string,
	user:       string,
	restricted: bool,
}

@(private)
Prev_Cpu :: struct {
	ticks: u64,
	start: i64,
}

@(private)
Sampler :: struct {
	timebase:      f64,
	page:          u64,
	statics:       map[i32]Static,
	static_alloc:  mem.Allocator,
	prev_proc:     map[i32]Prev_Cpu,
	prev_time:     time.Tick,
	prev_cores:    [][4]u64,
	prev_if:       map[string][2]u32,
	if_total:      map[string][2]u64,
	prev_disk:     [2]u64,
	have_disk:     bool,
	users:         map[u32]string,
	pid_buf:       []i32,
	arg_buf:       []u8,
	ports:         map[i32][]u16,
	conn_count:    map[i32]int,
	conns:         [dynamic]Conn,
	conn_arena:    vmem.Arena,
	tick:          int,
	last:          ^Snapshot,
	my_uid:        u32,
	p_cores:       int,
	e_cores:       int,
	gateway, dns:  string,
	main_iface:    string,
	key_read:      CFStringRef,
	key_write:     CFStringRef,
	key_stats:     CFStringRef,
	first_in:      u64,
	first_out:     u64,
	have_first:    bool,
}

start :: proc(wake: proc(data: rawptr), wake_data: rawptr, interval := time.Second) {
	shared.wake = wake
	shared.wake_data = wake_data
	shared.interval = interval
	s := new(Sampler)
	sampler_init(s)
	sample(s) // primes the deltas
	time.sleep(250 * time.Millisecond)
	sample(s)
	thread.create_and_start_with_data(s, proc(data: rawptr) {
		s := (^Sampler)(data)
		for !shared.quit {
			time.sleep(shared.interval)
			sample(s)
			free_all(context.temp_allocator)
			if shared.wake != nil do shared.wake(shared.wake_data)
		}
	})
}

@(private)
sampler_init :: proc(s: ^Sampler) {
	tb: mach_timebase_info_data
	mach_timebase_info(&tb)
	s.timebase = f64(tb.numer) / f64(tb.denom)
	s.page = u64(vm_kernel_page_size)
	s.static_alloc = context.allocator
	s.pid_buf = make([]i32, 8192)
	s.arg_buf = make([]u8, 256 * 1024)
	s.my_uid = getuid()
	s.p_cores = int(sysctl_int("hw.perflevel0.logicalcpu"))
	s.e_cores = int(sysctl_int("hw.perflevel1.logicalcpu"))
	s.key_read = CFStringRef(CF.StringCreateWithCString(nil, "Bytes (Read)", CF.StringEncoding(CF.StringBuiltInEncodings.UTF8)))
	s.key_write = CFStringRef(CF.StringCreateWithCString(nil, "Bytes (Write)", CF.StringEncoding(CF.StringBuiltInEncodings.UTF8)))
	s.key_stats = CFStringRef(CF.StringCreateWithCString(nil, "Statistics", CF.StringEncoding(CF.StringBuiltInEncodings.UTF8)))
	s.dns = read_dns()
	s.gateway, s.main_iface = read_default_route()
}

sysctl_int :: proc(name: cstring) -> i64 {
	v: i64
	size := c.size_t(size_of(v))
	if sysctlbyname(name, &v, &size, nil, 0) != 0 do return 0
	if size == 4 do return i64((transmute([2]i32)v)[0])
	return v
}

@(private)
read_dns :: proc() -> string {
	data, ok := read_file("/etc/resolv.conf")
	if !ok do return ""
	defer delete(data)
	rest := data
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(line, "nameserver") {
			return strings.clone(strings.trim_space(line[len("nameserver"):]))
		}
	}
	return ""
}

@(private)
read_file :: proc(path: string) -> (string, bool) {
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	f := posix.fopen(cpath, "r")
	if f == nil do return "", false
	defer posix.fclose(f)
	b: strings.Builder
	buf: [4096]u8
	for {
		n := posix.fread(&buf, 1, len(buf), f)
		if n == 0 do break
		strings.write_bytes(&b, buf[:n])
	}
	return strings.to_string(b), true
}

// The default route's gateway and interface.
@(private)
read_default_route :: proc() -> (gateway, iface: string) {
	f := posix.popen("/sbin/route -n get default 2>/dev/null", "r")
	if f == nil do return
	defer posix.pclose(f)
	line: [512]u8
	for posix.fgets(raw_data(line[:]), len(line), f) != nil {
		l := strings.trim_space(string(cstring(&line[0])))
		if v, ok := strings.substring_from(l, len("gateway:")); ok && strings.has_prefix(l, "gateway:") do gateway = strings.clone(strings.trim_space(v))
		if v, ok := strings.substring_from(l, len("interface:")); ok && strings.has_prefix(l, "interface:") do iface = strings.clone(strings.trim_space(v))
	}
	return
}

@(private)
user_name :: proc(s: ^Sampler, uid: u32) -> string {
	if name, ok := s.users[uid]; ok do return name
	name := fmt.aprintf("%d", uid)
	if pw := posix.getpwuid(posix.uid_t(uid)); pw != nil {
		delete(name)
		name = strings.clone(string(pw.pw_name))
	}
	s.users[uid] = name
	return name
}

INTERPRETERS :: []string{"node", "bun", "deno", "python", "python3", "ruby", "java", "perl", "php"}

// Turns "node ./node_modules/.bin/vite --host" into "node · vite".
@(private)
display_name :: proc(exe_name: string, argv: []string) -> string {
	exe := strings.to_lower(exe_name, context.temp_allocator)
	if strings.has_prefix(exe, "python") do exe = "python"
	if !slice.contains(INTERPRETERS, exe) || len(argv) < 2 do return strings.clone(exe_name)
	i := 1
	for i < len(argv) && strings.has_prefix(argv[i], "-") {
		if argv[i] == "-m" && i + 1 < len(argv) do return fmt.aprintf("%s · %s", exe, argv[i + 1])
		i += 1
	}
	if i >= len(argv) do return strings.clone(exe_name)
	script := argv[i]
	if k := strings.last_index(script, "node_modules/"); k >= 0 {
		rest := script[k + len("node_modules/"):]
		rest = strings.trim_prefix(rest, ".bin/")
		if strings.has_prefix(rest, "@") {
			if j := strings.index_byte(rest, '/'); j >= 0 {
				if j2 := strings.index_byte(rest[j + 1:], '/'); j2 >= 0 do rest = rest[:j + 1 + j2]
			}
		} else if j := strings.index_byte(rest, '/'); j >= 0 {
			rest = rest[:j]
		}
		return fmt.aprintf("%s · %s", exe, rest)
	}
	base := filepath.base(script)
	if dot := strings.last_index_byte(base, '.'); dot > 0 do base = base[:dot]
	if base == "." || base == "" do return strings.clone(exe_name)
	if base == "index" || base == "main" || base == "cli" || base == "server" && len(argv) > i {
		dir := filepath.base(filepath.dir(script))
		if dir != "." && dir != "/" && dir != "src" && dir != "bin" && dir != "dist" do base = dir
	}
	return fmt.aprintf("%s · %s", exe, base)
}

@(private)
load_static :: proc(s: ^Sampler, pid: i32, bsd: ^proc_bsdinfo) -> Static {
	st := Static{start = i64(bsd.pbi_start_tvsec)}
	st.user = user_name(s, bsd.pbi_uid)
	pathbuf: [4096]u8
	n := proc_pidpath(c.int(pid), &pathbuf[0], len(pathbuf))
	if n > 0 do st.path = strings.clone(string(pathbuf[:n]))

	argv := make([dynamic]string, context.temp_allocator)
	mib := [3]c.int{1, 49, c.int(pid)} // CTL_KERN, KERN_PROCARGS2
	size := c.size_t(len(s.arg_buf))
	if sysctl(&mib[0], 3, raw_data(s.arg_buf), &size, nil, 0) == 0 && size > 4 {
		buf := s.arg_buf[:size]
		argc := int((^i32)(&buf[0])^)
		p := 4
		for p < len(buf) && buf[p] != 0 do p += 1 // exec path
		for p < len(buf) && buf[p] == 0 do p += 1
		for len(argv) < argc && p < len(buf) {
			e := p
			for e < len(buf) && buf[e] != 0 do e += 1
			append(&argv, string(buf[p:e]))
			p = e + 1
		}
	} else {
		st.restricted = true
	}

	if st.path != "" {
		st.exe = strings.clone(filepath.base(st.path))
	} else {
		name := string(cstring(&bsd.pbi_name[0]))
		if name == "" do name = string(cstring(&bsd.pbi_comm[0]))
		st.exe = strings.clone(name)
	}
	if len(argv) > 0 && len(st.exe) > 0 && st.exe[0] >= '0' && st.exe[0] <= '9' {
		a0 := filepath.base(strings.trim_prefix(argv[0], "-"))
		if a0 != "" {
			delete(st.exe)
			st.exe = strings.clone(a0)
		}
	}
	st.name = display_name(st.exe, argv[:])
	if len(argv) > 0 {
		st.args = strings.join(argv[:], " ")
	} else {
		st.args = strings.clone(st.path != "" ? st.path : st.exe)
	}
	return st
}

@(private)
free_static :: proc(st: Static) {
	delete(st.name)
	delete(st.exe)
	delete(st.path)
	delete(st.args)
}

@(private)
sample :: proc(s: ^Sampler) {
	snap := new(Snapshot)
	_ = vmem.arena_init_growing(&snap.arena)
	alloc := vmem.arena_allocator(&snap.arena)
	now := time.tick_now()
	dt := s.prev_time._nsec == 0 ? 1.0 : time.duration_seconds(time.tick_diff(s.prev_time, now))
	s.prev_time = now
	snap.time = f64(time.now()._nsec) / 1e9
	s.tick += 1

	sample_cpu(s, snap, alloc)
	sample_mem(s, snap)
	if s.tick % 2 == 1 do sample_sockets(s)
	sample_procs(s, snap, alloc, dt)
	sample_net(s, snap, alloc, dt)
	sample_disk(s, snap, dt)
	snap.conns = slice.clone(s.conns[:], alloc)
	for &cn in snap.conns {
		cn.local = strings.clone(cn.local, alloc)
		cn.remote = strings.clone(cn.remote, alloc)
	}
	snap.gateway = s.gateway
	snap.dns = s.dns

	snap.refs = 2 // the sampler's `last`, and the shared slot until the UI takes it
	sync.lock(&shared.lock)
	if shared.snap != nil do release(shared.snap)
	shared.snap = snap
	sync.atomic_store(&shared.fresh, true)
	ring_push(&shared.cpu, snap.cpu_user + snap.cpu_sys)
	ring_push(&shared.cpu_sys, snap.cpu_sys)
	ring_push(&shared.net_down, f32(snap.down_bps))
	ring_push(&shared.net_up, f32(snap.up_bps))
	ring_push(&shared.disk_read, f32(snap.disk_read))
	ring_push(&shared.disk_write, f32(snap.disk_write))
	for &p in snap.procs {
		h := shared.procs[p.pid]
		if h == nil {
			h = new(Hist)
			shared.procs[p.pid] = h
		}
		ring_push(&h.cpu, p.cpu)
		ring_push(&h.mem, f32(p.mem))
		h.seen = u64(s.tick)
	}
	if s.last != nil do track_gone(s.last, snap, s.tick)
	sync.unlock(&shared.lock)

	if s.last != nil do release(s.last)
	s.last = snap
}

release :: proc(snap: ^Snapshot) {
	if sync.atomic_sub(&snap.refs, 1) == 1 {
		vmem.arena_destroy(&snap.arena)
		free(snap)
	}
}

now :: proc() -> f64 {
	return f64(time.now()._nsec) / 1e9
}

// Keeps a copy of processes that disappeared, for a minute, and drops stale history.
@(private)
track_gone :: proc(old, snap: ^Snapshot, tick: int) {
	alive := make(map[i32]bool, len(snap.procs), context.temp_allocator)
	for p in snap.procs do alive[p.pid] = true
	alloc := vmem.arena_allocator(&shared.gone_arena)
	for p in old.procs {
		if alive[p.pid] do continue
		q := p
		q.exited = snap.time
		q.user = strings.clone(p.user, alloc)
		q.name = strings.clone(p.name, alloc)
		q.exe = strings.clone(p.exe, alloc)
		q.path = strings.clone(p.path, alloc)
		q.args = strings.clone(p.args, alloc)
		q.ports = slice.clone(p.ports, alloc)
		q.cpu = 0
		append(&shared.gone, q)
	}
	keep := 0
	for g in shared.gone {
		if snap.time - g.exited < 60 && !alive[g.pid] {
			shared.gone[keep] = g
			keep += 1
		}
	}
	resize(&shared.gone, keep)
	if keep == 0 {
		vmem.arena_free_all(&shared.gone_arena)
	}
	for pid, h in shared.procs {
		if u64(tick) - h.seen > 70 {
			free(h)
			delete_key(&shared.procs, pid)
		}
	}
}

@(private)
sample_cpu :: proc(s: ^Sampler, snap: ^Snapshot, alloc: mem.Allocator) {
	count: u32
	info: [^]i32
	info_count: u32
	if host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &info_count) != 0 do return
	defer vm_deallocate(mach_task_self_, uintptr(info), uintptr(info_count) * 4)
	if len(s.prev_cores) != int(count) {
		delete(s.prev_cores)
		s.prev_cores = make([][4]u64, count)
	}
	snap.cores = make([]Core, count, alloc)
	snap.p_cores = s.p_cores
	snap.e_cores = s.e_cores
	tu, ts, tt: u64
	for i in 0 ..< int(count) {
		cur: [4]u64
		for k in 0 ..< 4 do cur[k] = u64(u32(info[i * 4 + k]))
		d: [4]u64
		for k in 0 ..< 4 do d[k] = u64(u32(cur[k] - s.prev_cores[i][k]))
		total := d[0] + d[1] + d[2] + d[3]
		if total > 0 {
			snap.cores[i] = {f32(d[0] + d[3]) / f32(total) * 100, f32(d[1]) / f32(total) * 100}
		}
		tu += d[0] + d[3]
		ts += d[1]
		tt += total
		s.prev_cores[i] = cur
	}
	if tt > 0 {
		snap.cpu_user = f32(tu) / f32(tt) * 100
		snap.cpu_sys = f32(ts) / f32(tt) * 100
	}
}

@(private)
sample_mem :: proc(s: ^Sampler, snap: ^Snapshot) {
	vm: vm_statistics64
	count := u32(size_of(vm) / 4)
	host_statistics64(mach_host_self(), HOST_VM_INFO64, &vm, &count)
	m := &snap.mem
	m.total = u64(sysctl_int("hw.memsize"))
	pg := s.page
	m.app = (u64(vm.internal_page_count) - u64(min(vm.purgeable_count, vm.internal_page_count))) * pg
	m.wired = u64(vm.wire_count) * pg
	m.compressed = u64(vm.compressor_page_count) * pg
	m.cached = (u64(vm.external_page_count) + u64(vm.purgeable_count)) * pg
	m.used = m.app + m.wired + m.compressed
	m.free = m.total > m.used ? m.total - m.used : 0
	sw: xsw_usage
	size := c.size_t(size_of(sw))
	if sysctlbyname("vm.swapusage", &sw, &size, nil, 0) == 0 {
		m.swap_used = sw.xsu_used
		m.swap_total = sw.xsu_total
	}
}

@(private)
sample_procs :: proc(s: ^Sampler, snap: ^Snapshot, alloc: mem.Allocator, dt: f64) {
	n := proc_listallpids(raw_data(s.pid_buf), c.int(len(s.pid_buf) * 4))
	if n <= 0 do return
	pids := s.pid_buf[:n]
	procs := make([dynamic]Proc, 0, n, alloc)
	seen := make(map[i32]bool, int(n), context.temp_allocator)
	for pid in pids {
		if pid == 0 do continue
		all: proc_taskallinfo
		has_task := proc_pidinfo(c.int(pid), PROC_PIDTASKALLINFO, 0, &all, size_of(all)) == size_of(all)
		if !has_task && proc_pidinfo(c.int(pid), PROC_PIDTBSDINFO, 0, &all.pbsd, size_of(all.pbsd)) != size_of(all.pbsd) {
			short: proc_bsdshortinfo
			if proc_pidinfo(c.int(pid), PROC_PIDT_SHORTBSDINFO, 0, &short, size_of(short)) != size_of(short) do continue
			all.pbsd.pbi_ppid = short.pbsi_ppid
			all.pbsd.pbi_uid = short.pbsi_uid
			all.pbsd.pbi_comm = short.pbsi_comm
			all.pbsd.pbi_name = {}
			copy(all.pbsd.pbi_name[:], short.pbsi_comm[:])
		}
		bsd := &all.pbsd
		seen[pid] = true
		st, ok := s.statics[pid]
		if !ok || st.start != i64(bsd.pbi_start_tvsec) {
			if ok do free_static(st)
			context.allocator = s.static_alloc
			st = load_static(s, pid, bsd)
			s.statics[pid] = st
		}
		p := Proc {
			pid        = pid,
			ppid       = i32(bsd.pbi_ppid),
			uid        = bsd.pbi_uid,
			user       = st.user,
			name       = st.name,
			exe        = st.exe,
			path       = st.path,
			args       = st.args,
			start      = st.start,
			restricted = !has_task,
		}
		ticks: u64
		ru: rusage_info_v0
		if proc_pid_rusage(c.int(pid), 0, &ru) == 0 {
			p.mem = ru.ri_phys_footprint
			ticks = ru.ri_user_time + ru.ri_system_time
			p.restricted = false
		} else if has_task {
			p.mem = all.ptinfo.pti_resident_size
			ticks = all.ptinfo.pti_total_user + all.ptinfo.pti_total_system
		}
		if has_task do p.threads = all.ptinfo.pti_threadnum
		if prev, had := s.prev_proc[pid]; had && prev.start == st.start && ticks >= prev.ticks {
			p.cpu = f32(f64(ticks - prev.ticks) * s.timebase / (dt * 1e9) * 100)
		}
		s.prev_proc[pid] = {ticks, st.start}
		if ports, has := s.ports[pid]; has do p.ports = slice.clone(ports, alloc)
		p.conns = s.conn_count[pid]
		append(&procs, p)
	}
	for pid, st in s.statics {
		if !seen[pid] {
			free_static(st)
			delete_key(&s.statics, pid)
			delete_key(&s.prev_proc, pid)
		}
	}
	snap.procs = procs[:]
	// Strings point into the sampler's cache, which changes; copy them into the snapshot.
	for &p in snap.procs {
		p.user = strings.clone(p.user, alloc)
		p.name = strings.clone(p.name, alloc)
		p.exe = strings.clone(p.exe, alloc)
		p.path = strings.clone(p.path, alloc)
		p.args = strings.clone(p.args, alloc)
	}
}

TCP_STATES := [?]string {
	"CLOSED",
	"LISTEN",
	"SYN_SENT",
	"SYN_RECEIVED",
	"ESTABLISHED",
	"CLOSE_WAIT",
	"FIN_WAIT_1",
	"CLOSING",
	"LAST_ACK",
	"FIN_WAIT_2",
	"TIME_WAIT",
}

@(private)
ntohs :: proc(v: i32) -> u16 {
	x := u16(u32(v) & 0xffff)
	return (x >> 8) | (x << 8)
}

@(private)
addr_string :: proc(buf: []u8, off: int, v6: bool, alloc: mem.Allocator) -> string {
	if !v6 {
		a := buf[off + 12:off + 16]
		if a[0] == 0 && a[1] == 0 && a[2] == 0 && a[3] == 0 do return "*"
		return fmt.aprintf("%d.%d.%d.%d", a[0], a[1], a[2], a[3], allocator = alloc)
	}
	a := buf[off:off + 16]
	zero := true
	for b in a do if b != 0 do zero = false
	if zero do return "*"
	// v4-mapped
	if a[10] == 0xff && a[11] == 0xff do return fmt.aprintf("%d.%d.%d.%d", a[12], a[13], a[14], a[15], allocator = alloc)
	b: strings.Builder
	strings.builder_init(&b, alloc)
	// compress the longest zero run
	words: [8]u16
	for i in 0 ..< 8 do words[i] = u16(a[i * 2]) << 8 | u16(a[i * 2 + 1])
	best, best_len, cur, cur_len := -1, 0, -1, 0
	for i in 0 ..< 8 {
		if words[i] == 0 {
			if cur < 0 do cur = i
			cur_len += 1
			if cur_len > best_len {best, best_len = cur, cur_len}
		} else {
			cur, cur_len = -1, 0
		}
	}
	if best_len < 2 do best = -1
	i := 0
	for i < 8 {
		if i == best {
			strings.write_string(&b, "::")
			i += best_len
			continue
		}
		if i > 0 && !(i == best + best_len && best >= 0) do strings.write_byte(&b, ':')
		fmt.sbprintf(&b, "%x", words[i])
		i += 1
	}
	return strings.to_string(b)
}

// Listening ports and connections for the processes we may inspect.
@(private)
sample_sockets :: proc(s: ^Sampler) {
	for _, ports in s.ports do delete(ports)
	clear(&s.ports)
	clear(&s.conn_count)
	clear(&s.conns)
	vmem.arena_free_all(&s.conn_arena)
	calloc := vmem.arena_allocator(&s.conn_arena)
	n := proc_listallpids(raw_data(s.pid_buf), c.int(len(s.pid_buf) * 4))
	if n <= 0 do return
	fds := make([]proc_fdinfo, 4096, context.temp_allocator)
	sock := make([]u8, SOCKET_FDINFO_SIZE, context.temp_allocator)
	ports := make([dynamic]u16, context.temp_allocator)
	for pid in s.pid_buf[:n] {
		if pid <= 0 do continue
		size := proc_pidinfo(c.int(pid), PROC_PIDLISTFDS, 0, raw_data(fds), c.int(len(fds) * size_of(proc_fdinfo)))
		if size <= 0 do continue
		clear(&ports)
		count := 0
		for fd in fds[:int(size) / size_of(proc_fdinfo)] {
			if fd.proc_fdtype != PROX_FDTYPE_SOCKET do continue
			got := proc_pidfdinfo(c.int(pid), fd.proc_fd, PROC_PIDFDSOCKETINFO, raw_data(sock), SOCKET_FDINFO_SIZE)
			if got < SOCKET_FDINFO_SIZE do continue
			family := (^i32)(&sock[184])^
			kind := (^i32)(&sock[256])^
			if family != 2 && family != 30 do continue
			if kind != 1 && kind != 2 do continue
			v6 := family == 30
			vflag := sock[288]
			if v6 && vflag & 0x1 != 0 do v6 = false // INI_IPV4 set: really v4
			lport := ntohs((^i32)(&sock[268])^)
			rport := ntohs((^i32)(&sock[264])^)
			state := kind == 2 ? int((^i32)(&sock[344])^) : -1
			if kind == 2 && state == 1 {
				if !slice.contains(ports[:], lport) do append(&ports, lport)
			} else if kind == 2 && state == 4 {
				count += 1
			}
			if kind == 2 && (state == 0 || state > 10) do continue
			if kind == 1 && rport == 0 && lport == 0 do continue
			append(&s.conns, Conn {
				pid = pid,
				tcp = kind == 2,
				v6 = v6,
				local = addr_string(sock, 312, v6, calloc),
				remote = addr_string(sock, 296, v6, calloc),
				lport = lport,
				rport = rport,
				state = state,
			})
		}
		if len(ports) > 0 {
			slice.sort(ports[:])
			s.ports[pid] = slice.clone(ports[:])
		}
		if count > 0 do s.conn_count[pid] = count
	}
}

@(private)
sample_net :: proc(s: ^Sampler, snap: ^Snapshot, alloc: mem.Allocator, dt: f64) {
	head: ^ifaddrs
	if getifaddrs(&head) != 0 do return
	defer freeifaddrs(head)
	list := make([dynamic]Iface, 0, 16, alloc)
	find :: proc(list: ^[dynamic]Iface, name: string, alloc: mem.Allocator) -> ^Iface {
		for &f in list do if f.name == name do return &f
		append(list, Iface{name = strings.clone(name, alloc)})
		return &list[len(list) - 1]
	}
	total_in, total_out: f64
	for ifa := head; ifa != nil; ifa = ifa.ifa_next {
		if ifa.ifa_addr == nil do continue
		name := string(ifa.ifa_name)
		family := ifa.ifa_addr.sa_family
		if family == 18 && ifa.ifa_data != nil {
			f := find(&list, name, alloc)
			f.up = ifa.ifa_flags & 0x41 == 0x41
			f.loopback = ifa.ifa_flags & 0x8 != 0
			data := ([^]u8)(ifa.ifa_data)
			ib := (^u32)(&data[40])^
			ob := (^u32)(&data[44])^
			if prev, ok := s.prev_if[name]; ok {
				di := u64(ib - prev[0])
				do_ := u64(ob - prev[1])
				f.down_bps = f64(di) / dt
				f.up_bps = f64(do_) / dt
				tot := s.if_total[name]
				tot += {di, do_}
				s.if_total[name] = tot
			} else {
				s.if_total[strings.clone(name)] = {}
				s.prev_if[strings.clone(name)] = {}
			}
			s.prev_if[name] = {ib, ob}
			f.total_in = s.if_total[name][0]
			f.total_out = s.if_total[name][1]
		} else if family == 2 {
			f := find(&list, name, alloc)
			if f.addr != "" do continue
			a := ([^]u8)(ifa.ifa_addr)[4:8]
			f.addr = fmt.aprintf("%d.%d.%d.%d", a[0], a[1], a[2], a[3], allocator = alloc)
		}
	}
	for f in list {
		if f.loopback do continue
		// Tunnels carry traffic the physical interface also counts; take the main one.
		if f.name == s.main_iface || s.main_iface == "" {
			total_in += f.down_bps
			total_out += f.up_bps
			snap.session_in = f.total_in
			snap.session_out = f.total_out
		}
	}
	snap.ifaces = list[:]
	snap.down_bps = total_in
	snap.up_bps = total_out
	snap.main_iface = s.main_iface
	for f in list do if f.name == s.main_iface do snap.main_addr = f.addr
}

@(private)
sample_disk :: proc(s: ^Sampler, snap: ^Snapshot, dt: f64) {
	iter: io_object_t
	if p_IOServiceGetMatchingServices(0, p_IOServiceMatching("IOBlockStorageDriver"), &iter) == 0 {
		rd, wr: u64
		for {
			obj := p_IOIteratorNext(iter)
			if obj == 0 do break
			props: CFMutableDictionaryRef
			if p_IORegistryEntryCreateCFProperties(obj, &props, nil, 0) == 0 && props != nil {
				if stats := p_CFDictionaryGetValue(props, s.key_stats); stats != nil {
					v: i64
					if n := p_CFDictionaryGetValue(stats, s.key_read); n != nil && bool(CF.NumberGetValue(CF.NumberRef(n), .SInt64Type, &v)) do rd += u64(v)
					if n := p_CFDictionaryGetValue(stats, s.key_write); n != nil && bool(CF.NumberGetValue(CF.NumberRef(n), .SInt64Type, &v)) do wr += u64(v)
				}
				p_CFRelease(props)
			}
			p_IOObjectRelease(obj)
		}
		p_IOObjectRelease(iter)
		if s.have_disk && rd >= s.prev_disk[0] && wr >= s.prev_disk[1] {
			snap.disk_read = f64(rd - s.prev_disk[0]) / dt
			snap.disk_write = f64(wr - s.prev_disk[1]) / dt
		}
		s.prev_disk = {rd, wr}
		s.have_disk = true
	}
	fs: statfs_t
	if statfs("/System/Volumes/Data", &fs) == 0 || statfs("/", &fs) == 0 {
		snap.disk_total = fs.f_blocks * u64(fs.f_bsize)
		snap.disk_used = (fs.f_blocks - fs.f_bavail) * u64(fs.f_bsize)
	}
}

// The working folder of a process, or "" when we may not see it.
cwd :: proc(pid: i32, allocator := context.allocator) -> string {
	buf: [VNODEPATHINFO_SIZE]u8
	if proc_pidinfo(c.int(pid), PROC_PIDVNODEPATHINFO, 0, &buf[0], VNODEPATHINFO_SIZE) <= 0 do return ""
	// vnode_info is 152 bytes; the path follows it.
	return strings.clone(string(cstring(&buf[152])), allocator)
}

// Where fd (1 or 2) of a process writes, when it is a file.
fd_path :: proc(pid: i32, fd: i32, allocator := context.allocator) -> string {
	buf: [VNODE_FDINFOWITHPATH_SIZE]u8
	if proc_pidfdinfo(c.int(pid), fd, PROC_PIDFDVNODEPATHINFO, &buf[0], VNODE_FDINFOWITHPATH_SIZE) <= 0 do return ""
	return strings.clone(string(cstring(&buf[24 + 152])), allocator)
}

// The environment of a process we own, from KERN_PROCARGS2, for restarting it as it was.
environ :: proc(pid: i32, allocator := context.allocator) -> (argv: []string, env: []string, ok: bool) {
	buf := make([]u8, 512 * 1024, context.temp_allocator)
	mib := [3]c.int{1, 49, c.int(pid)}
	size := c.size_t(len(buf))
	if sysctl(&mib[0], 3, raw_data(buf), &size, nil, 0) != 0 || size < 4 do return
	b := buf[:size]
	argc := int((^i32)(&b[0])^)
	p := 4
	for p < len(b) && b[p] != 0 do p += 1
	for p < len(b) && b[p] == 0 do p += 1
	args := make([dynamic]string, allocator)
	envs := make([dynamic]string, allocator)
	for p < len(b) {
		e := p
		for e < len(b) && b[e] != 0 do e += 1
		if e == p do break
		str := strings.clone(string(b[p:e]), allocator)
		if len(args) < argc do append(&args, str)
		else do append(&envs, str)
		p = e + 1
	}
	return args[:], envs[:], true
}

_ :: runtime

// How many files a process has open, or 0 when we may not see them.
count_fds :: proc(pid: i32) -> int {
	n := proc_pidinfo(c.int(pid), PROC_PIDLISTFDS, 0, nil, 0)
	if n <= 0 do return 0
	buf := make([]proc_fdinfo, int(n) / size_of(proc_fdinfo) + 16, context.temp_allocator)
	got := proc_pidinfo(c.int(pid), PROC_PIDLISTFDS, 0, raw_data(buf), c.int(len(buf) * size_of(proc_fdinfo)))
	if got <= 0 do return 0
	return int(got) / size_of(proc_fdinfo)
}
