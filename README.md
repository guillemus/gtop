# gtop

A light process and system monitor for macOS, built with dui (Odin).

## Build and run

```
mise run open         # build optimized and open
mise run dev          # build unoptimized and open
mise run app:install  # build gtop.app and install it in /Applications
mise tasks            # everything else
```

`libs/dui` is a copy of the dui checkout. `mise run libs:sync` updates it and builds its static libraries, which aren't in git: run it once after cloning. `mise run icon` recompiles the app icon after changing `assets/gtop.icon` (needs Xcode).

## Files

- `src/sys`: sampler thread (CPU, memory, processes, sockets, network, disk)
- `src/app`: the UI, one file per tab
- `assets/gtop.svg`: the logo. `assets/gtop.icon`: the app icon (Icon Composer)
- Pins and settings: `tmp/probe.db` in this repo
