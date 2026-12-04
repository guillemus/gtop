package probe

import sys "../sys"
import "core:fmt"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "libs:dui"

Server :: struct {
	p:      ^sys.Proc, // nil when stopped
	pin:    ^Pin,
	name:   string,
	args:   string,
	exited: f64, // when it stopped, 0 when unknown
}

// An app bundle or a system daemon, not something you run while developing.
is_system :: proc(p: ^sys.Proc) -> bool {
	return(
		strings.contains(p.path, "/Applications/") ||
		strings.has_prefix(p.path, "/System/") ||
		strings.has_prefix(p.path, "/usr/libexec/") ||
		strings.has_prefix(p.path, "/usr/sbin/") ||
		strings.has_prefix(p.path, "/sbin/") ||
		strings.contains(p.path, "/Library/Application Support/") \
	)
}

servers :: proc(s: ^State, q: string) -> []Server {
	out := make([dynamic]Server, context.temp_allocator)
	running := make(map[string]bool, context.temp_allocator)
	uid := u32(sys.getuid())
	for &p in s.snap.procs {
		pinned := is_pinned(s, &p)
		listens := len(p.ports) > 0 && p.uid == uid && !is_system(&p)
		if !pinned && !listens do continue
		running[p.args] = true
		if !proc_matches(&p, q) do continue
		append(
			&out,
			Server{p = &p, pin = pinned ? &s.pins[p.args] : nil, name = p.name, args = p.args},
		)
	}
	for &g in sys.shared.gone {
		if !is_pinned(s, &g) || running[g.args] do continue
		running[g.args] = true
		if !proc_matches(&g, q) do continue
		append(
			&out,
			Server{pin = &s.pins[g.args], name = g.name, args = g.args, exited = g.exited, p = &g},
		)
	}
	for key, &pin in s.pins {
		if running[key] do continue
		if q != "" && !strings.contains(lower(pin.name), q) && !strings.contains(lower(key), q) do continue
		append(&out, Server{pin = &pin, name = pin.name, args = key})
	}
	slice.sort_by(out[:], proc(a, b: Server) -> bool {
		if (a.pin != nil) != (b.pin != nil) do return a.pin != nil
		return a.name < b.name
	})
	return out[:]
}

server_id :: proc(sv: Server) -> i32 {
	if sv.p != nil do return sv.p.pid
	return -i32(len(sv.args) * 31 + int(sv.args[0]))
}

select_server :: proc(s: ^State, sv: Server) {
	s.ports_selected = server_id(sv)
	if s.ports_args == sv.args do return
	delete(s.ports_args)
	s.ports_args = strings.clone(sv.args)
}

short_args :: proc(args: string) -> string {
	first := args
	rest := ""
	if i := strings.index_byte(args, ' '); i >= 0 {
		first = args[:i]
		rest = args[i:]
	}
	return fmt.tprintf("%s%s", filepath.base(first), rest)
}

ports_tab :: proc(ui: ^dui.UI, s: ^State) {
	q := lower(strings.trim_space(strings.to_string(s.ports_query)))
	list := servers(s, q)
	sel: ^Server
	for &sv in list do if server_id(sv) == s.ports_selected do sel = &sv
	if sel == nil && s.ports_args != "" {
		for &sv in list do if sv.args == s.ports_args do sel = &sv
	}
	if sel == nil && s.ports_selected == 0 && len(list) > 0 do sel = &list[0]
	if sel != nil do select_server(s, sel^)
	if pane(
		ui,
		{
			title = "Ports",
			count = fmt.tprint(len(list)),
			width = dui.percent(62),
			height = dui.grow(),
		},
	) {
		if dui.box(ui, {width = dui.grow(), padding = {PAD, 0, PAD, 10}}) {
			search(
				ui,
				{
					builder = &s.ports_query,
					placeholder = "Filter by name, port or folder",
					width = dui.grow(),
					id = gid("ports search"),
				},
			)
		}
		if dui.box(ui, {width = dui.grow(), height = dui.fixed(1), fill = LINE}) {}
		if len(list) == 0 {
			if q != "" {
				empty(
					ui,
					fmt.tprintf("No server matches “%s”", strings.to_string(s.ports_query)),
					"",
				)
			} else {
				empty(
					ui,
					"Nothing is listening on a port",
					"Your processes that listen on a port show up here. Pinned ones stay when they stop.",
				)
			}
		} else if dui.scroll(ui, {width = dui.grow(), height = dui.grow()}) {
			for sv, i in list {
				dui.scope(ui, i)
				server_row(ui, s, sv, sel != nil && server_id(sv) == server_id(sel^))
			}
		}
	}
	output_pane(ui, s, sel)
}

server_row :: proc(ui: ^dui.UI, s: ^State, sv: Server, selected: bool) {
	p := sv.p
	alive := p != nil && p.exited == 0
	box := dui.Box {
		dir = .Row,
		width = dui.grow(),
		height = dui.fixed(62),
		padding = {selected ? PAD - 2 : PAD, 0, PAD, 0},
		gap = 16,
		align = .Center,
		fill = selected ? SEL : {},
		border = selected ? BLUE : LINE,
		border_sides = selected ? {left = 2} : {bottom = 1},
		hover = {fill = selected ? SEL : HOVER},
		clickable = true,
		role = .Option,
		label = sv.name,
	}
	if dui.row(ui, box) {
		if dui.column(ui, {width = dui.grow(), gap = 3, clip = true}) {
			if dui.row(ui, {gap = 6, align = .Center}) {
				dui.text(
					ui,
					sv.name,
					{
						font = fonts.semibold,
						size = 14.5,
						color = alive ? INK : INK2,
						nowrap = true,
					},
				)
				if sv.pin != nil do dui.svg(ui, STAR_ON, {width = dui.fixed(12), height = dui.fixed(12)})
			}
			mono(ui, short_args(sv.args), INK3, 12)
		}
		if dui.row(ui, {width = dui.fixed(90), gap = 4}) {
			if p != nil && len(p.ports) > 0 do port_chip(ui, p.ports[0], !alive)
		}
		folder := ""
		if p != nil && alive do folder = cwd_of(s, p.pid)
		else if sv.pin != nil do folder = sv.pin.cwd
		mono(ui, home_short(folder), alive ? INK2 : INK3, 12.5, dui.fixed(220))
		if alive {
			spark(ui, hist(p.pid), 110, 26)
			mono(ui, fmt.tprintf("%.1f%%", p.cpu), INK, 13, dui.fixed(58), .End)
			mono(ui, mb(p.mem), INK2, 12.5, dui.fixed(48), .End)
		} else {
			if dui.row(ui, {width = dui.fixed(240), justify = .End}) {
				if dui.row(ui, {padding = {8, 3, 8, 3}, radius = 4, fill = RED_BG}) {
					txt := "stopped"
					if sv.exited > 0 do txt = fmt.tprintf("exited %s", ago(s.now - sv.exited))
					mono(ui, txt, RED, 12)
				}
			}
		}
	}
	r := dui.interact(ui, ui.last_id)
	if r.clicked do select_server(s, sv)
	if r.right_clicked && alive {
		select_server(s, sv)
		s.menu_pid = p.pid
		dui.open_menu_at(ui, gid("process menu"), dui.pointer_pos(ui))
	}
}

output_pane :: proc(ui: ^dui.UI, s: ^State, sv: ^Server) {
	if sv == nil {
		if pane(ui, {title = "Output", width = dui.grow(), height = dui.grow()}) {
			empty(ui, "Nothing selected", "")
		}
		return
	}
	p := sv.p
	alive := p != nil && p.exited == 0
	if pane(ui, {title = "Output", count = sv.name, width = dui.grow(), height = dui.grow()}) {
		if dui.row(
			ui,
			{
				width = dui.grow(),
				padding = {PAD, 0, PAD, 12},
				gap = 8,
				align = .Center,
				border = LINE,
				border_sides = {bottom = 1},
			},
		) {
			if alive {
				if len(p.ports) > 0 {
					if act_button(ui, {label = fmt.tprintf("Open :%d", p.ports[0])}) do open_port(p.ports[0])
				}
				if act_button(ui, {label = "Quit…", variant = .Danger}) do ask_quit(s, p.pid, false)
			} else {
				if sv.pin != nil {
					if act_button(ui, {label = "Pinned", icon = STAR_ON}) {
						unpin(s, sv.args)
					}
				}
			}
			if dui.box(ui, {width = dui.grow()}) {}
		}
		ports_keys(ui, s, sv)
		src := alive || p != nil ? log_source(s, p.pid) : ""
		if src == "" {
			if alive {
				where_ := sys.fd_path(p.pid, 1, context.temp_allocator)
				dest :=
					where_ != "" ? fmt.tprintf("It writes to %s.", where_) : "It writes somewhere probe can't read."
				empty(ui, "probe can't read this output", dest)
			} else {
				empty(ui, "Not running", "")
			}
			return
		}
		v := read_log(s, src)
		if dui.scroll(ui, {width = dui.grow(), height = dui.grow()}, follow = true) {
			if dui.column(ui, {width = dui.grow(), padding = {PAD, 12, PAD, PAD}, gap = 5}) {
				if len(v.lines) == 0 do ui_text(ui, "No output yet.", INK3, 13)
				for line, i in v.lines {
					dui.scope(ui, i)
					log_row(ui, line)
				}
			}
		}
	}
}

ports_keys :: proc(ui: ^dui.UI, s: ^State, sv: ^Server) {
	if s.palette || s.confirm || field_focused(ui) do return
	if dui.layer_takes_keys(ui) && ui.focus != 0 do return
	p := sv.p
	alive := p != nil && p.exited == 0
	if alive {
		if dui.key_pressed(ui, .O) && len(p.ports) > 0 do open_port(p.ports[0])
		if dui.key_pressed(ui, .K) do ask_quit(s, p.pid, false)
		if dui.key_pressed(ui, .F) do toggle_pin(s, p)
	}
}
