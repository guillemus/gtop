package sys

import "core:c"

foreign import libc "system:System"
foreign import iokit "system:IOKit.framework"
foreign import corefoundation "system:CoreFoundation.framework"

kern_return_t :: c.int
mach_port_t :: u32

PROCESSOR_CPU_LOAD_INFO :: 2
HOST_VM_INFO64 :: 4
CPU_STATE_USER :: 0
CPU_STATE_SYSTEM :: 1
CPU_STATE_IDLE :: 2
CPU_STATE_NICE :: 3

vm_statistics64 :: struct #align (8) {
	free_count:                             u32,
	active_count:                           u32,
	inactive_count:                         u32,
	wire_count:                             u32,
	zero_fill_count:                        u64,
	reactivations:                          u64,
	pageins:                                u64,
	pageouts:                               u64,
	faults:                                 u64,
	cow_faults:                             u64,
	lookups:                                u64,
	hits:                                   u64,
	purges:                                 u64,
	purgeable_count:                        u32,
	speculative_count:                      u32,
	decompressions:                         u64,
	compressions:                           u64,
	swapins:                                u64,
	swapouts:                               u64,
	compressor_page_count:                  u32,
	throttled_count:                        u32,
	external_page_count:                    u32,
	internal_page_count:                    u32,
	total_uncompressed_pages_in_compressor: u64,
}

xsw_usage :: struct {
	xsu_total:     u64,
	xsu_avail:     u64,
	xsu_used:      u64,
	xsu_pagesize:  u32,
	xsu_encrypted: b32,
}

mach_timebase_info_data :: struct {
	numer: u32,
	denom: u32,
}

proc_bsdinfo :: struct {
	pbi_flags:        u32,
	pbi_status:       u32,
	pbi_xstatus:      u32,
	pbi_pid:          u32,
	pbi_ppid:         u32,
	pbi_uid:          u32,
	pbi_gid:          u32,
	pbi_ruid:         u32,
	pbi_rgid:         u32,
	pbi_svuid:        u32,
	pbi_svgid:        u32,
	rfu_1:            u32,
	pbi_comm:         [16]u8,
	pbi_name:         [32]u8,
	pbi_nfiles:       u32,
	pbi_pgid:         u32,
	pbi_pjobc:        u32,
	e_tdev:           u32,
	e_tpgid:          u32,
	pbi_nice:         i32,
	pbi_start_tvsec:  u64,
	pbi_start_tvusec: u64,
}

proc_bsdshortinfo :: struct {
	pbsi_pid:    u32,
	pbsi_ppid:   u32,
	pbsi_pgid:   u32,
	pbsi_status: u32,
	pbsi_comm:   [16]u8,
	pbsi_flags:  u32,
	pbsi_uid:    u32,
	pbsi_gid:    u32,
	pbsi_ruid:   u32,
	pbsi_rgid:   u32,
	pbsi_svuid:  u32,
	pbsi_svgid:  u32,
	pbsi_rfu:    u32,
}

proc_taskinfo :: struct {
	pti_virtual_size:      u64,
	pti_resident_size:     u64,
	pti_total_user:        u64,
	pti_total_system:      u64,
	pti_threads_user:      u64,
	pti_threads_system:    u64,
	pti_policy:            i32,
	pti_faults:            i32,
	pti_pageins:           i32,
	pti_cow_faults:        i32,
	pti_messages_sent:     i32,
	pti_messages_received: i32,
	pti_syscalls_mach:     i32,
	pti_syscalls_unix:     i32,
	pti_csw:               i32,
	pti_threadnum:         i32,
	pti_numrunning:        i32,
	pti_priority:          i32,
}

proc_taskallinfo :: struct {
	pbsd:   proc_bsdinfo,
	ptinfo: proc_taskinfo,
}

rusage_info_v0 :: struct {
	ri_uuid:               [16]u8,
	ri_user_time:          u64,
	ri_system_time:        u64,
	ri_pkg_idle_wkups:     u64,
	ri_interrupt_wkups:    u64,
	ri_pageins:            u64,
	ri_wired_size:         u64,
	ri_resident_size:      u64,
	ri_phys_footprint:     u64,
	ri_proc_start_abstime: u64,
	ri_proc_exit_abstime:  u64,
}

proc_fdinfo :: struct {
	proc_fd:     i32,
	proc_fdtype: u32,
}

PROC_PIDLISTFDS :: 1
PROC_PIDTASKALLINFO :: 2
PROC_PIDTBSDINFO :: 3
PROC_PIDVNODEPATHINFO :: 9
PROC_PIDT_SHORTBSDINFO :: 13
PROC_PIDFDVNODEPATHINFO :: 2
PROC_PIDFDSOCKETINFO :: 3
PROX_FDTYPE_VNODE :: 1
PROX_FDTYPE_SOCKET :: 2

// socket_fdinfo is read by offset; sizes from <sys/proc_info.h>.
SOCKET_FDINFO_SIZE :: 792
VNODE_FDINFOWITHPATH_SIZE :: 1200
VNODEPATHINFO_SIZE :: 2352

ifaddrs :: struct {
	ifa_next:    ^ifaddrs,
	ifa_name:    cstring,
	ifa_flags:   u32,
	ifa_addr:    ^sockaddr,
	ifa_netmask: ^sockaddr,
	ifa_dstaddr: ^sockaddr,
	ifa_data:    rawptr,
}

sockaddr :: struct {
	sa_len:    u8,
	sa_family: u8,
	sa_data:   [14]u8,
}

statfs_t :: struct {
	f_bsize:       u32,
	f_iosize:      i32,
	f_blocks:      u64,
	f_bfree:       u64,
	f_bavail:      u64,
	f_files:       u64,
	f_ffree:       u64,
	f_fsid:        [2]i32,
	f_owner:       u32,
	f_type:        u32,
	f_flags:       u32,
	f_fssubtype:   u32,
	f_fstypename:  [16]u8,
	f_mntonname:   [1024]u8,
	f_mntfromname: [1024]u8,
	f_flags_ext:   u32,
	f_reserved:    [7]u32,
}

@(default_calling_convention = "c")
foreign libc {
	mach_host_self :: proc() -> mach_port_t ---
	mach_task_self_: mach_port_t
	host_processor_info :: proc(host: mach_port_t, flavor: c.int, count: ^u32, info: ^[^]i32, info_count: ^u32) -> kern_return_t ---
	host_statistics64 :: proc(host: mach_port_t, flavor: c.int, info: rawptr, count: ^u32) -> kern_return_t ---
	vm_deallocate :: proc(task: mach_port_t, addr: uintptr, size: uintptr) -> kern_return_t ---
	mach_timebase_info :: proc(info: ^mach_timebase_info_data) -> kern_return_t ---
	vm_kernel_page_size: uintptr
	sysctlbyname :: proc(name: cstring, oldp: rawptr, oldlenp: ^c.size_t, newp: rawptr, newlen: c.size_t) -> c.int ---
	sysctl :: proc(name: [^]c.int, namelen: u32, oldp: rawptr, oldlenp: ^c.size_t, newp: rawptr, newlen: c.size_t) -> c.int ---
	proc_listallpids :: proc(buffer: rawptr, buffersize: c.int) -> c.int ---
	proc_pidinfo :: proc(pid: c.int, flavor: c.int, arg: u64, buffer: rawptr, buffersize: c.int) -> c.int ---
	proc_pidfdinfo :: proc(pid: c.int, fd: c.int, flavor: c.int, buffer: rawptr, buffersize: c.int) -> c.int ---
	proc_pidpath :: proc(pid: c.int, buffer: rawptr, buffersize: u32) -> c.int ---
	proc_pid_rusage :: proc(pid: c.int, flavor: c.int, buffer: rawptr) -> c.int ---
	getifaddrs :: proc(ifap: ^^ifaddrs) -> c.int ---
	freeifaddrs :: proc(ifa: ^ifaddrs) ---
	statfs :: proc(path: cstring, buf: ^statfs_t) -> c.int ---
	getuid :: proc() -> u32 ---
	if_indextoname :: proc(index: u32, name: [^]u8) -> cstring ---
}

CFTypeRef :: rawptr
CFStringRef :: rawptr
CFDictionaryRef :: rawptr
CFMutableDictionaryRef :: rawptr
io_object_t :: mach_port_t

kCFStringEncodingUTF8 :: 0x08000100
kCFNumberSInt64Type :: 4

@(default_calling_convention = "c")
foreign corefoundation {
	@(link_name = "CFDictionaryGetValue")
	p_CFDictionaryGetValue :: proc(d: CFDictionaryRef, key: rawptr) -> rawptr ---
	@(link_name = "CFRelease")
	p_CFRelease :: proc(cf: CFTypeRef) ---
}

@(default_calling_convention = "c")
foreign iokit {
	@(link_name = "IOServiceMatching")
	p_IOServiceMatching :: proc(name: cstring) -> CFMutableDictionaryRef ---
	@(link_name = "IOServiceGetMatchingServices")
	p_IOServiceGetMatchingServices :: proc(main_port: mach_port_t, matching: CFDictionaryRef, existing: ^io_object_t) -> kern_return_t ---
	@(link_name = "IOIteratorNext")
	p_IOIteratorNext :: proc(iterator: io_object_t) -> io_object_t ---
	@(link_name = "IORegistryEntryCreateCFProperties")
	p_IORegistryEntryCreateCFProperties :: proc(entry: io_object_t, props: ^CFMutableDictionaryRef, allocator: rawptr, options: u32) -> kern_return_t ---
	@(link_name = "IOObjectRelease")
	p_IOObjectRelease :: proc(object: io_object_t) -> kern_return_t ---
}
