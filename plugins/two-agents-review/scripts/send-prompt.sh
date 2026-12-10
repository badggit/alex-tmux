#!/bin/sh
# Send a prompt to the worker pane: stdin as literal text, then Enter as a separate call.
#
# Usage: send-prompt.sh [--agent claude|codex] <pane-id> < prompt.txt
#        send-prompt.sh [--agent claude|codex] --enter <pane-id>   (Enter only, when a prompt was not submitted)
#        send-prompt.sh [--agent claude|codex] --check <pane-id>   (only verify the agent, send nothing)
#
# --agent names the agent that must be in the pane: claude (Claude Code, the default)
# or codex (Codex CLI).
#
# Newlines and tabs in stdin become spaces: a literal newline would submit a
# half-written prompt, and a Tab is a key press (autocomplete, mode toggle) in the TUI.
# Every other control byte (ESC, Ctrl-C, DEL, ...) is deleted, as the TUI would also
# take it as a key press that can cancel the input or interrupt the worker.
# Text whose first non-space character is "!" or "#" is refused: Claude Code reads
# it as bash mode or a memory note, and Codex reads "!" as a shell command.
#
# Types only into a pane whose foreground process is the requested agent, never into
# its own pane: in a shell, the Enter would execute the text as a command.
# Accepted for claude: "claude", "claude-code", a bare version number (digits and dots,
# at least one dot), or "node" when a process of the pane's foreground process group
# runs the Claude Code entry point. Accepted for codex: "codex", or "node" when a
# process of that group runs the @openai/codex package (see node_runs_agent).
# Anything else is refused.
#
# tmux rejects a command longer than about 16 KB ("command too long"), so the text
# goes out in chunks of at most CHUNK_BYTES, each its own send-keys call.
#
# Exit codes: 0 sent (or verified with --check), 3 pane not found or send failed,
# 4 refused target, 64 usage error
set -u

CHUNK_BYTES=4000

usage() {
  echo "usage: $0 [--agent claude|codex] [--enter | --check] <pane-id> < prompt.txt" >&2
  exit 64
}

ENTER_ONLY=0
CHECK_ONLY=0
AGENT=claude
while [ $# -gt 0 ]; do
  case "$1" in
    --enter) ENTER_ONLY=1; shift ;;
    --check) CHECK_ONLY=1; shift ;;
    --agent)
      [ $# -ge 2 ] || usage
      AGENT=$2
      shift 2
      ;;
    --agent=*) AGENT=${1#--agent=}; shift ;;
    -*) usage ;;
    *) break ;;
  esac
done
case "$AGENT" in
  claude | codex) ;;
  *) usage ;;
esac
PANE="${1:-}"
[ -n "$PANE" ] || usage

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

# A node foreground process alone is not proof of the agent (Gemini CLI, a REPL,
# a dev server). Only the pane's foreground process group is checked, so a background
# job of the pane shell cannot vouch for it, and only the agent's entry point counts:
# a bare "claude" or "codex" substring (claude-notes/, codex.log) does not.
node_runs_agent() {
  pane_pid=$(pane_var pane_pid) || pane_gone
  # tpgid is the foreground process group of the pane's terminal; -1 or 0 means none
  fg_group=$(ps -o tpgid= -p "$pane_pid" 2>/dev/null | tr -d ' ')
  case "$fg_group" in
    '' | *[!0-9]* | 0) return 1 ;;
  esac
  case "$AGENT" in
    claude) package="@anthropic-ai/claude-code" ;;
    *) package="@openai/codex" ;;
  esac
  # ps -A -ww -o pid=,pgid=,args= works the same on Linux (procps) and macOS (BSD ps);
  # -ww keeps BSD ps from cutting args to the terminal width.
  # Accepted per process: argv0 named after the agent, an argument containing the
  # agent's npm package name, or (Claude Code only) cli.js / claude.js under a
  # claude-code directory. A path ending in "/<agent>" right after a node argv0 (the
  # npm bin shim) is only a candidate: it is printed as "SHIM <path>" and must
  # resolve into the package.
  verdict=$(ps -A -ww -o pid=,pgid=,args= 2>/dev/null | awk -v grp="$fg_group" -v agent="$AGENT" -v pkg="$package" '
    $2 != grp { next }
    {
      for (i = 3; i <= NF; i++) {
        arg = $i
        base = arg
        sub(/.*\//, "", base)
        if (i == 3) argv0 = base
        if (i == 3 && base == agent) found = 1
        if (i == 4 && argv0 == "node" && substr(arg, length(arg) - length(agent)) == "/" agent) print "SHIM " arg
        if (index(arg, pkg) > 0) found = 1
        if (agent == "claude" && (base == "cli.js" || base == "claude.js") && arg ~ /claude-code\//) found = 1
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
        *"$package"*) exit 0 ;;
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
if [ "$AGENT" = claude ]; then
  case "$current" in
    claude | claude-code) ;;
    node) node_runs_agent || refused "runs 'node' without the Claude Code entry point in its foreground process group" ;;
    *) is_version "$current" || refused "runs '$current', not Claude Code" ;;
  esac
else
  case "$current" in
    codex) ;;
    node) node_runs_agent || refused "runs 'node' without the Codex package in its foreground process group" ;;
    *) refused "runs '$current', not Codex" ;;
  esac
fi

if [ "$CHECK_ONLY" -eq 1 ]; then
  echo "OK pane=$PANE agent=$AGENT"
  exit 0
fi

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
      echo "usage: text starts with '!' or '#', which the agent treats as a shell command or a memory note" >&2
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
