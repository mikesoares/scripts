#!/usr/bin/env bash
# Play SOURCE forever, downmixed to mono, on an ALSA output.
# The mono mix goes to BOTH channels, so the tip of a mono plug always carries it.
# SOURCE is a local file (looped) or a stream URL. If a stream drops, FALLBACK
# plays for RETRY seconds and then the stream is tried again.
set -u
SOURCE=${SOURCE:-/opt/hold-music/media/music.mp3}
FALLBACK=${FALLBACK:-/opt/hold-music/media/music.mp3}
DEVICE=${DEVICE:-plughw:CARD=PCH,DEV=0}
RETRY=${RETRY:-60}

play() { # play <input args...> [-- <output args...>]
    local in=()
    while (($#)) && [[ $1 != -- ]]; do in+=("$1"); shift; done
    (($#)) && shift
    ffmpeg -nostdin -hide_banner -loglevel warning "${in[@]}" -vn \
        -af 'aformat=channel_layouts=stereo,pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1' \
        "$@" -f alsa "$DEVICE"
}

if [[ $SOURCE != *://* ]]; then
    play -stream_loop -1 -i "$SOURCE"
    exit
fi

while true; do
    # rw_timeout (microseconds) makes a silently stalled stream count as dropped.
    play -rw_timeout 15000000 -i "$SOURCE"
    echo "stream ended; playing fallback for ${RETRY}s" >&2
    play -stream_loop -1 -i "$FALLBACK" -- -t "$RETRY" || sleep 5
done
