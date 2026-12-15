#!/bin/sh
# Validates the alex-tmux marketplace and the two-agents-review plugin: manifests,
# name and version parity, plugin settings, skill frontmatter, helper scripts, and
# ASCII-only content.
# Exit 1 on any failure.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLUGIN="$ROOT/plugins/two-agents-review"
MP="$ROOT/.claude-plugin/marketplace.json"
PJ="$PLUGIN/.claude-plugin/plugin.json"
SKILLS="two-agents-review two-agents-review-config"
FAIL=0

fail() {
  echo "FAIL: $1" >&2
  FAIL=1
}

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }
git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
  { echo "FAIL: $ROOT is not a git work tree (needed for the file list)" >&2; exit 1; }

# --- JSON manifests parse ---
for f in "$MP" "$PJ"; do
  [ -f "$f" ] || { fail "missing manifest: $f"; continue; }
  jq -e . "$f" >/dev/null 2>&1 || fail "invalid JSON: $f"
done

# --- Names ---
[ "$(jq -r .name "$MP" 2>/dev/null)" = "alex-tmux" ] || fail "marketplace name must be alex-tmux"
PLUGIN_NAME=$(jq -r .name "$PJ" 2>/dev/null)
[ "$PLUGIN_NAME" = "two-agents-review" ] || fail "plugin name must be two-agents-review, got '$PLUGIN_NAME'"
jq -e '.plugins | length == 1' "$MP" >/dev/null 2>&1 || fail "marketplace must list exactly one plugin"
[ "$(jq -r '.plugins[0].name' "$MP" 2>/dev/null)" = "$PLUGIN_NAME" ] || fail "marketplace entry name differs from plugin.json name"

# --- Versions: the marketplace version tracks the single plugin it ships ---
V_PLUGIN=$(jq -r .version "$PJ" 2>/dev/null)
V_MARKET=$(jq -r '.version // .metadata.version // "unset"' "$MP" 2>/dev/null)
[ "$V_MARKET" = "$V_PLUGIN" ] || fail "marketplace version '$V_MARKET' != plugin version '$V_PLUGIN'"
# A version inside the marketplace entry is silently shadowed by plugin.json
jq -e '[.plugins[] | select(has("version"))] | length == 0' "$MP" >/dev/null 2>&1 ||
  fail "marketplace plugin entry declares 'version' (plugin.json always wins; drop it)"

# --- Source path and description parity ---
# The checks below inspect this exact directory, so the marketplace must point to it
SRC=$(jq -r '.plugins[0].source' "$MP" 2>/dev/null)
[ "$SRC" = "./plugins/two-agents-review" ] || fail "marketplace source must be ./plugins/two-agents-review, got '$SRC'"
[ "$(jq -r '.plugins[0].description // "unset"' "$MP")" = "$(jq -r .description "$PJ")" ] ||
  fail "marketplace entry description differs from plugin.json description"

# --- Plugin settings: every option needs a default, or the skill would see a raw
# placeholder, and must be documented and used where the users and the skill read it ---
if jq -e '.userConfig | type == "object"' "$PJ" >/dev/null 2>&1; then
  for key in $(jq -r '.userConfig | keys_unsorted[]' "$PJ"); do
    jq -e --arg k "$key" '.userConfig[$k] | has("default") and has("description")' "$PJ" >/dev/null 2>&1 ||
      fail "userConfig option '$key' needs both a default and a description"
    for doc in README.md AGENTS.md; do
      grep -q "\`$key\`" "$ROOT/$doc" 2>/dev/null || fail "userConfig option '$key' is not documented in $doc"
    done
    grep -qF "\${user_config.$key}" "$PLUGIN/skills/two-agents-review/SKILL.md" 2>/dev/null ||
      fail "userConfig option '$key' is not used in the two-agents-review skill"
    jq -e --arg k "$key" '.userConfig[$k] | (has("options") | not) or (.default as $d | .options | index([$d]) != null)' "$PJ" >/dev/null 2>&1 ||
      fail "userConfig option '$key' has a default that is not one of its options"
    # The skill falls back to its own table of built-in defaults, which must match plugin.json
    default=$(jq -r --arg k "$key" '.userConfig[$k].default | tostring' "$PJ")
    [ -n "$default" ] && cell="\`$default\`" || cell="empty"
    grep -qF "| \`$key\` | [\${user_config.$key}] | $cell" "$PLUGIN/skills/two-agents-review/SKILL.md" 2>/dev/null ||
      fail "userConfig option '$key': the skill's built-in default is not $cell"
  done
else
  fail "plugin.json has no userConfig object"
fi

# --- Skills: the expected set, each with a valid frontmatter ---
for dir in "$PLUGIN"/skills/*/; do
  name=$(basename "$dir")
  case " $SKILLS " in
    *" $name "*) ;;
    *) fail "unexpected skill directory: skills/$name" ;;
  esac
done
for name in $SKILLS; do
  skill="$PLUGIN/skills/$name/SKILL.md"
  [ -f "$skill" ] || { fail "missing skill: $skill"; continue; }
  fm=$(awk 'NR == 1 && $0 == "---" { infm = 1; next } infm && $0 == "---" { exit } infm { print }' "$skill")
  [ "$(printf '%s\n' "$fm" | awk -F': *' '/^name:/ { print $2; exit }')" = "$name" ] ||
    fail "skill frontmatter name must be $name"
  # The review skill may be invoked by agents through the Skill tool; the settings editor stays slash-command only
  if [ "$name" = "two-agents-review-config" ]; then
    printf '%s\n' "$fm" | grep -qx 'disable-model-invocation: true' ||
      fail "skill $name must keep disable-model-invocation: true (explicit invocation only)"
  elif printf '%s\n' "$fm" | grep -q '^disable-model-invocation:'; then
    fail "skill $name must not set disable-model-invocation (agents may invoke it by name)"
  fi
  # Block scalars (">" or "|") would hide the real text from the length check below
  if printf '%s\n' "$fm" | grep -Eq '^description:[[:space:]]*[>|]'; then
    fail "skill $name description must be a single-line value, not a YAML block scalar (> or |)"
  fi
  desc=$(printf '%s\n' "$fm" | awk '/^description:/ { sub(/^description: *"?/, ""); sub(/"$/, ""); print; exit }')
  [ -n "$desc" ] || fail "skill $name description is empty"
  [ "${#desc}" -le 1024 ] || fail "skill $name description is ${#desc} chars (limit 1024)"
done

# --- Helper scripts: syntax and executable bit (tracked mode 100755 when in git) ---
for helper in wait-for-sentinel.sh send-prompt.sh launch-worker.sh plugin-config.sh; do
  [ -f "$PLUGIN/scripts/$helper" ] || fail "missing helper: plugins/two-agents-review/scripts/$helper"
done
for s in "$PLUGIN"/scripts/*.sh "$ROOT"/scripts/*.sh; do
  [ -f "$s" ] || continue
  sh -n "$s" || fail "shell syntax error: $s"
  [ -x "$s" ] || fail "not executable: $s"
  if git -C "$ROOT" ls-files --error-unmatch "$s" >/dev/null 2>&1; then
    mode=$(git -C "$ROOT" ls-files -s "$s" | awk '{ print $1 }')
    [ "$mode" = "100755" ] || fail "tracked mode of $s is $mode, expected 100755"
  fi
done

# --- ASCII only in every text file of the repo (git-tracked or new, not ignored) ---
bad=$(git -C "$ROOT" ls-files --cached --others --exclude-standard 2>/dev/null |
  while IFS= read -r rel; do
    [ -f "$ROOT/$rel" ] || continue
    LC_ALL=C grep -q '[^[:print:][:space:]]' "$ROOT/$rel" && echo "$rel"
  done)
[ -z "$bad" ] || fail "non-ASCII or control characters in: $(echo "$bad" | tr '\n' ' ')"

if [ "$FAIL" -eq 0 ]; then
  echo "OK: all plugin validation checks passed (version $V_PLUGIN)"
else
  exit 1
fi
