---
name: two-agents-review-config
description: "Step-by-step editor for the settings of the two-agents-review plugin, which apply to every repository: review cycles, mode (review and fix, or review only), commit policy, AI attribution, wiki handling, reviewers, /code-review effort, worker agent (Claude Code or Codex), worker restart, and the model, effort and extra flags of each agent. Shows the current values, asks about them group by group, and saves the answers to the Claude Code user settings through the bundled plugin-config.sh. Arguments: show, reset [key ...], or key=value pairs to set directly. Run only on an explicit /two-agents-review-config invocation, never from a natural-language request."
argument-hint: "[show | reset [key ...] | key=value ...]"
disable-model-invocation: true
allowed-tools: Bash("${CLAUDE_PLUGIN_ROOT}/scripts/plugin-config.sh" *), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/plugin-config.sh *), AskUserQuestion
---

# Two-Agents Review Settings

Arguments given by the user: `$ARGUMENTS`

This skill edits the settings that `/two-agents-review` reads. Claude Code keeps them in the user settings file (`~/.claude/settings.json`, or the one under `CLAUDE_CONFIG_DIR`) under `pluginConfigs`, so they apply to every repository. Read and change them ONLY through the bundled script `"${CLAUDE_PLUGIN_ROOT}/scripts/plugin-config.sh"` (CONFIG below); never edit the settings file yourself. Run every CONFIG call as its own Bash call, exactly as shown, with every `key=value` pair in single quotes; a pair whose value contains a single quote goes in double quotes instead.

Talk to the user in their language. Keep setting names (`commit_policy`, ...) and values as they are.

## The settings

| Setting | Meaning | Values |
|---|---|---|
| `default_cycles` | review cycles per run | 1 to 5 |
| `mode` | `review,fix`: review, then fix, every cycle; `review`: review only, with a final report of proposed fixes | `review,fix`, `review` |
| `commit_policy` | after each fix | `commit-and-push`, `commit`, `none` |
| `keep_ai_attribution` | `false`: no "Generated with Claude Code" line or AI co-author trailer anywhere | `true`, `false` |
| `wiki_last_only` | review the project wiki only in the last cycle | `true`, `false` |
| `reviewers` | comma-separated reviewers run in parallel: skill or agent names (only installed ones run), `claude` (separate Claude Code CLI), `codex` (separate Codex CLI); if none can run, two general review sub-agents | names |
| `code_review_effort` | effort level for the `code-review` skill | `low`, `medium`, `high`, `xhigh`, `max` |
| `worker_agent` | the agent in the worker pane | `claude`, `codex` |
| `restart_worker` | restart the worker with the model, effort and flags below at the start of a run | `true`, `false` |
| `claude_model` | model for a Claude Code worker | a model alias or name, or `default` for Claude Code's own default |
| `claude_effort` | effort for a Claude Code worker | `default`, `low`, `medium`, `high`, `xhigh`, `max` |
| `claude_args` | extra flags for a Claude Code worker, e.g. `--permission-mode auto` | flags |
| `codex_model` | model for a Codex worker | a model name, or `default` for Codex's own default |
| `codex_effort` | reasoning effort for a Codex worker | `default`, `minimal`, `low`, `medium`, `high`, `xhigh` |
| `codex_args` | extra flags for a Codex worker; `--no-alt-screen` is always added | flags |

CONFIG checks every value. Model names may only contain letters, digits and `. _ : @ / - [ ]`; flags must not contain `; & | $ < > ( ) { } \ !`, a backtick or a control character, every quote must be closed, and `* ? [ ] ~ # ^`, and an `=` at the start of a word, must be inside quotes (an apostrophe inside double quotes is fine), because the flags end up on a shell command line.

## Step 1 - Read the current values

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/plugin-config.sh" show
```

It prints `settings: <path>` and `plugin: <id>`, then one line per setting: `key=value`, a tab, the source (`[default]`, `[set]`, or `[set, invalid: ...]` when a stored value is broken and the default applies), a tab, the allowed values. Exit `3` means jq is missing, the settings file is not valid JSON, or several enabled `two-agents-review@...` plugin ids match and none is `two-agents-review@alex-tmux`: show the error to the user and STOP; do not try to repair the file. A `warning:` line on stderr means no `two-agents-review@...` plugin is enabled in the user settings file, so the `two-agents-review@alex-tmux` id is used: pass the warning on to the user and go on.

## Step 2 - Act on the arguments

- `show`: print the settings as a compact table (setting, value, default or set) and stop.
- `reset`: run `"${CLAUDE_PLUGIN_ROOT}/scripts/plugin-config.sh" reset`, which returns every setting to its default. `reset <key> ...`: the same for the named settings only, each key as its own argument. Then go to Step 5.
- One or more `key=value` pairs: run `"${CLAUDE_PLUGIN_ROOT}/scripts/plugin-config.sh" set 'key=value' ...` with all pairs at once. On exit `64`, show the error and ask for a corrected value. Then go to Step 5.
- No arguments: Step 3.

## Step 3 - Ask, group by group

First show the current values as a compact table. Then ask with AskUserQuestion, one call per group, one question per setting (at most 4 per call). In every question:

- The first option keeps the current value: label `Keep <value>` (`Keep empty` for an empty value), marked as recommended.
- The other options are useful alternatives that differ from the current value; leave out the current value. AskUserQuestion takes 2 to 4 options and adds "Other" for free text by itself, so values that do not fit (a model name, a reviewer list, flags, `xhigh`) come through "Other".
- The question names the setting and says in a few words what it changes.

Groups:

1. **Run**: `default_cycles` (e.g. 1, 3, 5), `mode` (`review,fix`, `review`), `commit_policy` (`commit-and-push`, `commit`, `none`), `wiki_last_only`.
2. **Review**: `reviewers` (e.g. the default list `code-review,feature-dev:code-reviewer,alex-loop:code-reviewer`, `code-review,codex`, `code-review`), `code_review_effort`, `keep_ai_attribution` (remove the attribution, or keep it).
3. **Worker**: `worker_agent`, `restart_worker`.
4. **Agent**: the model, effort and flags of the agent chosen in group 3. For Claude Code, e.g. models `opus`, `sonnet` or `default`, flags empty or `--permission-mode auto`. For Codex, e.g. model `default` or a name through "Other", flags empty or `-s workspace-write -c sandbox_workspace_write.network_access=true` (for a Codex sandbox that blocks network access, which `git push` and the CLI reviewers need). Then ask one yes/no question whether to set up the other agent too, and if yes, ask the same three questions for it.

If the user cancels a question, keep that setting and move on. Do not ask anything outside these settings.

## Step 4 - Save

List the changes as `setting: old -> new`. If nothing changed, say so and stop. Otherwise save them in one call:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/plugin-config.sh" set 'mode=review' 'commit_policy=commit' 'claude_args=--permission-mode auto'
```

An empty value, written as `'key='`, removes the stored value, so the default applies; Claude Code treats an empty value the same way. To use an agent's own default model or effort, set `default`, not an empty value. CONFIG writes nothing if any pair is invalid: on exit `64`, show its error, ask again for that setting only, and save again. On exit `3`, show the error and stop.

## Step 5 - Confirm

Run `show` again and give the user the final table, the settings file path and the plugin id it printed. Tell them:

- The next `/two-agents-review` run uses these values. If a run in an already open session still shows the old ones, run `/reload-plugins` or start a new session.
- A `key=value` override in a `/two-agents-review` call, or a plain request such as "only review" or "do not push", still wins for that one run.
- The same settings appear in `/config` under the plugin's options.
