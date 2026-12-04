#!/bin/bash
# Stub-driven tests for the read-only suite. Runs every script against fake commands
# (tests/stubs/*) and a throwaway directory; no real drive and no root are involved.
# Usage: ./tests/run-tests.sh
# Real rsync is used for the copy test, between two temp directories.

HERE=$(dirname "$(readlink -f "$0")")
RO=$(dirname "$HERE")
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

export STUB=$T/stub BYID_DIR=$T/byid LOGDIR=$T/logs SUDO= POLL_SECONDS=0 START_GRACE_SECONDS=0
export PATH=$HERE/stubs:$PATH
mkdir -p "$STUB" "$BYID_DIR" "$LOGDIR" "$T/dev"
touch "$T/dev/sdz"
# Sectors-written counter (stat field 7) for ro-baseline/ro-compare/ro-status.
mkdir -p "$T/sysblock/sdz"; echo "1 0 2 3 0 0 4 0 0 5 6" > "$T/sysblock/sdz/stat"; export SYS_BLOCK=$T/sysblock
setw() { echo "1 0 2 3 0 0 $1 0 0 5 6" > "$T/sysblock/sdz/stat"; }
ln -s "$T/dev/sdz" "$BYID_DIR/ata-STUBDISK_TESTSERIAL1"
S=TESTSERIAL1
LOG=$LOGDIR/$S-ro.log

PASS=0 FAIL=0
# expect <name> <expected-rc> <command...>
expect() {
  local name=$1 want=$2; shift 2
  "$@" > "$T/out" 2>&1; local rc=$?
  if [ "$rc" -eq "$want" ]; then PASS=$((PASS+1)); echo "ok   $name"
  else FAIL=$((FAIL+1)); echo "FAIL $name (rc $rc, wanted $want)"; sed 's/^/     | /' "$T/out" | tail -8; fi
}
# reset: clear scenario state between tests.
reset() { rm -rf "$STUB" "$LOGDIR"; mkdir -p "$STUB" "$LOGDIR"; }
setv() { echo "$2" > "$STUB/$1"; }

# --- baseline ---
reset; expect "baseline clean drive" 0 "$RO/ro-baseline.sh" $S
grep -q '^suspect=no' "$LOGDIR/$S-ro-snapshots/baseline.attrs" && echo "ok   baseline records suspect=no" && PASS=$((PASS+1)) || { echo "FAIL suspect=no"; FAIL=$((FAIL+1)); }
reset; setv A197 3; expect "baseline with pending sectors is WARN" 2 "$RO/ro-baseline.sh" $S
grep -q '^suspect=yes' "$LOGDIR/$S-ro-snapshots/baseline.attrs" && PASS=$((PASS+1)) && echo "ok   baseline records suspect=yes" || { echo "FAIL suspect=yes"; FAIL=$((FAIL+1)); }
reset; setv errcount 4; expect "baseline with ATA error log is WARN" 2 "$RO/ro-baseline.sh" $S
reset; touch "$STUB/nosmart"; expect "baseline with no SMART is SKIPPED" 3 "$RO/ro-baseline.sh" $S
reset; touch "$STUB/needsat"; expect "baseline falls back to -d sat" 0 "$RO/ro-baseline.sh" $S
reset; expect "unknown serial aborts" 1 "$RO/ro-baseline.sh" NOSUCHSERIAL

# --- USB bridges that answer neither plain nor -d sat (e.g. Sunplus) ---
called() { grep -q -- "$1" "$STUB/smartctl-calls"; }
reset; setv needtype usbsunplus; expect "baseline reaches a Sunplus bridge via -d usbsunplus" 0 "$RO/ro-baseline.sh" $S
called "-d usbsunplus -H" && PASS=$((PASS+1)) && echo "ok   the bridge type was probed with -d usbsunplus" || { FAIL=$((FAIL+1)); echo "FAIL -d usbsunplus never tried"; }
grep -q "^smart=ok" "$LOGDIR/$S-ro-snapshots/baseline.attrs" && PASS=$((PASS+1)) && echo "ok   the snapshot was taken through the bridge type" || { FAIL=$((FAIL+1)); echo "FAIL no snapshot via the bridge type"; }
reset; setv needtype usbsunplus; SMART_USB_TYPES="usbjmicron usbcypress" expect "bridge types are limited by SMART_USB_TYPES (SKIPPED)" 3 "$RO/ro-baseline.sh" $S
reset; setv needtype usbsunplus; SMART_USB_TYPES="usbcypress usbsunplus" expect "SMART_USB_TYPES order is honoured, later type still found" 0 "$RO/ro-baseline.sh" $S
reset; setv needtype usbsunplus; "$RO/ro-baseline.sh" $S > /dev/null; expect "compare works through the bridge type" 0 "$RO/ro-compare.sh" $S
reset; setv needtype usbsunplus; expect "self-test works through the bridge type" 0 "$RO/ro-selftest.sh" $S short

# --- SMART switched off in the drive ---
reset; touch "$STUB/smartoff"; expect "baseline enables SMART that is off" 0 "$RO/ro-baseline.sh" $S
called "-s on" && [ ! -e "$STUB/smartoff" ] && PASS=$((PASS+1)) && echo "ok   smartctl -s on was run and took effect" || { FAIL=$((FAIL+1)); echo "FAIL SMART was not enabled"; }
grep -q "SMART is switched off in the drive; enabling it" "$LOG" && PASS=$((PASS+1)) && echo "ok   enabling SMART is logged" || { FAIL=$((FAIL+1)); echo "FAIL enabling not logged"; }
reset; touch "$STUB/smartoff"; RO_ENABLE_SMART=0 expect "RO_ENABLE_SMART=0 leaves SMART off (SKIPPED)" 3 "$RO/ro-baseline.sh" $S
called "-s on" && { FAIL=$((FAIL+1)); echo "FAIL -s on ran with RO_ENABLE_SMART=0"; } || { PASS=$((PASS+1)); echo "ok   RO_ENABLE_SMART=0 never runs -s on"; }
grep -q "RO_ENABLE_SMART=0, so it was not enabled" "$LOG" && PASS=$((PASS+1)) && echo "ok   the SKIPPED message says SMART is off" || { FAIL=$((FAIL+1)); echo "FAIL skip reason"; }
reset; touch "$STUB/smartoff"; setv needtype usbsunplus; expect "SMART that is off behind a Sunplus bridge is enabled with its type" 0 "$RO/ro-baseline.sh" $S
called "-d usbsunplus -s on" && PASS=$((PASS+1)) && echo "ok   -s on was sent with -d usbsunplus" || { FAIL=$((FAIL+1)); echo "FAIL -s on without the bridge type"; }
reset; touch "$STUB/nosmart"; expect "a drive with no SMART at all is still SKIPPED and not enabled" 3 "$RO/ro-baseline.sh" $S
called "-s on" && { FAIL=$((FAIL+1)); echo "FAIL -s on tried on a no-SMART drive"; } || { PASS=$((PASS+1)); echo "ok   -s on is only tried when the drive says it is disabled"; }

# --- selftest ---
reset; expect "short self-test passes" 0 "$RO/ro-selftest.sh" $S short
reset; setv selftest "# 1  Extended offline    Completed: read failure       90%       100         12345"
expect "self-test read failure fails" 1 "$RO/ro-selftest.sh" $S long
reset; touch "$STUB/nosmart"; expect "self-test without SMART skipped" 3 "$RO/ro-selftest.sh" $S short
expect "bad self-test kind rejected" 1 "$RO/ro-selftest.sh" $S bogus

# --- compare ---
reset; "$RO/ro-baseline.sh" $S > /dev/null
expect "compare unchanged drive passes" 0 "$RO/ro-compare.sh" $S
setv A197 5; expect "compare: pending sectors rose fails" 1 "$RO/ro-compare.sh" $S
setv A197 0; setv A199 9; expect "compare: CRC rose is WARN" 2 "$RO/ro-compare.sh" $S
setv A199 0; setv errcount 2; expect "compare: error log grew fails" 1 "$RO/ro-compare.sh" $S
setv errcount 0; echo "kernel: blk_update_request: I/O error, dev sdz, sector 123" > "$STUB/klog"
expect "compare: kernel I/O error on the device fails" 1 "$RO/ro-compare.sh" $S
echo "kernel: ata3: hard resetting link" > "$STUB/klog"; expect "compare: link reset is WARN" 2 "$RO/ro-compare.sh" $S
reset; expect "compare without baseline skipped" 3 "$RO/ro-compare.sh" $S

# --- write lock and write counter ---
setw 100
reset; expect "baseline locks the drive read-only" 0 "$RO/ro-baseline.sh" $S
grep -q -- '--setro' "$STUB/blockdev-calls" && [ "$(cat "$STUB/ro")" = 1 ] && PASS=$((PASS+1)) && echo "ok   baseline called blockdev --setro on the drive" || { FAIL=$((FAIL+1)); echo "FAIL baseline did not lock the drive"; }
grep -q '^sectors_written=100$' "$LOGDIR/$S-ro-snapshots/baseline.writes" && PASS=$((PASS+1)) && echo "ok   baseline records the sectors-written counter" || { FAIL=$((FAIL+1)); echo "FAIL baseline.writes"; }
reset; "$RO/ro-baseline.sh" $S after > /dev/null
grep -q -- '--setro' "$STUB/blockdev-calls" && { FAIL=$((FAIL+1)); echo "FAIL a non-baseline snapshot locked the drive"; } || { PASS=$((PASS+1)); echo "ok   only the baseline label locks the drive"; }
reset; touch "$STUB/nosetro"; expect "baseline is WARN when the lock cannot be set" 2 "$RO/ro-baseline.sh" $S
reset; RO_LOCK=0 expect "baseline with RO_LOCK=0 skips the lock and stays clean" 0 "$RO/ro-baseline.sh" $S
grep -q -- '--setro' "$STUB/blockdev-calls" && { FAIL=$((FAIL+1)); echo "FAIL RO_LOCK=0 still locked"; } || { PASS=$((PASS+1)); echo "ok   RO_LOCK=0 never calls --setro"; }
reset; "$RO/ro-baseline.sh" $S > /dev/null
expect "compare: counter unchanged passes" 0 "$RO/ro-compare.sh" $S
setw 101; expect "compare: sectors written fails" 1 "$RO/ro-compare.sh" $S
grep -q "FAILED: 1 sector(s) were written" "$LOG" && PASS=$((PASS+1)) && echo "ok   compare reports the sectors written" || { FAIL=$((FAIL+1)); echo "FAIL compare write message"; }
setw 100; echo 0 > "$STUB/ro"; expect "compare: lifted lock is WARN" 2 "$RO/ro-compare.sh" $S
reset; RO_LOCK=0 "$RO/ro-baseline.sh" $S > /dev/null; expect "compare: unlocked baseline gives no lock warning" 0 "$RO/ro-compare.sh" $S
reset; touch "$STUB/nosmart"; setw 100; "$RO/ro-baseline.sh" $S > /dev/null
expect "compare: no-SMART drive with no writes is SKIPPED" 3 "$RO/ro-compare.sh" $S
setw 101; expect "compare: no-SMART drive still fails when sectors were written" 1 "$RO/ro-compare.sh" $S
setw 4

# --- surface scan ---
reset; expect "surface scan clean" 0 "$RO/ro-surface-scan.sh" $S
reset; printf '1234\n' > "$STUB/bad"; expect "surface scan with bad block fails" 1 "$RO/ro-surface-scan.sh" $S
if grep -q -E '(^| )-(w|n)( |$)' "$STUB/badblocks-args"; then FAIL=$((FAIL+1)); echo "FAIL badblocks got a write flag"; else PASS=$((PASS+1)); echo "ok   badblocks never given -w or -n"; fi

# --- fscheck ---
fsenv() { # <fs> [mount-line]
  setv parts_sdz 1; echo "$1" > "$STUB/fs_sdz1"; [ -n "$2" ] && echo "$2" > "$STUB/mnt_sdz1"; }
reset; fsenv ntfs "/mnt/x ro,nosuid"; expect "fscheck clean NTFS" 0 "$RO/ro-fscheck.sh" $S
reset; fsenv ntfs "/mnt/x ro"; setv ntfsfix_rc 1; expect "fscheck NTFS damage fails" 1 "$RO/ro-fscheck.sh" $S
reset; fsenv ntfs "/mnt/x ro"; echo "Volume is dirty" > "$STUB/ntfsfix_out"; expect "fscheck dirty NTFS is WARN" 2 "$RO/ro-fscheck.sh" $S
reset; fsenv apfs "/mnt/x ro"; expect "fscheck APFS has no checker (WARN)" 2 "$RO/ro-fscheck.sh" $S
reset; fsenv ntfs "/mnt/x rw"; expect "fscheck skips rw mount (WARN)" 2 "$RO/ro-fscheck.sh" $S
reset; expect "fscheck finds nothing (skipped)" 3 "$RO/ro-fscheck.sh" $S

# --- copy-verify ---
SRC=$T/src; DST=$T/dst; mkdir -p "$SRC/sub" "$DST"; echo hello > "$SRC/a.txt"; echo world > "$SRC/sub/b.txt"
reset; fsenv ntfs "$SRC ro"; expect "copy-verify copies and verifies" 0 "$RO/ro-copy-verify.sh" $S "$DST" --checksum
[ "$(cat "$DST/$S/src/sub/b.txt" 2>/dev/null)" = world ] && PASS=$((PASS+1)) && echo "ok   copied file content matches" || { FAIL=$((FAIL+1)); echo "FAIL copied file missing"; }
reset; fsenv ntfs "$SRC rw"; expect "copy-verify refuses rw mount" 3 "$RO/ro-copy-verify.sh" $S "$DST"
reset; fsenv ntfs "$SRC ro"; echo "$T/dev/sdz1" > "$STUB/destsrc"; expect "copy-verify refuses dest on the drive" 1 "$RO/ro-copy-verify.sh" $S "$DST"
reset; expect "copy-verify with no mounts skipped" 3 "$RO/ro-copy-verify.sh" $S "$DST"
expect "copy-verify needs an existing dest" 1 "$RO/ro-copy-verify.sh" $S "$T/nonexistent"

# --- orchestrator ---
reset; fsenv ntfs "$SRC ro"; expect "ro-run clean (no dest: surface scan)" 0 "$RO/ro-run.sh" $S
tail -1 "$LOG" | grep -q "RO-CHECK PASSED $S" && PASS=$((PASS+1)) && echo "ok   verdict line is last" || { FAIL=$((FAIL+1)); echo "FAIL verdict line"; }
reset; fsenv ntfs "$SRC ro"; rm -rf "$DST"; mkdir "$DST"; expect "ro-run with dest, fs warn-free" 0 "$RO/ro-run.sh" $S --dest "$DST"
reset; setv A197 2; expect "ro-run on suspect drive is WARN or FAIL, never PASS" 2 "$RO/ro-run.sh" $S --no-surface
reset; printf '99\n' > "$STUB/bad"; expect "ro-run with bad block fails" 1 "$RO/ro-run.sh" $S

# --- queue ---
reset; expect "queue all steps pass" 0 "$RO/ro-queue.sh" $S baseline short long surface compare
tail -1 "$LOG" | grep -q "RO-CHECK PASSED $S" && PASS=$((PASS+1)) && echo "ok   queue verdict line is last" || { FAIL=$((FAIL+1)); echo "FAIL queue verdict"; }
reset; setv selftest "# 1  Extended offline    Completed: read failure       90%       100         12345"
expect "queue stops when a step fails" 1 "$RO/ro-queue.sh" $S baseline short long surface compare
if grep -q "queue: --- surface ---" "$LOG"; then FAIL=$((FAIL+1)); echo "FAIL queue ran a step after a failure"; else PASS=$((PASS+1)); echo "ok   queue ran nothing after the failed step"; fi
grep -q "RO-CHECK FAILED $S" "$LOG" && PASS=$((PASS+1)) && echo "ok   queue logs a FAILED verdict" || { FAIL=$((FAIL+1)); echo "FAIL queue FAILED verdict"; }
reset; setv A197 3; expect "queue continues on WARN and ends WARN" 2 "$RO/ro-queue.sh" $S baseline short
grep -q "queue: --- short ---" "$LOG" && PASS=$((PASS+1)) && echo "ok   queue continued past the WARN step" || { FAIL=$((FAIL+1)); echo "FAIL queue stopped on WARN"; }
reset; touch "$STUB/nosmart"; expect "queue stops when a step is skipped (INCOMPLETE)" 3 "$RO/ro-queue.sh" $S baseline short
grep -q "RO-CHECK INCOMPLETE $S" "$LOG" && PASS=$((PASS+1)) && echo "ok   queue logs INCOMPLETE" || { FAIL=$((FAIL+1)); echo "FAIL queue INCOMPLETE verdict"; }
reset; expect "queue rejects an unknown step" 1 "$RO/ro-queue.sh" $S bogus

# --- status ---
setw 4
reset; "$RO/ro-baseline.sh" $S > /dev/null; "$RO/ro-queue.sh" $S baseline short > /dev/null
expect "status runs" 0 "$RO/ro-status.sh" $S
grep -q "temp: 31 C now" "$T/out" && PASS=$((PASS+1)) && echo "ok   status shows temperature" || { FAIL=$((FAIL+1)); echo "FAIL status temperature"; }
grep -q "attr 199 0 / 0" "$T/out" && PASS=$((PASS+1)) && echo "ok   status shows unchanged counters as now / baseline" || { FAIL=$((FAIL+1)); echo "FAIL status counters"; }
setv A199 12; "$RO/ro-status.sh" $S > "$T/out" 2>&1
grep -q "attr 199 12 / 0" "$T/out" && PASS=$((PASS+1)) && echo "ok   status shows a rising counter" || { FAIL=$((FAIL+1)); echo "FAIL status rising counter"; }
grep -q "must stay 0): 4," "$T/out" && PASS=$((PASS+1)) && echo "ok   status reports the sectors-written counter" || { FAIL=$((FAIL+1)); echo "FAIL status sectors written"; }
reset; touch "$STUB/smartoff"; "$RO/ro-status.sh" $S > "$T/out" 2>&1
called "-s on" && { FAIL=$((FAIL+1)); echo "FAIL ro-status switched SMART on"; } || { PASS=$((PASS+1)); echo "ok   ro-status never switches SMART on (it only reads)"; }

# --- safety: nothing in the suite may use a write mode ---
if grep -n -P 'badblocks[^|]* -(w|n)[ s]|ddrescue[^|]*--force|mkfs|wipefs|fsck[^ ]* -[a-z]*[apy]|ntfsfix( |$)(?!.*--no-action)|dd +[^|]*of=/dev|smartctl[^|]*-t +(select|offline)' "$RO"/ro-*.sh "$RO/lib.sh" | grep -v '^[^:]*:[0-9]*: *#'; then
  FAIL=$((FAIL+1)); echo "FAIL write-capable command found"
else PASS=$((PASS+1)); echo "ok   no write-capable commands in the suite"; fi

echo; echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
