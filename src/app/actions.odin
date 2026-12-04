package probe

import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import "core:thread"
import "core:time"
import sys "../sys"
import "libs:dui"

// --- pins ---

Pin :: struct {
	key:  string, // the command line
	name: string,
	exe:  string,
	argv: []string,
	cwd:  string,
	path: string, // PATH of the process, to start it again the same way
}

pins_file :: proc() -> string {
	return fmt.tprintf("%s/Library/Application Support/probe/pins.json", sys_home())
}

sys_home :: proc() -> string {
	return os.get_env("HOME", context.temp_allocator)
}

load_pins :: proc(s: ^State) {
	data, err := os.read_entire_file(pins_file(), context.allocator)
	if err != nil do return
	list: []Pin
	if json.unmarshal(data, &list) != nil do return
	for p in list do s.pins[p.key] = p
}

save_pins :: proc(s: ^State) {
	list := make([dynamic]Pin, context.temp_allocator)
	for _, p in s.pins do append(&list, p)
	data, err := json.marshal(list[:], {pretty = true}, context.temp_allocator)
	if err != nil do return
	dir := filepath.dir(pins_file())
	os.make_directory_all(dir)
	_ = os.write_entire_file(pins_file(), data)
}

is_pinned :: proc(s: ^State, p: ^sys.Proc) -> bool {
	return p.args in s.pins
}

toggle_pin :: proc(s: ^State, p: ^sys.Proc) {
	if p.args in s.pins {
		delete_key(&s.pins, p.args)
		show_toast(s, fmt.tprintf("Unpinned %s", p.name))
	} else {
		pin := Pin {
			key  = strings.clone(p.args),
			name = strings.clone(p.name),
			exe  = strings.clone(p.path),
			cwd  = strings.clone(cwd_of(s, p.pid)),
		}
		if argv, env, ok := sys.environ(p.pid, context.temp_allocator); ok {
			a := make([]string, len(argv))
			for x, i in argv do a[i] = strings.clone(x)
			pin.argv = a
			for e in env {
				if strings.has_prefix(e, "PATH=") do pin.path = strings.clone(e[5:])
			}
		}
		s.pins[pin.key] = pin
		show_toast(s, fmt.tprintf("Pinned %s", p.name))
	}
	save_pins(s)
}

// --- quitting ---

ask_quit :: proc(s: ^State, pid: i32, force: bool) {
	if find_proc(s, pid) == nil do return
	s.confirm = true
	s.confirm_pid = pid
	s.confirm_force = force
}

confirm_dialog :: proc(ui: ^dui.UI, s: ^State) {
	if !s.confirm do return
	p := find_proc(s, s.confirm_pid)
	if p == nil {
		s.confirm = false
		return
	}
	kids := make([dynamic]string, context.temp_allocator)
	for c in s.snap.procs do if c.ppid == p.pid do append(&kids, fmt.tprintf("%s (%d)", c.name, c.pid))
	who := fmt.tprint(p.pid)
	if len(kids) == 1 do who = fmt.tprintf("%d and its child %s", p.pid, kids[0])
	if len(kids) > 1 do who = fmt.tprintf("%d and its %d children", p.pid, len(kids))
	title := fmt.tprintf("%s %s?", s.confirm_force ? "Force quit" : "Quit", p.name)
	desc := s.confirm_force ? fmt.tprintf("Stops %s at once. Anything unsaved in them is lost.", who) : fmt.tprintf("Sends a quit signal to %s. Anything unsaved in them is lost. If it hasn't quit after 5 seconds, you can force it.", who)
	if dui.dialog(ui, &s.confirm, {title = title, description = desc, width = 440, no_close = true, alert = true}) {
		if dui.row(ui, {width = dui.grow(), gap = 8, justify = .End, padding = {0, 6, 0, 0}}) {
			if act_button(ui, {label = "Cancel", hint = "esc"}) do s.confirm = false
			if act_button(ui, {label = s.confirm_force ? "Force quit" : "Quit", hint = "↵", variant = .Danger}) || dui.key_pressed(ui, .Enter) {
				quit_process(s, p, s.confirm_force)
				s.confirm = false
			}
		}
	}
}

quit_process :: proc(s: ^State, p: ^sys.Proc, force: bool) {
	r := posix.kill(posix.pid_t(p.pid), force ? .SIGKILL : .SIGTERM)
	if r != .OK {
		show_toast(s, fmt.tprintf("Couldn't quit %s: %s", p.name, posix.strerror(posix.errno())))
		return
	}
	show_toast(s, fmt.tprintf("%s %s", force ? "Force quit" : "Sent quit to", p.name))
	if !force {
		Check :: struct {
			pid:  i32,
			name: string,
		}
		chk := new(Check)
		chk^ = {p.pid, strings.clone(p.name)}
		thread.create_and_start_with_data(chk, proc(data: rawptr) {
			chk := (^Check)(data)
			time.sleep(5 * time.Second)
			if posix.kill(posix.pid_t(chk.pid), .NONE) == .OK {
				sync.lock(&notice_lock)
				delete(notice)
				notice = fmt.aprintf("%s hasn't quit after 5 seconds. Press ⇧K to force it.", chk.name)
				sync.unlock(&notice_lock)
				if state.ui != nil do dui.wake_from_thread(state.ui)
			}
			delete(chk.name)
			free(chk)
		})
	}
}

notice_lock: sync.Mutex
notice: string

// Messages from other threads, shown as toasts.
take_notice :: proc(s: ^State) {
	sync.lock(&notice_lock)
	defer sync.unlock(&notice_lock)
	if notice != "" {
		show_toast(s, notice)
		delete(notice)
		notice = ""
	}
}

// --- opening things ---

run_detached :: proc(argv: ..string) {
	cargs := make([]cstring, len(argv) + 1, context.temp_allocator)
	for a, i in argv do cargs[i] = strings.clone_to_cstring(a, context.temp_allocator)
	pid: posix.pid_t
	if posix_spawn_c(&pid, cargs[0], nil, nil, raw_data(cargs), posix.environ) != 0 do return
	thread.create_and_start_with_data(rawptr(uintptr(pid)), proc(data: rawptr) {
		status: c.int
		posix.waitpid(posix.pid_t(uintptr(data)), &status, {})
	})
}

open_folder :: proc(s: ^State, pid: i32) {
	dir := cwd_of(s, pid)
	if dir == "" {
		show_toast(s, "probe can't see this process's working folder")
		return
	}
	run_detached("/usr/bin/open", dir)
}

open_port :: proc(port: u16) {
	run_detached("/usr/bin/open", fmt.tprintf("http://localhost:%d", port))
}

hardware_ports :: proc() -> map[string]string {
	out := make(map[string]string)
	f := posix.popen("/usr/sbin/networksetup -listallhardwareports 2>/dev/null", "r")
	if f == nil do return out
	defer posix.pclose(f)
	line: [512]u8
	port := ""
	for posix.fgets(raw_data(line[:]), len(line), f) != nil {
		l := strings.trim_space(string(cstring(&line[0])))
		if strings.has_prefix(l, "Hardware Port:") do port = strings.clone(strings.trim_space(l[len("Hardware Port:"):]))
		if strings.has_prefix(l, "Device:") && port != "" do out[strings.clone(strings.trim_space(l[len("Device:"):]))] = port
	}
	return out
}

// --- starting processes with their output captured ---

Log_Line :: struct {
	time: string,
	text: string,
	err:  bool,
}

Managed :: struct {
	pid:     i32,
	name:    string,
	log:     string, // file the output goes to
	exited:  bool,
	code:    int,
}

managed_lock: sync.Mutex
managed: [dynamic]^Managed

managed_for :: proc(pid: i32) -> ^Managed {
	sync.lock(&managed_lock)
	defer sync.unlock(&managed_lock)
	for m in managed do if m.pid == pid do return m
	return nil
}

Start_Job :: struct {
	old_pid: i32, // quit this first, 0 when it isn't running
	name:    string,
	exe:     string,
	argv:    []string,
	env:     []string,
	cwd:     string,
}

foreign import libc "system:System"

@(default_calling_convention = "c")
foreign libc {
	posix_spawn_file_actions_init :: proc(fa: ^rawptr) -> c.int ---
	posix_spawn_file_actions_destroy :: proc(fa: ^rawptr) -> c.int ---
	posix_spawn_file_actions_addopen :: proc(fa: ^rawptr, fd: c.int, path: cstring, oflag: c.int, mode: u16) -> c.int ---
	posix_spawn_file_actions_adddup2 :: proc(fa: ^rawptr, fd, newfd: c.int) -> c.int ---
	posix_spawn_file_actions_addchdir_np :: proc(fa: ^rawptr, path: cstring) -> c.int ---
	posix_spawnattr_init :: proc(attr: ^rawptr) -> c.int ---
	posix_spawnattr_setflags :: proc(attr: ^rawptr, flags: c.short) -> c.int ---
	posix_spawnattr_destroy :: proc(attr: ^rawptr) -> c.int ---
	@(link_name = "posix_spawn")
	posix_spawn_c :: proc(pid: ^posix.pid_t, path: cstring, fa: ^rawptr, attr: ^rawptr, argv: [^]cstring, envp: [^]cstring) -> c.int ---
}

pending_select: i32 // a pid the UI should select, set by start threads

// Restart a running process, or start an exited one, with its output going to a log file probe reads.
restart :: proc(s: ^State, pid: i32) {
	job := new(Start_Job)
	if p := find_proc(s, pid); p != nil {
		argv, env, ok := sys.environ(pid)
		if !ok || len(argv) == 0 {
			show_toast(s, fmt.tprintf("probe can't restart %s: it belongs to another user", p.name))
			free(job)
			return
		}
		job^ = {old_pid = pid, name = strings.clone(p.name), exe = strings.clone(p.path), argv = argv, env = env, cwd = strings.clone(cwd_of(s, pid))}
	} else if g := find_gone(pid); g != nil {
		job.name = strings.clone(g.name)
		job.cwd = strings.clone(s.cwd_cache[pid] or_else "")
		if pin, ok := s.pins[g.args]; ok && len(pin.argv) > 0 {
			job.exe = strings.clone(pin.exe)
			job.argv = pin.argv
			job.cwd = strings.clone(pin.cwd)
			job.env = env_with_path(pin.path)
		} else {
			job.exe = "/bin/sh"
			job.argv = {"/bin/sh", "-c", strings.clone(g.args)}
			job.env = env_with_path("")
		}
	} else {
		free(job)
		return
	}
	show_toast(s, job.old_pid != 0 ? fmt.tprintf("Restarting %s…", job.name) : fmt.tprintf("Starting %s…", job.name))
	thread.create_and_start_with_data(job, run_job)
}

start_pin :: proc(s: ^State, pin: Pin) {
	if len(pin.argv) == 0 {
		show_toast(s, "probe doesn't know how this process was started")
		return
	}
	job := new(Start_Job)
	job^ = {name = strings.clone(pin.name), exe = strings.clone(pin.exe), argv = pin.argv, cwd = strings.clone(pin.cwd), env = env_with_path(pin.path)}
	show_toast(s, fmt.tprintf("Starting %s…", pin.name))
	thread.create_and_start_with_data(job, run_job)
}

env_with_path :: proc(path: string) -> []string {
	out := make([dynamic]string)
	for e := posix.environ; e != nil && e[0] != nil; e = e[1:] {
		v := string(e[0])
		if path != "" && strings.has_prefix(v, "PATH=") do continue
		append(&out, strings.clone(v))
	}
	if path != "" do append(&out, fmt.aprintf("PATH=%s", path))
	return out[:]
}

run_job :: proc(data: rawptr) {
	job := (^Start_Job)(data)
	if job.old_pid != 0 {
		posix.kill(posix.pid_t(job.old_pid), .SIGTERM)
		for _ in 0 ..< 50 {
			time.sleep(100 * time.Millisecond)
			if posix.kill(posix.pid_t(job.old_pid), .NONE) != .OK do break
		}
		if posix.kill(posix.pid_t(job.old_pid), .NONE) == .OK do posix.kill(posix.pid_t(job.old_pid), .SIGKILL)
		time.sleep(300 * time.Millisecond) // let the port free up
	}
	dir := fmt.tprintf("%s/Library/Logs/probe", sys_home())
	os.make_directory_all(dir)
	safe, _ := strings.replace_all(job.name, "/", "-", context.temp_allocator)
	safe, _ = strings.replace_all(safe, " ", "", context.temp_allocator)
	log := fmt.aprintf("%s/%s-%d.log", dir, safe, time.now()._nsec / 1e9)

	fa, attr: rawptr
	posix_spawn_file_actions_init(&fa)
	posix_spawnattr_init(&attr)
	posix_spawnattr_setflags(&attr, 0x2) // POSIX_SPAWN_SETPGROUP: its own group, so it outlives probe
	clog := strings.clone_to_cstring(log, context.temp_allocator)
	posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", 0, 0)
	posix_spawn_file_actions_addopen(&fa, 1, clog, 0x0001 | 0x0200 | 0x0008, 0o644) // O_WRONLY|O_CREAT|O_APPEND
	posix_spawn_file_actions_adddup2(&fa, 1, 2)
	if job.cwd != "" do posix_spawn_file_actions_addchdir_np(&fa, strings.clone_to_cstring(job.cwd, context.temp_allocator))
	argv := make([]cstring, len(job.argv) + 1, context.temp_allocator)
	for a, i in job.argv do argv[i] = strings.clone_to_cstring(a, context.temp_allocator)
	envp := make([]cstring, len(job.env) + 1, context.temp_allocator)
	for e, i in job.env do envp[i] = strings.clone_to_cstring(e, context.temp_allocator)
	exe := job.exe != "" ? strings.clone_to_cstring(job.exe, context.temp_allocator) : argv[0]
	pid: posix.pid_t
	rc := posix_spawn_c(&pid, exe, &fa, &attr, raw_data(argv), raw_data(envp))
	posix_spawn_file_actions_destroy(&fa)
	posix_spawnattr_destroy(&attr)
	if rc != 0 {
		sync.lock(&notice_lock)
		delete(notice)
		notice = fmt.aprintf("Couldn't start %s: %s", job.name, posix.strerror(posix.Errno(rc)))
		sync.unlock(&notice_lock)
		if state.ui != nil do dui.wake_from_thread(state.ui)
		return
	}
	m := new(Managed)
	m^ = {pid = i32(pid), name = job.name, log = log}
	sync.lock(&managed_lock)
	append(&managed, m)
	sync.unlock(&managed_lock)
	sync.atomic_store(&pending_select, i32(pid))
	if state.ui != nil do dui.wake_from_thread(state.ui)

	status: c.int
	posix.waitpid(pid, &status, {})
	sync.lock(&managed_lock)
	m.exited = true
	if posix.WIFEXITED(status) do m.code = int(posix.WEXITSTATUS(status))
	else if posix.WIFSIGNALED(status) do m.code = 128 + int(posix.WTERMSIG(status))
	sync.unlock(&managed_lock)
	if state.ui != nil do dui.wake_from_thread(state.ui)
}

// --- reading output ---

Log_View :: struct {
	path:  string,
	size:  i64,
	lines: [dynamic]Log_Line,
	part:  strings.Builder, // a line still being written
}

log_views: map[string]^Log_View

// The output of a process: its log file when stdout goes to one.
log_source :: proc(s: ^State, pid: i32) -> string {
	if m := managed_for(pid); m != nil do return m.log
	path := sys.fd_path(pid, 1, context.temp_allocator)
	if path == "" || strings.has_prefix(path, "/dev/") do return ""
	return path
}

read_log :: proc(s: ^State, path: string) -> ^Log_View {
	v := log_views[path]
	if v == nil {
		v = new(Log_View)
		v.path = strings.clone(path)
		v.size = -1
		log_views[v.path] = v
	}
	st: posix.stat_t
	if posix.stat(strings.clone_to_cstring(path, context.temp_allocator), &st) != .OK do return v
	size := i64(st.st_size)
	if size == v.size do return v
	f := posix.fopen(strings.clone_to_cstring(path, context.temp_allocator), "r")
	if f == nil do return v
	defer posix.fclose(f)
	first := v.size < 0
	from := v.size
	if first || size < v.size {
		clear(&v.lines)
		strings.builder_reset(&v.part)
		from = max(0, size - 64 * 1024)
	}
	posix.fseeko(f, posix.off_t(from), .SET)
	buf := make([]u8, size - from, context.temp_allocator)
	n := posix.fread(raw_data(buf), 1, len(buf), f)
	v.size = from + i64(n)
	stamp := first ? "" : time_now()
	chunk := string(buf[:n])
	if first && from > 0 {
		if i := strings.index_byte(chunk, '\n'); i >= 0 do chunk = chunk[i + 1:]
	}
	for len(chunk) > 0 {
		i := strings.index_byte(chunk, '\n')
		if i < 0 {
			strings.write_string(&v.part, chunk)
			break
		}
		strings.write_string(&v.part, chunk[:i])
		line := strip_ansi(strings.to_string(v.part))
		append(&v.lines, Log_Line{time = strings.clone(stamp), text = line, err = is_error(line)})
		strings.builder_reset(&v.part)
		chunk = chunk[i + 1:]
	}
	if len(v.lines) > 2000 do remove_range(&v.lines, 0, len(v.lines) - 2000)
	return v
}

time_now :: proc() -> string {
	h, m, sec := time.clock_from_time(time.time_add(time.now(), local_offset()))
	return fmt.tprintf("%02d:%02d:%02d", h, m, sec)
}

local_offset :: proc() -> time.Duration {
	t := posix.time(nil)
	tm: posix.tm
	posix.localtime_r(&t, &tm)
	return time.Duration(tm.tm_gmtoff) * time.Second
}

is_error :: proc(line: string) -> bool {
	l := strings.to_lower(line, context.temp_allocator)
	return strings.contains(l, "error") || strings.contains(l, "panic") || strings.contains(l, "failed") || strings.contains(l, "exception")
}

// Drops terminal colour codes.
strip_ansi :: proc(s: string) -> string {
	b := strings.builder_make()
	i := 0
	for i < len(s) {
		if s[i] == 0x1b && i + 1 < len(s) && s[i + 1] == '[' {
			j := i + 2
			for j < len(s) && !(s[j] >= 0x40 && s[j] <= 0x7e) do j += 1
			i = j + 1
			continue
		}
		if s[i] == '\r' {
			i += 1
			continue
		}
		strings.write_byte(&b, s[i])
		i += 1
	}
	return strings.to_string(b)
}

log_lines :: proc(ui: ^dui.UI, m: ^Managed, last: int) {
	v := read_log(&state, m.log)
	start := max(0, len(v.lines) - last)
	for line, i in v.lines[start:] {
		dui.scope(ui, i)
		log_row(ui, line)
	}
	if m.exited {
		log_row(ui, {text = fmt.tprintf("process exited with code %d", m.code), err = m.code != 0})
	}
}

log_row :: proc(ui: ^dui.UI, line: Log_Line, loc := #caller_location) {
	if dui.row(ui, {width = dui.grow(), gap = 14}, loc) {
		if line.time != "" do mono(ui, line.time, INK3, 12.5, dui.fixed(64))
		dui.text(ui, line.text, {font = fonts.mono, size = 12.5, color = line.err ? CORAL : INK, width = dui.grow(), selectable = true})
	}
}
