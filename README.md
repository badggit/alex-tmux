# alex-tmux: two-agents-review

A Claude Code plugin marketplace with one plugin, `two-agents-review`.

Repository: https://github.com/badggit/alex-tmux

The plugin adds the `/two-agents-review` skill. It turns your current Claude Code session into a review supervisor for a second Claude Code instance that runs in another tmux pane. The supervisor never reads the code itself. It drives the other instance (the ReviewAgent) through `tmux send-keys` and `tmux capture-pane`, cycle after cycle:

1. The ReviewAgent runs `/review` twice in parallel through the Agent tool and merges both reports into one list: critical, important, nitpick.
2. The supervisor triages every finding: fix it, verify it first, or reject it as a false positive with a technical reason. Security findings are moved to the top.
3. The ReviewAgent applies the fixes, runs lint and tests, commits and pushes.
4. Repeat for 1 to 5 cycles (default 3), then a final summary with commits, rejected findings and anything left for you.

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

Try it from a checkout without installing:

```
git clone https://github.com/badggit/alex-tmux.git
cd alex-tmux
claude --plugin-dir ./plugins/two-agents-review
```

## Requirements

- tmux, with both Claude Code instances running inside it.
- The worker pane runs Claude Code, is idle, and sits in the repository you want reviewed, on the right branch.
- The worker pane is at least 80 columns wide. Claude Code hard-wraps long lines, so in a narrower pane the ready marker is split and never detected; the supervisor stops if the pane is too narrow.
- The worker has a review slash command. The default is `/review`; pass another one (for example `/code-review`) as the fifth argument.
- The worker runs in a permission mode that does not stop for every edit or `git push` (for example auto mode). The supervisor never answers permission prompts for you; if the worker stops on one, the run pauses and reports it.
- The worker can push to the branch's remote. The supervisor never force-pushes and never skips hooks or signing.

## Usage

Start a second Claude Code in another tmux pane, in the repository to review. Find its pane id with `tmux list-panes -a`. Then, in your main session:

```
/two-agents-review <pane-id> [target] [cycles=3] [wiki-last-only=true] [review-command=/review]
```

Examples:

```
/two-agents-review %53
/two-agents-review %53 947
/two-agents-review %53 https://git.example.com/org/repo/pull/947 3
/two-agents-review %53 "current branch" 2 false
/two-agents-review %53 947 3 true /code-review
```

If Claude Code shows the skill only under its full name, use `/two-agents-review:two-agents-review`.

- `target`: PR number, PR URL, `"current branch"` or `"working tree"`. Empty means the review command picks its own default.
- `cycles`: 1 to 5.
- `wiki-last-only`: when `true`, the project wiki folder (`docs/wiki/` by default) is reviewed only in the last cycle.

The skill only runs when you type the command. It does not start from a plain request such as "review the PR in the other tmux window".

## How waiting works

The supervisor types into the worker pane only through the bundled `scripts/send-prompt.sh`. It sends the text literally, in chunks of about 4000 bytes (tmux rejects a command over about 16 KB), and then Enter as a separate call. It types only into a pane whose foreground process is Claude Code: `claude`, `claude-code`, a bare version number, or `node` only when a process in the pane's foreground process group runs the Claude Code entry point (a bare `claude` substring in a path does not count). It never types into its own pane, a shell or another agent. It refuses text that starts with `!` or `#`, which Claude Code would treat as a bash command or a memory note.

Each phase ends with the ReviewAgent printing a sentinel line (`--- REVIEW IS READY ---` or `--- FIXING IS READY ---`) followed by a one-time phase token. The supervisor runs the bundled `scripts/wait-for-sentinel.sh` in the background. The script exits when that exact line appears and the next poll (at most 5 seconds later) shows the same screen, when the worker pane stays unchanged for 5 minutes (a question, an error, a permission prompt), when the pane disappears, or at the phase deadline (30 minutes for a review, 60 for a fix). The token keeps the echoed prompt and the output of earlier cycles from matching. The confirmation poll keeps a line that only quotes the marker, while the worker is still printing, from counting as done.

Pane dumps go to a private temporary folder that is deleted when the run ends or stops early.

## Permissions

The skill pre-approves only what it needs: `tmux capture-pane`, `tmux display-message`, `tmux list-panes`, `mktemp -d`, and its two bundled scripts. It does not pre-approve raw `tmux send-keys`.

In testing, that pre-approval covered the turn in which the skill was invoked. Later turns, which start when a background wait finishes, asked again for the same scripts, and reading or deleting the dump folder asks as well. For a hands-off run, start the supervisor in auto mode, or answer the first prompt for each script with "don't ask again".

## Development

```
sh scripts/validate-plugin.sh
claude plugin validate .
claude plugin validate ./plugins/two-agents-review
```

See `CLAUDE.md` for the rules that apply to changes in this repository.
