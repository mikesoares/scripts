---
globs: hold-music/**
---

# hold-music Architecture

This repo is public: keep hosts, sites, hardware models and stations in use out of these files.

- **Mono on both channels.** The same mix goes to both channels, so the tip of a mono plug always carries it.
- **No ffmpeg `-reconnect` options.** With them a frozen stream never exits, so the fallback never plays. The script's own loop retries; `-rw_timeout` turns a stall into an exit (about 15 s).
- **A live drop is heard late.** ffmpeg drains its buffer before it exits.
- **Mixer levels are set by the unit** (`ExecStartPre`), so `VOLUME` survives reboots without `alsactl`.
- **Testing without touching live output:** run the script with `DEVICE=null`, a short `RETRY` and `SOURCE` pointed at a local server that drops or stalls.
