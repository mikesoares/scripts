# Scripts

@README.md

Script-specific architecture details are in `.claude/rules/`, loaded automatically when editing matching files:

| Rule File | Glob | Content |
|-----------|------|---------|
| `check-connectivity.md` | `check_connectivity*` | Code structure, connectivity checks, notifications, WHOIS/ISP, CSV resilience, config design, runtime artifacts, constraints |
| `hold-music.md` | `hold-music/**` | Mono mix, why no ffmpeg reconnect, buffer delay, mixer handling, safe testing |
| `kuma-maintenance.md` | `kuma-maintenance/**` | Code structure, why Socket.IO login, manual strategy, title-prefix ownership, tag selection, fail-closed start, gotchas |
| `nvr-footage.md` | `nvr-footage/**` | Code structure, credential handling, why stream copy, ISAPI quirks |
| `npm-add-host.md` | `npm-add-host/**` | Code structure, why per-host HTTP-01 certs, cert-first ordering, managed-host marker, access-list aliases, delete guards, gotchas |

## Commit Workflow Overrides

These fill the placeholder slots in the root commit workflow.

**Step 2 — Build and verify:** No build step. For Python scripts, verify with `python -m py_compile <script>.py` to catch syntax errors.

**Step 10 — Deploy:** No automated deploy. Scripts are manually deployed to their target servers.
