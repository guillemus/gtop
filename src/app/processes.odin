package probe

import "core:fmt"
import "core:slice"
import "core:strings"
import sys "../sys"
import "libs:dui"

Tree_Entry :: struct {
	p:      ^sys.Proc,
	depth:  int,
	kids:   int,
	open:   bool,
	hidden: int, // descendants under a closed node
	last:   bool,
}

is_open :: proc(s: ^State, p: ^sys.Proc, kids: int) -> bool {
	if s.collapsed[p.pid] do return false
	if s.expanded[p.pid] do return true
	return p.pid == 1 || kids < 6
}

descendants :: proc(children: ^map[i32][dynamic]^sys.Proc, pid: i32) -> int {
	n := 0
	for c in children[pid] do n += 1 + descendants(children, c.pid)
	return n
}

build_tree :: proc(s: ^State, procs: []^sys.Proc) -> []Tree_Entry {
	children := make(map[i32][dynamic]^sys.Proc, len(procs), context.temp_allocator)
	present := make(map[i32]bool, len(procs), context.temp_allocator)
	for p in procs do present[p.pid] = true
	roots := make([dynamic]^sys.Proc, context.temp_allocator)
	for p in procs {
		if p.ppid == p.pid || !present[p.ppid] {
			append(&roots, p)
			continue
		}
		list := children[p.ppid]
		if list == nil do list = make([dynamic]^sys.Proc, context.temp_allocator)
		append(&list, p)
		children[p.ppid] = list
	}
	out := make([dynamic]Tree_Entry, 0, len(procs), context.temp_allocator)
	walk :: proc(s: ^State, out: ^[dynamic]Tree_Entry, children: ^map[i32][dynamic]^sys.Proc, p: ^sys.Proc, depth: int, last: bool) {
		kids := children[p.pid]
		open := is_open(s, p, len(kids))
		e := Tree_Entry{p = p, depth = depth, kids = len(kids), open = open, last = last}
		if !open && len(kids) > 0 do e.hidden = descendants(children, p.pid)
		append(out, e)
		if !open do return
		for c, i in kids do walk(s, out, children, c, depth + 1, i == len(kids) - 1)
	}
	for r, i in roots do walk(s, &out, &children, r, 0, i == len(roots) - 1)
	return out[:]
}

processes :: proc(ui: ^dui.UI, s: ^State) {
	q := query(s)
	procs := sorted_procs(s, q)
	if pane(ui, {title = "Processes", count = fmt.tprint(len(s.snap.procs)), width = dui.grow(), height = dui.grow()}) {
		if dui.row(ui, {width = dui.grow(), padding = {PAD, 0, PAD, 10}, gap = 12, align = .Center}) {
			search(ui, {builder = &s.query, placeholder = "Search name, pid, port, command", width = dui.fixed(420), id = gid("process search")})
			if q != "" do ui_text(ui, fmt.tprintf("%d matches, shown flat", len(procs)), INK3, 12.5)
		}
		list_head(ui, s, true)
		if len(procs) == 0 {
			empty(ui, fmt.tprintf("No process matches “%s”", strings.to_string(s.query)), "Search looks at names, pids, ports and the whole command line.")
		} else if q != "" {
			entries := make([]Tree_Entry, len(procs), context.temp_allocator)
			for p, i in procs do entries[i] = {p = p}
			tree_rows(ui, s, entries)
		} else {
			tree_rows(ui, s, build_tree(s, procs))
		}
	}
	inspector(ui, s)
}

tree_rows :: proc(ui: ^dui.UI, s: ^State, entries: []Tree_Entry) {
	sel_index := -1
	for e, i in entries do if e.p.pid == s.selected do sel_index = i
	list, ok := dui.rows(ui, len(entries), {width = dui.grow(), height = dui.grow(), estimate = ROW_H, role = .Tree, label = "Process tree", key = 200})
	if !ok do return
	if s.reveal && sel_index >= 0 {
		dui.rows_reveal(ui, list.id, sel_index, .Center)
		s.reveal = false
	}
	c := cols(true)
	for i in dui.rows_next(ui, &list) {
		e := entries[i]
		p := e.p
		if dui.row(ui, row_box(s, p, i)) {
			if dui.row(ui, {width = dui.grow(), height = dui.grow(), gap = 8, align = .Center, clip = true}) {
				for d in 0 ..< e.depth {
					dui.scope(ui, d)
					if dui.box(ui, {width = dui.fixed(14), height = dui.grow()}) {
						if dui.box(ui, {position = .Absolute, offset = {4, 0}, width = dui.fixed(1), height = dui.grow(), fill = LINE2}) {}
					}
				}
				if e.kids > 0 {
					if dui.box(ui, {width = dui.fixed(16), height = dui.fixed(16), align = .Center, justify = .Center, radius = 4, hover = {fill = TAB_BG}, clickable = true, cursor = .Pointer, role = .Button, label = e.open ? "Collapse" : "Expand"}) {
						dui.svg(ui, e.open ? CARET_OPEN : CARET_CLOSED, {width = dui.fixed(10), height = dui.fixed(10)})
					}
					if dui.interact(ui, ui.last_id).clicked do toggle_open(s, p.pid, e.open)
				} else {
					dui.gap(ui, 16)
				}
				name_cell(ui, p, false, e.hidden)
			}
			ui_text(ui, p.user, INK3, 12.5, dui.fixed(c.user))
			mono(ui, p.restricted ? "—" : fmt.tprint(p.threads), INK3, 12.5, dui.fixed(c.thr), .End)
			figures(ui, s, p, c, false)
			if star(ui, is_pinned(s, p)) do toggle_pin(s, p)
		}
		r := dui.interact(ui, ui.last_id)
		if r.double_clicked && e.kids > 0 do toggle_open(s, p.pid, e.open)
		row_events(ui, s, p, .Processes)
	}
	tree_keys(ui, s, entries)
}

toggle_open :: proc(s: ^State, pid: i32, open: bool) {
	if open {
		s.collapsed[pid] = true
		delete_key(&s.expanded, pid)
	} else {
		s.expanded[pid] = true
		delete_key(&s.collapsed, pid)
	}
}

tree_keys :: proc(ui: ^dui.UI, s: ^State, entries: []Tree_Entry) {
	if s.palette || s.confirm || field_focused(ui) do return
	if dui.layer_takes_keys(ui) && ui.focus != 0 do return
	flat := make([]Entry, len(entries), context.temp_allocator)
	for e, i in entries do flat[i] = {p = e.p}
	list_keys(ui, s, flat)
	for e in entries {
		if e.p.pid != s.selected do continue
		if dui.key_pressed(ui, .Left) && e.open && e.kids > 0 do toggle_open(s, e.p.pid, true)
		if dui.key_pressed(ui, .Right) && !e.open && e.kids > 0 do toggle_open(s, e.p.pid, false)
		break
	}
}

home_short :: proc(path: string) -> string {
	home := sys_home()
	if home != "" && strings.has_prefix(path, home) do return fmt.tprintf("~%s", path[len(home):])
	return path
}

cwd_of :: proc(s: ^State, pid: i32) -> string {
	if c, ok := s.cwd_cache[pid]; ok do return c
	c := sys.cwd(pid)
	s.cwd_cache[pid] = c
	return c
}

inspector :: proc(ui: ^dui.UI, s: ^State) {
	p := find_proc(s, s.selected)
	gone := false
	if p == nil {
		p = find_gone(s.selected)
		gone = p != nil
	}
	if p == nil {
		if pane(ui, {title = "Details", width = dui.fixed(440), height = dui.grow()}) {
			empty(ui, "Select a process", "Its command, ports, children and the last ten minutes of CPU and memory show here.")
		}
		return
	}
	if pane(ui, {title = p.name, count = fmt.tprint(p.pid), width = dui.fixed(440), height = dui.grow()}) {
		if dui.scroll(ui, {width = dui.grow(), height = dui.grow()}) {
			if dui.column(ui, {width = dui.grow(), padding = {PAD, 0, PAD, PAD}, gap = 14}) {
				if gone {
					exited_details(ui, s, p)
				} else {
					live_details(ui, s, p)
				}
			}
		}
	}
}

command_text :: proc(ui: ^dui.UI, args: string) {
	dui.text(ui, args, {font = fonts.mono, size = 12.5, color = INK2, selectable = true, width = dui.grow()})
}

live_details :: proc(ui: ^dui.UI, s: ^State, p: ^sys.Proc) {
	command_text(ui, p.args)
	pinned := is_pinned(s, p)
	if dui.row(ui, {gap = 8, align = .Center}) {
		if act_button(ui, {label = pinned ? "Pinned" : "Pin", hint = "f", icon = pinned ? STAR_ON : STAR_HOVER}) do toggle_pin(s, p)
		if act_button(ui, {label = "Restart", hint = "r"}) do restart(s, p.pid)
		if act_button(ui, {label = "Quit", hint = "k", variant = .Danger}) do ask_quit(s, p.pid, false)
	}
	if p.restricted {
		if dui.column(ui, {width = dui.grow(), padding = {12, 10, 12, 10}, radius = 8, fill = CARD, gap = 4}) {
			ui_text(ui, fmt.tprintf("Owned by %s", p.user), INK, 13.5, font = .Medium)
			dui.text(ui, "macOS only lets probe read CPU, memory and files of your own processes.", {size = 13, color = INK2, width = dui.grow()})
		}
	}
	if dui.column(ui, {width = dui.grow()}) {
		parent := find_proc(s, p.ppid)
		fact(ui, "Parent", parent != nil ? fmt.tprintf("%s · %d", parent.name, parent.pid) : fmt.tprint(p.ppid))
		fact(ui, "User", p.user)
		if p.start > 0 do fact(ui, "Started", ago(s.now - f64(p.start)))
		folder := cwd_of(s, p.pid)
		if folder != "" do fact(ui, "Working folder", home_short(folder))
		if !p.restricted do fact(ui, "Threads", fmt.tprint(p.threads))
		if n := sys.count_fds(p.pid); n > 0 do fact(ui, "Open files", fmt.tprint(n))
	}
	if len(p.ports) > 0 {
		if dui.column(ui, {width = dui.grow(), gap = 2}) {
			label(ui, "PORTS")
			for port, i in p.ports {
				dui.scope(ui, i)
				if dui.row(ui, {width = dui.grow(), height = dui.fixed(28), align = .Center}) {
					mono(ui, fmt.tprintf(":%d", port), INK, 13)
					if dui.box(ui, {width = dui.grow()}) {}
					conns := count_port_conns(s, p.pid, port)
					mono(ui, conns == 1 ? "listening · 1 connection" : fmt.tprintf("listening · %d connections", conns), INK, 13)
				}
			}
		}
	}
	kids := make([dynamic]^sys.Proc, context.temp_allocator)
	for &c in s.snap.procs do if c.ppid == p.pid do append(&kids, &c)
	if len(kids) > 0 {
		slice.sort_by(kids[:], proc(a, b: ^sys.Proc) -> bool {return a.cpu > b.cpu})
		if dui.column(ui, {width = dui.grow(), gap = 2}) {
			label(ui, fmt.tprintf("CHILDREN  %d", len(kids)))
			for c, i in kids {
				if i == 8 {
					ui_text(ui, fmt.tprintf("and %d more", len(kids) - 8), INK3, 13)
					break
				}
				dui.scope(ui, i)
				if dui.row(ui, {width = dui.grow(), height = dui.fixed(28), align = .Center, gap = 8, radius = 4, hover = {fill = HOVER}, clickable = true, cursor = .Pointer}) {
					ui_text(ui, c.name, INK, 13.5)
					if dui.box(ui, {width = dui.grow()}) {}
					mono(ui, fmt.tprintf("%d · %.1f%% · %s", c.pid, c.cpu, mb(c.mem)), INK, 12.5)
				}
				if dui.interact(ui, ui.last_id).clicked {
					s.selected = c.pid
					s.reveal = true
				}
			}
		}
	}
	h := hist(p.pid)
	if h != nil && !p.restricted {
		n := sys.HIST
		cpu := take(&h.cpu, n)
		top: f32 = 10
		for v in cpu do top = max(top, v)
		history(ui, "CPU · LAST 10 MIN", fmt.tprintf("%.1f%%", p.cpu), CORAL)
		chart(ui, {series = {{values = cpu, color = CORAL, fill = 60}, {}}, count = n, max = top * 1.15}, height = 70)
		memv := take(&h.mem, n)
		mtop: f32 = 1
		for v in memv do mtop = max(mtop, v)
		history(ui, "MEMORY · LAST 10 MIN", mb(p.mem), PURPLE)
		chart(ui, {series = {{values = memv, color = PURPLE, fill = 50}, {}}, count = n, max = mtop * 1.3}, height = 70)
	}
}

history :: proc(ui: ^dui.UI, name, value: string, color: dui.Color, loc := #caller_location) {
	if dui.row(ui, {width = dui.grow(), align = .Center}, loc) {
		label(ui, name)
		if dui.box(ui, {width = dui.grow()}) {}
		mono(ui, value, color, 12.5)
	}
}

count_port_conns :: proc(s: ^State, pid: i32, port: u16) -> int {
	n := 0
	for c in s.snap.conns do if c.pid == pid && c.lport == port && c.state == 4 do n += 1
	return n
}

exited_details :: proc(ui: ^dui.UI, s: ^State, p: ^sys.Proc) {
	m := managed_for(p.pid)
	if dui.column(ui, {width = dui.grow(), padding = {14, 12, 14, 12}, radius = 8, fill = RED_BG, border = dui.with_alpha(RED, 90), border_width = 1, gap = 4}) {
		code := ""
		if m != nil && m.exited do code = fmt.tprintf(" with code %d", m.code)
		ui_text(ui, fmt.tprintf("Exited%s, %s", code, ago(s.now - p.exited)), RED, 14, font = .Medium)
		dui.text(ui, "It stays in the list for a minute so you can see why.", {size = 13, color = INK2, width = dui.grow()})
	}
	pinned := is_pinned(s, p)
	if dui.row(ui, {gap = 8, align = .Center}) {
		if act_button(ui, {label = "Start again", hint = "r", variant = .Primary}) do restart(s, p.pid)
		if act_button(ui, {label = pinned ? "Pinned" : "Pin", hint = "f", icon = pinned ? STAR_ON : STAR_HOVER}) do toggle_pin(s, p)
	}
	if m != nil {
		if dui.column(ui, {width = dui.grow(), gap = 6}) {
			label(ui, "LAST OUTPUT")
			log_lines(ui, m, 8)
		}
	}
	if dui.column(ui, {width = dui.grow(), gap = 6}) {
		label(ui, "COMMAND")
		command_text(ui, p.args)
	}
	if dui.column(ui, {width = dui.grow()}) {
		if folder, ok := s.cwd_cache[p.pid]; ok && folder != "" do fact(ui, "Working folder", home_short(folder))
		if p.start > 0 do fact(ui, "Ran for", span(p.exited - f64(p.start)))
	}
}
