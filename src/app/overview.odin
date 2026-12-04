package probe

import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import sys "../sys"
import "libs:dui"

ROW_H :: 36

// --- process data ---

proc_matches :: proc(p: ^sys.Proc, q: string) -> bool {
	if q == "" do return true
	if strings.contains(lower(p.name), q) do return true
	if n, ok := strconv.parse_int(strings.trim_prefix(q, ":")); ok {
		if strings.has_prefix(q, ":") {
			for port in p.ports do if int(port) == n do return true
			return false
		}
		if int(p.pid) == n do return true
		for port in p.ports do if int(port) == n do return true
	}
	return strings.contains(lower(p.args), q)
}

lower :: proc(s: string) -> string {
	return strings.to_lower(s, context.temp_allocator)
}

less :: proc(s: ^State, a, b: ^sys.Proc) -> bool {
	r: int
	switch s.sort {
	case .CPU:
		r = cmp(a.cpu, b.cpu)
		if r == 0 do r = cmp(a.mem, b.mem)
	case .Memory:
		r = cmp(a.mem, b.mem)
	case .Name:
		r = cmp(lower(b.name), lower(a.name)) // A first when descending is off
	case .PID:
		r = cmp(a.pid, b.pid)
	case .Threads:
		r = cmp(a.threads, b.threads)
	case .Start:
		r = cmp(a.start, b.start)
	case .User:
		r = cmp(b.user, a.user)
	}
	if r == 0 do r = cmp(b.pid, a.pid)
	// Processes we may not read sink to the bottom.
	if a.restricted != b.restricted do return b.restricted
	return s.desc ? r > 0 : r < 0
}

cmp :: proc(a, b: $T) -> int {
	if a < b do return -1
	if a > b do return 1
	return 0
}

sorted_procs :: proc(s: ^State, q: string) -> []^sys.Proc {
	out := make([dynamic]^sys.Proc, 0, len(s.snap.procs), context.temp_allocator)
	for &p in s.snap.procs do if proc_matches(&p, q) do append(&out, &p)
	context.user_ptr = s
	slice.sort_by(out[:], proc(a, b: ^sys.Proc) -> bool {
		return less((^State)(context.user_ptr), a, b)
	})
	return out[:]
}

find_proc :: proc(s: ^State, pid: i32) -> ^sys.Proc {
	for &p in s.snap.procs do if p.pid == pid do return &p
	return nil
}

find_gone :: proc(pid: i32) -> ^sys.Proc {
	for &g in sys.shared.gone do if g.pid == pid do return &g
	return nil
}

hist :: proc(pid: i32) -> ^sys.Hist {
	return sys.shared.procs[pid]
}

query :: proc(s: ^State) -> string {
	return lower(strings.trim_space(strings.to_string(s.query)))
}

// --- overview ---

Entry :: struct {
	p:     ^sys.Proc,
	group: string,
	count: int,
}

overview :: proc(ui: ^dui.UI, s: ^State) {
	q := query(s)
	procs := sorted_procs(s, q)
	entries := make([dynamic]Entry, context.temp_allocator)
	pinned := make([dynamic]^sys.Proc, context.temp_allocator)
	for p in procs do if is_pinned(s, p) do append(&pinned, p)
	for &g in sys.shared.gone do if is_pinned(s, &g) && proc_matches(&g, q) do append(&pinned, &g)
	if len(pinned) > 0 {
		append(&entries, Entry{group = "PINNED", count = len(pinned)})
		for p in pinned do append(&entries, Entry{p = p})
		append(&entries, Entry{group = "ALL", count = len(procs) - len(pinned)})
	}
	for p in procs do if !is_pinned(s, p) do append(&entries, Entry{p = p})

	if pane(ui, {title = "Processes", count = fmt.tprint(len(s.snap.procs)), width = dui.percent(50), height = dui.grow()}) {
		sort_trigger(ui, s)
		if dui.box(ui, {width = dui.grow(), padding = {PAD, 0, PAD, 10}}) {
			search(ui, {builder = &s.query, placeholder = "Search name, pid, port, command", width = dui.grow(), id = gid("process search")})
		}
		list_head(ui, s, false)
		if len(entries) == 0 {
			empty(ui, fmt.tprintf("No process matches “%s”", strings.to_string(s.query)), "Search looks at names, pids, ports and the whole command line.")
		} else {
			process_rows(ui, s, entries[:], .Overview)
		}
	}
	side_panes(ui, s)
}

empty :: proc(ui: ^dui.UI, title, note: string) {
	if dui.column(ui, {width = dui.grow(), height = dui.grow(), align = .Center, justify = .Center, gap = 6, padding = all(24)}) {
		ui_text(ui, title, INK2, 14, font = .Medium)
		dui.text(ui, note, {size = 13, color = INK3, align = .Center})
	}
}

sort_trigger :: proc(ui: ^dui.UI, s: ^State) {
	menu_id := gid("sort menu")
	if dui.row(ui, {position = .Absolute, anchor = {1, 0}, pivot = {1, 0}, offset = {-10, 8}, height = dui.fixed(28), padding = {8, 0, 8, 0}, gap = 6, align = .Center, radius = 6, hover = {fill = CARD}, clickable = true, cursor = .Pointer, role = .Button, label = "Sort"}) {
		mono(ui, fmt.tprintf("by %s", lower(SORT_NAMES[s.sort])), INK2, 12)
		dui.svg(ui, s.desc ? SORT_DOWN : SORT_UP, {width = dui.fixed(8), height = dui.fixed(10)})
	}
	trigger := dui.interact(ui, ui.last_id)
	if trigger.clicked do dui.toggle_menu(ui, menu_id, trigger.id)
	sort_menu(ui, s, menu_id)
}

sort_menu :: proc(ui: ^dui.UI, s: ^State, id: dui.Id) {
	if dui.menu(ui, {}, {id = id, width = 220, align = .End}) {
		dui.menu_label(ui, "SORT BY")
		keys := [Sort]string {
			.CPU     = "c",
			.Memory  = "m",
			.Name    = "n",
			.PID     = "p",
			.Threads = "t",
			.Start   = "s",
			.User    = "",
		}
		for k in Sort {
			if k == .User do continue
			dui.scope(ui, int(k))
			if dui.menu_item(ui, SORT_NAMES[k], {checked = s.sort == k, shortcut = keys[k]}) {
				if s.sort != k do set_sort(s, k)
			}
		}
		dui.menu_separator(ui)
		if dui.menu_item(ui, "Descending", {checked = s.desc}) do s.desc = !s.desc
	}
}

Cols :: struct {
	user, thr, mem, bar, cpu: f32,
}

cols :: proc(tree: bool) -> Cols {
	if tree do return {user = 130, thr = 50, mem = 64, bar = 80, cpu = 72}
	return {mem = 56, bar = 76, cpu = 70}
}

head_cell :: proc(ui: ^dui.UI, s: ^State, name: string, k: Sort, w: f32, align := dui.Align.End, key: u64) {
	on := s.sort == k
	box := dui.Box {
		dir       = .Row,
		width     = w > 0 ? dui.fixed(w) : dui.grow(),
		height    = dui.grow(),
		gap       = 4,
		align     = .Center,
		justify   = align == .End ? .End : .Start,
		clickable = true,
		cursor    = .Pointer,
		role      = .Button,
		label     = fmt.tprintf("Sort by %s", name),
		key       = key,
	}
	if dui.box(ui, box) {
		dui.text(ui, name, {font = fonts.semibold, size = 11, color = on ? CORAL : INK3, nowrap = true})
		if on do dui.svg(ui, s.desc ? SORT_DOWN : SORT_UP, {width = dui.fixed(8), height = dui.fixed(10)})
	}
	if dui.interact(ui, ui.last_id).clicked do set_sort(s, k)
}

list_head :: proc(ui: ^dui.UI, s: ^State, tree: bool) {
	c := cols(tree)
	if dui.row(ui, {width = dui.grow(), height = dui.fixed(30), padding = {PAD, 0, 12, 0}, gap = 10, align = .Center, border = LINE, border_sides = {bottom = 1}}) {
		head_cell(ui, s, "PROCESS", .Name, 0, .Start, 1)
		if tree {
			head_cell(ui, s, "USER", .User, c.user, .Start, 2)
			head_cell(ui, s, "THR", .Threads, c.thr, .End, 3)
		}
		head_cell(ui, s, "MEM", .Memory, c.mem + c.bar + 8, .End, 4)
		head_cell(ui, s, "CPU", .CPU, c.cpu, .End, 5)
		dui.gap(ui, 22)
	}
}

// Rows of processes with group headers, built only near the view.
process_rows :: proc(ui: ^dui.UI, s: ^State, entries: []Entry, tab: Tab) {
	sel_index := -1
	for e, i in entries do if e.p != nil && e.p.pid == s.selected do sel_index = i
	list, ok := dui.rows(ui, len(entries), {width = dui.grow(), height = dui.grow(), estimate = ROW_H, role = .Listbox, label = "Processes", key = u64(tab) + 100})
	if !ok do return
	s.list_ids[tab] = list.id
	if s.reveal && sel_index >= 0 {
		dui.rows_reveal(ui, list.id, sel_index)
		s.reveal = false
	}
	for i in dui.rows_next(ui, &list) {
		e := entries[i]
		if e.p == nil {
			group_row(ui, e.group, e.count, i)
			continue
		}
		flat_row(ui, s, e.p, i)
	}
	list_keys(ui, s, entries)
}

group_row :: proc(ui: ^dui.UI, name: string, count: int, i: int) {
	if dui.row(ui, {width = dui.grow(), height = dui.fixed(30), padding = {PAD, 8, PAD, 0}, gap = 8, align = .Center, key = u64(i)}) {
		dui.text(ui, name, {font = fonts.semibold, size = 11, color = INK3})
		mono(ui, fmt.tprint(count), INK3, 11)
		if dui.box(ui, {width = dui.grow(), height = dui.fixed(1), fill = LINE}) {}
	}
}

row_box :: proc(s: ^State, p: ^sys.Proc, key: int) -> dui.Box {
	sel := s.selected == p.pid
	return dui.Box {
		dir = .Row,
		width = dui.grow(),
		height = dui.fixed(ROW_H),
		padding = {sel ? PAD - 2 : PAD, 0, 12, 0},
		gap = 10,
		align = .Center,
		fill = sel ? SEL : {},
		border = sel ? BLUE : {},
		border_sides = sel ? {left = 2} : {},
		hover = {fill = sel ? SEL : HOVER},
		clickable = true,
		role = .Option,
		label = p.name,
		key = u64(key) + 1,
	}
}

name_cell :: proc(ui: ^dui.UI, p: ^sys.Proc, gone: bool, extra: int = 0) {
	ui_text(ui, p.name, gone ? INK3 : INK, 14)
	mono(ui, fmt.tprint(p.pid), INK3, 12)
	for port, i in p.ports {
		if i == 2 {
			count_chip(ui, fmt.tprintf("+%d", len(p.ports) - 2))
			break
		}
		dui.scope(ui, i)
		port_chip(ui, port, gone)
	}
	if extra > 0 do count_chip(ui, fmt.tprintf("+%d", extra))
	if gone {
		if dui.row(ui, {padding = {6, 2, 6, 2}, radius = 4, fill = RED_BG}) {
			mono(ui, "exited", RED, 11.5)
		}
	}
}

figures :: proc(ui: ^dui.UI, s: ^State, p: ^sys.Proc, c: Cols, gone: bool) {
	if p.restricted || gone {
		mono(ui, "—", INK3, 12.5, dui.fixed(c.mem + c.bar + 8), .End)
		mono(ui, "—", INK3, 13.5, dui.fixed(c.cpu), .End)
		return
	}
	mono(ui, mb(p.mem), INK2, 12.5, dui.fixed(c.mem), .End)
	meter(ui, f32(f64(p.mem) / f64(max(s.snap.mem.total, 1))) * 8, CORAL, c.bar)
	cpu_color := p.cpu >= 50 ? CORAL : INK
	dui.text(ui, fmt.tprintf("%.1f", p.cpu), {font = fonts.mono_medium, size = 13.5, color = cpu_color, nowrap = true, width = dui.fixed(c.cpu), align = .End})
}

flat_row :: proc(ui: ^dui.UI, s: ^State, p: ^sys.Proc, i: int) {
	gone := p.exited > 0
	c := cols(false)
	if dui.row(ui, row_box(s, p, i)) {
		if dui.row(ui, {width = dui.grow(), gap = 8, align = .Center, clip = true}) {
			name_cell(ui, p, gone)
		}
		figures(ui, s, p, c, gone)
		if star(ui, is_pinned(s, p)) do toggle_pin(s, p)
	}
	row_events(ui, s, p, .Overview)
}

row_events :: proc(ui: ^dui.UI, s: ^State, p: ^sys.Proc, tab: Tab) {
	r := dui.interact(ui, ui.last_id)
	if r.clicked {
		s.selected = p.pid
		if r.double_clicked && tab == .Overview {
			s.tab = .Processes
			s.reveal = true
		}
	}
	if r.right_clicked {
		s.selected = p.pid
		s.menu_pid = p.pid
		dui.open_menu_at(ui, gid("process menu"), dui.pointer_pos(ui))
	}
}

// Arrow keys move the selection; f, k and Enter act on it.
list_keys :: proc(ui: ^dui.UI, s: ^State, entries: []Entry) {
	if s.palette || s.confirm || field_focused(ui) do return
	if dui.layer_takes_keys(ui) && ui.focus != 0 do return
	idx := -1
	for e, i in entries do if e.p != nil && e.p.pid == s.selected do idx = i
	step := 0
	if dui.key_pressed(ui, .Down) do step = 1
	if dui.key_pressed(ui, .Up) do step = -1
	if step != 0 {
		i := idx
		for {
			i += step
			if i < 0 || i >= len(entries) do break
			if entries[i].p != nil {
				s.selected = entries[i].p.pid
				s.reveal = true
				break
			}
		}
	}
	if idx < 0 do return
	p := entries[idx].p
	if dui.key_pressed(ui, .F) do toggle_pin(s, p)
	if dui.key_pressed(ui, .K, {}) do ask_quit(s, p.pid, false)
	if dui.key_pressed(ui, .K, {.Shift}) do ask_quit(s, p.pid, true)
	if dui.key_pressed(ui, .Enter) && s.tab == .Overview {
		s.tab = .Processes
		s.reveal = true
	}
	if dui.key_pressed(ui, .O) do open_folder(s, p.pid)
	if dui.key_pressed(ui, .R) do restart(s, p.pid)
}

process_menu :: proc(ui: ^dui.UI, s: ^State) {
	if dui.menu(ui, {}, {id = gid("process menu"), width = 240}) {
		p := find_proc(s, s.menu_pid)
		if p == nil do p = find_gone(s.menu_pid)
		if p == nil do return
		if dui.menu_item(ui, is_pinned(s, p) ? "Unpin" : "Pin", {shortcut = "f"}) do toggle_pin(s, p)
		if s.tab == .Overview {
			if dui.menu_item(ui, "Show in Processes", {shortcut = "↵"}) {
				s.tab = .Processes
				s.selected = p.pid
				s.reveal = true
			}
		}
		if dui.menu_item(ui, "Copy PID", {shortcut = "c"}) {
			copy_text(ui, fmt.tprint(p.pid))
			show_toast(s, fmt.tprintf("Copied %d", p.pid))
		}
		if dui.menu_item(ui, "Copy command") {
			copy_text(ui, p.args)
			show_toast(s, "Copied the command")
		}
		if dui.menu_item(ui, "Open working folder", {shortcut = "o", disabled = p.exited > 0}) do open_folder(s, p.pid)
		if len(p.ports) > 0 {
			if dui.menu_item(ui, fmt.tprintf("Open localhost:%d", p.ports[0])) do open_port(p.ports[0])
		}
		dui.menu_separator(ui)
		if p.exited > 0 {
			if dui.menu_item(ui, "Start again", {shortcut = "r"}) do restart(s, p.pid)
		} else {
			if dui.menu_item(ui, "Restart", {shortcut = "r"}) do restart(s, p.pid)
			if dui.menu_item(ui, "Quit", {shortcut = "k"}) do ask_quit(s, p.pid, false)
			if dui.menu_item(ui, "Force quit", {shortcut = "⇧K", danger = true}) do ask_quit(s, p.pid, true)
		}
	}
}

// --- side panes ---

side_panes :: proc(ui: ^dui.UI, s: ^State) {
	res: dui.Reorder
	if dui.reorder(ui, &res, {dir = .Column, width = dui.grow(1), height = dui.grow(), gap = 12}, {threshold = 6}) {
		for kind, i in s.side {
			dui.scope(ui, int(kind))
			grow := kind == .Network || kind == .Disk
			if dui.reorder_item(ui, i, {dir = .Column, width = dui.grow(), height = grow ? dui.grow() : dui.fit()}) {
				switch kind {
				case .CPU:
					cpu_pane(ui, s)
				case .Memory:
					mem_pane(ui, s)
				case .Network:
					net_pane(ui, s)
				case .Disk:
					disk_pane(ui, s)
				}
			}
		}
	}
	dui.reorder_apply(&s.side, res)
}

legend :: proc(ui: ^dui.UI, color: dui.Color, name, value: string, key: u64 = 0, loc := #caller_location) {
	if dui.row(ui, {gap = 6, align = .Center, key = key}, loc) {
		if dui.box(ui, {width = dui.fixed(8), height = dui.fixed(8), radius = 2, fill = color}) {}
		ui_text(ui, name, INK2, 13)
		mono(ui, value, INK, 12.5)
	}
}

cpu_pane :: proc(ui: ^dui.UI, s: ^State) {
	snap := s.snap
	total := snap.cpu_user + snap.cpu_sys
	if pane(ui, {title = "CPU", value = fmt.tprintf("%.0f%%", total), value_color = CORAL, width = dui.grow()}) {
		if dui.column(ui, {width = dui.grow(), padding = {PAD, 0, PAD, PAD}, gap = 10}) {
			n := 150
			chart(ui, {series = {{values = take(&sys.shared.cpu, n), color = CORAL, fill = 70}, {values = take(&sys.shared.cpu_sys, n), color = CORAL2, fill = 110}}, count = n, max = 100}, height = 64)
			if dui.row(ui, {gap = 18, align = .Center}) {
				legend(ui, CORAL, "user", fmt.tprintf("%.0f%%", snap.cpu_user))
				legend(ui, CORAL2, "system", fmt.tprintf("%.0f%%", snap.cpu_sys))
			}
			cores(ui, snap)
		}
	}
}

// Performance cores first, then efficiency cores. On Apple silicon the efficiency cores
// come first in the kernel's numbering.
cores :: proc(ui: ^dui.UI, snap: ^sys.Snapshot) {
	n := len(snap.cores)
	e := snap.e_cores
	if e <= 0 || e >= n do e = 0
	order := make([]int, n, context.temp_allocator)
	names := make([]string, n, context.temp_allocator)
	for i in 0 ..< n - e {
		order[i] = e + i
		names[i] = e > 0 ? fmt.tprintf("P%d", i) : fmt.tprintf("%d", i)
	}
	for i in 0 ..< e {
		order[n - e + i] = i
		names[n - e + i] = fmt.tprintf("E%d", i)
	}
	half := (n + 1) / 2
	if dui.row(ui, {width = dui.grow(), gap = 24}) {
		for col in 0 ..< 2 {
			dui.scope(ui, col)
			if dui.column(ui, {width = dui.grow(), gap = 5}) {
				for k in 0 ..< half {
					i := col * half + k
					if i >= n do break
					c := snap.cores[order[i]]
					if dui.row(ui, {width = dui.grow(), height = dui.fixed(14), gap = 8, align = .Center, key = u64(i) + 1}) {
						mono(ui, names[i], INK3, 11, dui.fixed(26))
						core_bar(ui, c.user, c.sys)
						mono(ui, fmt.tprintf("%.0f", c.user + c.sys), INK, 12, dui.fixed(26), .End)
					}
				}
			}
		}
	}
}

Bar :: struct {
	user, sys: f32,
}

core_bar :: proc(ui: ^dui.UI, user, system: f32) {
	data := new_clone(Bar{user, system}, context.temp_allocator)
	dui.region(ui, {width = dui.grow(), height = dui.fixed(6)}, proc(ui: ^dui.UI, r: dui.Rect, b: ^Bar) {
		dui.draw_rect(ui, r, LINE, 2)
		u := clamp(b.user / 100, 0, 1) * r.w
		sy := clamp(b.sys / 100, 0, 1 - b.user / 100) * r.w
		if u + sy > 0 do dui.draw_rect(ui, {r.x, r.y, u + sy, r.h}, CORAL2, 2)
		if u > 0 do dui.draw_rect(ui, {r.x, r.y, u, r.h}, CORAL, 2)
	}, data)
}

Segments :: struct {
	parts: [4]f32,
	cols:  [4]dui.Color,
}

mem_pane :: proc(ui: ^dui.UI, s: ^State) {
	m := s.snap.mem
	if pane(ui, {title = "Memory", value = gb(m.used), value_color = PURPLE, width = dui.grow()}) {
		if dui.column(ui, {width = dui.grow(), padding = {PAD, 2, PAD, PAD}, gap = 12}) {
			t := f32(max(m.total, 1))
			seg := new_clone(Segments{{f32(m.app) / t, f32(m.wired) / t, f32(m.compressed) / t, f32(m.cached) / t}, {PURPLE, PURPLE2, PURPLE3, PURPLE4}}, context.temp_allocator)
			dui.region(ui, {width = dui.grow(), height = dui.fixed(10)}, proc(ui: ^dui.UI, r: dui.Rect, sg: ^Segments) {
				dui.draw_rect(ui, r, LINE, 3)
				x := r.x
				for i in 0 ..< 4 {
					w := sg.parts[i] * r.w
					if w <= 0 do continue
					dui.draw_rect(ui, {x, r.y, max(w - 2, 1), r.h}, sg.cols[i], 2)
					x += w
				}
			}, seg)
			if dui.row(ui, {gap = 18, align = .Center, wrap = true, row_gap = 6, width = dui.grow()}) {
				legend(ui, PURPLE, "App", mb(m.app), 1)
				legend(ui, PURPLE2, "Wired", mb(m.wired), 2)
				legend(ui, PURPLE3, "Compressed", mb(m.compressed), 3)
				legend(ui, PURPLE4, "Cached", mb(m.cached), 4)
			}
			if dui.row(ui, {width = dui.grow(), gap = 12, align = .Center}) {
				ui_text(ui, "Swap", INK2, 13, dui.fixed(60))
				meter(ui, f32(f64(m.swap_used) / f64(max(m.swap_total, 1))), PURPLE2, 0)
				mono(ui, m.swap_total == 0 ? "off" : fmt.tprintf("%.1f / %.1fG", f64(m.swap_used) / (1 << 30), f64(m.swap_total) / (1 << 30)), INK, 12.5)
			}
		}
	}
}

net_pane :: proc(ui: ^dui.UI, s: ^State) {
	snap := s.snap
	meta := snap.main_iface
	if snap.main_addr != "" do meta = fmt.tprintf("%s · %s", snap.main_iface, snap.main_addr)
	if pane(ui, {title = "Network", meta = meta, width = dui.grow(), height = dui.grow()}) {
		if dui.column(ui, {width = dui.grow(), height = dui.grow(), padding = {PAD, 0, PAD, PAD}, gap = 10}) {
			if dui.row(ui, {gap = 18, align = .Center}) {
				dui.text(ui, fmt.tprintf("↓ %s", rate(snap.down_bps)), {font = fonts.mono_medium, size = 14, color = BLUE})
				dui.text(ui, fmt.tprintf("↑ %s", rate(snap.up_bps)), {font = fonts.mono_medium, size = 14, color = TEAL})
			}
			n := 150
			down := take(&sys.shared.net_down, n)
			up := take(&sys.shared.net_up, n)
			top: f32 = 1e4
			for v in down do top = max(top, v)
			for v in up do top = max(top, v)
			chart(ui, {series = {{values = down, color = BLUE, fill = 50}, {values = up, color = TEAL, fill = 70}}, count = n, max = top * 1.15}, height = 0)
		}
	}
}

disk_pane :: proc(ui: ^dui.UI, s: ^State) {
	snap := s.snap
	meta := fmt.tprintf("Macintosh HD · %d / %d GB", snap.disk_used / 1_000_000_000, snap.disk_total / 1_000_000_000)
	if pane(ui, {title = "Disk", meta = meta, width = dui.grow(), height = dui.grow()}) {
		if dui.column(ui, {width = dui.grow(), height = dui.grow(), padding = {PAD, 0, PAD, PAD}, gap = 10}) {
			if dui.row(ui, {gap = 18, align = .Center}) {
				dui.text(ui, fmt.tprintf("R %s", rate(snap.disk_read)), {font = fonts.mono_medium, size = 14, color = AMBER})
				dui.text(ui, fmt.tprintf("W %s", rate(snap.disk_write)), {font = fonts.mono_medium, size = 14, color = AMBER})
			}
			n := 150
			rd := take(&sys.shared.disk_read, n)
			wr := take(&sys.shared.disk_write, n)
			top: f32 = 1e5
			for v in rd do top = max(top, v)
			for v in wr do top = max(top, v)
			chart(ui, {series = {{values = rd, color = AMBER, fill = 60}, {values = wr, color = dui.Color{0xe3, 0x8b, 0x41, 255}, fill = 0}}, count = n, max = top * 1.15}, height = 0)
		}
	}
}

copy_text :: proc(ui: ^dui.UI, text: string) {
	if ui.host.clipboard_set != nil do ui.host.clipboard_set(ui.host.user, text)
}
