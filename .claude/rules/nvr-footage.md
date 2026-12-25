---
globs: ["nvr-footage/**"]
---

# nvr-footage Architecture

## Code Structure

`nvr-footage/nvr_footage.py`, standard library only. Top to bottom: configuration (`load_env_file()`, `load_config()`), ISAPI client (`Nvr`, `NvrError`), the commands (`run_check`, `run_export`, with `export_channel` doing download/trim/join), CLI (`build_parser()`, `main()`).

## Design Decisions

- **curl for HTTP**, with the login passed on stdin (`-K -`) so it never appears in the process list.
- **The env file is parsed, not sourced,** and the short `USER`/`PASS` keys count only when they come from the file: the shell's `$USER` must never be sent as the login.
- **Stream copy, no re-encode.** Exports may be evidence; keep the original picture.
- **Work directory beside `--out`,** not the system temp dir, which is often a small tmpfs that a few cameras' segments fill.
- **`--ignore` is explicit** rather than auto-hiding "offline and never recorded" channels: a dead camera looks the same once its old footage is overwritten.

## Gotchas

- **The recorder clips segment times (in results and in `playbackURI`) to the search window, but a download returns the whole segment.** `export` searches a day either side so offsets are computed from real segment starts.
- Search times carry a `Z` suffix but are the recorder's local time, both ways.
- `searchResultPostion` (sic) is the API's spelling. Results are paged; continue while `responseStatusStrg` is `MORE`.
- Track id is `channel * 100 + 1` (main stream). Downloads are MPEG-PS despite any naming, fetched with a GET that has an XML body.
- A rejected login must stop immediately (account lockout).
- No automated tests; verify with `check` and a short `export`, and compare the burned-in clock with the requested times.
