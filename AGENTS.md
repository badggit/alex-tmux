# AGENTS.md

Instructions for agents working in this repository and for people who edit it by hand. `CLAUDE.md` imports this file.

## What this repository is

A Claude Code plugin marketplace named `alex-tmux` that ships one plugin, `two-agents-review`.

The plugin packages two skills:

- `two-agents-review` turns the current Claude Code session into a review supervisor that drives a second agent, Claude Code or Codex, running in another tmux pane (the "ReviewAgent" or worker).
- `two-agents-review-config` edits the plugin's settings step by step.

Each run of `/two-agents-review`:

1. resolves the settings (invocation overrides, then the stored plugin settings, then built-in defaults) and verifies the worker pane;
2. restarts the worker in its pane with the configured agent, model, effort and flags (`launch-worker.sh`), unless `restart_worker` is off;
3. each cycle sends `/clear`, then asks the worker to run the configured reviewers in parallel and merge their reports into one prioritized list, ending with the `--- REVIEW IS READY ---` sentinel followed by a one-time phase token;
4. critically analyzes every finding (fix, verify first, or reject as a false positive with a reason);
5. in `review,fix` mode sends a fix request; the worker lints, tests, commits and pushes per the commit policy, and ends with `--- FIXING IS READY ---` plus a phase token; in `review` mode it only records the triaged findings;
6. repeats for N cycles (default 3, max 5) and finishes with a `--- DONE ---` summary, or with a report of all proposed fixes in `review` mode.

The supervisor never reads the code under review itself. It talks to the worker only through the bundled `send-prompt.sh` (literal text, then Enter as a separate `tmux send-keys` call), `launch-worker.sh` (the only script that types into a shell, and only the launch command it builds) and `tmux capture-pane`, and waits with the bundled `wait-for-sentinel.sh` run in the background. The assembled marker (sentinel + token) is never sent to the pane, so the echoed prompt cannot look like a finished phase.

`two-agents-review` runs on the slash command or when the user, another skill or an agent explicitly asks to run it by name through the Skill tool, so it has no `disable-model-invocation`; it must never self-trigger from a generic review request. `two-agents-review-config` changes settings for every repository and stays slash-command only (`disable-model-invocation: true`).

## Layout

```
.claude-plugin/marketplace.json                 marketplace manifest (name: alex-tmux)
plugins/two-agents-review/
  .claude-plugin/plugin.json                    plugin manifest (name: two-agents-review), userConfig settings
  skills/two-agents-review/SKILL.md             the review supervisor skill
  skills/two-agents-review-config/SKILL.md      the settings skill
  scripts/send-prompt.sh                        types a prompt into the worker pane, Enter separately
  scripts/wait-for-sentinel.sh                  waits for the marker line, idle pane, or deadline
  scripts/launch-worker.sh                      exits the agent in the pane and starts the worker agent
  scripts/plugin-config.sh                      shows and writes the plugin settings
scripts/validate-plugin.sh                      local and CI checks
.github/workflows/validate.yml                  runs the validation script and shellcheck
README.md                                       install, usage and settings for users
AGENTS.md                                       this file
CLAUDE.md                                       imports AGENTS.md
```

The plugin directory stays separate from the marketplace root; the marketplace entry points to `./plugins/two-agents-review`.

## Install and use

Install inside Claude Code:

```
/plugin marketplace add badggit/alex-tmux
/plugin install two-agents-review@alex-tmux
```

Or from a terminal: `claude plugin marketplace add badggit/alex-tmux`, then `claude plugin install two-agents-review@alex-tmux`. Update with `claude plugin marketplace update alex-tmux` and `claude plugin update two-agents-review@alex-tmux`.

Local test from a checkout without installing:

```
claude --plugin-dir ./plugins/two-agents-review
```

Use:

```
/two-agents-review-config
/two-agents-review <pane-id> [target] [cycles] [key=value ...]
```

The worker pane must show a shell or an idle Claude Code or Codex prompt, in the repository to review, at least 80 columns wide. `README.md` has the full usage, the per-run overrides and the notes on permissions and Codex dialogs.

## Settings

The settings are the `userConfig` options in `plugins/two-agents-review/.claude-plugin/plugin.json`. Claude Code stores the user's values in the user settings (`~/.claude/settings.json`) under `pluginConfigs["two-agents-review@alex-tmux"].options` and substitutes them into the skill as `${user_config.<key>}` when the skill loads. `/two-agents-review-config` writes them through `plugin-config.sh`; `/config` and `claude plugin configure two-agents-review@alex-tmux` edit the same values. An empty value means the default: Claude Code treats a cleared setting that way.

| Setting | Default | Meaning |
|---|---|---|
| `default_cycles` | `3` | review cycles per run, 1 to 5 |
| `mode` | `review,fix` | `review,fix` or `review` (review only, final report of proposed fixes) |
| `commit_policy` | `commit-and-push` | after each fix: `commit-and-push`, `commit` or `none` |
| `keep_ai_attribution` | `false` | `false` tells the worker to add no AI attribution anywhere |
| `wiki_last_only` | `true` | review the project wiki only in the last cycle |
| `reviewers` | `code-review,feature-dev:code-reviewer,alex-loop:code-reviewer` | parallel reviewers: skill or agent names (installed only), `claude`, `codex` |
| `code_review_effort` | `medium` | effort level for the `code-review` skill |
| `worker_agent` | `claude` | `claude` or `codex` |
| `restart_worker` | `true` | restart the worker with the settings below at the start of a run |
| `claude_model` | `opus` | `--model` for a Claude Code worker; `default` leaves it to Claude Code |
| `claude_effort` | `medium` | `--effort` for a Claude Code worker; `default` leaves it to Claude Code |
| `claude_args` | empty | extra flags for a Claude Code worker |
| `codex_model` | empty | `-m` for a Codex worker; empty or `default` leaves it to Codex |
| `codex_effort` | `medium` | `model_reasoning_effort` for a Codex worker; `default` leaves it to Codex |
| `codex_args` | empty | extra flags for a Codex worker; `--no-alt-screen` is always added |

## Rules for changes

### Content

- English only and ASCII only in every tracked file: plain hyphen `-`, straight quotes `"` and `'`, no em or en dashes, no curly quotes, no special spaces, no emoji.
- The skills must stay self-contained and portable. No links to files outside the plugin directory, no dependence on a particular user, machine, project or path. Rules that a skill relies on (for example "send Enter as a separate tmux call") must be stated in the skill itself, not by reference to a personal CLAUDE.md.
- Examples must be generic: made-up pane ids, PR numbers and URLs (`git.example.com`), no real names, emails, hosts or private URLs.
- Keep the behavior of the skills as is unless a change is a deliberate, reviewed decision.

### Settings

- Every `userConfig` option has a `default` and a `description`. An option without a default would reach the skill as a raw `${user_config.<key>}` placeholder.
- Every option appears in the settings table of `skills/two-agents-review/SKILL.md` as `${user_config.<key>}`, in `README.md` and in the table above. The skill falls back to the built-in default for an empty, invalid or unsubstituted value, so the built-in defaults in the skill must match `plugin.json`.
- `plugin-config.sh` is the only code that writes the settings. Its value checks must stay in line with `launch-worker.sh`: model names only letters, digits and `. _ : @ / - [ ]`; flags without shell operators, backticks, backslashes, `!`, control characters or line breaks, with every quote closed and `* ? [ ] ~ # ^`, and an `=` at the start of a word, only inside quotes. Both scripts check flags with the same `check_shell_args` function; keep the two copies identical.

### Manifests

- `name` is `alex-tmux` for the marketplace and `two-agents-review` for the plugin entry and the plugin manifest. Each skill's frontmatter `name` equals its directory name.
- Bump `version` in `plugins/two-agents-review/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` together. The marketplace plugin entry must not carry its own `version`.
- The plugin `description` in the marketplace entry must be identical to the one in `plugin.json`.
- Skill frontmatter `description` stays under 1024 characters and says when the skill must and must not trigger.

### Checks

Run before every commit that touches the plugin:

```
sh scripts/validate-plugin.sh
claude plugin validate .
claude plugin validate ./plugins/two-agents-review
```

CI also runs `shellcheck` on every shell script.

### Git

- The repository is https://github.com/badggit/alex-tmux and uses the SHA-256 object format. A new local repository must be created with `git init --object-format=sha256`; `git clone` picks the format up by itself. `actions/checkout` does not support SHA-256, so the workflow checks out with plain git.
- Machine-local notes and anything private go to `CLAUDE.local.md` or `AGENTS.local.md` (git-ignored), never to tracked files.
- Do not commit, push or open pull requests unless asked to. Pull requests are opened as drafts, in English.
