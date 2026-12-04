package probe

import "core:fmt"
import "libs:dui"

BG :: dui.Color{0x0d, 0x0f, 0x12, 255}
PANEL :: dui.Color{0x12, 0x15, 0x19, 255}
CARD :: dui.Color{0x17, 0x1b, 0x21, 255}
LINE :: dui.Color{0x22, 0x27, 0x2f, 255}
LINE2 :: dui.Color{0x26, 0x2c, 0x35, 255}
HOVER :: dui.Color{0x16, 0x1a, 0x20, 255}
SEL :: dui.Color{0x1a, 0x1e, 0x25, 255}
INK :: dui.Color{0xe6, 0xe9, 0xef, 255}
INK2 :: dui.Color{0x8b, 0x93, 0xa1, 255}
INK3 :: dui.Color{0x4d, 0x55, 0x62, 255}
CORAL :: dui.Color{0xf9, 0x82, 0x6c, 255}
CORAL2 :: dui.Color{0xb9, 0x48, 0x3a, 255}
GREEN :: dui.Color{0x56, 0xd3, 0x64, 255}
GREEN_BG :: dui.Color{0x56, 0xd3, 0x64, 26}
BLUE :: dui.Color{0x79, 0xc0, 0xff, 255}
BLUE_BG :: dui.Color{0x79, 0xc0, 0xff, 26}
TEAL :: dui.Color{0x3f, 0xb9, 0xa0, 255}
AMBER :: dui.Color{0xf2, 0xcc, 0x60, 255}
PURPLE :: dui.Color{0xd2, 0xa8, 0xff, 255}
PURPLE2 :: dui.Color{0x89, 0x57, 0xe5, 255}
PURPLE3 :: dui.Color{0x6e, 0x40, 0xc9, 255}
PURPLE4 :: dui.Color{0x3d, 0x2f, 0x5c, 255}
TAB_BG :: dui.Color{0x23, 0x29, 0x34, 255}
RED :: dui.Color{0xf8, 0x51, 0x49, 255}
RED_BG :: dui.Color{0xf8, 0x51, 0x49, 31}

STAR_OFF :: `<svg width="13" height="13" viewBox="0 0 13 13"><path d="M6.5 1.2 L8.1 4.5 L11.7 5 L9.1 7.5 L9.7 11.1 L6.5 9.4 L3.3 11.1 L3.9 7.5 L1.3 5 L4.9 4.5 Z" fill="none" stroke="#4d5562" stroke-width="1.1" stroke-linejoin="round"/></svg>`
STAR_HOVER :: `<svg width="13" height="13" viewBox="0 0 13 13"><path d="M6.5 1.2 L8.1 4.5 L11.7 5 L9.1 7.5 L9.7 11.1 L6.5 9.4 L3.3 11.1 L3.9 7.5 L1.3 5 L4.9 4.5 Z" fill="none" stroke="#8b93a1" stroke-width="1.1" stroke-linejoin="round"/></svg>`
STAR_ON :: `<svg width="13" height="13" viewBox="0 0 13 13"><path d="M6.5 1.2 L8.1 4.5 L11.7 5 L9.1 7.5 L9.7 11.1 L6.5 9.4 L3.3 11.1 L3.9 7.5 L1.3 5 L4.9 4.5 Z" fill="#f2cc60" stroke="#f2cc60" stroke-width="1.1" stroke-linejoin="round"/></svg>`
GRIP :: `<svg width="8" height="12" viewBox="0 0 8 12"><circle cx="2" cy="2" r="1.1" fill="#4d5562"/><circle cx="6" cy="2" r="1.1" fill="#4d5562"/><circle cx="2" cy="6" r="1.1" fill="#4d5562"/><circle cx="6" cy="6" r="1.1" fill="#4d5562"/><circle cx="2" cy="10" r="1.1" fill="#4d5562"/><circle cx="6" cy="10" r="1.1" fill="#4d5562"/></svg>`
MAG :: `<svg width="13" height="13" viewBox="0 0 13 13"><circle cx="5.5" cy="5.5" r="4.2" fill="none" stroke="#8b93a1" stroke-width="1.4"/><path d="M8.6 8.6 L12 12" stroke="#8b93a1" stroke-width="1.4" stroke-linecap="round"/></svg>`
CARET_OPEN :: `<svg width="10" height="10" viewBox="0 0 10 10"><path d="M2.5 3.8 L5 6.3 L7.5 3.8" fill="none" stroke="#8b93a1" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"/></svg>`
CARET_CLOSED :: `<svg width="10" height="10" viewBox="0 0 10 10"><path d="M3.8 2.5 L6.3 5 L3.8 7.5" fill="none" stroke="#8b93a1" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"/></svg>`
SORT_DOWN :: `<svg width="8" height="10" viewBox="0 0 8 10"><path d="M4 1 L4 8.5 M1.2 5.8 L4 8.6 L6.8 5.8" fill="none" stroke="#f9826c" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"/></svg>`
SORT_UP :: `<svg width="8" height="10" viewBox="0 0 8 10"><path d="M4 9 L4 1.5 M1.2 4.2 L4 1.4 L6.8 4.2" fill="none" stroke="#f9826c" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"/></svg>`
CHEVRON :: `<svg width="8" height="8" viewBox="0 0 8 8"><path d="M1.8 3 L4 5.2 L6.2 3" fill="none" stroke="#4d5562" stroke-width="1.2" stroke-linecap="round" stroke-linejoin="round"/></svg>`

Fonts :: struct {
	ui, medium, semibold, mono, mono_medium: dui.Font,
}

fonts: Fonts

INTER_REGULAR :: #load("../../assets/Inter-Regular.ttf")
INTER_MEDIUM :: #load("../../assets/Inter-Medium.ttf")
INTER_SEMIBOLD :: #load("../../assets/Inter-SemiBold.ttf")
JB_REGULAR :: #load("../../assets/JetBrainsMono-Regular.ttf")
JB_MEDIUM :: #load("../../assets/JetBrainsMono-Medium.ttf")

load_fonts :: proc(ui: ^dui.UI, renderer: ^dui.Renderer, data: rawptr) {
	fonts.ui = dui.font_load_bytes(renderer, "inter-400", INTER_REGULAR, 400)
	fonts.medium = dui.font_load_bytes(renderer, "inter-500", INTER_MEDIUM, 500)
	fonts.semibold = dui.font_load_bytes(renderer, "inter-600", INTER_SEMIBOLD, 600)
	fonts.mono = dui.font_load_bytes(renderer, "jbm-400", JB_REGULAR, 400)
	fonts.mono_medium = dui.font_load_bytes(renderer, "jbm-500", JB_MEDIUM, 500)
	dui.font_fallback_load(renderer, "/System/Library/Fonts/SFNS.ttf")
	dui.font_fallback_load(renderer, "/System/Library/Fonts/Apple Symbols.ttf")
	ui.fonts = {
		regular     = fonts.ui,
		medium      = fonts.medium,
		bold        = fonts.semibold,
		mono        = fonts.mono,
		italic      = fonts.ui,
		bold_italic = fonts.semibold,
	}
}

probe_styles :: proc() -> dui.Styles {
	s := dui.default_styles()
	s.background = BG
	s.text.color = INK
	s.text.size = 13
	s.selection = dui.Color{0x79, 0xc0, 0xff, 70}
	s.focus_ring.color = dui.with_alpha(BLUE, 160)
	s.muted.color = INK2
	s.divider.color = LINE

	v := &s.button.variants
	v[.Default] = {fill = CARD, border = LINE2, border_width = 1, text = INK, hover = TAB_BG, pressed = LINE2}
	v[.Outline] = v[.Default]
	v[.Secondary] = v[.Default]
	v[.Primary] = {fill = BLUE, text = BG, hover = dui.Color{0x9a, 0xd0, 0xff, 255}, pressed = BLUE}
	v[.Danger] = {fill = RED_BG, border = dui.with_alpha(RED, 110), border_width = 1, text = RED, hover = dui.Color{0xf8, 0x51, 0x49, 50}, pressed = dui.Color{0xf8, 0x51, 0x49, 70}}
	v[.Ghost] = {text = INK2, hover = CARD, hover_text = INK, pressed = LINE}
	s.button.radius = 6
	s.button.text.size = 13
	s.button.text.weight = .Medium

	popup := &s.menu.panel
	popup.fill = CARD
	popup.border = LINE2
	popup.border_width = 1
	popup.radius = 8
	popup.shadow = {color = {0, 0, 0, 140}, offset = {0, 8}, blur = 24}
	s.menu.highlight = TAB_BG
	s.menu.item_text.color = INK
	s.menu.item_text.size = 13
	s.menu.shortcut.color = INK3
	s.menu.shortcut.font = fonts.mono
	s.menu.separator = LINE2
	s.menu.label.color = INK3
	s.menu.danger = RED
	s.menu.chevron = INK2
	s.menu.icon = BLUE
	s.menu.icon_hover = BLUE
	s.menu.min_width = 200

	s.popover.surface.fill = CARD
	s.popover.surface.border = LINE2
	s.popover.surface.shadow.color = {0, 0, 0, 140}
	s.dialog.scrim = {0, 0, 0, 150}
	s.dialog.panel.fill = CARD
	s.dialog.panel.border = LINE2
	s.dialog.panel.shadow.color = {0, 0, 0, 160}
	s.dialog.title.color = INK
	s.dialog.title.size = 15
	s.dialog.description.color = INK2
	s.dialog.close_hover = TAB_BG
	s.dialog.close_icon = INK2
	s.tooltip.surface.fill = TAB_BG
	s.tooltip.text.color = INK

	s.field.fill = PANEL
	s.field.border = LINE
	s.field.hover_border = LINE2
	s.field.focus_fill = PANEL
	s.field.focus_border = dui.with_alpha(BLUE, 120)
	s.field.ring = {}
	s.field.adornment = INK3
	s.field.placeholder = INK3
	s.field.caret = BLUE
	s.field.selection = dui.Color{0x79, 0xc0, 0xff, 70}
	s.field.selection_unfocused = dui.Color{0x79, 0xc0, 0xff, 40}
	s.field.text.color = INK
	s.field.text.size = 13
	s.field.radius = 6

	s.kbd.surface.fill = CARD
	s.kbd.surface.border = LINE2
	s.kbd.text.color = INK3

	s.scrollbar.thumb = dui.Color{255, 255, 255, 40}
	s.scrollbar.thumb_hover = dui.Color{255, 255, 255, 80}
	s.scrollbar.band = {}
	s.scrollbar.gutter = .Overlay
	return s
}

mb :: proc(bytes: u64) -> string {
	b := f64(bytes)
	switch {
	case b >= 1 << 30:
		return fmt.tprintf("%.1fG", b / (1 << 30))
	case b >= 1 << 20:
		return fmt.tprintf("%.0fM", b / (1 << 20))
	case b >= 1 << 10:
		return fmt.tprintf("%.0fK", b / (1 << 10))
	}
	return fmt.tprintf("%.0fB", b)
}

gb :: proc(bytes: u64) -> string {
	return fmt.tprintf("%.1f GB", f64(bytes) / (1 << 30))
}

rate :: proc(bps: f64) -> string {
	switch {
	case bps >= 1e9:
		return fmt.tprintf("%.1f GB/s", bps / 1e9)
	case bps >= 1e6:
		return fmt.tprintf("%.1f MB/s", bps / 1e6)
	case bps >= 1e3:
		return fmt.tprintf("%.0f KB/s", bps / 1e3)
	}
	return fmt.tprintf("%.0f B/s", bps)
}

bytes_total :: proc(b: u64) -> string {
	f := f64(b)
	switch {
	case f >= 1e9:
		return fmt.tprintf("%.1f GB", f / 1e9)
	case f >= 1e6:
		return fmt.tprintf("%.0f MB", f / 1e6)
	}
	return fmt.tprintf("%.0f KB", f / 1e3)
}

ago :: proc(seconds: f64) -> string {
	s := int(seconds)
	switch {
	case s < 60:
		return fmt.tprintf("%d seconds ago", s)
	case s < 3600:
		return fmt.tprintf("%dm ago", s / 60)
	case s < 86400:
		return fmt.tprintf("%dh %dm ago", s / 3600, (s % 3600) / 60)
	}
	return fmt.tprintf("%dd %dh ago", s / 86400, (s % 86400) / 3600)
}

span :: proc(seconds: f64) -> string {
	s := int(seconds)
	switch {
	case s < 60:
		return fmt.tprintf("%ds", s)
	case s < 3600:
		return fmt.tprintf("%dm", s / 60)
	case s < 86400:
		return fmt.tprintf("%dh %dm", s / 3600, (s % 3600) / 60)
	}
	return fmt.tprintf("%dd %dh", s / 86400, (s % 86400) / 3600)
}
