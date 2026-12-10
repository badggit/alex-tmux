# CLAUDE.md

The repository rules, layout, settings and checks live in `AGENTS.md`, imported here:

@AGENTS.md

## Install and use, in short

```
/plugin marketplace add badggit/alex-tmux
/plugin install two-agents-review@alex-tmux
/two-agents-review-config
/two-agents-review <pane-id> [target] [cycles] [key=value ...]
```

- `/two-agents-review-config` sets the plugin settings once for all repositories: cycles, mode, commit policy, AI attribution, reviewers, worker agent (Claude Code or Codex), its model, effort and flags.
- `/two-agents-review %53 947` reviews PR 947 with the worker in tmux pane `%53`, which shows a shell or an idle Claude Code or Codex prompt in the repository. `key=value` pairs such as `mode=review` or `commit=commit` change a setting for one run.
- Local test from a checkout: `claude --plugin-dir ./plugins/two-agents-review`.

`README.md` has the full user documentation.
