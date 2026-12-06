#+build darwin
package dui

import "core:fmt"
import "core:strings"
import MTL "vendor:darwin/Metal"

// Temporary: what dui holds on the GPU, by kind, against what Metal says the process allocated.
gpu_memory_report :: proc(renderer: ^Renderer) -> string {
	texture_bytes :: proc(renderer: ^Renderer, handle: u32) -> int {
		if handle == 0 || int(handle) >= len(renderer.textures) do return 0
		t := renderer.textures[handle]
		if t.texture == nil do return 0
		bpp := 1 if t.format == TEX_R8 else 4
		return int(t.w) * int(t.h) * bpp
	}

	seen := make(map[u32]bool, context.temp_allocator)
	sum :: proc(renderer: ^Renderer, seen: ^map[u32]bool, handle: u32) -> int {
		if handle == 0 || handle in seen do return 0
		seen[handle] = true
		return texture_bytes(renderer, handle)
	}

	text_atlas, emoji_atlas, layers, regions, groups, images, svgs, ramps, main_target: int
	for page in renderer.atlas.pages do text_atlas += sum(renderer, &seen, page.texture)
	for page in renderer.emoji.pages do emoji_atlas += sum(renderer, &seen, page.texture)
	for handle in renderer.layers do layers += sum(renderer, &seen, handle)
	for slot in renderer.gpu_regions do regions += sum(renderer, &seen, slot.texture)
	for group in renderer.groups do groups += sum(renderer, &seen, group.target.texture)
	for handle in renderer.group_textures do groups += sum(renderer, &seen, handle)
	for image in renderer.images.list do images += sum(renderer, &seen, image.texture)
	for _, raster in renderer.svgs.rasters do svgs += sum(renderer, &seen, raster.texture)
	ramps += sum(renderer, &seen, renderer.ramps.texture)
	main_target += sum(renderer, &seen, renderer.main.texture)

	other, live := 0, 0
	for t, handle in renderer.textures {
		if t.texture == nil do continue
		live += 1
		other += sum(renderer, &seen, u32(handle))
	}

	storage := 0
	for s in renderer.storage do storage += s.capacity
	store := renderer.store.curves_cap + renderer.store.bands_cap

	device := MTL.CreateSystemDefaultDevice()
	metal := int(device->currentAllocatedSize())

	mb :: proc(bytes: int) -> f64 {return f64(bytes) / (1 << 20)}
	tracked :=
		text_atlas + emoji_atlas + layers + regions + groups + images + svgs + ramps + main_target + other +
		renderer.instances_cap + renderer.transfer_cap + renderer.direct_cap + storage

	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "metal allocated %.1f MB, dui tracks %.1f MB (%d live textures)\n", mb(metal), mb(tracked), live)
	fmt.sbprintf(&b, "  text atlas  %6.1f MB (%d pages)\n", mb(text_atlas), len(renderer.atlas.pages))
	fmt.sbprintf(&b, "  emoji atlas %6.1f MB (%d pages)\n", mb(emoji_atlas), len(renderer.emoji.pages))
	fmt.sbprintf(&b, "  layers      %6.1f MB\n", mb(layers))
	for handle, depth in renderer.layers {
		if handle == 0 || int(handle) >= len(renderer.textures) do continue
		t := renderer.textures[handle]
		fmt.sbprintf(&b, "    depth %d: %dx%d\n", depth, t.w, t.h)
	}
	fmt.sbprintf(&b, "  regions     %6.1f MB (%d)\n", mb(regions), len(renderer.gpu_regions))
	fmt.sbprintf(&b, "  groups      %6.1f MB\n", mb(groups))
	fmt.sbprintf(&b, "  images      %6.1f MB\n", mb(images))
	fmt.sbprintf(&b, "  svg rasters %6.1f MB\n", mb(svgs))
	fmt.sbprintf(&b, "  ramps       %6.1f MB\n", mb(ramps))
	fmt.sbprintf(&b, "  main target %6.1f MB\n", mb(main_target))
	fmt.sbprintf(&b, "  other tex   %6.1f MB\n", mb(other))
	fmt.sbprintf(&b, "  instances   %6.1f MB\n", mb(renderer.instances_cap))
	fmt.sbprintf(&b, "  transfer    %6.1f MB\n", mb(renderer.transfer_cap))
	fmt.sbprintf(&b, "  direct      %6.1f MB\n", mb(renderer.direct_cap))
	fmt.sbprintf(&b, "  storage     %6.1f MB (glyph store caps %.1f MB)\n", mb(storage), mb(store))
	fmt.sbprintf(&b, "  doomed now  %d textures, %d buffers\n", len(renderer.doomed), len(renderer.doomed_buffers))
	fmt.sbprintf(&b, "  window      %dx%d\n", renderer.frame_w, renderer.frame_h)
	return strings.to_string(b)
}

// Temporary: the app sets this to log memory at points in the frame.
gpu_debug_tick: proc(where_: string)

@(private)
tick :: proc(where_: string) {
	if gpu_debug_tick != nil do gpu_debug_tick(where_)
}
