package probe

import "core:c"
import "core:encoding/json"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

foreign import sqlite3 "system:sqlite3"

@(private = "file")
Stmt :: distinct rawptr

@(private = "file")
SQLITE_ROW :: 100

@(private = "file")
SQLITE_TRANSIENT :: rawptr(~uintptr(0))

@(default_calling_convention = "c", link_prefix = "sqlite3_", private = "file")
foreign sqlite3 {
	open :: proc(path: cstring, database: ^rawptr) -> c.int ---
	exec :: proc(database: rawptr, sql: cstring, cb: rawptr, arg: rawptr, err: ^cstring) -> c.int ---
	prepare_v2 :: proc(database: rawptr, sql: cstring, n: c.int, statement: ^Stmt, tail: ^cstring) -> c.int ---
	bind_text :: proc(statement: Stmt, column_idx: c.int, text: [^]u8, n: c.int, destructor: rawptr) -> c.int ---
	bind_int64 :: proc(statement: Stmt, column_idx: c.int, v: i64) -> c.int ---
	step :: proc(statement: Stmt) -> c.int ---
	column_text :: proc(statement: Stmt, column_idx: c.int) -> [^]u8 ---
	column_bytes :: proc(statement: Stmt, column_idx: c.int) -> c.int ---
	finalize :: proc(statement: Stmt) -> c.int ---
}

// For now the database lives in the repo's tmp/, which git ignores.
DB_PATH :: #directory + "../../tmp/probe.db"

SCHEMA :: `
CREATE TABLE IF NOT EXISTS pins (
	key       TEXT PRIMARY KEY,
	name      TEXT NOT NULL,
	exe       TEXT NOT NULL,
	argv      TEXT NOT NULL,
	cwd       TEXT NOT NULL,
	path      TEXT NOT NULL,
	pinned_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS settings (
	key   TEXT PRIMARY KEY,
	value TEXT NOT NULL
);
`

@(private = "file")
database: rawptr

db_open :: proc() -> bool {
	if database != nil do return true

	os.make_directory_all(filepath.dir(DB_PATH))
	if open(DB_PATH, &database) != 0 {
		database = nil
		return false
	}

	return exec(database, SCHEMA, nil, nil, nil) == 0
}

@(private = "file")
prepare :: proc(sql: cstring) -> (Stmt, bool) {
	statement: Stmt
	ok := prepare_v2(database, sql, -1, &statement, nil) == 0
	return statement, ok
}

@(private = "file")
bind :: proc(statement: Stmt, column_idx: int, text: string) {
	bind_text(statement, c.int(column_idx), raw_data(text), c.int(len(text)), SQLITE_TRANSIENT)
}

@(private = "file")
column :: proc(statement: Stmt, column_idx: int) -> string {
	byte_count := column_bytes(statement, c.int(column_idx))
	text := column_text(statement, c.int(column_idx))[:byte_count]
	return strings.clone(string(text))
}

db_load_pins :: proc(pins: ^map[string]Pin) {
	if !db_open() do return

	statement, prepared := prepare("SELECT key, name, exe, argv, cwd, path FROM pins")
	if !prepared do return

	defer finalize(statement)

	for step(statement) == SQLITE_ROW {
		pin := Pin {
			key  = column(statement, 0),
			name = column(statement, 1),
			exe  = column(statement, 2),
			cwd  = column(statement, 4),
			path = column(statement, 5),
		}

		argv_json := column(statement, 3)
		_ = json.unmarshal(transmute([]u8)argv_json, &pin.argv)
		delete(argv_json)

		pins[pin.key] = pin
	}
}

db_save_pin :: proc(pin: Pin) {
	if !db_open() do return

	statement, prepared := prepare(
		"INSERT OR REPLACE INTO pins (key, name, exe, argv, cwd, path, pinned_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
	)
	if !prepared do return

	defer finalize(statement)

	argv_json, _ := json.marshal(pin.argv, allocator = context.temp_allocator)
	pinned_at := time.time_to_unix(time.now())

	bind(statement, 1, pin.key)
	bind(statement, 2, pin.name)
	bind(statement, 3, pin.exe)
	bind(statement, 4, string(argv_json))
	bind(statement, 5, pin.cwd)
	bind(statement, 6, pin.path)
	bind_int64(statement, 7, pinned_at)

	step(statement)
}

db_delete_pin :: proc(key: string) {
	if !db_open() do return

	statement, prepared := prepare("DELETE FROM pins WHERE key = ?")
	if !prepared do return

	defer finalize(statement)

	bind(statement, 1, key)
	step(statement)
}
