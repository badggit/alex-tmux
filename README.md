# alex-tmux: two-agents-review

A Claude Code plugin marketplace with one plugin, `two-agents-review`.

Repository: https://github.com/badggit/alex-tmux

The plugin adds two skills:

- `/two-agents-review` turns your current Claude Code session into a review supervisor for a second agent, Claude Code or Codex, that runs in another tmux pane (the worker, or ReviewAgent).
- `/two-agents-review-config` sets up the plugin's settings step by step. The settings apply to all your repositories.

The supervisor never reads the code itself. It drives the worker through `tmux send-keys` and `tmux capture-pane`:

1. It restarts the worker in its pane with the agent, model and effort from your settings.
2. Each cycle, the worker runs the configured reviewers in parallel and merges their reports into one list: critical, important, nitpick.
3. The supervisor triages every finding: fix it, verify it first, or reject it as a false positive with a technical reason. Security findings move to the top.
4. The worker applies the fixes, runs lint and tests, then commits and pushes (or only commits, or leaves the changes uncommitted, as you choose).
5. After 1 to 5 cycles (default 3) you get a summary: commits, rejected findings and anything left for you.

In review-only mode the worker changes nothing, and the run ends with a report of all proposed fixes instead.

## Requirements

- tmux, with your Claude Code session and the worker pane inside it.
- A recent Claude Code for the supervisor, one that supports plugin settings (`userConfig`). For the worker, Claude Code (`claude`) or the Codex CLI (`codex`) on the worker pane's `PATH`.
- A worker pane that shows a shell prompt or an idle Claude Code or Codex prompt, in the repository you want reviewed, on the right branch.
- A worker pane at least 80 columns wide. The agents hard-wrap long lines, so in a narrower pane the ready marker is split and never detected; the supervisor stops if the pane is too narrow.
- `jq` for `/two-agents-review-config`.
- Push access to the branch's remote, unless you turn pushing off. The supervisor never force-pushes and never skips hooks or signing.

## Install

Inside Claude Code:

```
/plugin marketplace add badggit/alex-tmux
/plugin install two-agents-review@alex-tmux
```

From a terminal:

```
claude plugin marketplace add badggit/alex-tmux
claude plugin install two-agents-review@alex-tmux
```

Update to the latest version:

```
claude plugin marketplace update alex-tmux
claude plugin update two-agents-review@alex-tmux
```

Then restart Claude Code, or run `/reload-plugins`.

Try it from a checkout without installing:

```
git clone https://github.com/badggit/alex-tmux.git
cd alex-tmux
claude --plugin-dir ./plugins/two-agents-review
```

## Quick start

1. Open a second tmux pane in the repository to review. A plain shell is enough: the supervisor starts the worker there.
2. Find the pane id with `tmux list-panes -a` or `tmux display-message -p '#{pane_id}'` inside that pane.
3. In your main Claude Code session, optionally run `/two-agents-review-config` once.
4. Run `/two-agents-review <pane-id>`, for example `/two-agents-review %53 947` for PR 947.

If Claude Code shows the skills only under their full names, use `/two-agents-review:two-agents-review` and `/two-agents-review:two-agents-review-config`.

## Usage

```
/two-agents-review <pane-id> [target] [cycles] [key=value ...]
```

- `pane-id` (required): the worker's tmux pane, for example `%53`.
- `target`: PR number, PR URL, `"current branch"` or `"working tree"`. Empty means the current branch with its uncommitted changes.
- `cycles`: 1 to 5. Default: the `default_cycles` setting. A number right after the pane id is the target (a PR number), so to set only the cycles use `cycles=N`.
- A bare `true` or `false` after the cycles sets `wiki_last_only` for this run, as in earlier versions.
- The old positional `review-command` argument was replaced by `reviewers=`. An old-style positional argument that starts with `/` after the wiki flag, for example `/code-review` in `/two-agents-review %53 947 3 true /code-review`, is read as `reviewers=code-review`.
- `key=value` pairs, or a plain request such as "only review" or "do not push", change a setting for this run only.

Examples:

```
/two-agents-review %53
/two-agents-review %53 947
/two-agents-review %53 https://git.example.com/org/repo/pull/947 3
/two-agents-review %53 "current branch" 2 false
/two-agents-review %53 947 mode=review
/two-agents-review %53 947 agent=codex effort=high
/two-agents-review %53 947 commit=commit attribution=keep
/two-agents-review %53 "working tree" reviewers=code-review,codex
```

Overrides for one run:

| Override | Setting |
|---|---|
| `cycles=N` | `default_cycles` |
| `mode=` | `mode` |
| `commit=` | `commit_policy` |
| `attribution=keep` or `remove` | `keep_ai_attribution` |
| `wiki-last-only=` | `wiki_last_only` |
| `reviewers=` | `reviewers` |
| `review-effort=` | `code_review_effort` |
| `agent=` | `worker_agent` |
| `restart=` | `restart_worker` |
| `model=` | model of the chosen agent |
| `effort=` | effort of the chosen agent |
| `args="..."` | flags of the chosen agent |

The skills only run when you type the command. They do not start from a plain request such as "review the PR in the other tmux window".

## Settings

Run `/two-agents-review-config` to see and change them step by step. Shortcuts:

```
/two-agents-review-config show
/two-agents-review-config mode=review commit_policy=commit
/two-agents-review-config reset
/two-agents-review-config reset claude_model
```

The same options appear in `/config` under the plugin. Claude Code stores them in your user settings (`~/.claude/settings.json`) under `pluginConfigs["two-agents-review@alex-tmux"].options`, so they apply to every repository. If the plugin came from a renamed or forked marketplace, the one enabled `two-agents-review@...` id is used; with several enabled ids and none of them `@alex-tmux`, `/two-agents-review-config` stops and names them. The settings file is replaced in one step, keeping its permissions and a symlink at its path. A setting you never changed, or left empty, uses its default; use `default` to leave a model or effort to the agent itself. You can also use `claude plugin configure two-agents-review@alex-tmux` from a terminal. A run picks up changed settings when the skill loads; in a session that was already open, run `/reload-plugins` if it still shows the old values.

### Run

- `default_cycles` (default `3`): review cycles per run, 1 to 5.
- `mode` (default `review,fix`): `review,fix` reviews and then fixes in every cycle. `review` only reviews: nothing is changed, and the run ends with a report of all proposed fixes, grouped into fix, verify first and do not fix, with file:line, severity and the reviewers that found each one. `fix` alone is not a mode, and an empty value means `review,fix`.
- `commit_policy` (default `commit-and-push`): after each fix the worker commits and pushes (`commit-and-push`), only commits (`commit`), or leaves the changes uncommitted in the working tree (`none`). Later cycles then review the local commits or the working tree instead of the remote PR head.
- `keep_ai_attribution` (default `false`): with `false`, every fix request tells the worker to add no AI attribution anywhere - no "Generated with Claude Code" line and no AI co-author trailer in commits, PR texts or comments - even when its own defaults or instructions say otherwise. With `true`, the worker keeps its usual behavior.
- `wiki_last_only` (default `true`): the project wiki folder (`docs/wiki/` by default) is reviewed only in the last cycle. With `false`, in every cycle.

### Review

- `reviewers` (default `code-review,feature-dev:code-reviewer,alex-loop:code-reviewer`): the reviewers that run in parallel in each cycle, comma-separated. See "Reviewers" below.
- `code_review_effort` (default `medium`): the effort level for the `code-review` skill: `low`, `medium`, `high`, `xhigh` or `max`.

### Worker

- `worker_agent` (default `claude`): the agent in the worker pane, `claude` (Claude Code) or `codex` (Codex CLI).
- `restart_worker` (default `true`): at the start of a run the supervisor exits the agent in the pane, if one runs there, and starts the worker agent with the model, effort and flags below. This ends the conversation that was open in that pane. The agent must be idle and must have been started directly from the pane's shell: a worker that is mid-task is not restarted (finish or stop its work first), and an agent that is the pane's root process (`tmux split-window claude`, `exec claude`) or runs in a pane created with a command (`tmux split-window 'cd repo && claude'`) is refused, because exiting it would close the pane. A pane opened with a shell and only login or interactive flags (`zsh -l`, `bash --login`) is fine. An agent started from a nested shell (`bash` typed inside zsh, `poetry shell`, `nix develop`) is refused before anything is sent: exit the nested shell and start the agent from the pane's own shell. A pane that runs a script or another program is refused too. Clear any unsent text in the agent's input box first: the supervisor asks you to when it sees some. With `false`, the agent already running in the pane is used as it is, and it must be the worker agent.
- `claude_model` (default `opus`): passed as `--model`. `default` leaves it to Claude Code.
- `claude_effort` (default `medium`): passed as `--effort`: `low`, `medium`, `high`, `xhigh` or `max`. `default` leaves it to Claude Code.
- `claude_args` (default empty): extra flags, for example `--permission-mode auto`.
- `codex_model` (default empty, the same as `default`): passed as `-m`. `default` leaves it to Codex.
- `codex_effort` (default `medium`): passed as `-c model_reasoning_effort=...`: `minimal`, `low`, `medium`, `high` or `xhigh`. `default` leaves it to Codex.
- `codex_args` (default empty): extra flags, for example `-s workspace-write`. `--no-alt-screen` is always added: without it the supervisor would see only the last screen of the worker's output.

Model names may contain letters, digits and `. _ : @ / - [ ]`. Flags are typed into a shell, so they may not contain `; & | $ < > ( ) { } \ !`, backticks or control characters, every quote must be closed, and `* ? [ ] ~ # ^`, and an `=` at the start of a word, must be inside quotes, for example `-c 'foo=*'`. An apostrophe inside double quotes is fine.

## Worker agent

With `restart_worker=true` the supervisor starts the worker itself, with one of these commands typed into the pane's shell:

```
claude --model 'opus' --effort medium [claude_args]
codex --no-alt-screen -m '<model>' -c 'model_reasoning_effort="medium"' [codex_args]
```

It does not switch models with `/model`, because that also changes the default model of your future sessions.

The worker should not stop for every edit or `git push`. The supervisor never answers permission prompts or dialogs for you: when the worker shows one, the run pauses and tells you what the worker asks; after you answer it in the worker pane, the run goes on. For a hands-off run:

- Claude Code: set `claude_args` to `--permission-mode auto`, or use a default permission mode that allows edits.
- Codex: use an approval policy and sandbox that let the worker edit, commit and push, through your Codex config or `codex_args` (`-a`, `-s`). If your sandbox blocks network access, `git push` and the CLI reviewers fail; `-c sandbox_workspace_write.network_access=true` allows it in the `workspace-write` sandbox.

On its first start in a folder, Codex may ask whether to trust it, and it may offer an update. Both are dialogs: the run pauses until you answer them in the worker pane. Trusting the repository once in Codex avoids the question next time.

## Reviewers

`reviewers` is a comma-separated list. In each cycle the worker starts all of them at once and merges their reports, noting which reviewers found each finding.

- A skill or agent name, such as `code-review`, `feature-dev:code-reviewer`, `alex-loop:code-reviewer` or `pr-review-toolkit:code-reviewer`: runs only if it is installed for the worker. A Claude Code worker starts it as a sub-agent; a Codex worker reaches it through the `claude` CLI. Names that are not installed are skipped and listed in the report.
- `claude`: a separate `claude -p` run with its default model and read-only tools.
- `codex`: a separate `codex exec` run with its default model in a read-only sandbox. That sandbox has no network, so the worker first saves the diff of the review scope to a file and points the run to it and to the local checkout.
- If nothing in the list could run: two general review sub-agents run in parallel instead. An empty list means the default list.

## How waiting works

The supervisor types prompts into the worker agent only through the bundled `scripts/send-prompt.sh`. It sends the text literally, in chunks of about 4000 bytes (tmux rejects a command over about 16 KB), and then Enter as a separate call. It types only into a pane whose foreground process is the worker agent: for Claude Code `claude`, `claude-code`, a bare version number, or `node` running the Claude Code entry point; for Codex `codex`, or `node` running the Codex package. The script never types into the supervisor's own pane or into a shell. It refuses text that starts with `!` or `#`, which the agents would treat as a shell command or a memory note.

The only text that ever goes into a shell is the launch command that the bundled `scripts/launch-worker.sh` builds from your settings, again with Enter as a separate call.

Each phase ends with the worker printing a sentinel line (`--- REVIEW IS READY ---` or `--- FIXING IS READY ---`) followed by a one-time phase token. The supervisor runs the bundled `scripts/wait-for-sentinel.sh` in the background. The script exits when that exact line appears and the next poll (at most 5 seconds later) shows the same screen, when the worker pane stays unchanged for 5 minutes (a question, an error, a permission prompt), when the pane disappears, or at the phase deadline (30 minutes for a review, 60 for a fix). The token keeps the echoed prompt and the output of earlier cycles from matching. The confirmation poll keeps a line that only quotes the marker, while the worker is still printing, from counting as done.

Pane dumps go to a private temporary folder that is deleted when the run ends or stops early.

## Permissions

`/two-agents-review` pre-approves only what it needs: `tmux capture-pane`, `tmux display-message`, `tmux list-panes`, `mktemp -d`, and its bundled scripts `send-prompt.sh`, `wait-for-sentinel.sh` and `launch-worker.sh`. It does not pre-approve raw `tmux send-keys`. `/two-agents-review-config` pre-approves only its `plugin-config.sh`, the one script that writes the settings.

In testing, that pre-approval covered the turn in which the skill was invoked. Later turns, which start when a background wait finishes, asked again for the same scripts, and reading or deleting the dump folder asks as well. For a hands-off run, start the supervisor in auto mode, or answer the first prompt for each script with "don't ask again".

## Development

```
sh scripts/validate-plugin.sh
claude plugin validate .
claude plugin validate ./plugins/two-agents-review
```

See `AGENTS.md` for the rules that apply to changes in this repository.
