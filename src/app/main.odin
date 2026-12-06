package probe

import sys "../sys"
import "core:fmt"
import "core:os"
import "core:time"
import "core:strings"
import "core:sync"
import "libs:dui"

Tab :: enum {
	Overview,
	Processes,
	Ports,
	Network,
}

TAB_NAMES := [Tab]string {
	.Overview  = "Overview",
	.Processes = "Processes",
	.Ports     = "Ports",
	.Network   = "Network",
}

Sort :: enum {
	CPU,
	Memory,
	Name,
	PID,
	Threads,
	Start,
	User,
}

SORT_NAMES := [Sort]string {
	.CPU     = "CPU",
	.Memory  = "Memory",
	.Name    = "Name",
	.PID     = "PID",
	.Threads = "Threads",
	.Start   = "Start time",
	.User    = "User",
}

State :: struct {
	ui:             ^dui.UI,
	snap:           ^sys.Snapshot,
	tab:            Tab,
	sort:           Sort,
	desc:           bool,
	query:          strings.Builder,
	ports_query:    strings.Builder,
	net_query:      strings.Builder,
	selected:       i32, // pid in Overview and Processes
	ports_selected: i32,
	ports_args:     string, // keeps the selection when the pid changes
	collapsed:      map[i32]bool,
	expanded:       map[i32]bool,
	confirm:        bool,
	confirm_pid:    i32,
	confirm_force:  bool,
	menu_pid:       i32,
	palette:        bool,
	palette_query:  strings.Builder,
	palette_index:  int,
	pins:           map[string]Pin,
	cwd_cache:      map[i32]string,
	nfiles:         map[i32]int,
	reveal:         bool, // scroll the selected row into view next frame
	toast:          string,
	toast_until:    f64,
	now:            f64,
	list_ids:       [Tab]dui.Id,
	iface_names:    map[string]string,
	last_snap_time: f64,
	history:        History,
}

state: State

// Temporary, to track down GPU memory
gpu_renderer: ^dui.Renderer
gpu_reported: time.Time

main :: proc() {
	mtl_trace_install()
	state.desc = true
	switch os.get_env("GTOP_TAB", context.temp_allocator) {
	case "1": state.tab = .Processes
	case "2": state.tab = .Ports
	case "3": state.tab = .Network
	}
	load_pins(&state)
	state.iface_names = hardware_ports()
	sys.start(proc(data: rawptr) {
			if state.ui != nil do dui.wake_from_thread(state.ui)
		}, nil)

	config := dui.Config {
		title = "gtop",
		size = {1440, 900},
		min_size = {980, 620},
		styles = probe_styles(),
		own_fonts = true,
		gpu_setup = proc(ui: ^dui.UI, renderer: ^dui.Renderer, data: rawptr) {
			load_fonts(ui, renderer, data)
			ui.styles.menu.shortcut.font = fonts.mono
			state.ui = ui
			gpu_renderer = renderer
			mtl_frame = &renderer.frame
		},
		custom_titlebar = true,
		hidden = os.get_env("GTOP_HIDDEN", context.temp_allocator) != "",
		quit_on_close = true,
		restore = true,
		poll = proc(ui: ^dui.UI, data: rawptr) -> bool {
			state.ui = ui
			if gpu_renderer != nil && time.since(gpu_reported) > 5 * time.Second {
				gpu_reported = time.now()
				instances, uploads := dui.stream_buffer_bytes(gpu_renderer)
				fmt.eprintfln("[dui] stream buffers: instances %d, uploads %d bytes", instances, uploads)
				mtl_trace_summary()
			}
			return sync.atomic_load(&sys.shared.fresh)
		},
		poll_every = 1,
	}
	code := dui.run(config, app, &state)
	sys.shared.quit = true
	os.exit(code)
}

// Takes the sampler's newest snapshot, if there is one.
take_snapshot :: proc(s: ^State) {
	if sys.shared.snap != nil {
		if s.snap != nil do sys.release(s.snap)
		s.snap = sys.shared.snap
		sys.shared.snap = nil
	}
	sync.atomic_store(&sys.shared.fresh, false)
}

app :: proc(ui: ^dui.UI, s: ^State) {
	mtl_footprint_tick("app")
	defer mtl_footprint_tick("app end")
	state.ui = ui
	sync.lock(&sys.shared.lock)
	defer sync.unlock(&sys.shared.lock)
	take_snapshot(s)
	s.now = sys.now()
	if s.snap == nil do return

	take_notice(s)
	keys(ui, s)
	track_history(ui, s)

	if dui.column(ui, {width = dui.grow(), height = dui.grow(), fill = BG}) {
		titlebar(ui, s)
		if dui.row(ui, {width = dui.grow(), height = dui.grow(), gap = 1, fill = LINE}) {
			if os.get_env("GTOP_EMPTY", context.temp_allocator) == "" do switch s.tab {
			case .Overview:
				overview(ui, s)
			case .Processes:
				processes(ui, s)
			case .Ports:
				ports_tab(ui, s)
			case .Network:
				network(ui, s)
			}
		}
	}

	process_menu(ui, s)
	confirm_dialog(ui, s)
	palette(ui, s)
	toast(ui, s)
}

titlebar :: proc(ui: ^dui.UI, s: ^State) {
	leading, height := dui.titlebar_inset(ui)
	if height == 0 do height = 44
	if dui.row(
		ui,
		{
			width = dui.grow(),
			height = dui.fixed(height),
			padding = {leading + 12, 0, 12, 0},
			gap = 14,
			align = .Center,
			fill = BG,
			border = LINE,
			border_sides = {bottom = 1},
		},
	) {
		dui.text(ui, "gtop", {font = fonts.semibold, size = 15, color = INK})
		if dui.row(ui, {gap = 4, role = .Tab_List, label = "Views"}) {
			for t in Tab {
				on := s.tab == t
				box := dui.Box {
					padding = {14, 5, 14, 5},
					radius = 6,
					fill = on ? TAB_BG : {},
					hover = {fill = on ? TAB_BG : CARD},
					clickable = true,
					cursor = .Pointer,
					role = .Tab,
					label = TAB_NAMES[t],
					key = u64(t) + 1,
				}
				if dui.box(ui, box) {
					dui.text(
						ui,
						TAB_NAMES[t],
						{
							font = on ? fonts.semibold : fonts.medium,
							size = 13.5,
							color = on ? INK : INK2,
						},
					)
				}
				if dui.interact(ui, ui.last_id).clicked do s.tab = t
			}
		}
	}
	dui.window_drag_area(ui, dui.interact(ui, ui.last_id).rect)
}

all :: proc(v: f32) -> dui.Pad {
	return {v, v, v, v}
}

keys :: proc(ui: ^dui.UI, s: ^State) {
	if dui.shortcut(ui, {.Cmd}, .K) {
		s.palette = !s.palette
		strings.builder_reset(&s.palette_query)
		s.palette_index = 0
	}
	if dui.shortcut(ui, {.Cmd}, .N1) do s.tab = .Overview
	if dui.shortcut(ui, {.Cmd}, .N2) do s.tab = .Processes
	if dui.shortcut(ui, {.Cmd}, .N3) do s.tab = .Ports
	if dui.shortcut(ui, {.Cmd}, .N4) do s.tab = .Network
	if s.palette || s.confirm do return
	if len(ui.open_layers) > 0 || dui.menu_open(ui, gid("process menu")) || dui.menu_open(ui, gid("sort menu")) do return
	if dui.layer_takes_keys(ui) && ui.focus != 0 && field_focused(ui) {
		if dui.key_pressed(ui, .Escape) {
			b := current_query(s)
			if b != nil do strings.builder_reset(b)
			dui.focus(ui, 0)
		}
		return
	}
	if dui.key_pressed(ui, .Slash) {
		dui.focus(ui, gid(search_name(s.tab)))
	}
	if dui.key_pressed(ui, .Escape) {
		b := current_query(s)
		if b != nil do strings.builder_reset(b)
	}
	if s.tab == .Overview || s.tab == .Processes {
		if dui.key_pressed(ui, .C) do set_sort(s, .CPU)
		if dui.key_pressed(ui, .M) do set_sort(s, .Memory)
		if dui.key_pressed(ui, .N) do set_sort(s, .Name)
		if dui.key_pressed(ui, .P) do set_sort(s, .PID)
		if dui.key_pressed(ui, .T) do set_sort(s, .Threads)
		if dui.key_pressed(ui, .S) do set_sort(s, .Start)
	}
}

field_focused :: proc(ui: ^dui.UI) -> bool {
	for t in Tab {
		if ui.focus == gid(search_name(t)) do return true
	}
	return false
}

search_name :: proc(t: Tab) -> string {
	switch t {
	case .Overview, .Processes:
		return "process search"
	case .Ports:
		return "ports search"
	case .Network:
		return "net search"
	}
	return ""
}

current_query :: proc(s: ^State) -> ^strings.Builder {
	switch s.tab {
	case .Overview, .Processes:
		return &s.query
	case .Ports:
		return &s.ports_query
	case .Network:
		return &s.net_query
	}
	return nil
}

set_sort :: proc(s: ^State, k: Sort) {
	if s.sort == k {
		s.desc = !s.desc
	} else {
		s.sort = k
		s.desc = k == .CPU || k == .Memory || k == .Threads || k == .Start
	}
}

show_toast :: proc(s: ^State, msg: string) {
	delete(s.toast)
	s.toast = strings.clone(msg)
	s.toast_until = s.now + 2.5
	if s.ui != nil do dui.wake(s.ui, s.toast_until + 0.05)
}

toast :: proc(ui: ^dui.UI, s: ^State) {
	if s.toast == "" || s.now > s.toast_until do return
	if dui.layer(
		ui,
		{
			anchor = {},
			passthrough = true,
			box = {position = .Absolute, anchor = {0.5, 1}, pivot = {0.5, 1}, offset = {0, -24}},
		},
	) {
		if dui.row(
			ui,
			{
				padding = {14, 8, 14, 8},
				radius = 8,
				fill = TAB_BG,
				border = LINE2,
				border_width = 1,
				shadow = {color = {0, 0, 0, 120}, offset = {0, 6}, blur = 18},
			},
		) {
			ui_text(ui, s.toast, INK, 13)
		}
	}
}

// Ids that don't depend on where they're asked for.
gid :: proc(name: string) -> dui.Id {
	return dui.Id(dui.hash_string(name) | 1)
}
