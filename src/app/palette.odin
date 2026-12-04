package probe

import sys "../sys"
import "core:fmt"
import "core:strings"
import "libs:dui"

Item_Kind :: enum {
	Command,
	Port,
	Process,
}

Item :: struct {
	kind: Item_Kind,
	text: string,
	hint: string,
	pid:  i32,
	run:  proc(s: ^State, it: Item),
	sort: Sort,
	tab:  Tab,
}

matches_all :: proc(text, q: string) -> bool {
	if q == "" do return true
	t := lower(text)
	rest := q
	for word in strings.split_iterator(&rest, " ") {
		if word != "" && !strings.contains(t, word) do return false
	}
	return true
}

palette_items :: proc(s: ^State, q: string) -> []Item {
	out := make([dynamic]Item, context.temp_allocator)
	// Ports first: "free port" is the thing people come here for.
	for &p in s.snap.procs {
		for port in p.ports {
			text := fmt.tprintf("Free :%d · quits %s", port, p.name)
			if !matches_all(text, q) && !matches_all(fmt.tprintf("%d", port), q) do continue
			append(&out, Item {
				kind = .Port,
				text = text,
				pid = p.pid,
				run = proc(s: ^State, it: Item) {ask_quit(s, it.pid, false)},
			})
		}
	}
	for k in Sort {
		text := fmt.tprintf("Sort by %s", lower(SORT_NAMES[k]))
		if !matches_all(text, q) do continue
		append(&out, Item {
			kind = .Command,
			text = text,
			sort = k,
			run = proc(s: ^State, it: Item) {
				s.sort = it.sort
				s.desc =
					it.sort == .CPU ||
					it.sort == .Memory ||
					it.sort == .Threads ||
					it.sort == .Start
			},
		})
	}
	for t in Tab {
		text := fmt.tprintf("Go to %s", TAB_NAMES[t])
		if !matches_all(text, q) do continue
		append(&out, Item {
			kind = .Command,
			text = text,
			tab = t,
			run = proc(s: ^State, it: Item) {s.tab = it.tab},
		})
	}
	if q != "" {
		n := 0
		for p in sorted_procs(s, q) {
			if n == 8 do break
			n += 1
			append(&out, Item {
				kind = .Process,
				text = fmt.tprintf("%s · %d", p.name, p.pid),
				hint = fmt.tprintf("%.1f%%", p.cpu),
				pid = p.pid,
				run = proc(s: ^State, it: Item) {
					s.tab = .Processes
					s.selected = it.pid
					s.reveal = true
				},
			})
		}
	}
	return out[:]
}

palette :: proc(ui: ^dui.UI, s: ^State) {
	if !s.palette do return
	q := lower(strings.trim_space(strings.to_string(s.palette_query)))
	items := palette_items(s, q)
	if s.palette_index >= len(items) do s.palette_index = max(0, len(items) - 1)
	style := ui.styles.popover
	style.surface.padding = {}
	style.surface.radius = 12
	style.surface.fill = CARD
	style.surface.border = LINE2
	style.surface.shadow = {
		color  = {0, 0, 0, 170},
		offset = {0, 16},
		blur   = 40,
	}
	rect := dui.Rect{ui.size.x / 2 - 1, 84, 2, 1}
	run: ^Item
	if dui.popover(
		ui,
		&s.palette,
		{
			anchor_rect = rect,
			side = .Bottom,
			align = .Center,
			width = dui.fixed(640),
			label = "Commands",
			modal = true,
			style = &style,
		},
	) {
		field_style := ui.styles.field
		field_style.height = 52
		field_style.border = {}
		field_style.hover_border = {}
		field_style.focus_border = {}
		field_style.fill = {}
		field_style.focus_fill = {}
		field_style.padding = {44, 0, 16, 0}
		field_style.text.size = 16
		if dui.box(ui, {width = dui.grow(), border = LINE2, border_sides = {bottom = 1}}) {
			res := dui.field(
				ui,
				&s.palette_query,
				{
					placeholder = "Search processes, ports and commands",
					width = dui.grow(),
					autofocus = true,
					style = &field_style,
					label = "Command",
				},
			)
			if res.changed do s.palette_index = 0
			if dui.box(
				ui,
				{position = .Absolute, anchor = {0, 0.5}, pivot = {0, 0.5}, offset = {18, 0}},
			) {
				dui.svg(ui, MAG, {width = dui.fixed(14), height = dui.fixed(14)})
			}
		}
		if dui.key_pressed(ui, .Down) do s.palette_index = min(s.palette_index + 1, len(items) - 1)
		if dui.key_pressed(ui, .Up) do s.palette_index = max(s.palette_index - 1, 0)
		if dui.key_pressed(ui, .Enter) && len(items) > 0 do run = &items[s.palette_index]
		if dui.scroll(ui, {width = dui.grow(), height = dui.fit(0, 420)}) {
			if dui.column(ui, {width = dui.grow(), padding = {8, 6, 8, 8}}) {
				if len(items) == 0 {
					if dui.box(ui, {padding = {12, 14, 12, 14}}) {
						ui_text(ui, "Nothing matches", INK3, 13.5)
					}
				}
				last := Item_Kind(-1)
				for &it, i in items {
					if it.kind != last {
						last = it.kind
						names := [Item_Kind]string {
							.Command = "COMMANDS",
							.Port    = "PORTS",
							.Process = "PROCESSES",
						}
						dui.scope(ui, 1000 + int(it.kind))
						if dui.box(ui, {padding = {14, i == 0 ? 6 : 12, 14, 6}}) {
							label(ui, names[it.kind])
						}
					}
					dui.scope(ui, i)
					on := i == s.palette_index
					if dui.row(
						ui,
						{
							width = dui.grow(),
							height = dui.fixed(36),
							padding = {14, 0, 14, 0},
							radius = 6,
							fill = on ? TAB_BG : {},
							hover = {fill = on ? TAB_BG : HOVER},
							align = .Center,
							clickable = true,
							cursor = .Pointer,
							role = .Option,
							label = it.text,
						},
					) {
						ui_text(ui, it.text, INK, 14)
						if dui.box(ui, {width = dui.grow()}) {}
						if it.hint != "" do mono(ui, it.hint, INK3, 12)
					}
					r := dui.interact(ui, ui.last_id)
					if r.clicked do run = &it
				}
			}
		}
	}
	if run != nil {
		s.palette = false
		run.run(s, run^)
	}
}

_ :: sys
