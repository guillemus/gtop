package probe

// Temporary: logs every Metal buffer and texture the process creates, to track down GPU memory.

import "base:runtime"
import "core:fmt"
import "core:sync"
import "core:sys/darwin"

foreign import objc "system:objc"
foreign import metal "system:Metal.framework"

@(default_calling_convention = "c")
foreign objc {
	object_getClass :: proc(obj: rawptr) -> rawptr ---
	class_getName :: proc(cls: rawptr) -> cstring ---
	sel_registerName :: proc(name: cstring) -> rawptr ---
	class_getInstanceMethod :: proc(cls, sel: rawptr) -> rawptr ---
	method_setImplementation :: proc(m: rawptr, imp: rawptr) -> rawptr ---
}

foreign import libc "system:System"

@(default_calling_convention = "c")
foreign libc {
	dlsym :: proc(handle: rawptr, name: cstring) -> rawptr ---
}

@(default_calling_convention = "c")
foreign metal {
	MTLCreateSystemDefaultDevice :: proc() -> rawptr ---
}

New_Buffer :: #type proc "c" (self, sel: rawptr, length: uint, options: uint) -> rawptr
New_Texture :: #type proc "c" (self, sel: rawptr, desc: rawptr) -> rawptr
Get_Uint :: #type proc "c" (self, sel: rawptr) -> uint

mtl_lock: sync.Mutex
mtl_buffers: map[uint]int // size -> count
mtl_textures: map[string]int // "WxH fmt" -> count
mtl_bytes: int
mtl_frame: ^u64
orig_buffer: New_Buffer
orig_texture: New_Texture

mtl_trace_install :: proc() {
	device := MTLCreateSystemDefaultDevice()
	class := object_getClass(device)
	fmt.eprintfln("[mtl] device class %s", class_getName(class))

	m := class_getInstanceMethod(class, sel_registerName("newBufferWithLength:options:"))
	orig_buffer = New_Buffer(method_setImplementation(m, rawptr(traced_buffer)))
	m = class_getInstanceMethod(class, sel_registerName("newTextureWithDescriptor:"))
	orig_texture = New_Texture(method_setImplementation(m, rawptr(traced_texture)))
}

frame_now :: proc() -> u64 {
	return mtl_frame != nil ? mtl_frame^ : 0
}

traced_buffer :: proc "c" (self, sel: rawptr, length: uint, options: uint) -> rawptr {
	context = runtime.default_context()
	result := orig_buffer(self, sel, length, options)
	sync.guard(&mtl_lock)
	mtl_buffers[length] += 1
	mtl_footprint_tick(fmt.tprintf("after buffer %d", length))
	mtl_bytes += int(length)
	if length >= 1 << 20 {
		fmt.eprintfln("[mtl] frame %d buffer %.1f MB (options %x), total %.1f MB", frame_now(), f64(length) / (1 << 20), options, f64(mtl_bytes) / (1 << 20))
	}
	return result
}

traced_texture :: proc "c" (self, sel: rawptr, desc: rawptr) -> rawptr {
	context = runtime.default_context()
	result := orig_texture(self, sel, desc)
	get := Get_Uint(dlsym(rawptr(~uintptr(1)), "objc_msgSend"))
	w := get(desc, sel_registerName("width"))
	h := get(desc, sel_registerName("height"))
	format := get(desc, sel_registerName("pixelFormat"))
	bytes := int(w * h) * (format == 10 ? 1 : 4) // 10 is R8Unorm
	sync.guard(&mtl_lock)
	key := fmt.aprintf("%dx%d fmt %d", w, h, format)
	mtl_textures[key] += 1
	mtl_footprint_tick(fmt.tprintf("after texture %s", key))
	mtl_bytes += bytes
	if bytes >= 1 << 20 {
		fmt.eprintfln("[mtl] frame %d texture %s %.1f MB, total %.1f MB", frame_now(), key, f64(bytes) / (1 << 20), f64(mtl_bytes) / (1 << 20))
	}
	return result
}

mtl_trace_summary :: proc() {
	sync.guard(&mtl_lock)
	fmt.eprintfln("[mtl] created %.1f MB in total", f64(mtl_bytes) / (1 << 20))
	for size, n in mtl_buffers do if size >= 1 << 16 do fmt.eprintfln("[mtl]   buffer %d bytes x%d", size, n)
	for key, n in mtl_textures do fmt.eprintfln("[mtl]   texture %s x%d", key, n)
}

TASK_VM_INFO :: 22

Task_Vm_Info :: struct {
	virtual_size:  u64,
	region_count:  i32,
	page_size:     i32,
	resident_size: u64,
	resident_peak: u64,
	device:        u64,
	device_peak:   u64,
	internal:      u64,
	internal_peak: u64,
	external:      u64,
	external_peak: u64,
	reusable:      u64,
	reusable_peak: u64,
	purgeable_volatile_pmap:     u64,
	purgeable_volatile_resident: u64,
	purgeable_volatile_virtual:  u64,
	compressed:      u64,
	compressed_peak: u64,
	compressed_lifetime: u64,
	phys_footprint: u64,
	_rest:          [64]u64,
}

@(default_calling_convention = "c")
foreign libc {
	task_info :: proc(task: u32, flavor: i32, info: rawptr, count: ^u32) -> i32 ---
}

last_footprint: u64

// Logs the process footprint whenever it moved by 2 MB or more since the last log.
mtl_footprint_tick :: proc(where_: string) {
	info: Task_Vm_Info
	count := u32(size_of(Task_Vm_Info) / 4)
	if task_info(u32(darwin.mach_task_self()), TASK_VM_INFO, &info, &count) != 0 do return
	now := info.phys_footprint
	if frame_now() == 1 || now > last_footprint + 2 << 20 || now + 2 << 20 < last_footprint {
		fmt.eprintfln("[fp] frame %d %s footprint %.1f MB (%+.1f)", frame_now(), where_, f64(now) / (1 << 20), (f64(now) - f64(last_footprint)) / (1 << 20))
		last_footprint = now
	}
}
