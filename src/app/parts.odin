package probe

import "base:runtime"
import "core:fmt"
import "core:strings"
import sys "../sys"
import "libs:dui"

PAD :: 16

Pane :: struct {
	title:       string,
	count:       string, // dim number after the title
	value:       string, // coloured figure after the title
	value_color: dui.Color,
	meta:        string, // dim text on the right
	width:       dui.Size,
	height:      dui.Size,
	key:         u64,
	gap:         f32,
	no_pad:      bool, // content reaches the pane's sides
}

@(private = "file")
pane_end :: proc(ui: ^dui.UI, p: Pane, loc: runtime.Source_Code_Location, ok: bool) {
	if ok do dui.leave(ui)
}

// A titled card with a grip. The caller fills it; pane_meta_slot lets a control sit on the right.
@(deferred_in_out = pane_end)
pane :: proc(ui: ^dui.UI, p: Pane, loc := #caller_location) -> bool {
	dui.enter(
		ui,
		{
			dir = .Column,
			width = p.width,
			height = p.height,
			fill = PANEL,
			border = LINE,
			border_width = 1,
			radius = 10,
			clip = true,
			key = p.key,
			role = .Group,
			label = p.title,
		},
		loc,
	)
	pane_header(ui, p)
	return true
}

pane_header :: proc(ui: ^dui.UI, p: Pane) {
	if dui.row(ui, {width = dui.grow(), height = dui.fixed(44), padding = {14, 0, PAD, 0}, gap = 8, align = .Center, cursor = .Grab}) {
		dui.svg(ui, GRIP, {width = dui.fixed(8), height = dui.fixed(12)})
		dui.gap(ui, 2)
		dui.text(ui, p.title, {font = fonts.semibold, size = 14, color = INK, nowrap = true})
		if p.count != "" do dui.text(ui, p.count, {font = fonts.mono, size = 13, color = INK3, nowrap = true})
		if p.value != "" do dui.text(ui, p.value, {font = fonts.mono_medium, size = 14, color = p.value_color, nowrap = true})
		if dui.box(ui, {width = dui.grow()}) {}
		if p.meta != "" do dui.text(ui, p.meta, {font = fonts.mono, size = 12, color = INK3, nowrap = true})
	}
}

// A dim uppercase label like "PORTS".
label :: proc(ui: ^dui.UI, s: string, loc := #caller_location) {
	dui.text(ui, s, {font = fonts.semibold, size = 11, color = INK3, nowrap = true}, loc)
}

mono :: proc(ui: ^dui.UI, s: string, color := INK, size: f32 = 12.5, width := dui.Size{}, align := dui.Align.Start, key: u64 = 0, loc := #caller_location) {
	dui.text(ui, s, {font = fonts.mono, size = size, color = color, nowrap = true, width = width, align = align, ellipsis = true, key = key}, loc)
}

ui_text :: proc(ui: ^dui.UI, s: string, color := INK, size: f32 = 13.5, width := dui.Size{}, font := Font_Kind.Regular, align := dui.Align.Start, key: u64 = 0, loc := #caller_location) {
	f := fonts.ui
	switch font {
	case .Regular:
	case .Medium:
		f = fonts.medium
	case .Semibold:
		f = fonts.semibold
	}
	dui.text(ui, s, {font = f, size = size, color = color, nowrap = true, width = width, align = align, ellipsis = true, key = key}, loc)
}

Font_Kind :: enum {
	Regular,
	Medium,
	Semibold,
}

port_chip :: proc(ui: ^dui.UI, port: u16, dim := false, key: u64 = 0, loc := #caller_location) {
	if dui.row(ui, {padding = {6, 2, 6, 2}, radius = 4, fill = dim ? CARD : GREEN_BG, key = key}, loc) {
		dui.text(ui, fmt.tprintf(":%d", port), {font = fonts.mono_medium, size = 12, color = dim ? INK3 : GREEN, nowrap = true})
	}
}

count_chip :: proc(ui: ^dui.UI, s: string, loc := #caller_location) {
	if dui.row(ui, {padding = {6, 2, 6, 2}, radius = 4, fill = CARD}, loc) {
		dui.text(ui, s, {font = fonts.mono, size = 12, color = INK2, nowrap = true})
	}
}

// A clickable star. Returns true when clicked.
star :: proc(ui: ^dui.UI, on: bool, key: u64 = 0, loc := #caller_location) -> bool {
	clicked := false
	if dui.box(ui, {width = dui.fixed(22), height = dui.fixed(22), align = .Center, justify = .Center, radius = 4, hover = {fill = TAB_BG}, clickable = true, cursor = .Pointer, key = key, role = .Button, label = on ? "Unpin" : "Pin"}, loc) {
		dui.svg(ui, on ? STAR_ON : STAR_OFF, {width = dui.fixed(13), height = dui.fixed(13)})
	}
	r := dui.interact(ui, ui.last_id)
	if r.clicked do clicked = true
	return clicked
}

// A small bar for a value between 0 and 1.
meter :: proc(ui: ^dui.UI, frac: f32, color: dui.Color, width: f32 = 64, key: u64 = 0, loc := #caller_location) {
	f := clamp(frac, 0, 1)
	if width <= 0 {
		if dui.row(ui, {width = dui.grow(), height = dui.fixed(4), radius = 2, fill = LINE, key = key}, loc) {
			if f > 0 do if dui.box(ui, {width = dui.percent(f * 100), height = dui.grow(), radius = 2, fill = color}) {}
		}
		return
	}
	if dui.row(ui, {width = dui.fixed(width), height = dui.fixed(4), radius = 2, fill = LINE, key = key}, loc) {
		if f > 0 do if dui.box(ui, {width = dui.fixed(max(2, f * width)), height = dui.grow(), radius = 2, fill = color}) {}
	}
}

Act_Button :: struct {
	label:   string,
	hint:    string, // the key that does the same
	variant: dui.Variant,
	icon:    string,
	key:     u64,
}

// A button with its keyboard key shown after the label.
act_button :: proc(ui: ^dui.UI, b: Act_Button, loc := #caller_location) -> bool {
	fill, border, text, hover: dui.Color
	switch b.variant {
	case .Primary:
		fill, border, text, hover = BLUE, BLUE, BG, dui.Color{0x9a, 0xd0, 0xff, 255}
	case .Danger:
		fill, border, text, hover = RED_BG, dui.with_alpha(RED, 110), RED, dui.Color{0xf8, 0x51, 0x49, 50}
	case .Default, .Secondary, .Outline, .Ghost, .Link:
		fill, border, text, hover = CARD, LINE2, INK, TAB_BG
	}
	hint_color := b.variant == .Primary ? dui.with_alpha(BG, 160) : (b.variant == .Danger ? dui.with_alpha(RED, 150) : INK3)
	box := dui.Box {
		dir          = .Row,
		height       = dui.fixed(32),
		padding      = {14, 0, 14, 0},
		gap          = 8,
		align        = .Center,
		fill         = fill,
		border       = border,
		border_width = 1,
		radius       = 6,
		hover        = {fill = hover},
		clickable    = true,
		focusable    = true,
		cursor       = .Pointer,
		role         = .Button,
		label        = b.label,
		key          = b.key,
	}
	if dui.box(ui, box, loc) {
		if b.icon != "" do dui.svg(ui, b.icon, {width = dui.fixed(13), height = dui.fixed(13)})
		dui.text(ui, b.label, {font = fonts.medium, size = 13, color = text, nowrap = true})
		if b.hint != "" do dui.text(ui, b.hint, {font = fonts.mono, size = 11.5, color = hint_color, nowrap = true})
	}
	return dui.interact(ui, ui.last_id).clicked
}

// A row of label on the left and value on the right.
fact :: proc(ui: ^dui.UI, name, value: string, value_color := INK, loc := #caller_location) {
	if dui.row(ui, {width = dui.grow(), height = dui.fixed(28), align = .Center, gap = 12}, loc) {
		ui_text(ui, name, INK2, 13.5)
		if dui.box(ui, {width = dui.grow()}) {}
		mono(ui, value, value_color, 13)
	}
}

Search :: struct {
	builder:     ^strings.Builder,
	placeholder: string,
	width:       dui.Size,
	id:          dui.Id,
	key:         u64,
}

// A search field with the magnifier and the / key hint. Returns its result.
search :: proc(ui: ^dui.UI, s: Search, loc := #caller_location) -> dui.Result {
	style := ui.styles.field
	style.height = 36
	style.padding = {34, 0, 34, 0}
	res: dui.Result
	if dui.box(ui, {width = s.width, key = s.key}, loc) {
		res = dui.field(ui, s.builder, {placeholder = s.placeholder, width = dui.grow(), id = s.id, style = &style, label = s.placeholder})
		if dui.box(ui, {position = .Absolute, anchor = {0, 0.5}, pivot = {0, 0.5}, offset = {12, 0}}) {
			dui.svg(ui, MAG, {width = dui.fixed(13), height = dui.fixed(13)})
		}
		if strings.builder_len(s.builder^) == 0 {
			if dui.box(ui, {position = .Absolute, anchor = {1, 0.5}, pivot = {1, 0.5}, offset = {-10, 0}, padding = {6, 1, 6, 1}, radius = 4, fill = CARD, border = LINE2, border_width = 1}) {
				dui.text(ui, "/", {font = fonts.mono, size = 11, color = INK3})
			}
		} else {
			if dui.box(ui, {position = .Absolute, anchor = {1, 0.5}, pivot = {1, 0.5}, offset = {-10, 0}}) {
				dui.text(ui, "esc", {font = fonts.mono, size = 11, color = INK3})
			}
		}
	}
	return res
}

// --- charts ---

Series :: struct {
	values: []f32,
	color:  dui.Color,
	fill:   u8, // fill alpha
}

Chart :: struct {
	series:  [2]Series,
	count:   int,
	max:     f32,
	stacked: bool, // the second series sits on the first
}

// Copies the last `count` values of a ring into frame memory, for drawing after the lock drops.
take :: proc(r: ^sys.Ring, count: int, scale: f32 = 1) -> []f32 {
	out := make([]f32, count, context.temp_allocator)
	for i in 0 ..< count do out[i] = sys.ring_get(r, count, i) * scale
	return out
}

chart_draw :: proc(ui: ^dui.UI, rect: dui.Rect, c: ^Chart) {
	if c.count < 2 do return
	top := c.max
	if top <= 0 do top = 1
	step := rect.w / f32(c.count - 1)
	for si in 0 ..< 2 {
		s := c.series[si]
		if len(s.values) == 0 do continue
		fill := dui.with_alpha(s.color, s.fill)
		prev: dui.Vec2
		for i in 0 ..< c.count {
			v := s.values[i]
			x := rect.x + f32(i) * step
			h := clamp(v / top, 0, 1) * (rect.h - 2)
			y := rect.y + rect.h - h
			if s.fill > 0 && i < c.count - 1 {
				nv := s.values[i + 1]
				nh := clamp(nv / top, 0, 1) * (rect.h - 2)
				hh := min(h, nh)
				dui.draw_rect(ui, {x, rect.y + rect.h - hh, step + 0.6, hh}, fill)
				// the sliver between the two heights
				if abs(h - nh) > 0.5 {
					dui.draw_rect(ui, {x + step * 0.5 - step * 0.25, rect.y + rect.h - max(h, nh) + abs(h - nh) * 0.5, step * 0.5 + 0.6, abs(h - nh) * 0.5}, fill)
				}
			}
			p := dui.Vec2{x, y}
			if i > 0 do dui.draw_line(ui, prev, p, 1.3, s.color)
			prev = p
		}
	}
}

chart :: proc(ui: ^dui.UI, c: Chart, width := dui.Size{}, height: f32 = 64, key: u64 = 0, loc := #caller_location) {
	data := new_clone(c, context.temp_allocator)
	w := width
	if w == {} do w = dui.grow()
	h := height > 0 ? dui.fixed(height) : dui.grow(1, 40)
	r := dui.region(ui, {width = w, height = h, key = key}, chart_draw, data, loc)
	dui.pass_wheel(ui, r)
}

// A tiny sparkline of a process's CPU.
spark :: proc(ui: ^dui.UI, h: ^sys.Hist, width: f32 = 110, height: f32 = 24, key: u64 = 0, loc := #caller_location) {
	n := 60
	vals := h != nil ? take(&h.cpu, n) : make([]f32, n, context.temp_allocator)
	top: f32 = 10
	for v in vals do top = max(top, v)
	chart(ui, {series = {{values = vals, color = CORAL, fill = 60}, {}}, count = n, max = top * 1.15}, dui.fixed(width), height, key, loc)
}
