# nvr-footage

Answer "is it actually recording?" for a Hikvision NVR, and pull footage out of it as ordinary MP4 files, from the command line. It talks to the recorder's ISAPI and changes nothing on it.

**Requirements:** Python 3.7+ (standard library only), `curl`, and `ffmpeg` for `export`.

## Usage

```bash
python nvr_footage.py check                      # disks, cameras, oldest and newest footage
python nvr_footage.py check --ignore 8           # leave out an unused channel
python nvr_footage.py export --start '2000-01-31 22:45' --end '2000-01-31 23:30' --out ~/footage
python nvr_footage.py export --start '2000-01-31 22:45' --end '2000-01-31 23:30' --out ~/footage --channel 2 --channel 3
```

Times are the recorder's own clock, as burned into the picture.

| Flag | Applies to | Description |
|------|------------|-------------|
| `--host ADDR` | global, before the command | Recorder address or URL (default: `NVR_HOST`) |
| `--env-file PATH` | global, before the command | Login file (default: `~/.hikvision`) |
| `--channel N` | both | Limit to a channel (repeatable; default: all) |
| `--ignore N` | `check` | Leave a channel out of the report (repeatable) |
| `--max-age MINUTES` | `check` | Report a channel whose newest footage is older than this (default 60; raise it for motion-only recording) |
| `--start`, `--end` | `export` | `YYYY-MM-DD HH:MM[:SS]` (required) |
| `--out DIR` | `export` | Output folder, created if missing (required) |
| `--overwrite` | `export` | Replace files that already exist |

## Behaviour

- `check` exits 1 and prints `PROBLEM:` lines if a disk is not ok, or a channel is offline, has no recordings, or has nothing newer than `--max-age`. That makes it usable from cron.
- `export` writes one file per camera, named `<date>_<start>-<end>_cam<N>_<camera name>.mp4`. Video is copied, not re-encoded, so it keeps full quality; a clip can start a few seconds early, at the previous keyframe. Audio, if any, is converted to AAC.
- A camera with nothing in the window is reported and skipped. Partial coverage is flagged as `(gaps in the recording)`.
- While it runs, `export` keeps downloads in a `.nvr-work-*` folder inside `--out`, removed afterwards (a killed run can leave it behind). Allow free space for about twice the final size.
- A rejected login stops the run at once, because these recorders lock accounts after repeated failures.

## Configuration

Put the login in `~/.hikvision` (mode 600); see [.env.example](.env.example). The file is read directly, so there is no need to source it, and environment variables with the same names win.

| Variable | Required | Description |
|----------|----------|-------------|
| `NVR_HOST` | unless `--host` is given | Recorder address or URL (plain `http://` is assumed) |
| `NVR_USER` | yes | Recorder login (`USER` is also accepted, in the file only) |
| `NVR_PASS` | yes | Recorder password (`PASS` is also accepted, in the file only) |

Digest authentication keeps the password off the wire, but over plain HTTP the video is not encrypted, so use it on a trusted network or a VPN.
