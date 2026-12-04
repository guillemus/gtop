package probe

import "libs:dui"

// Back and forward through tabs and selections, like a browser. No UI: mouse buttons and ⌘[ ⌘].

Place :: struct {
	tab:            Tab,
	selected:       i32,
	ports_selected: i32,
}

History :: struct {
	places:     [dynamic]Place,
	current:    int,
	changed_at: f64,
}

// Quick changes on one tab, like arrowing through rows, become one step.
HISTORY_MERGE_SECONDS :: 0.8

track_history :: proc(ui: ^dui.UI, state: ^State) {
	history := &state.history

	go_back := dui.shortcut(ui, {.Cmd}, .Left_Bracket) || ui.pointer.pressed[.Back]
	go_forward := dui.shortcut(ui, {.Cmd}, .Right_Bracket) || ui.pointer.pressed[.Forward]
	if go_back do go_history(state, -1)
	if go_forward do go_history(state, 1)

	place := Place {
		tab            = state.tab,
		selected       = state.selected,
		ports_selected = state.ports_selected,
	}

	if len(history.places) == 0 {
		append(&history.places, place)
		return
	}

	last_place := history.places[history.current]
	if place == last_place do return

	recent_change := state.now - history.changed_at < HISTORY_MERGE_SECONDS
	merge := place.tab == last_place.tab && recent_change && history.current > 0
	if merge {
		history.places[history.current] = place
	} else {
		resize(&history.places, history.current + 1)
		append(&history.places, place)
		history.current += 1
	}

	history.changed_at = state.now
}

go_history :: proc(state: ^State, step: int) {
	history := &state.history

	next_idx := history.current + step
	if next_idx < 0 || next_idx >= len(history.places) do return

	history.current = next_idx
	place := history.places[next_idx]

	state.tab = place.tab
	state.selected = place.selected
	state.ports_selected = place.ports_selected
	state.reveal = true
	history.changed_at = 0
}
