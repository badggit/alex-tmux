#!/bin/sh
# Start, or restart, the worker agent in a tmux pane with the requested model and effort.
#
# Usage: launch-worker.sh <pane-id> <claude|codex> <model> <effort> [extra-args]
#
# A model or effort that is empty or "default" leaves that choice to the agent's own
# configuration. extra-args is appended to the launch command as written, so it is
# checked first: no shell metacharacters, quotes that close, and no unquoted glob,
# comment or zsh expansion characters. Codex always gets --no-alt-screen, unless the
# flags already carry it, because in the alternate screen the pane history holds only
# the last screen of its output.
#
# The pane counts as being at a shell prompt only when its root process is a known shell
# and that shell owns the terminal foreground; a script or program run from the shell,
# even one named bash or sh, does not count. If the pane runs Claude Code or Codex, the
# agent must have been started directly from the pane's interactive shell: an agent that
# is the pane's root process, or one in a pane created with a start command (its "sh -c"
# root exits together with the agent), is refused, because exiting it would close the
# pane. So is an agent started from a nested shell (bash inside zsh, poetry shell, nix
# develop), because after it exits the nested shell, not the pane's shell, would own the
# foreground; nothing is sent to the pane in that case.
# The current line of the agent's input box is cleared with C-u, the agent is asked to
# exit (/exit or /quit), and the script waits for the pane's shell to own the foreground
# again. Then it cancels any pending shell input with C-c and C-u, types the launch
# command and, as a separate call, Enter, and waits until the requested agent is the
# pane's foreground process. The only text it ever types into a shell is the launch
# command it built.
#
# Launch commands:
#   claude [--model '<model>'] [--effort <effort>] [extra-args]
#   codex --no-alt-screen [-m '<model>'] [-c 'model_reasoning_effort="<effort>"'] [extra-args]
#
# Exit codes (one status line is printed on stdout):
#   0  STARTED: the requested agent runs in the pane
#   3  PANE_GONE, EXIT_FAILED (the old agent did not exit) or START_FAILED (the new
#      agent did not come up, for example "command not found" or a bad flag; reported
#      as soon as the shell owns the foreground again after a short grace period)
#   4  REFUSED: the supervisor's own pane, a foreground process that is neither a
#      supported agent nor the pane's shell prompt (for example a running script), a
#      pane whose root process is not a known shell (an agent started with "tmux
#      split-window claude" or "exec claude", or a wrapper program), an agent started
#      from a nested shell rather than directly from the pane's shell, or a pane created
#      with a start command other than a shell with -l, -i, --login or --interactive (for
#      example "tmux split-window 'cd repo && claude'" or "bash -c ...")
#   64 usage error, including an invalid model, effort or extra-args value
set -u

EXIT_WAIT=30
START_WAIT=60
# The new agent must still run after this many seconds to count as started; before
# that, a shell at its prompt may only mean the agent has not taken over yet
START_GRACE=5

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
# Per-run overrides reach this script as typed, so the case is not trusted
EFFORT=$(printf '%s' "$EFFORT" | tr '[:upper:]' '[:lower:]')
[ "$EFFORT" = default ] && EFFORT=""
# An effort the agent rejects would otherwise only show up as START_FAILED
if [ -n "$EFFORT" ]; then
  if [ "$AGENT" = claude ]; then
    case "$EFFORT" in
      low | medium | high | xhigh | max) ;;
      *) usage "effort '$EFFORT' for claude must be default, low, medium, high, xhigh or max" ;;
    esac
  else
    case "$EFFORT" in
      minimal | low | medium | high | xhigh) ;;
      *) usage "effort '$EFFORT' for codex must be default, minimal, low, medium, high or xhigh" ;;
    esac
  fi
fi

# Shared with plugin-config.sh: keep both copies of this function identical.
# Prints why the flags cannot be typed into a shell as written and returns 1, or returns 0.
# Quotes are tracked in order, so an apostrophe inside double quotes is fine but an
# unclosed quote is not. Glob and comment characters must be quoted, or the shell would
# expand or cut them before the agent sees them. So must ^ (a glob character in zsh with
# EXTENDED_GLOB) and = at the start of a word (zsh expands =name to the path of a command).
check_shell_args() {
  if printf '%s' "$1" | LC_ALL=C grep -q '[;&|$`<>(){}\\![:cntrl:]]'; then
    echo "must not contain ; & | \$ \` < > ( ) { } \\ ! or control characters"
    return 1
  fi
  ARGS_TO_CHECK=$1 LC_ALL=C awk 'BEGIN {
    s = ENVIRON["ARGS_TO_CHECK"]
    q = ""
    word_start = 1
    n = length(s)
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (q != "") {
        if (c == q) q = ""
        continue
      }
      if (c == " " || c == "\t") {
        word_start = 1
        continue
      }
      if (c == "\"" || c == "\047") {
        q = c
        word_start = 0
        continue
      }
      if (index("*?[]~#^", c) > 0) {
        print "has an unquoted " c "; put it inside quotes"
        exit 1
      }
      if (c == "=" && word_start) {
        print "has a word that starts with an unquoted =; put the = inside quotes"
        exit 1
      }
      word_start = 0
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

# check_shell_args has already made sure every quote is closed and there are no backslashes,
# so removing the quote characters gives the words the shell will pass on
has_no_alt_screen() {
  ARGS_TO_SPLIT=$1 LC_ALL=C awk 'BEGIN {
    s = ENVIRON["ARGS_TO_SPLIT"] " "
    q = ""
    w = ""
    in_word = 0
    n = length(s)
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (q != "") {
        if (c == q) q = ""
        else w = w c
        continue
      }
      if (c == " " || c == "\t") {
        if (in_word && (w == "--no-alt-screen" || index(w, "--no-alt-screen=") == 1)) exit 0
        w = ""
        in_word = 0
        continue
      }
      in_word = 1
      if (c == "\"" || c == "\047") q = c
      else w = w c
    }
    exit 1
  }'
}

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

root_command() {
  r_pid=$(pane_var pane_pid) || pane_gone
  r_command=$(ps -o comm= -p "$r_pid" 2>/dev/null | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  printf '%s\n' "${r_command##*/}"
}

# True when the pane's root shell owns the terminal foreground, that is, it shows its own
# prompt. A script started from that shell runs in its own process group, so it fails
# this test even when it is named bash or sh, while pane_current_command would pass it.
shell_at_prompt() {
  s_pid=$(pane_var pane_pid) || pane_gone
  is_shell "$(root_command)" || return 1
  s_group=$(ps -o tpgid= -p "$s_pid" 2>/dev/null | tr -d ' ')
  [ "$s_group" = "$s_pid" ]
}

tmux capture-pane -p -t "$PANE" >/dev/null 2>&1 || pane_gone
target_id=$(pane_var pane_id) || pane_gone
if [ -n "${TMUX_PANE:-}" ] && [ "$target_id" = "$TMUX_PANE" ]; then
  echo "REFUSED pane=$PANE is the supervisor's own pane"
  exit 4
fi

# A pane created with a command ("tmux split-window 'cd repo && claude'") has a
# non-interactive "sh -c" root without job control: it owns the foreground while its
# command runs, so shell_at_prompt cannot tell it from a prompt, and it exits, closing
# the pane, when that command ends. Only a shell name, alone or with login or interactive
# flags, is accepted as a start command.
start_command=$(tmux display-message -p -t "$PANE" '#{pane_start_command}' 2>/dev/null) || pane_gone
start_command=$(printf '%s' "$start_command" | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//; s/^[[:space:]]*//; s/[[:space:]]*$//')
start_ok=yes
if [ -n "$start_command" ]; then
  # A shell name with only login or interactive flags (zsh -l) still gives an interactive
  # shell that stays open; -c or any other word means a command that ends
  start_shell=${start_command%%[[:space:]]*}
  is_shell "${start_shell##*/}" || start_ok=no
  if printf '%s\n' "${start_command#"$start_shell"}" | tr -s ' \t' '\n' | grep -v '^$' |
    grep -qvxE -- '-l|-i|--login|--interactive'; then
    start_ok=no
  fi
fi
if [ "$start_ok" = no ]; then
  echo "REFUSED pane=$PANE was created with the command '$start_command', which is not a shell name with only -l, -i, --login or --interactive, so the pane may not hold an interactive shell and closes when that command ends; use a pane opened with a plain shell"
  exit 4
fi

if old=$(running_agent); then
  case "$old" in
    claude) exit_command=/exit ;;
    *) exit_command=/quit ;;
  esac
  # An agent that is the pane's root process takes the pane with it when it exits
  root=$(root_command)
  if ! is_shell "$root"; then
    echo "REFUSED pane=$PANE the pane's root process ('${root:-unknown}') is not a known shell, so the pane could not be used once $old exits (and if $old is the root, exiting it would close the pane); start $old from a plain shell in that pane"
    exit 4
  fi
  # After the exit only the root shell counts as back at its prompt, so an agent started
  # from a nested shell would leave the script waiting on a shell that never qualifies
  root_pid=$(pane_var pane_pid) || pane_gone
  agent_pid=$(ps -o tpgid= -p "$root_pid" 2>/dev/null | tr -d ' ')
  agent_parent=$(ps -o ppid= -p "${agent_pid:-0}" 2>/dev/null | tr -d ' ')
  if [ -z "$agent_parent" ] || [ "$agent_parent" != "$root_pid" ]; then
    echo "REFUSED pane=$PANE $old was not started directly from the pane's shell (it runs under a nested shell or another program, for example bash inside zsh, poetry shell or nix develop); exit $old and the nested shell, or start $old directly from the pane's shell"
    exit 4
  fi
  # Safety net only: C-u clears just the current line of the input box, so the supervisor
  # makes sure the box is empty before it calls this script
  tmux send-keys -t "$PANE" C-u || pane_gone
  sleep 1
  printf '%s\n' "$exit_command" | "$SEND" --agent "$old" "$PANE" >/dev/null || {
    echo "EXIT_FAILED pane=$PANE could not send $exit_command to $old"
    exit 3
  }
  waited=0
  while :; do
    shell_at_prompt && break
    if [ "$waited" -ge "$EXIT_WAIT" ]; then
      current=$(pane_var pane_current_command) || pane_gone
      echo "EXIT_FAILED pane=$PANE the pane's shell did not get the foreground back within ${EXIT_WAIT}s after $exit_command, foreground is '$current'"
      exit 3
    fi
    sleep 1
    waited=$((waited + 1))
  done
elif ! shell_at_prompt; then
  current=$(pane_var pane_current_command) || pane_gone
  echo "REFUSED pane=$PANE runs '$current', which is neither Claude Code, Codex nor the pane's shell at its prompt (for example a running script or program)"
  exit 4
fi

if [ "$AGENT" = claude ]; then
  command_line="claude"
  [ -n "$MODEL" ] && command_line="$command_line --model '$MODEL'"
  [ -n "$EFFORT" ] && command_line="$command_line --effort $EFFORT"
else
  command_line="codex"
  # A repeated flag is an error for the Codex CLI, so it is added only when the flags do
  # not already carry it as a word of its own: bare, quoted or with a value
  # (--no-alt-screen=true). The flags are split into words the way the shell would, so the
  # text inside a quoted value of another flag does not count.
  if ! has_no_alt_screen "$EXTRA"; then
    command_line="$command_line --no-alt-screen"
  fi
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
      # An agent that rejects a flag is in the foreground for a moment before it exits,
      # so it counts as started only once it is still there after the grace period
      if [ "$waited" -ge "$START_GRACE" ]; then
        echo "STARTED pane=$PANE agent=$AGENT command=$command_line"
        exit 0
      fi
      ;;
    3) pane_gone ;;
  esac
  # An agent that fails at once (bad flag, command not found) hands the terminal back
  # to the shell within a second, so there is no point in waiting the full START_WAIT
  if [ "$waited" -ge "$START_GRACE" ] && shell_at_prompt; then
    echo "START_FAILED pane=$PANE the shell is back in the foreground after ${waited}s, so $AGENT exited at once; command=$command_line"
    exit 3
  fi
  if [ "$waited" -ge "$START_WAIT" ]; then
    current=$(pane_var pane_current_command) || pane_gone
    echo "START_FAILED pane=$PANE foreground is '$current' after ${START_WAIT}s, command=$command_line"
    exit 3
  fi
  sleep 1
  waited=$((waited + 1))
done
