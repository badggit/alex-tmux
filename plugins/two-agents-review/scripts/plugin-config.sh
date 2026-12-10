#!/bin/sh
# Show and change the two-agents-review settings that Claude Code keeps in the user
# settings file, so that nobody has to edit that JSON by hand.
#
# Usage:
#   plugin-config.sh show
#   plugin-config.sh set <key>=<value> [<key>=<value> ...]
#   plugin-config.sh reset [<key> ...]
#
# Keys, types, allowed values and defaults come from the userConfig block of the
# plugin's plugin.json. Values live in ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json
# under pluginConfigs["<plugin>@<marketplace>"].options, where Claude Code reads them.
#
# "set" checks every pair before it writes anything, so one invalid pair leaves the file
# untouched. An empty value removes the stored value, as Claude Code treats an empty
# value as "use the default". "reset" removes the stored values of the given keys, or of
# all keys when none is given; removed keys fall back to their defaults.
#
# Exit codes: 0 done, 3 settings file or jq problem, a settings symlink that cannot be
# resolved, or several enabled plugin ids and none of them the alex-tmux one (nothing
# written), 64 usage error or invalid value (nothing written).
set -u

DEFAULT_MARKETPLACE=alex-tmux
NL='
'

usage() {
  echo "usage: $0 show | set <key>=<value> ... | reset [<key> ...]" >&2
  [ -n "${1:-}" ] && echo "error: $1" >&2
  exit 64
}

file_error() {
  echo "error: $1" >&2
  exit 3
}

DIR=$(cd "$(dirname "$0")" && pwd)
MANIFEST="$DIR/../.claude-plugin/plugin.json"
CONFIG_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
SETTINGS="$CONFIG_DIR/settings.json"

command -v jq >/dev/null 2>&1 || file_error "jq is required but was not found on PATH"
[ -r "$MANIFEST" ] || file_error "cannot read $MANIFEST"
PLUGIN=$(jq -r '.name' "$MANIFEST") || file_error "cannot parse $MANIFEST"
KEYS=$(jq -r '.userConfig | keys_unsorted[]' "$MANIFEST") || file_error "no userConfig in $MANIFEST"

[ $# -ge 1 ] || usage
case "$1" in
  show | set | reset) ;;
  *) usage "unknown command '$1'" ;;
esac

if [ -s "$SETTINGS" ]; then
  jq -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1 ||
    file_error "$SETTINGS is not a valid JSON object; fix it first"
  CURRENT=$(cat "$SETTINGS") || file_error "cannot read $SETTINGS"
else
  CURRENT='{}'
fi

# The id is <plugin>@<marketplace>. The alex-tmux id is used when enabledPlugins marks it
# true, or, with a warning, when no two-agents-review@* id is enabled at all. Otherwise the one enabled
# two-agents-review@* id is used, so a plugin installed from a renamed or forked
# marketplace keeps its own id; a disabled or leftover alex-tmux entry never wins over it.
# Several enabled candidates without an enabled alex-tmux id are an error, because writing
# to the wrong one would look like it worked while the run still used the defaults.
PLUGIN_ID=$(printf '%s' "$CURRENT" | jq -r --arg p "$PLUGIN@" --arg d "$PLUGIN@$DEFAULT_MARKETPLACE" '
  [(.enabledPlugins // {}) | objects | to_entries[] | select(.value == true and (.key | startswith($p))) | .key] as $on
  | if ($on | any(. == $d)) then $d
    elif ($on | length) == 1 then $on[0]
    elif ($on | length) > 1 then "MULTIPLE " + ($on | join(", "))
    else "NONE" end') || file_error "cannot read the plugin entries in $SETTINGS"
case "$PLUGIN_ID" in
  "MULTIPLE "*)
    file_error "several enabled plugin ids match and none is $PLUGIN@$DEFAULT_MARKETPLACE: ${PLUGIN_ID#MULTIPLE }; disable all but one"
    ;;
  NONE)
    # Only the user settings file is read, so a fork enabled in project or local settings
    # is invisible here and its run would not see what is written under the alex-tmux id
    PLUGIN_ID="$PLUGIN@$DEFAULT_MARKETPLACE"
    echo "warning: no $PLUGIN@* plugin is enabled in $SETTINGS, so $PLUGIN_ID is used; a fork enabled only in project or local settings reads its options under its own id" >&2
    ;;
esac

# Prints one field of a key's schema; arrays are joined with "|" because option values
# may contain commas. A false default prints "false", not nothing.
schema() {
  jq -r --arg k "$1" --arg f "$2" '
    .userConfig[$k] | if has($f) then .[$f] | (if type == "array" then join("|") else tostring end) else empty end' "$MANIFEST"
}

is_key() {
  printf '%s\n' "$KEYS" | grep -qxF -- "$1"
}

trim() {
  printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

normalize() {
  n_key=$1
  n_value=$(trim "$2")
  if [ "$(schema "$n_key" type)" != string ] || [ -n "$(schema "$n_key" options)" ]; then
    n_value=$(printf '%s' "$n_value" | tr -d ' ' | tr '[:upper:]' '[:lower:]')
  fi
  case "$n_key" in
    reviewers) n_value=$(printf '%s' "$n_value" | tr -d ' ') ;;
    mode) [ "$n_value" = "fix,review" ] && n_value="review,fix" ;;
    *_model)
      # launch-worker.sh only recognizes the lowercase keyword
      if [ "$(printf '%s' "$n_value" | tr '[:upper:]' '[:lower:]')" = default ]; then
        n_value=default
      fi
      ;;
  esac
  printf '%s' "$n_value"
}

# Shared with launch-worker.sh: keep both copies of this function identical.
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

# Sets VALUE_JSON to the value as JSON (null means "remove the stored value"), or sets
# ERROR and returns 1. Values are expected to be normalized already.
check_value() {
  c_key=$1
  c_value=$2
  c_type=$(schema "$c_key" type)
  c_options=$(schema "$c_key" options)
  case "$c_value" in
    *"$NL"*) ERROR="$c_key must be a single line"; return 1 ;;
  esac
  if [ -z "$c_value" ]; then
    VALUE_JSON=null
    return 0
  fi
  case "$c_type" in
    number)
      case "$c_value" in
        '' | *[!0-9]*) ERROR="$c_key must be a whole number"; return 1 ;;
      esac
      # Leading zeros would make shell arithmetic read the number as octal
      c_value=$(printf '%s' "$c_value" | sed 's/^0*//')
      [ -n "$c_value" ] || c_value=0
      [ ${#c_value} -le 6 ] || { ERROR="$c_key is out of range"; return 1; }
      c_min=$(schema "$c_key" min)
      c_max=$(schema "$c_key" max)
      if { [ -n "$c_min" ] && [ "$c_value" -lt "$c_min" ]; } || { [ -n "$c_max" ] && [ "$c_value" -gt "$c_max" ]; }; then
        ERROR="$c_key must be between ${c_min:-0} and ${c_max:-any}"
        return 1
      fi
      VALUE_JSON=$c_value
      return 0
      ;;
    boolean)
      case "$c_value" in
        true | false) VALUE_JSON=$c_value; return 0 ;;
        *) ERROR="$c_key must be true or false"; return 1 ;;
      esac
      ;;
  esac
  if [ -n "$c_options" ]; then
    if [ "$c_key" = mode ] && [ "$c_value" = fix ]; then
      ERROR="mode cannot be fix alone, fixes need a review first; use review,fix or review"
      return 1
    fi
    if ! printf '%s\n' "$c_options" | tr '|' '\n' | grep -qxF -- "$c_value"; then
      ERROR="$c_key must be one of: $(printf '%s' "$c_options" | sed 's/|/ | /g')"
      return 1
    fi
  else
    case "$c_key" in
      reviewers)
        if [ -n "$c_value" ] && ! printf '%s' "$c_value" | LC_ALL=C grep -qE '^[A-Za-z0-9_:.-]+(,[A-Za-z0-9_:.-]+)*$'; then
          ERROR="reviewers must be a comma-separated list of names such as code-review,codex"
          return 1
        fi
        ;;
      *_model)
        # Same character set as launch-worker.sh accepts for a model
        if printf '%s' "$c_value" | LC_ALL=C grep -q '[^][A-Za-z0-9._:@/-]'; then
          ERROR="$c_key may only contain letters, digits and . _ : @ / - [ ]"
          return 1
        fi
        ;;
      *_args)
        # The flags are typed into a shell by launch-worker.sh, which applies the same check
        if ! c_reason=$(check_shell_args "$c_value"); then
          ERROR="$c_key $c_reason"
          return 1
        fi
        ;;
    esac
  fi
  VALUE_JSON=$(jq -n --arg v "$c_value" '$v')
}

describe() {
  d_type=$(schema "$1" type)
  d_options=$(schema "$1" options)
  if [ "$d_type" = number ]; then
    echo "number $(schema "$1" min)-$(schema "$1" max)"
  elif [ "$d_type" = boolean ]; then
    echo "true | false"
  elif [ -n "$d_options" ]; then
    echo "one of: $(printf '%s' "$d_options" | sed 's/|/ | /g')"
  else
    echo "text"
  fi
}

show() {
  echo "settings: $SETTINGS"
  echo "plugin: $PLUGIN_ID"
  for key in $KEYS; do
    default=$(schema "$key" default)
    shown_default=${default:-(empty)}
    stored=$(printf '%s' "$CURRENT" | jq -r --arg id "$PLUGIN_ID" --arg k "$key" '
      .pluginConfigs[$id].options | if type == "object" and has($k) then .[$k] | (if type == "string" then "s:" + . elif type == "number" or type == "boolean" then "s:" + tostring else "x:" + tojson end) else empty end' 2>/dev/null)
    case "$stored" in
      "")
        printf '%s=%s\t[default]\t%s\n' "$key" "$default" "$(describe "$key")"
        ;;
      s:)
        printf '%s=\t[set, empty: the default %s applies]\t%s\n' "$key" "$shown_default" "$(describe "$key")"
        ;;
      s:*)
        value=${stored#s:}
        # /config and "claude plugin configure" store values as typed, while the run
        # reads them the way set would store them
        normalized=$(normalize "$key" "$value")
        if [ "$normalized" != "$value" ] && check_value "$key" "$normalized"; then
          printf '%s=%s\t[set, normalized: %s]\t%s\n' "$key" "$value" "$normalized" "$(describe "$key")"
        elif check_value "$key" "$value"; then
          printf '%s=%s\t[set]\t%s\n' "$key" "$value" "$(describe "$key")"
        else
          printf '%s=%s\t[set, invalid: %s; the default %s applies]\t%s\n' "$key" "$value" "$ERROR" "$shown_default" "$(describe "$key")"
        fi
        ;;
      *)
        printf '%s=%s\t[set, invalid: not a text, number or boolean; the default %s applies]\t%s\n' "$key" "${stored#x:}" "$shown_default" "$(describe "$key")"
        ;;
    esac
  done
  printf '%s' "$CURRENT" | jq -r --arg id "$PLUGIN_ID" '.pluginConfigs[$id].options | if type == "object" then keys[] else empty end' 2>/dev/null |
    grep -vxF -e "$KEYS" | sed 's/^/unknown stored key, ignored: /'
  return 0
}

# Fallback for systems without readlink -f (older macOS): follows a symlink chain with
# plain readlink. A loop or an overlong chain fails, so the link is never replaced by a file.
resolve_link() {
  l_path=$1
  l_hops=0
  while [ -L "$l_path" ]; do
    l_hops=$((l_hops + 1))
    [ "$l_hops" -le 40 ] || return 1
    l_next=$(readlink "$l_path" 2>/dev/null) || return 1
    [ -n "$l_next" ] || return 1
    case "$l_next" in
      /*) l_path=$l_next ;;
      *) l_path="$(dirname "$l_path")/$l_next" ;;
    esac
  done
  printf '%s\n' "$l_path"
}

write_settings() {
  w_new=$(printf '%s' "$CURRENT" | jq --arg id "$PLUGIN_ID" --argjson set "$UPDATES" --argjson unset "$REMOVALS" '
    .pluginConfigs[$id].options = (((.pluginConfigs[$id].options // {}) | delpaths([$unset[] | [.]])) + $set)
    | if .pluginConfigs[$id].options == {} then del(.pluginConfigs[$id].options) else . end
    | if .pluginConfigs[$id] == {} then del(.pluginConfigs[$id]) else . end
    | if .pluginConfigs == {} then del(.pluginConfigs) else . end') ||
    file_error "could not update the settings; $SETTINGS is unchanged"
  mkdir -p "$CONFIG_DIR" || file_error "cannot create $CONFIG_DIR"
  # The new file replaces the real target with a rename, so readers never see a half-written
  # file and a symlink at the settings path stays in place
  w_target=$(readlink -f "$SETTINGS" 2>/dev/null) || w_target=""
  [ -n "$w_target" ] || w_target=$(resolve_link "$SETTINGS") ||
    file_error "cannot resolve the symlink $SETTINGS; it is unchanged"
  w_dir=$(dirname "$w_target")
  w_tmp=$(mktemp "$w_dir/.settings.json.XXXXXX") || file_error "cannot create a temporary file in $w_dir; $SETTINGS is unchanged"
  if ! printf '%s\n' "$w_new" >"$w_tmp" || ! jq -e 'type == "object"' "$w_tmp" >/dev/null 2>&1; then
    rm -f "$w_tmp"
    file_error "could not write the new settings; $SETTINGS is unchanged"
  fi
  # mktemp creates the file with mode 600, which is kept only for a new settings file
  if [ -e "$w_target" ]; then
    w_mode=$(stat -c %a "$w_target" 2>/dev/null || stat -f %Lp "$w_target" 2>/dev/null) || w_mode=""
    if [ -z "$w_mode" ] || ! chmod "$w_mode" "$w_tmp"; then
      rm -f "$w_tmp"
      file_error "cannot copy the permissions of $w_target; $SETTINGS is unchanged"
    fi
  fi
  if ! mv -f "$w_tmp" "$w_target"; then
    file_error "could not write $SETTINGS; the new settings are kept in $w_tmp"
  fi
}

command=$1
shift
UPDATES='{}'
REMOVALS='[]'

case "$command" in
  show)
    [ $# -eq 0 ] || usage "show takes no arguments"
    show
    ;;
  set)
    [ $# -ge 1 ] || usage "set needs at least one <key>=<value>"
    for pair in "$@"; do
      case "$pair" in
        *=*) ;;
        *) usage "expected <key>=<value>, got '$pair'" ;;
      esac
      key=${pair%%=*}
      raw=${pair#*=}
      is_key "$key" || usage "unknown setting '$key'; known: $(printf '%s' "$KEYS" | tr '\n' ' ')"
      case "$raw" in
        *"$NL"*) usage "$key must be a single line" ;;
      esac
      value=$(normalize "$key" "$raw")
      check_value "$key" "$value" || usage "$ERROR"
      if [ "$VALUE_JSON" = null ]; then
        UPDATES=$(printf '%s' "$UPDATES" | jq -c --arg k "$key" 'del(.[$k])')
        REMOVALS=$(printf '%s' "$REMOVALS" | jq -c --arg k "$key" '. - [$k] + [$k]')
      else
        UPDATES=$(printf '%s' "$UPDATES" | jq -c --arg k "$key" --argjson v "$VALUE_JSON" '.[$k] = $v')
        REMOVALS=$(printf '%s' "$REMOVALS" | jq -c --arg k "$key" '. - [$k]')
      fi
    done
    write_settings
    printf '%s' "$UPDATES" | jq -r 'to_entries[] | "SET \(.key)=\(.value)"'
    printf '%s' "$REMOVALS" | jq -r '.[] | "RESET \(.)"'
    echo "settings: $SETTINGS plugin: $PLUGIN_ID"
    ;;
  reset)
    if [ $# -eq 0 ]; then
      REMOVALS=$(printf '%s' "$CURRENT" | jq -c --arg id "$PLUGIN_ID" '.pluginConfigs[$id].options | if type == "object" then keys else [] end')
    else
      for key in "$@"; do
        is_key "$key" || usage "unknown setting '$key'; known: $(printf '%s' "$KEYS" | tr '\n' ' ')"
        REMOVALS=$(printf '%s' "$REMOVALS" | jq -c --arg k "$key" '. - [$k] + [$k]')
      done
    fi
    write_settings
    printf '%s' "$REMOVALS" | jq -r '.[] | "RESET \(.)"'
    echo "settings: $SETTINGS plugin: $PLUGIN_ID"
    ;;
  *)
    usage "unknown command '$command'"
    ;;
esac
