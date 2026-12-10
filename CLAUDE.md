# CLAUDE.md

Instructions for agents working in this repository and for people who edit it by hand.

## What this repository is

A Claude Code plugin marketplace named `alex-tmux` that ships one plugin, `two-agents-review`.

The plugin packages a single skill, `two-agents-review`. The skill turns the current Claude Code session into a review supervisor that drives a second Claude Code instance running in another tmux pane (the "ReviewAgent"). Each cycle the supervisor:

1. optionally sends `/clear` to the worker pane;
2. asks the worker to run `/review` twice in parallel through the Agent tool and merge both reports into one prioritized list, ending with the `--- REVIEW IS READY ---` sentinel followed by a one-time phase token;
3. critically analyzes every finding (fix, verify first, or reject as a false positive with a reason);
4. sends a fix request; the worker lints, tests, commits, pushes and ends with `--- FIXING IS READY ---` plus a phase token;
5. repeats for N cycles (default 3, max 5) and finishes with a `--- DONE ---` summary.

The supervisor never reads the code under review itself. It talks to the worker only through the bundled `send-prompt.sh` (literal text, then Enter as a separate `tmux send-keys` call) and `tmux capture-pane`, and waits with the bundled `wait-for-sentinel.sh` run in the background. The assembled marker (sentinel + token) is never sent to the pane, so the echoed prompt cannot look like a finished phase.

The skill must only run on an explicit slash-command invocation (`disable-model-invocation: true`), never from a natural-language request.

## Layout

```
.claude-plugin/marketplace.json            marketplace manifest (name: alex-tmux)
plugins/two-agents-review/
  .claude-plugin/plugin.json               plugin manifest (name: two-agents-review)
  skills/two-agents-review/SKILL.md        the skill
  scripts/send-prompt.sh                   types a prompt into the worker pane, Enter separately
  scripts/wait-for-sentinel.sh             waits for the marker line, idle pane, or deadline
scripts/validate-plugin.sh                 local and CI checks
.github/workflows/validate.yml             runs the validation script
README.md                                  install and usage
```

The plugin directory stays separate from the marketplace root; the marketplace entry points to `./plugins/two-agents-review`.

## Install

```
/plugin marketplace add badggit/alex-tmux
/plugin install two-agents-review@alex-tmux
```

Local test from a checkout without installing:

```
claude --plugin-dir ./plugins/two-agents-review
```

## Rules for changes

### Content

- English only and ASCII only in every tracked file: plain hyphen `-`, straight quotes `"` and `'`, no em or en dashes, no curly quotes, no special spaces, no emoji.
- The skill must stay self-contained and portable. No links to files outside the plugin directory, no dependence on a particular user, machine, project or path. Rules that the skill relies on (for example "send Enter as a separate tmux call") must be stated in the skill itself, not by reference to a personal CLAUDE.md.
- Examples must be generic: made-up pane ids, PR numbers and URLs (`git.example.com`), no real names, emails, hosts or private URLs.
- Keep the behavior of the skill as is unless a change is a deliberate, reviewed decision. This repo is a packaging of an existing workflow, not a rewrite.

### Manifests

- `name` is `alex-tmux` for the marketplace and `two-agents-review` for the plugin entry, the plugin manifest, the skill directory and the skill frontmatter.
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

### Git

- The repository is https://github.com/badggit/alex-tmux and uses the SHA-256 object format. A new local repository must be created with `git init --object-format=sha256`; `git clone` picks the format up by itself. `actions/checkout` does not support SHA-256, so the workflow checks out with plain git.
- Machine-local notes and anything private go to `CLAUDE.local.md` (git-ignored), never to tracked files.
- Do not commit, push or open pull requests unless asked to. Pull requests are opened as drafts, in English.
