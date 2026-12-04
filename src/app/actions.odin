package probe

import sys "../sys"
import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import "core:thread"
import "core:time"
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

sys_home :: proc() -> string {
	return os.get_env("HOME", context.temp_allocator)
}

// Pins used to be a JSON file. Import it once into the database, then remove it.
load_pins :: proc(state: ^State) {
	old_pins_file := fmt.tprintf("%s/Library/Application Support/probe/pins.json", sys_home())

	if data, err := os.read_entire_file(old_pins_file, context.temp_allocator); err == nil {
		old_pins: []Pin
		if json.unmarshal(data, &old_pins, allocator = context.temp_allocator) == nil {
			for pin in old_pins do db_save_pin(pin)
			_ = os.remove(old_pins_file)
		}
	}

	db_load_pins(&state.pins)
}

unpin :: proc(state: ^State, key: string) {
	db_delete_pin(key)
	delete_key(&state.pins, key)
}

is_pinned :: proc(s: ^State, p: ^sys.Proc) -> bool {
	return p.args in s.pins
}

toggle_pin :: proc(s: ^State, p: ^sys.Proc) {
	if p.args in s.pins {
		unpin(s, p.args)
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
		db_save_pin(pin)
		show_toast(s, fmt.tprintf("Pinned %s", p.name))
	}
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
	desc :=
		s.confirm_force ? fmt.tprintf("Stops %s at once. Anything unsaved in them is lost.", who) : fmt.tprintf("Sends a quit signal to %s. Anything unsaved in them is lost. If it hasn't quit after 5 seconds, you can force it.", who)
	if dui.dialog(
		ui,
		&s.confirm,
		{title = title, description = desc, width = 440, no_close = true, alert = true},
	) {
		if dui.row(ui, {width = dui.grow(), gap = 8, justify = .End, padding = {0, 6, 0, 0}}) {
			if act_button(ui, {label = "Cancel"}) do s.confirm = false
			if act_button(
				   ui,
				   {label = s.confirm_force ? "Force quit" : "Quit", variant = .Danger},
			   ) ||
			   dui.key_pressed(ui, .Enter) {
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
				notice = fmt.aprintf("%s hasn't quit after 5 seconds. You can force quit it now.", chk.name)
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

// --- output ---

Log_Line :: struct {
	time: string,
	text: string,
	err:  bool,
}

foreign import libc "system:System"

@(default_calling_convention = "c")
foreign libc {
	@(link_name = "posix_spawn")
	posix_spawn_c :: proc(pid: ^posix.pid_t, path: cstring, fa: ^rawptr, attr: ^rawptr, argv: [^]cstring, envp: [^]cstring) -> c.int ---
}

Log_View :: struct {
	path:  string,
	size:  i64,
	lines: [dynamic]Log_Line,
	part:  strings.Builder, // a line still being written
}

log_views: map[string]^Log_View

// The output of a process: its log file when stdout goes to one.
log_source :: proc(s: ^State, pid: i32) -> string {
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
	return(
		strings.contains(l, "error") ||
		strings.contains(l, "panic") ||
		strings.contains(l, "failed") ||
		strings.contains(l, "exception") \
	)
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

log_row :: proc(ui: ^dui.UI, line: Log_Line, loc := #caller_location) {
	if dui.row(ui, {width = dui.grow(), gap = 14}, loc) {
		if line.time != "" do mono(ui, line.time, INK3, 12.5, dui.fixed(64))
		dui.text(
			ui,
			line.text,
			{
				font = fonts.mono,
				size = 12.5,
				color = line.err ? CORAL : INK,
				width = dui.grow(),
				selectable = true,
			},
		)
	}
}
