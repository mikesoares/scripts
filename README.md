# Scripts

Collection of useful standalone scripts. Each script is self-contained with its own purpose and dependencies.

## Tech Stack

| Layer | Technology |
|-------|-----------|
| Languages | Python 3, Bash |
| License | GPL-3.0 |

## Scripts

### check_connectivity.py

Network interface connectivity monitor. Checks whether configured network interfaces can reach external websites over HTTPS, optionally verifies ISP routing via WHOIS, tracks state changes, and sends alerts (email and/or Telegram) when interfaces go down or recover.

**Requirements:** Python 3.6+, Linux (`SO_BINDTODEVICE`), root or `CAP_NET_RAW`. No external Python dependencies — uses only the standard library. Telegram and WHOIS features require `curl` and `whois` system utilities (`apt install curl whois`).

**Usage:**

```bash
python check_connectivity.py            # Silent (for cron)
python check_connectivity.py -v         # Verbose output
python check_connectivity.py --show-config  # Print effective config and exit
python check_connectivity.py --dry-run -v   # Check without saving state or alerting
python check_connectivity.py --no-whois -v  # Disable WHOIS for this run
python check_connectivity.py --telegram --no-email -v  # Telegram only
python check_connectivity.py --test-alerts  # Test notification channels and exit
python check_connectivity.py --test-alerts --no-email  # Test Telegram only
python check_connectivity.py --test-whois   # Test WHOIS / ISP lookup and exit
python check_connectivity.py --env-file /etc/connectivity.env -v  # Custom .env location
```

**CLI flags:**

| Flag | Description |
|------|-------------|
| `-v`, `--verbose` | Enable verbose logging to stdout |
| `--env-file PATH` | Path to `.env` file (default: `.env` next to script) |
| `--email` / `--no-email` | Force-enable/disable email alerts (default: auto from env) |
| `--telegram` / `--no-telegram` | Force-enable/disable Telegram alerts (default: auto from env) |
| `--whois` / `--no-whois` | Force-enable/disable WHOIS ISP verification (default: auto from env) |
| `--dry-run` | Check connectivity but don't save state or send alerts |
| `--show-config` | Print effective configuration and exit |
| `--test-alerts` | Send a test message through enabled alert channels and exit |
| `--test-whois` | Fetch public IP and run WHOIS lookup to test ISP verification |

**How it works:**

1. Loads `.env` file (from script directory or `--env-file` path), then parses CLI flags and merges with env vars
2. Iterates over configured network interfaces (e.g., `eth0`, `wlan0`)
3. For each interface, attempts HTTPS connections to test websites using `SO_BINDTODEVICE` to bind the socket
4. Optionally verifies ISP routing via IP lookup + WHOIS (if enabled and interface has an expected org configured)
5. Compares current state (up/down) against previous state in `interface_states.csv`
6. If any interface changed state (up→down or down→up), sends alerts via enabled channels (email, Telegram)
7. Saves current state for the next run

On the first run (or if the state file is corrupted), state is stored without sending alerts. Alerts only fire on state *transitions*.

**Configuration:** All settings are read from environment variables. Copy `.env.example` to `.env` (next to the script) and fill in your values. The script reads `.env` automatically via `load_dotenv()` — no shell sourcing needed. Use `--env-file` to point to a different location. Env vars already set in the shell take precedence over the file. CLI flags override feature toggles per-invocation.

| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| `INTERFACES` | No | `eth0:Primary Connection,wlan0:Wi-Fi Connection` | Comma-separated `name:label[:expected_org]` entries |
| `WEBSITES` | No | `one.one.one.one,google.com` | Comma-separated hostnames to test |
| `SMTP_SENDER` | For email | — | Sender email address |
| `SMTP_RECIPIENT` | For email | — | Recipient email address |
| `SMTP_SERVER` | For email | — | SMTP server hostname |
| `SMTP_LOGIN` | For email | — | SMTP login username |
| `SMTP_PASSWORD` | For email | — | SMTP password |
| `SMTP_PORT` | No | `465` | SMTP port |
| `SMTP_USE_SSL` | No | `true` | Use SSL for SMTP (`true`/`false`) |
| `SMTP_TIMEOUT` | No | `10` | SMTP connection timeout in seconds |
| `TELEGRAM_BOT_TOKEN` | For Telegram | — | Telegram bot API token |
| `TELEGRAM_CHAT_ID` | For Telegram | — | Telegram chat ID for alerts |
| `WHOIS_ENABLED` | No | `false` | Enable ISP verification via WHOIS |
| `IP_LOOKUP_URL` | No | `https://api.ipify.org` | Comma-separated URLs that return public IP as plain text. Tried in order; falls back to the next if one fails. |
| `CONN_RETRIES` | No | `1` | Number of retries on connectivity failure before marking an interface down. Set to `0` to disable. |
| `CONN_RETRY_DELAY` | No | `5` | Seconds to wait between retries. |
| `STATE_FILE` | No | `interface_states.csv` | Absolute path to the state persistence file. Relative paths resolve from the working directory, not the script's directory — use an absolute path to avoid surprises with cron. |

Each alert channel (email, Telegram) is independently optional. If its required env vars are missing, the channel is disabled but connectivity checks still run and state is saved. `--dry-run` skips state saving and alert sending.

**Deployment:** Copy to the target server with a `.env` file next to the script and add a cron entry. Requires root privileges (or `CAP_NET_RAW` capability) for `SO_BINDTODEVICE`.

```
*/5 * * * * /usr/bin/python3 /path/to/check_connectivity.py
```

Or point to a `.env` file elsewhere:

```
*/5 * * * * /usr/bin/python3 /path/to/check_connectivity.py --env-file /etc/connectivity.env
```

Per-invocation overrides work in cron too:

```
*/5 * * * * /usr/bin/python3 /path/to/check_connectivity.py --no-whois
```

### drive-test/

Two suites for checking hard drives and SSDs, kept apart so the wrong one is never run on a drive with data. `destructive/` is a five-script burn-in pipeline for new or wiped drives (SMART pre-check, badblocks write test, ZFS + f3 + SMART long test with a pass/fail verdict, an unattended badblocks queue, a completion webhook notifier). `read-only/` is ten scripts that never write to a drive: SMART baseline and comparison, firmware self-tests, read-only surface scan, no-write filesystem checks, an optional copy-and-verify of read-only mounted filesystems, a run-everything orchestrator, a step queue that stops at the first failure, and a status report for progress updates, with a single verdict line. See [drive-test/README.md](drive-test/README.md) for how to choose, then each suite's own README.

### npm-add-host/

Creates or deletes Nginx Proxy Manager proxy hosts (per-host Let's Encrypt cert, SSL forced, HSTS, HTTP/2, websockets) from the command line via NPM's REST API. Fails closed: refuses to create a host with no access list unless `--public` is passed. See [npm-add-host/README.md](npm-add-host/README.md) for configuration and usage.

### kuma-maintenance/

Puts Uptime Kuma monitors into maintenance and back out from the command line, selecting them by tag across one or more Kuma instances, so planned reboots and updates don't page anyone. See [kuma-maintenance/README.md](kuma-maintenance/README.md) for configuration and usage.

### nvr-footage/

Checks that a Hikvision NVR is recording (disks, cameras, oldest and newest footage) and exports a time window as one MP4 per camera. Read-only on the recorder. See [nvr-footage/README.md](nvr-footage/README.md) for configuration and usage.

### photo-organization/

Pipeline of four scripts for reorganizing a photo archive — fixing timestamps, normalizing directory names, scanning, and applying date-based renames. See [photo-organization/README.md](photo-organization/README.md) for full documentation and usage.

### hold-music/

Loops a file or plays a stream in mono on a Linux box's line-out, as a systemd service that starts at boot. Useful for feeding the music input of a phone system.

**Requirements:** `ffmpeg`, `alsa-utils`.

**Install:**

```bash
sudo install -D -m755 hold-music/hold-music.sh /opt/hold-music/hold-music.sh
sudo install -m644 hold-music/hold-music.service /etc/systemd/system/
sudo install -m644 hold-music/hold-music.conf.example /etc/hold-music.conf
# put your audio file at /opt/hold-music/media/music.mp3, then:
sudo systemctl daemon-reload && sudo systemctl enable --now hold-music
```

**Configuration** (`/etc/hold-music.conf`, all optional; restart the service after editing): `SOURCE` (file or stream URL), `FALLBACK` (file played while a stream is down), `RETRY` (seconds), `CARD`, `DEVICE`, `VOLUME`. Audio files are not kept in the repo.

## Project Structure

```
scripts/
├── check_connectivity.py      # Network interface connectivity monitor
├── optimize_images.py         # Image optimization utility
├── drive-test/                # Hard drive testing: destructive/ burn-in (5 scripts), read-only/ health checks (10 scripts)
├── hold-music/                # Mono hold-music player service (file loop or stream)
├── kuma-maintenance/          # Put Uptime Kuma monitors into/out of maintenance by tag
├── npm-add-host/              # Add/delete NPM proxy hosts + Let's Encrypt certs via the API
├── nvr-footage/               # Check Hikvision NVR recording state and export footage
├── photo-organization/        # Photo archive reorganization pipeline (4 scripts)
├── .env.example               # Environment variable template for check_connectivity.py
├── interface_states.csv       # Runtime — last-known interface states (auto-created, gitignored)
├── LICENSE                    # GPL-3.0
├── README.md
└── TODOS.md
```

## License

GPL-3.0. See [LICENSE](LICENSE) for details.
