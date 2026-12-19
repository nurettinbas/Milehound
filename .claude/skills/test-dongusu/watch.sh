#!/usr/bin/env bash
# Streams the test runner's progress log into the chat via the Monitor tool.
# One event per 5 % step, plus every failure, hang, build line and the final summary.
# Exits right after the TEST_EXIT=<code> line the launch command appends.
# Usage: .claude/skills/test-dongusu/watch.sh [log]   (default build/test-focus/progress.log)
LOG="${1:-build/test-focus/progress.log}"
until [[ -f "$LOG" ]]; do sleep 1; done

FIFO="$(mktemp -u "${TMPDIR:-/tmp}/test-watch.XXXXXX")"
mkfifo "$FIFO"
tail -n +1 -F "$LOG" 2>/dev/null > "$FIFO" &
TAIL_PID=$!
trap 'kill "$TAIL_PID" 2>/dev/null; rm -f "$FIFO"' EXIT

awk '
  BEGIN { last = -1 }
  /^Testler: %[0-9]+ · [0-9]+\/[0-9]+ test/ {
    match($0, /%[0-9]+/); p = substr($0, RSTART + 1, RLENGTH - 1) + 0
    step = int(p / 5) * 5
    if (step != last) { last = step; print; fflush() }
    next
  }
  /✗|⚠|⏱|💥|■|▸|Derleme|=== Özet|Geçen|Başarısız|Çalışmayan|Atlanan|görüntü:|yığın:|Kayıt:|Sürdür:|error:|Traceback|Killed/ { print; fflush() }
  /^TEST_EXIT=/ { print; fflush(); exit }
' < "$FIFO"
