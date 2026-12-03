#!/bin/sh
# Wait until a tmux pane shows a marker line, the pane goes idle, or a deadline passes.
#
# Usage: wait-for-sentinel.sh <pane-id> <marker> [timeout-sec] [idle-sec] [poll-sec] [dump-file]
#
# With dump-file, the last 3000 lines of pane history are written there on every
# exit except PANE_GONE and usage errors, so the caller can Read the report. If that
# write fails, the script exits 3, whatever it found, so no one triages a missing dump.
#
# The marker matches only as a whole line: leading whitespace and a short
# non-alphanumeric prefix (the TUI bullet) are allowed, trailing whitespace is
# ignored. The caller builds the marker from a fixed sentinel plus a per-phase
# token and never writes the assembled marker into the prompt, so the echoed
# prompt cannot match.
#
# A match counts as FOUND only when the next poll still shows the marker and the
# visible screen is unchanged: the TUI hard-wraps long lines, so a sentence that
# quotes the marker can put it at the start of a screen line while the worker is
# still printing. If the screen changed, polling goes on. The confirmation poll
# waits min(poll-sec, 5) seconds, so FOUND comes at most that much later. The
# deadline still wins: at timeout-sec the result is TIMEOUT even with a pending match.
#
# The pane should be at least 80 columns wide. -J joins only lines that tmux
# soft-wrapped; the Claude Code TUI hard-wraps long lines itself, so in a narrow
# pane the marker line is split in two and never matches.
#
# Exit codes (one status line is printed on stdout):
#   0  marker found
#   1  timeout reached
#   2  pane idle: screen unchanged for idle-sec (question, error, stop, or missing marker); idle-sec 0 disables it
#   3  pane not found, capture failed, or the dump file could not be written
#   64 usage error
set -u

PANE="${1:-}"
MARKER="${2:-}"
TIMEOUT="${3:-1800}"
IDLE="${4:-300}"
POLL="${5:-15}"
DUMP="${6:-}"

if [ -z "$PANE" ] || [ -z "$MARKER" ]; then
  echo "usage: $0 <pane-id> <marker> [timeout-sec] [idle-sec] [poll-sec] [dump-file]" >&2
  exit 64
fi
for n in "$TIMEOUT" "$IDLE" "$POLL"; do
  case "$n" in
    '' | *[!0-9]* | 0?*) echo "usage: numeric arguments must be decimal integers without leading zeros" >&2; exit 64 ;;
  esac
done
[ "$POLL" -gt 0 ] || { echo "usage: poll-sec must be greater than 0" >&2; exit 64; }

# Returns 0 when the marker is present, 1 when absent, 3 when the capture fails
marker_present() {
  # -J joins soft-wrapped lines; -S -3000 looks back past the visible screen
  history=$(tmux capture-pane -p -J -S -3000 -t "$PANE" 2>/dev/null) || return 3
  # Byte semantics: the bullet glyph is multi-byte and must count as a short prefix.
  # LC_ALL=C is set for awk only; tmux keeps the user's locale, as its client needs UTF-8.
  # The marker goes in through the environment: awk -v would expand backslash escapes
  printf '%s\n' "$history" | LC_ALL=C MARKER="$MARKER" awk '
    BEGIN { m = ENVIRON["MARKER"] }
    {
      sub(/[ \t\r]+$/, "")
      ml = length(m)
      if (length($0) < ml || substr($0, length($0) - ml + 1) != m) next
      prefix = substr($0, 1, length($0) - ml)
      # Explicit ranges instead of [[:alnum:]]: old mawk lacks POSIX classes
      if (length(prefix) <= 12 && prefix !~ /[A-Za-z0-9]/) { found = 1; exit }
    }
    END { exit found ? 0 : 1 }
  '
}

screen_hash() {
  screen=$(tmux capture-pane -p -t "$PANE" 2>/dev/null) || return 3
  printf '%s\n' "$screen" | cksum
}

finish() {
  if [ -n "$DUMP" ]; then
    if tmux capture-pane -p -J -S -3000 -t "$PANE" > "$DUMP" 2>/dev/null; then
      echo "$1 dump=$DUMP"
    else
      echo "DUMP_FAILED pane=$PANE dump=$DUMP after: $1"
      exit 3
    fi
  else
    echo "$1"
  fi
  exit "$2"
}

pane_gone() {
  echo "PANE_GONE pane=$PANE elapsed=${elapsed}s"
  exit 3
}

elapsed=0
idle_for=0
last_hash=""
step=0
# Visible screen hash at the last unconfirmed marker match; empty when none is pending
match_hash=""
CONFIRM_POLL=5
[ "$POLL" -lt "$CONFIRM_POLL" ] && CONFIRM_POLL=$POLL

while :; do
  # display-message exits 0 with empty output for a missing pane, so rely on capture-pane status
  marker_present
  present=$?
  [ "$present" -eq 3 ] && pane_gone
  hash=$(screen_hash) || pane_gone
  if [ "$present" -eq 0 ]; then
    if [ -n "$match_hash" ] && [ "$hash" = "$match_hash" ]; then
      finish "FOUND pane=$PANE elapsed=${elapsed}s" 0
    fi
    match_hash="$hash"
  else
    match_hash=""
  fi
  if [ -n "$last_hash" ] && [ "$hash" = "$last_hash" ]; then
    idle_for=$((idle_for + step))
  else
    idle_for=0
  fi
  last_hash="$hash"
  # The deadline wins over idle, so a caller never restarts WAIT on an exhausted budget
  if [ "$elapsed" -ge "$TIMEOUT" ]; then
    finish "TIMEOUT pane=$PANE elapsed=${elapsed}s" 1
  fi
  # A pending match is confirmed or dropped on the next poll before idle can end the wait
  if [ -z "$match_hash" ] && [ "$IDLE" -gt 0 ] && [ "$idle_for" -ge "$IDLE" ]; then
    finish "IDLE pane=$PANE idle=${idle_for}s elapsed=${elapsed}s" 2
  fi
  step=$POLL
  [ -n "$match_hash" ] && step=$CONFIRM_POLL
  [ $((TIMEOUT - elapsed)) -lt "$step" ] && step=$((TIMEOUT - elapsed))
  sleep "$step"
  elapsed=$((elapsed + step))
done
