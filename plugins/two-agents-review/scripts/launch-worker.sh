#!/bin/sh
# Start, or restart, the worker agent in a tmux pane with the requested model and effort.
#
# Usage: launch-worker.sh <pane-id> <claude|codex> <model> <effort> [extra-args]
#
# A model or effort that is empty or "default" leaves that choice to the agent's own
# configuration. extra-args is appended to the launch command as written, so it is
# checked first: no shell metacharacters, quotes that close, and no unquoted glob or
# comment characters. Codex always gets --no-alt-screen, because in the alternate
# screen the pane history holds only the last screen of its output.
#
# If the pane runs Claude Code or Codex, the agent must have been started from a shell
# in that pane: an agent that is the pane's root process is refused, because exiting it
# would close the pane. The agent's input box is cleared with C-u, the agent is asked to
# exit (/exit or /quit), and the script waits for the pane's shell to come back. Then it
# cancels any pending shell input with C-c and C-u, types the launch command and, as a
# separate call, Enter, and waits until the requested agent is the pane's foreground
# process. The only text it ever types into a shell is the launch command it built.
#
# Launch commands:
#   claude [--model '<model>'] [--effort <effort>] [extra-args]
#   codex --no-alt-screen [-m '<model>'] [-c 'model_reasoning_effort="<effort>"'] [extra-args]
#
# Exit codes (one status line is printed on stdout):
#   0  STARTED: the requested agent runs in the pane
#   3  PANE_GONE, EXIT_FAILED (the old agent did not exit) or START_FAILED (the new
#      agent did not come up, for example "command not found" or a bad flag)
#   4  REFUSED: the supervisor's own pane, a foreground process that is neither a
#      supported agent nor a known shell, or an agent that is the pane's root process
#      (started with "tmux split-window claude" or "exec claude", not from a shell)
#   64 usage error, including an invalid model, effort or extra-args value
set -u

EXIT_WAIT=30
START_WAIT=60

DIR=$(cd "$(dirname "$0")" && pwd)
SEND="$DIR/send-prompt.sh"

usage() {
  echo "usage: $0 <pane-id> <claude|codex> <model> <effort> [extra-args]" >&2
  [ -n "${1:-}" ] && echo "usage: $1" >&2
  exit 64
}

if [ $# -lt 4 ] || [ $# -gt 5 ]; then
  usage
fi
PANE=$1
AGENT=$2
MODEL=$3
EFFORT=$4
EXTRA=${5:-}

[ -n "$PANE" ] || usage "empty pane id"
# grep checks line by line, so a line break would hide a second line from the checks
# below and that line would run in the shell as its own command
NL='
'
case "$MODEL$EFFORT$EXTRA" in
  *"$NL"*) usage "model, effort and extra-args must each be a single line" ;;
esac
case "$AGENT" in
  claude | codex) ;;
  *) usage "agent must be claude or codex, got '$AGENT'" ;;
esac
# Model names and aliases: letters, digits and . _ : @ / - plus [ ] for suffixes such as opus[1m]
if printf '%s' "$MODEL" | LC_ALL=C grep -q '[^][A-Za-z0-9._:@/-]'; then
  usage "model '$MODEL' contains characters outside letters, digits and . _ : @ / - [ ]"
fi
if [ "$(printf '%s' "$MODEL" | tr '[:upper:]' '[:lower:]')" = default ]; then
  MODEL=""
fi
[ "$EFFORT" = default ] && EFFORT=""
if printf '%s' "$EFFORT" | LC_ALL=C grep -q '[^a-z]'; then
  usage "effort '$EFFORT' must be a lowercase word such as low, medium or high"
fi

# Shared with plugin-config.sh: keep both copies of this function identical.
# Prints why the flags cannot be typed into a shell as written and returns 1, or returns 0.
# Quotes are tracked in order, so an apostrophe inside double quotes is fine but an
# unclosed quote is not. Glob and comment characters must be quoted, or the shell would
# expand or cut them before the agent sees them.
check_shell_args() {
  if printf '%s' "$1" | LC_ALL=C grep -q '[;&|$`<>(){}\\![:cntrl:]]'; then
    echo "must not contain ; & | \$ \` < > ( ) { } \\ ! or control characters"
    return 1
  fi
  ARGS_TO_CHECK=$1 LC_ALL=C awk 'BEGIN {
    s = ENVIRON["ARGS_TO_CHECK"]
    q = ""
    n = length(s)
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (q != "") {
        if (c == q) q = ""
        continue
      }
      if (c == "\"" || c == "\047") {
        q = c
        continue
      }
      if (index("*?[]~#", c) > 0) {
        print "has an unquoted " c "; put it inside quotes"
        exit 1
      }
    }
    if (q != "") {
      print "has an unclosed " q " quote"
      exit 1
    }
  }'
}

if ! reason=$(check_shell_args "$EXTRA"); then
  usage "extra-args $reason"
fi

pane_gone() {
  echo "PANE_GONE pane=$PANE"
  exit 3
}

# display-message exits 0 with empty output for a missing pane, so the output is checked too
pane_var() {
  value=$(tmux display-message -p -t "$PANE" "#{$1}" 2>/dev/null) || return 1
  [ -n "$value" ] || return 1
  printf '%s\n' "$value"
}

is_shell() {
  case "$1" in
    bash | zsh | fish | sh | dash | ksh | mksh | yash | tcsh | csh | nu | xonsh | elvish | pwsh) return 0 ;;
    -*) is_shell "${1#-}" ;;
    *) return 1 ;;
  esac
}

# Prints claude or codex when that agent is the pane's foreground process; exit 3 if the pane is gone
running_agent() {
  for candidate in claude codex; do
    "$SEND" --agent "$candidate" --check "$PANE" >/dev/null 2>&1
    case $? in
      0) echo "$candidate"; return 0 ;;
      3) pane_gone ;;
    esac
  done
  return 1
}

tmux capture-pane -p -t "$PANE" >/dev/null 2>&1 || pane_gone
target_id=$(pane_var pane_id) || pane_gone
if [ -n "${TMUX_PANE:-}" ] && [ "$target_id" = "$TMUX_PANE" ]; then
  echo "REFUSED pane=$PANE is the supervisor's own pane"
  exit 4
fi

if old=$(running_agent); then
  case "$old" in
    claude) exit_command=/exit ;;
    *) exit_command=/quit ;;
  esac
  # An agent that is the pane's root process takes the pane with it when it exits
  root_pid=$(pane_var pane_pid) || pane_gone
  root_command=$(ps -o comm= -p "$root_pid" 2>/dev/null | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  root_command=${root_command##*/}
  if ! is_shell "$root_command"; then
    echo "REFUSED pane=$PANE $old is the pane's root process ('${root_command:-unknown}'), so exiting it would close the pane; start the agent from a shell in that pane"
    exit 4
  fi
  # A leftover draft in the input box would be submitted together with the exit command
  tmux send-keys -t "$PANE" C-u || pane_gone
  sleep 1
  printf '%s\n' "$exit_command" | "$SEND" --agent "$old" "$PANE" >/dev/null || {
    echo "EXIT_FAILED pane=$PANE could not send $exit_command to $old"
    exit 3
  }
  waited=0
  while :; do
    current=$(pane_var pane_current_command) || pane_gone
    is_shell "$current" && break
    if [ "$waited" -ge "$EXIT_WAIT" ]; then
      echo "EXIT_FAILED pane=$PANE $old did not exit within ${EXIT_WAIT}s, foreground is '$current'"
      exit 3
    fi
    sleep 1
    waited=$((waited + 1))
  done
else
  current=$(pane_var pane_current_command) || pane_gone
  if ! is_shell "$current"; then
    echo "REFUSED pane=$PANE runs '$current', which is neither Claude Code, Codex nor a known shell"
    exit 4
  fi
fi

if [ "$AGENT" = claude ]; then
  command_line="claude"
  [ -n "$MODEL" ] && command_line="$command_line --model '$MODEL'"
  [ -n "$EFFORT" ] && command_line="$command_line --effort $EFFORT"
else
  command_line="codex"
  # A repeated flag is an error for the Codex CLI, so it is added only when missing
  case " $EXTRA " in
    *" --no-alt-screen "*) ;;
    *) command_line="$command_line --no-alt-screen" ;;
  esac
  [ -n "$MODEL" ] && command_line="$command_line -m '$MODEL'"
  [ -n "$EFFORT" ] && command_line="$command_line -c 'model_reasoning_effort=\"$EFFORT\"'"
fi
[ -n "$EXTRA" ] && command_line="$command_line $EXTRA"

# C-c cancels a pending continuation prompt (an unclosed quote or a trailing backslash),
# which C-u alone would not; C-u then clears whatever is left on the input line
tmux send-keys -t "$PANE" C-c || pane_gone
sleep 1
tmux send-keys -t "$PANE" C-u || pane_gone
tmux send-keys -t "$PANE" -l -- "$command_line" || pane_gone
# Enter goes out as its own call, a moment after the text, as with every prompt
sleep 1
tmux send-keys -t "$PANE" Enter || pane_gone

waited=0
while :; do
  "$SEND" --agent "$AGENT" --check "$PANE" >/dev/null 2>&1
  case $? in
    0)
      echo "STARTED pane=$PANE agent=$AGENT command=$command_line"
      exit 0
      ;;
    3) pane_gone ;;
  esac
  if [ "$waited" -ge "$START_WAIT" ]; then
    current=$(pane_var pane_current_command) || pane_gone
    echo "START_FAILED pane=$PANE foreground is '$current' after ${START_WAIT}s, command=$command_line"
    exit 3
  fi
  sleep 1
  waited=$((waited + 1))
done
