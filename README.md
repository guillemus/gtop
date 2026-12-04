# probe

A light process and system monitor for macOS, built with dui (Odin).

## Build and run

```
mise run open     # build optimized and open
mise run dev      # build unoptimized and open
mise tasks        # everything else
```

`libs/dui` is a copy of the dui checkout. `mise run libs:sync` updates it and builds `libdui.a`, which isn't in git: run it once after cloning.

## Files

- `src/sys`: sampler thread (CPU, memory, processes, sockets, network, disk)
- `src/app`: the UI, one file per tab
- Pins: `~/Library/Application Support/probe/pins.json`
- Output of servers started from probe: `~/Library/Logs/probe/`
