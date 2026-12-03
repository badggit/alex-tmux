#!/bin/sh
# Send a prompt to the worker pane: stdin as literal text, then Enter as a separate call.
#
# Usage: send-prompt.sh <pane-id> < prompt.txt
#        send-prompt.sh --enter <pane-id>     (Enter only, when a prompt was not submitted)
#
# Newlines and tabs in stdin become spaces: a literal newline would submit a
# half-written prompt, and a Tab is a key press (autocomplete, mode toggle) in the TUI.
# Every other control byte (ESC, Ctrl-C, DEL, ...) is deleted, as the TUI would also
# take it as a key press that can cancel the input or interrupt the worker.
# Text whose first non-space character is "!" or "#" is refused: Claude Code reads
# it as bash mode or a memory note, not as a message.
#
# Types only into a pane whose foreground process looks like Claude Code, never into
# its own pane: in a shell, the Enter would execute the text as a command. Accepted:
# "claude", "claude-code", a bare version number (digits and dots, at least one dot),
# or "node" when a process of the pane's foreground process group runs the Claude
# Code entry point (see node_runs_claude). Anything else is refused.
#
# tmux rejects a command longer than about 16 KB ("command too long"), so the text
# goes out in chunks of at most CHUNK_BYTES, each its own send-keys call.
#
# Exit codes: 0 sent, 3 pane not found or send failed, 4 refused target, 64 usage error
set -u

CHUNK_BYTES=4000

ENTER_ONLY=0
if [ "${1:-}" = "--enter" ]; then
  ENTER_ONLY=1
  shift
fi
PANE="${1:-}"
if [ -z "$PANE" ]; then
  echo "usage: $0 [--enter] <pane-id> < prompt.txt" >&2
  exit 64
fi

pane_gone() {
  echo "PANE_GONE pane=$PANE"
  exit 3
}

refused() {
  echo "REFUSED pane=$PANE $1"
  exit 4
}

send_failed() {
  echo "SEND_FAILED pane=$PANE step=$1"
  exit 3
}

# display-message exits 0 with empty output for a missing pane, so the output is checked too
pane_var() {
  value=$(tmux display-message -p -t "$PANE" "#{$1}" 2>/dev/null) || return 1
  [ -n "$value" ] || return 1
  printf '%s\n' "$value"
}

# A node foreground process alone is not proof of Claude Code (Gemini CLI, a REPL,
# a dev server). Only the pane's foreground process group is checked, so a background
# job of the pane shell cannot vouch for it, and only the Claude Code entry point
# counts: a bare "claude" substring (claude-notes/, claude.log) does not.
node_runs_claude() {
  pane_pid=$(pane_var pane_pid) || pane_gone
  # tpgid is the foreground process group of the pane's terminal; -1 or 0 means none
  fg_group=$(ps -o tpgid= -p "$pane_pid" 2>/dev/null | tr -d ' ')
  case "$fg_group" in
    '' | *[!0-9]* | 0) return 1 ;;
  esac
  # ps -A -ww -o pid=,pgid=,args= works the same on Linux (procps) and macOS (BSD ps);
  # -ww keeps BSD ps from cutting args to the terminal width.
  # Accepted per process: argv0 named "claude", an argument containing
  # "@anthropic-ai/claude-code", or cli.js / claude.js under a claude-code directory.
  # A path ending in "/claude" right after a node argv0 (the npm bin shim) is only
  # a candidate: it is printed as "SHIM <path>" and must resolve into the package.
  verdict=$(ps -A -ww -o pid=,pgid=,args= 2>/dev/null | awk -v grp="$fg_group" '
    $2 != grp { next }
    {
      for (i = 3; i <= NF; i++) {
        arg = $i
        base = arg
        sub(/.*\//, "", base)
        if (i == 3) argv0 = base
        if (i == 3 && base == "claude") found = 1
        if (i == 4 && argv0 == "node" && arg ~ /\/claude$/) print "SHIM " arg
        if (index(arg, "@anthropic-ai/claude-code") > 0) found = 1
        if ((base == "cli.js" || base == "claude.js") && arg ~ /claude-code\//) found = 1
      }
    }
    END { if (found) print "FOUND" }
  ')
  printf '%s\n' "$verdict" | grep -qx FOUND && return 0
  # readlink -f is missing on old macOS; then the shim is not resolved and is refused,
  # since its own path text was already checked for the package name above
  printf '%s\n' "$verdict" | sed -n 's/^SHIM //p' | {
    while IFS= read -r shim; do
      resolved=$(readlink -f "$shim" 2>/dev/null) || continue
      case "$resolved" in
        *@anthropic-ai/claude-code*) exit 0 ;;
      esac
    done
    exit 1
  }
}

is_version() {
  case "$1" in
    '' | *[!0-9.]* | .* | *. | *..*) return 1 ;;
    *.*) return 0 ;;
    *) return 1 ;;
  esac
}

if ! tmux capture-pane -p -t "$PANE" >/dev/null 2>&1; then
  pane_gone
fi

target_id=$(pane_var pane_id) || pane_gone
if [ -n "${TMUX_PANE:-}" ] && [ "$target_id" = "$TMUX_PANE" ]; then
  refused "is the supervisor's own pane"
fi
current=$(pane_var pane_current_command) || pane_gone
case "$current" in
  claude | claude-code) ;;
  node) node_runs_claude || refused "runs 'node' without the Claude Code entry point in its foreground process group" ;;
  *) is_version "$current" || refused "runs '$current', not Claude Code" ;;
esac

# Sends one chunk literally. tmux drops a trailing ";" of an argument as a command
# separator and turns a trailing "\;" into ";", so every trailing ";" is cut off and
# sent as its own hex key. The body then ends in another character; a trailing "\"
# alone is sent as is.
send_chunk() {
  chunk=$1
  [ -n "$chunk" ] || return 0
  body=$chunk
  semis=0
  while :; do
    case "$body" in
      *';') body=${body%';'}; semis=$((semis + 1)) ;;
      *) break ;;
    esac
  done
  if [ -n "$body" ]; then
    tmux send-keys -t "$PANE" -l -- "$body" || return 1
  fi
  while [ "$semis" -gt 0 ]; do
    tmux send-keys -t "$PANE" -H 3b || return 1
    semis=$((semis - 1))
  done
}

if [ "$ENTER_ONLY" -eq 0 ]; then
  text=$(tr '\r\n\t' '   ' | tr -d '\000-\010\013\014\016-\037\177')
  if [ -z "$(printf '%s' "$text" | tr -d ' ')" ]; then
    echo "usage: empty prompt on stdin" >&2
    exit 64
  fi
  stripped=${text#"${text%%[! ]*}"}
  case "$stripped" in
    '!'* | '#'*)
      echo "usage: text starts with '!' or '#', which Claude Code treats as bash mode or memory" >&2
      exit 64
      ;;
  esac
  # A trailing space keeps a final ";" from being parsed as a separator
  text="$text "
  # fold -s breaks after a blank, so chunks split between words when possible;
  # -b counts bytes, which is what the tmux limit measures
  printf '%s\n' "$text" | fold -b -s -w "$CHUNK_BYTES" | {
    while IFS= read -r chunk; do
      send_chunk "$chunk" || exit 1
    done
  } || send_failed text
  # The TUI needs a moment to take the text in; Enter in the same call gets lost
  sleep 1
fi
tmux send-keys -t "$PANE" Enter || send_failed enter
echo "SENT pane=$PANE"
