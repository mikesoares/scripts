#!/usr/bin/env python3
"""Check that a Hikvision NVR is recording, and export footage from it.

Talks to the recorder's ISAPI over HTTP with digest auth (through curl) and
never changes anything on it. See README.md for configuration.
"""
import argparse
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import uuid
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta
from xml.sax.saxutils import escape

DEFAULT_ENV_FILE = "~/.hikvision"
TIME_FORMATS = ("%Y-%m-%d %H:%M", "%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M", "%Y-%m-%dT%H:%M:%S")


def load_env_file(path):
    """Parse KEY=VALUE lines. The file is read directly, not sourced."""
    values = {}
    try:
        text = path.read_text()
    except FileNotFoundError:
        return values
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        values[key.replace("export ", "", 1).strip()] = value
    return values


def load_config(args):
    path = pathlib.Path(args.env_file or DEFAULT_ENV_FILE).expanduser()
    if args.env_file and not path.is_file():
        sys.exit(f"Env file not found: {path}")
    stored = load_env_file(path)

    def get(name, file_alias=None):
        # The short aliases (USER, PASS) are honoured from the file only:
        # the shell's own $USER must never be sent to the recorder.
        return os.environ.get(name) or stored.get(name) or stored.get(file_alias)

    host = args.host or get("NVR_HOST")
    user = get("NVR_USER", "USER")
    password = get("NVR_PASS", "PASS")
    missing = [n for n, v in (("NVR_HOST (or --host)", host), ("NVR_USER", user), ("NVR_PASS", password)) if not v]
    if missing:
        sys.exit(f"Missing configuration: {', '.join(missing)} (env file: {path})")
    if "://" not in host:
        host = "http://" + host
    return host.rstrip("/"), user, password


class NvrError(Exception):
    pass


class Nvr:
    def __init__(self, host, user, password):
        self.host = host
        pair = f"{user}:{password}".replace("\\", "\\\\").replace('"', '\\"')
        # Fed to curl on stdin so the password never shows up in the process list.
        self._curl_config = f'user = "{pair}"\n'

    def _curl(self, path, extra):
        cmd = ["curl", "-sS", "--connect-timeout", "10", "--digest", "-K", "-",
               "-w", "\n%{http_code}", *extra, self.host + path]
        result = subprocess.run(cmd, input=self._curl_config, capture_output=True, text=True, errors="replace")
        body, _, code = result.stdout.rpartition("\n")
        if code == "401":
            # Stop at once: repeated bad logins lock the account on these recorders.
            sys.exit("Login rejected by the recorder. Check the credentials.")
        if result.returncode or code != "200":
            raise NvrError(f"{path}: HTTP {code or '?'} {result.stderr.strip()}")
        return body

    def xml(self, path, body=None):
        extra = ["-m", "30"]
        if body:
            extra += ["-H", "Content-Type: application/xml", "--data-binary", body]
        root = ET.fromstring(self._curl(path, extra))
        for element in root.iter():
            element.tag = element.tag.split("}")[-1]  # drop XML namespaces
        return root

    def now(self):
        """The recorder's local wall-clock time."""
        return parse_nvr_time(self.xml("/ISAPI/System/time").findtext("localTime"))

    def channel_names(self):
        root = self.xml("/ISAPI/ContentMgmt/InputProxy/channels")
        return {int(c.findtext("id")): c.findtext("name") or "" for c in root.findall(".//InputProxyChannel")}

    def channel_online(self):
        root = self.xml("/ISAPI/ContentMgmt/InputProxy/channels/status")
        return {int(c.findtext("id")): c.findtext("online") == "true"
                for c in root.findall(".//InputProxyChannelStatus")}

    def recordings(self, channel, start, end):
        """Recorded segments of a channel's main stream that fall in [start, end].

        Times are the recorder's local time: it takes and returns them with a
        "Z" suffix even though they are not UTC. "searchResultPostion" is
        spelled that way by the API. Segment times are clipped to [start, end],
        so search wider than needed when the real boundaries matter.
        """
        segments, position, search_id = [], 0, uuid.uuid4()
        while True:
            body = (f"<CMSearchDescription><searchID>{search_id}</searchID>"
                    f"<trackList><trackID>{channel * 100 + 1}</trackID></trackList><timeSpanList><timeSpan>"
                    f"<startTime>{start:%Y-%m-%dT%H:%M:%SZ}</startTime><endTime>{end:%Y-%m-%dT%H:%M:%SZ}</endTime>"
                    f"</timeSpan></timeSpanList><maxResults>40</maxResults>"
                    f"<searchResultPostion>{position}</searchResultPostion><metadataList>"
                    "<metadataDescriptor>//recordType.meta.std-cgi.com</metadataDescriptor>"
                    "</metadataList></CMSearchDescription>")
            root = self.xml("/ISAPI/ContentMgmt/search", body)
            items = root.findall(".//searchMatchItem")
            for item in items:
                segments.append((parse_nvr_time(item.findtext(".//timeSpan/startTime")),
                                 parse_nvr_time(item.findtext(".//timeSpan/endTime")),
                                 item.findtext(".//playbackURI")))
            position += len(items)
            if not items or root.findtext("responseStatusStrg") != "MORE":
                return sorted(segments)

    def download(self, playback_uri, destination):
        request = f"<downloadRequest><playbackURI>{escape(playback_uri)}</playbackURI></downloadRequest>"
        # No overall time limit (segments are large); give up only on a stall.
        self._curl("/ISAPI/ContentMgmt/download",
                   ["-X", "GET", "--speed-limit", "1000", "--speed-time", "60",
                    "-o", str(destination), "--data-binary", request])


def parse_nvr_time(text):
    return datetime.strptime(text[:19], "%Y-%m-%dT%H:%M:%S")


def parse_user_time(text):
    for fmt in TIME_FORMATS:
        try:
            return datetime.strptime(text, fmt)
        except ValueError:
            pass
    raise argparse.ArgumentTypeError(f"not a time like '2000-01-31 22:45': {text!r}")


def slug(name):
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")


def select_channels(available, wanted):
    unknown = sorted(set(wanted or []) - set(available))
    if unknown:
        sys.exit(f"No such channel: {', '.join(map(str, unknown))} (have {', '.join(map(str, sorted(available)))})")
    return sorted(set(wanted)) if wanted else sorted(available)


def run_check(nvr, args):
    problems = []
    info = nvr.xml("/ISAPI/System/deviceInfo")
    now = nvr.now()
    print(f"Recorder  {info.findtext('model')}, firmware {info.findtext('firmwareVersion')}")
    drift = abs((now - datetime.now()).total_seconds())
    # Only a hint: this machine may be in a different time zone from the recorder.
    print(f"Clock     {now:%Y-%m-%d %H:%M:%S}" + (f"  (differs from this machine by {drift / 60:.0f} min)" if drift > 120 else ""))

    disks = nvr.xml("/ISAPI/ContentMgmt/Storage").findall(".//hdd")
    if not disks:
        problems.append("no disks reported")
    for disk in disks:
        status = disk.findtext("status")
        print(f"Disk {disk.findtext('id')}    {status}, {int(disk.findtext('capacity') or 0) / 1024:.0f} GB")
        if status != "ok":
            problems.append(f"disk {disk.findtext('id')} status is {status}")

    names, online = nvr.channel_names(), nvr.channel_online()
    print(f"\n{'Ch':<3} {'Name':<20} {'State':<8} {'Oldest footage':<17} Newest footage")
    for channel in select_channels(names, args.channel):
        if channel in (args.ignore or []):
            continue
        up = online.get(channel, False)
        segments = nvr.recordings(channel, datetime(2000, 1, 1), now + timedelta(days=1))
        oldest = min((s for s, _, _ in segments), default=None)
        newest = max((e for _, e, _ in segments), default=None)
        fmt = lambda t: f"{t:%Y-%m-%d %H:%M}" if t else "none"
        print(f"{channel:<3} {names[channel]:<20} {'online' if up else 'OFFLINE':<8} {fmt(oldest):<17} {fmt(newest)}")
        if not up:
            problems.append(f"channel {channel} is offline")
        if newest is None:
            problems.append(f"channel {channel} has no recordings")
        elif now - newest > timedelta(minutes=args.max_age):
            problems.append(f"channel {channel} last recorded {fmt(newest)}")

    print()
    for problem in problems:
        print(f"PROBLEM: {problem}")
    if not problems:
        print("OK: every channel is online and recording.")
    return 1 if problems else 0


def ffmpeg(*arguments):
    subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-y", *arguments], check=True)


def export_channel(nvr, segments, start, end, target):
    """Download the segments, cut them to [start, end] and join them without re-encoding."""
    # Work beside the target, not in the system temp dir, which is often a small tmpfs.
    with tempfile.TemporaryDirectory(dir=target.parent, prefix=".nvr-work-") as work:
        work = pathlib.Path(work)
        parts = []
        for index, (seg_start, seg_end, uri) in enumerate(segments):
            begin, stop = max(seg_start, start), min(seg_end, end)
            if stop <= begin:
                continue
            raw, part = work / f"{index}.ps", work / f"{index}.ts"
            nvr.download(uri, raw)
            expected = re.search(r"[?&]size=(\d+)", uri)
            if expected and raw.stat().st_size < int(expected.group(1)):
                raise NvrError(f"short download: {raw.stat().st_size} of {expected.group(1)} bytes")
            ffmpeg("-ss", str((begin - seg_start).total_seconds()), "-i", str(raw),
                   "-t", str((stop - begin).total_seconds()), "-map", "0:v", "-map", "0:a?",
                   "-c:v", "copy", "-c:a", "aac", str(part))
            raw.unlink()
            parts.append(part)
        if not parts:
            return False
        listing = work / "parts.txt"
        listing.write_text("".join(f"file '{p.name}'\n" for p in parts))
        joined = work / "joined.mp4"
        ffmpeg("-f", "concat", "-i", str(listing), "-c", "copy", "-movflags", "+faststart", str(joined))
        joined.replace(target)
    return True


def run_export(nvr, args):
    start, end = args.start, args.end
    if end <= start:
        sys.exit("--end must be after --start")
    out = pathlib.Path(args.out).expanduser()
    out.mkdir(parents=True, exist_ok=True)
    stamp = f"{start:%Y-%m-%d_%H%M%S}-" + (f"{end:%H%M%S}" if end.date() == start.date() else f"{end:%Y-%m-%d_%H%M%S}")

    names = nvr.channel_names()
    failed, written = [], 0
    for channel in select_channels(names, args.channel):
        label = f"cam{channel}" + (f"_{slug(names[channel])}" if slug(names[channel]) else "")
        target = out / f"{stamp}_{label}.mp4"
        if target.exists() and not args.overwrite:
            print(f"{label}: {target} exists, skipped (--overwrite to replace)")
            continue
        try:
            # Search well beyond the window: the recorder clips segment times to
            # the search range, yet downloads the whole segment, so a narrow
            # search would put every cut at the wrong offset.
            margin = timedelta(days=1)
            segments = [seg for seg in nvr.recordings(channel, start - margin, end + margin)
                        if seg[0] < end and seg[1] > start]
            if not export_channel(nvr, segments, start, end, target):
                print(f"{label}: nothing recorded in that window")
                continue
        except (NvrError, subprocess.CalledProcessError) as error:
            print(f"{label}: FAILED: {error}", file=sys.stderr)
            failed.append(channel)
            continue
        written += 1
        covered = sum((min(e, end) - max(s, start)).total_seconds() for s, e, _ in segments if min(e, end) > max(s, start))
        note = "" if covered >= (end - start).total_seconds() - 2 else "  (gaps in the recording)"
        print(f"{label}: {target} ({target.stat().st_size / 1e6:.0f} MB){note}")
    print(f"{written} file(s) written to {out}" + (f"; {len(failed)} channel(s) failed" if failed else ""))
    return 1 if failed else 0


def build_parser():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--host", help="recorder address (default: NVR_HOST)")
    parser.add_argument("--env-file", help=f"KEY=VALUE file with the login (default: {DEFAULT_ENV_FILE})")
    commands = parser.add_subparsers(dest="command", required=True)

    check = commands.add_parser("check", help="report disks, cameras and recording state")
    check.add_argument("--max-age", type=int, default=60, metavar="MINUTES",
                       help="report a channel whose newest footage is older than this (default: 60)")
    check.add_argument("--ignore", type=int, action="append", metavar="N",
                       help="leave this channel out, such as an unused one (repeatable)")
    check.set_defaults(run=run_check)

    export = commands.add_parser("export", help="save one MP4 per camera for a time window")
    export.add_argument("--start", type=parse_user_time, required=True, help="'YYYY-MM-DD HH:MM[:SS]', recorder time")
    export.add_argument("--end", type=parse_user_time, required=True, help="same format as --start")
    export.add_argument("--out", required=True, metavar="DIR", help="where to write the files")
    export.add_argument("--overwrite", action="store_true", help="replace existing files")
    export.set_defaults(run=run_export)

    for command in (check, export):
        command.add_argument("--channel", type=int, action="append", metavar="N",
                             help="limit to this channel (repeatable; default: all)")
    return parser


def main():
    args = build_parser().parse_args()
    try:
        return args.run(Nvr(*load_config(args)), args)
    except (NvrError, ET.ParseError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
