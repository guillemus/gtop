package probe

import sys "../sys"
import "core:fmt"
import "core:slice"
import "core:strings"
import "libs:dui"

network :: proc(ui: ^dui.UI, s: ^State) {
	snap := s.snap
	if dui.column(ui, {width = dui.grow(), height = dui.grow(), gap = 1}) {
		meta := fmt.tprintf("last 10 minutes · %s", snap.main_iface)
		if pane(
			ui,
			{title = "Throughput", meta = meta, width = dui.grow(), height = dui.grow(2)},
		) {
			if dui.column(
				ui,
				{width = dui.grow(), height = dui.grow(), padding = {PAD, 0, PAD, PAD}, gap = 12},
			) {
				if dui.row(ui, {width = dui.grow(), gap = 22, align = .End}) {
					dui.text(
						ui,
						fmt.tprintf("↓ %s", rate(snap.down_bps)),
						{font = fonts.mono_medium, size = 26, color = BLUE, nowrap = true},
					)
					dui.text(
						ui,
						fmt.tprintf("↑ %s", rate(snap.up_bps)),
						{font = fonts.mono_medium, size = 18, color = TEAL, nowrap = true},
					)
					if dui.box(ui, {width = dui.grow()}) {}
					mono(
						ui,
						fmt.tprintf(
							"since probe started  ↓ %s · ↑ %s",
							bytes_total(snap.session_in),
							bytes_total(snap.session_out),
						),
						INK3,
						12,
					)
				}
				n := sys.HIST
				down := take(&sys.shared.net_down, n)
				up := take(&sys.shared.net_up, n)
				top: f32 = 1e4
				for v in down do top = max(top, v)
				for v in up do top = max(top, v)
				chart(
					ui,
					{
						series = {
							{values = down, color = BLUE, fill = 50},
							{values = up, color = TEAL, fill = 70},
						},
						count = n,
						max = top * 1.1,
					},
					height = 0,
				)
			}
		}
		if dui.row(ui, {width = dui.grow(), height = dui.grow(3), gap = 1}) {
			connections(ui, s)
			interfaces(ui, s)
		}
	}
}

conn_less :: proc(a, b: ^sys.Conn) -> bool {
	ra := a.state == 4 ? 0 : (a.state == 1 ? 2 : 1)
	rb := b.state == 4 ? 0 : (b.state == 1 ? 2 : 1)
	if ra != rb do return ra < rb
	if a.pid != b.pid do return a.pid < b.pid
	return a.lport < b.lport
}

endpoint :: proc(addr: string, port: u16, v6: bool) -> string {
	if port == 0 && addr == "*" do return "—"
	if v6 && addr != "*" do return fmt.tprintf("[%s]:%d", addr, port)
	return fmt.tprintf("%s:%d", addr, port)
}

connections :: proc(ui: ^dui.UI, s: ^State) {
	q := lower(strings.trim_space(strings.to_string(s.net_query)))
	names := make(map[i32]string, len(s.snap.procs), context.temp_allocator)
	for p in s.snap.procs do names[p.pid] = p.name
	list := make([dynamic]^sys.Conn, context.temp_allocator)
	for &c in s.snap.conns {
		if q != "" {
			hay := fmt.tprintf(
				"%s %s:%d %s:%d %d",
				names[c.pid],
				c.local,
				c.lport,
				c.remote,
				c.rport,
				c.pid,
			)
			if !strings.contains(lower(hay), q) do continue
		}
		append(&list, &c)
	}
	slice.sort_by(list[:], conn_less)
	if pane(
		ui,
		{
			title = "Connections",
			count = fmt.tprint(len(s.snap.conns)),
			width = dui.grow(),
			height = dui.grow(),
		},
	) {
		if dui.box(ui, {width = dui.grow(), padding = {PAD, 0, PAD, 10}}) {
			search(
				ui,
				{
					builder = &s.net_query,
					placeholder = "Filter by process, host or port",
					width = dui.fixed(420),
					id = gid("net search"),
				},
			)
		}
		W_PROTO :: 56
		W_LOCAL :: 230
		W_REMOTE :: 250
		W_STATE :: 110
		if dui.row(
			ui,
			{
				width = dui.grow(),
				height = dui.fixed(30),
				padding = {PAD, 0, PAD, 0},
				gap = 10,
				align = .Center,
				border = LINE,
				border_sides = {bottom = 1},
			},
		) {
			label(ui, "PROCESS")
			if dui.box(ui, {width = dui.grow()}) {}
			for h, i in ([4]string{"PROTO", "LOCAL", "REMOTE", "STATE"}) {
				dui.scope(ui, i)
				widths := [4]f32{W_PROTO, W_LOCAL, W_REMOTE, W_STATE}
				w := widths[i]
				if dui.box(ui, {width = dui.fixed(w)}) {
					label(ui, h)
				}
			}
		}
		if len(list) == 0 {
			empty(
				ui,
				q != "" ? fmt.tprintf("No connection matches “%s”", strings.to_string(s.net_query)) : "No connections",
				"probe sees the sockets of your own processes.",
			)
			return
		}
		rows, ok := dui.rows(
			ui,
			len(list),
			{
				width = dui.grow(),
				height = dui.grow(),
				estimate = 34,
				role = .Listbox,
				label = "Connections",
				key = 300,
			},
		)
		if !ok do return
		for i in dui.rows_next(ui, &rows) {
			c := list[i]
			if dui.row(
				ui,
				{
					width = dui.grow(),
					height = dui.fixed(34),
					padding = {PAD, 0, PAD, 0},
					gap = 10,
					align = .Center,
					hover = {fill = HOVER},
					key = u64(i) + 1,
				},
			) {
				name := names[c.pid]
				if name == "" do name = fmt.tprint(c.pid)
				ui_text(ui, name, INK, 13.5, dui.grow())
				mono(ui, c.tcp ? "tcp" : "udp", INK3, 12.5, dui.fixed(W_PROTO))
				mono(ui, endpoint(c.local, c.lport, c.v6), INK, 12.5, dui.fixed(W_LOCAL))
				mono(ui, endpoint(c.remote, c.rport, c.v6), INK, 12.5, dui.fixed(W_REMOTE))
				st := c.state >= 0 && c.state < len(sys.TCP_STATES) ? sys.TCP_STATES[c.state] : ""
				mono(ui, st, c.state == 4 ? INK2 : INK3, 11.5, dui.fixed(W_STATE))
			}
		}
	}
}

iface_label :: proc(s: ^State, f: sys.Iface) -> string {
	if f.loopback do return fmt.tprintf("%s · Loopback", f.name)
	if n, ok := s.iface_names[f.name]; ok do return fmt.tprintf("%s · %s", f.name, n)
	if strings.has_prefix(f.name, "utun") do return fmt.tprintf("%s · VPN tunnel", f.name)
	if strings.has_prefix(f.name, "bridge") do return fmt.tprintf("%s · Bridge", f.name)
	return f.name
}

interfaces :: proc(ui: ^dui.UI, s: ^State) {
	if pane(ui, {title = "Interfaces", width = dui.fixed(440), height = dui.grow()}) {
		if dui.scroll(ui, {width = dui.grow(), height = dui.grow()}) {
			if dui.column(ui, {width = dui.grow(), padding = {PAD, 0, PAD, PAD}}) {
				shown := 0
				for f, i in s.snap.ifaces {
					if f.addr == "" && f.total_in == 0 do continue
					if !f.up && f.addr == "" do continue
					dui.scope(ui, i)
					shown += 1
					if dui.row(
						ui,
						{
							width = dui.grow(),
							padding = {0, 10, 0, 10},
							gap = 12,
							align = .Center,
							border = LINE,
							border_sides = {bottom = 1},
						},
					) {
						if dui.column(ui, {width = dui.grow(), gap = 3}) {
							ui_text(
								ui,
								iface_label(s, f),
								f.name == s.snap.main_iface ? INK : INK2,
								14,
							)
							mono(ui, f.addr != "" ? f.addr : "not connected", INK3, 12)
						}
						if dui.column(ui, {gap = 3, align = .End}) {
							if f.up && f.addr != "" {
								mono(ui, fmt.tprintf("↓ %s", rate(f.down_bps)), BLUE, 12.5)
								mono(ui, fmt.tprintf("↑ %s", rate(f.up_bps)), TEAL, 12.5)
							} else {
								mono(ui, "—", INK3, 12.5)
							}
						}
					}
				}
				dui.gap(ui, 14)
				if s.snap.gateway != "" do fact(ui, "Gateway", s.snap.gateway)
				if s.snap.dns != "" do fact(ui, "DNS", s.snap.dns)
			}
		}
	}
}
