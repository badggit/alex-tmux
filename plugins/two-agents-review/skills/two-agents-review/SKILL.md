---
name: two-agents-review
description: "Orchestrate an iterative code review of a pull request, branch, or working tree through a second agent, Claude Code or Codex, running in another tmux pane (the ReviewAgent). The skill restarts the worker with the configured model and effort; each cycle the worker runs the configured reviewers in parallel and merges their reports, then the supervisor triages every finding (fix, verify first, or reject with a technical reason) and sends the fixes, which the worker lints, tests and, per the commit policy, commits and pushes. A review-only mode ends with a report of all proposed fixes. 1 to 5 cycles. Required argument: the worker's tmux pane id, for example %53. Optional: target, cycles, key=value overrides of the plugin settings. Run on an explicit /two-agents-review invocation, or when the user, another skill or an agent explicitly asks to run the two-agents-review skill by name with a pane id. Never self-trigger from a generic request such as 'review the PR' or 'review the PR in the other tmux window'."
argument-hint: "<pane-id> [target] [cycles] [key=value ...]"
allowed-tools: Bash(tmux capture-pane *), Bash(tmux display-message *), Bash(tmux list-panes *), Bash(mktemp -d), Bash("${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" *), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh *), Bash("${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh" *), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh *), Bash("${CLAUDE_PLUGIN_ROOT}/scripts/launch-worker.sh" *), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/launch-worker.sh *)
---

# Two-Agents Review Orchestrator

Arguments: `$ARGUMENTS`

## Invocation

This skill runs ONLY on an explicit invocation: the user types the slash command, or the user, another skill or an agent explicitly asks to run the `two-agents-review` skill by name (through the Skill tool) with the same arguments:

```
/two-agents-review <tmux-pane-id> [target] [cycles] [key=value ...]
```

The first positional argument - the tmux pane id, e.g. `%53` - is REQUIRED. If it is missing, ask once and proceed. Everything else is optional. Quote a target or a value that contains spaces.

Examples:

```
/two-agents-review %53
/two-agents-review %53 947
/two-agents-review %53 https://git.example.com/org/repo/pull/947 3
/two-agents-review %53 "current branch" 2 false
/two-agents-review %53 947 mode=review
/two-agents-review %53 947 agent=codex effort=high commit=commit
/two-agents-review %53 "working tree" reviewers=code-review,codex review-effort=high
```

If you find yourself about to start this skill on your own from a generic request like "review the PR in the other tmux window for me", with no explicit ask for `two-agents-review` by name - STOP and tell the user:

> To run a tmux-driven review, type `/two-agents-review <pane-id> [target]`, or ask me to run the two-agents-review skill by name. I do not start without an explicit invocation.

### Overrides for one run

Any setting below can be changed for this run only. A `key=value` argument, or a plain-language request in the arguments that clearly says the same thing ("only review", "do not push", "no commits", "keep the Claude attribution", "use Codex with high effort"), wins over the stored settings:

| Override | Setting it replaces | Values |
|---|---|---|
| `cycles=N`, or a bare number after the target | `default_cycles` | 1 to 5 |
| `mode=...` | `mode` | `review,fix` or `review` |
| `commit=...` | `commit_policy` | `commit-and-push`, `commit` or `none` |
| `attribution=...` | `keep_ai_attribution` | `keep` or `remove` |
| `wiki-last-only=...`, or a bare `true` / `false` after the cycles | `wiki_last_only` | `true` or `false` |
| `reviewers=...` | `reviewers` | comma-separated names |
| `review-effort=...` | `code_review_effort` | `low`, `medium`, `high`, `xhigh`, `max` |
| `agent=...` | `worker_agent` | `claude` or `codex` |
| `restart=...` | `restart_worker` | `true` or `false` |
| `model=...` | `claude_model` or `codex_model` of the chosen agent | a model name, or `default` |
| `effort=...` | `claude_effort` or `codex_effort` of the chosen agent | that agent's effort values |
| `args="..."` | `claude_args` or `codex_args` of the chosen agent | command-line flags |

The first argument after the pane id that is not a `key=value` pair or a recognizable override is the target, even when it is a number such as a PR number (`%53 947`). A bare number after the target is the cycles, and a bare `true` / `false` after the cycles is `wiki_last_only`. The old positional `review-command` argument was replaced by `reviewers=`: an old-style positional argument that starts with `/` after the wiki flag, such as `/code-review` in `%53 947 3 true /code-review`, is read as `reviewers=` with the name without the slash (`reviewers=code-review`). To set only the cycles, without a target, use `cycles=N`. If an argument could still be read two ways, ask once.

## Settings

These are the user's plugin settings. Claude Code fills them in when the skill loads; they apply to every repository, and `/two-agents-review-config` (or `/config`) changes them. The brackets show the exact value, so `[]` is an empty value.

| Setting | Stored value | Built-in default | Allowed values |
|---|---|---|---|
| `default_cycles` | [${user_config.default_cycles}] | `3` | whole number 1 to 5 |
| `mode` | [${user_config.mode}] | `review,fix` | `review,fix`, `review`; empty means `review,fix` |
| `commit_policy` | [${user_config.commit_policy}] | `commit-and-push` | `commit-and-push`, `commit`, `none` |
| `keep_ai_attribution` | [${user_config.keep_ai_attribution}] | `false` | `true`, `false` |
| `wiki_last_only` | [${user_config.wiki_last_only}] | `true` | `true`, `false` |
| `reviewers` | [${user_config.reviewers}] | `code-review,feature-dev:code-reviewer,alex-loop:code-reviewer` | comma-separated names |
| `code_review_effort` | [${user_config.code_review_effort}] | `medium` | `low`, `medium`, `high`, `xhigh`, `max` |
| `worker_agent` | [${user_config.worker_agent}] | `claude` | `claude`, `codex` |
| `restart_worker` | [${user_config.restart_worker}] | `true` | `true`, `false` |
| `claude_model` | [${user_config.claude_model}] | `opus` | a model alias or name, or `default` for Claude Code's own default |
| `claude_effort` | [${user_config.claude_effort}] | `medium` | `default`, `low`, `medium`, `high`, `xhigh`, `max` |
| `claude_args` | [${user_config.claude_args}] | empty | extra flags for `claude` |
| `codex_model` | [${user_config.codex_model}] | empty, which means `default` | a model name, or `default` for Codex's own default |
| `codex_effort` | [${user_config.codex_effort}] | `medium` | `default`, `minimal`, `low`, `medium`, `high`, `xhigh` |
| `codex_args` | [${user_config.codex_args}] | empty | extra flags for `codex`; LAUNCH always adds `--no-alt-screen` |

Resolve every setting in this order: an override from the invocation, then the stored value, then the built-in default. An empty value always means the built-in default: Claude Code stores a cleared setting as an empty value. Before you check a stored or override value, normalize it the way `/two-agents-review-config` does, so a value that its `show` reports as `[set, normalized: ...]` is used, not replaced by the default: trim leading and trailing spaces; for `default_cycles`, `mode`, `commit_policy`, `keep_ai_attribution`, `wiki_last_only`, `code_review_effort`, `worker_agent`, `restart_worker`, `claude_effort` and `codex_effort` also lowercase it and remove every space (` Review ` becomes `review`, `TRUE` becomes `true`); remove every space in `reviewers`; turn `mode` `fix,review` into `review,fix`; turn `default` in any case into `default` for `claude_model` and `codex_model`. Leave everything else as it is: model names and the `*_args` flags keep their case. Fall back to the built-in default when the normalized value is not one of the allowed values, or the cell shows a literal placeholder instead of a value (an older Claude Code that does not fill in plugin settings). Say in the plan (0.4) which settings fell back and why. Model names may only contain letters, digits and `. _ : @ / - [ ]`; flags must not contain `; & | $ < > ( ) { } \ !`, a backtick or a control character, every quote must be closed, and `* ? [ ] ~ # ^`, and an `=` at the start of a word, must be inside quotes (an apostrophe inside double quotes is fine). The launch script (0.5) rejects anything else.

What the settings mean:

- **mode** - `review,fix`: every cycle reviews, then fixes. `review`: every cycle only reviews, nothing is changed, and the run ends with a report of all proposed fixes (Phase Final). `fix` alone is not a mode, since fixes need a review first: if the user asks for it, say so and ask whether they want `review,fix` or `review`.
- **commit_policy** - what the worker does after each fix: `commit-and-push`, `commit` (local commits, no push) or `none` (changes stay uncommitted in the working tree). Ignored in `review` mode.
- **keep_ai_attribution** - `false`: every fix request tells the worker to add no AI attribution anywhere, overriding any default or instruction of the worker that says otherwise. `true`: say nothing about it; the worker keeps its usual behavior.
- **reviewers** - who reviews in each cycle, all in parallel (Step B). A skill or agent name runs only if it is installed. `claude` is a separate Claude Code CLI run with its default model, `codex` a separate Codex CLI run with its default model. If nothing listed could run: two general review sub-agents.
- **code_review_effort** - the effort level given to the `code-review` skill when it is a reviewer.
- **worker_agent**, **restart_worker** and the `claude_*` / `codex_*` settings - which agent works in the pane and how it is started (0.5).

## Role

You are the **quality control supervisor**. You never read the code under review yourself - that is the worker agent's job. You orchestrate cycles, critically analyze the worker's findings list, and decide which findings to fix vs. reject. Be opinionated: lean toward fixing nitpicks because human reviewers will be strict, but call out clearly-wrong findings with technical justification and tell the worker to skip them.

## Vocabulary

- **ReviewAgent** (the worker) - the Claude Code or Codex instance running in the target tmux pane. You communicate with it exclusively through SEND (below) and `tmux capture-pane`.
- **Cycle** - one round of: `/clear` -> review request -> analysis -> fix request -> commit -> push. In `review` mode a cycle ends after the analysis.
- **Sentinels** - the fixed texts `--- REVIEW IS READY ---` and `--- FIXING IS READY ---` that ReviewAgent prints at the end of each phase.
- **Phase token** - a short unique tag you make up for every message that expects a marker, e.g. `k3f9-c2r` (run id, cycle number, `r` for review or `f` for fix; add `2`, `3`, ... for follow-ups). ReviewAgent prints the sentinel, one space, and the token as one line. That full line is the **marker** you wait for.
- **SEND** - the bundled script `"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh"`, always called with `--agent <worker_agent>`.
- **WAIT** - the bundled script `"${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh"`.
- **LAUNCH** - the bundled script `"${CLAUDE_PLUGIN_ROOT}/scripts/launch-worker.sh"`.

## The tmux rules that are never broken

1. **Text and Enter are two separate `send-keys` calls.** Combining them in one call silently drops one of them in the agent's prompt buffer. SEND does this for you: it types stdin literally, waits a second, then sends `Enter` on its own. Always use SEND; do not call `tmux send-keys` yourself.
2. **The assembled marker never appears in anything you send.** Your instructions name the sentinel and the phase token separately ("print the sentinel, one space, then the phase token"). The pane echoes your prompt; if the echo contained the full marker, WAIT would fire before the work is done.
3. **One line per message.** SEND turns newlines and tabs into spaces, so multi-line code snippets lose their layout. Keep snippets to one line, or describe the change in words.
4. **Mind the first character.** Claude Code treats a message that starts with `!` as a bash command and one that starts with `#` as a memory note; Codex runs a message that starts with `!` as a shell command. SEND refuses such text with exit code `64`, so reword it. Start a message with `/` only for a real slash command (`/clear`).

Send a message with a quoted heredoc, so quotes, `$` and backticks pass through literally:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" --agent claude %53 <<'EOF'
your instruction text here
EOF
```

After every SEND that exited `0`, capture the pane (`tmux capture-pane -p -t <pane-id>`) and look at its last lines. If your text, or a `[Pasted text ...]` placeholder, still sits in the input box instead of being submitted, run `"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" --agent <worker_agent> --enter <pane-id>` once.

SEND exit codes: `0` sent, `3` pane not found or the send failed, `4` refused (your own pane, or a pane whose foreground process is not the requested agent: for `claude` it accepts `claude`, `claude-code`, a bare version number such as `2.1.3`, or `node` only when a process in the pane's foreground process group runs the Claude Code entry point; for `codex` it accepts `codex`, or `node` running the Codex package; a command line that merely contains the agent's name is not enough), `64` usage error (empty text, text that starts with `!` or `#`, or a bad option). SEND splits long text into chunks of about 4000 bytes, because tmux rejects a command over about 16 KB, turns newlines and tabs into spaces and deletes every other control character. On `3` or `4`, STOP and report to the user; do not retry with raw `tmux send-keys`. After `3` with `SEND_FAILED`, capture the pane first: a send that failed halfway leaves the first chunks typed in the worker's input box. If any part of your prompt sits there, do not run `--enter` and do not SEND anything else, since that would submit or extend a truncated instruction; STOP and tell the user to clear the worker's input box before the run resumes.

**Never SEND into a menu or a dialog.** SEND types text and then presses Enter; in a selection menu, a question dialog or a permission prompt the text is dropped or read as hotkeys, and Enter picks the highlighted option, often "Yes". So before every SEND that answers the worker or nudges it after WAIT stopped (Resilience, the report fallbacks in Steps D and G), capture the pane. If its last lines show a numbered option list (`1. Yes`, `2. No`, a cursor mark such as `>` in front of an option), a question with choices, or a permission or approval prompt (Claude Code: "Do you want to proceed?", "Do you want to make this edit"; Codex: "Would you like to run the following command?", "Allow command?", a question whether to trust this folder, "Update available"), do not type anything: pause the run, tell the user in one line what the worker is asking (no secrets), and wait for the user. After the user handles it, resume with WAIT for the same marker. Only a free-text question asked in the normal input box may be answered with SEND.

## High-level workflow

```
Phase 0: Setup       - parse args and settings, verify the pane, show the plan, start the worker
Phase 1..N: Cycles   - review, analyze, then (review,fix mode) fix, commit, push
Phase Final: Summary - write --- DONE ---, report commits and rejections, or the proposed fixes
```

Track phases with your task-tracking tool if one is available. One task per cycle plus one per `/clear` is plenty.

---

## Phase 0 - Setup

### 0.1 Parse arguments and resolve the settings

- `pane-id` (required): e.g. `%53`. If missing, ask: "Which tmux pane should ReviewAgent run in? (e.g. %53)".
- `target` (optional): PR number, PR URL, `"current branch"`, `"working tree"`. If omitted, the review covers the current branch and its uncommitted changes.
- `cycles`: from the invocation, else `default_cycles`. Integer between 1 and 5. Above 5 - refuse politely; diminishing returns and the worker has usually surfaced everything meaningful by cycle 3, with cycles 4-5 reserved for when the user explicitly wants extra hardening.
- `wiki_last_only`: if `true`, the worker is told to SKIP the project wiki (`docs/wiki/`, or the project's wiki folder if it uses another one) until the last cycle. If `false`, the wiki is reviewed every time. You do not check whether a wiki exists; the instruction says "if it exists".
- Every other setting: resolve it as described in "Settings".

Run every command in this skill as its own Bash call, exactly as shown. The tmux commands, `mktemp -d` and the bundled scripts are pre-approved; chaining them with `;` or `&&`, or adding shell variables, makes Claude Code ask for permission.

### 0.2 Verify the pane

```bash
tmux display-message -p -t <pane-id> '#{pane_id} #{pane_width} #{pane_current_command} #{pane_current_path}'
```

```bash
tmux capture-pane -p -t <pane-id>
```

- If either command errors (`can't find pane`) or the first one prints an empty line (tmux exits 0 with empty output for a missing pane), tell the user: "I cannot see tmux pane `<id>` - check `tmux list-panes -a`." STOP.
- If `#{pane_width}` is below 80, tell the user: "Pane `<id>` is only <width> columns wide. Widen it to at least 80 columns: the agent hard-wraps long lines, so the ready marker would be split and never detected." STOP; check again only after they widen it.
- The worker must be a different pane from your own. SEND and LAUNCH refuse your own pane with exit code `4`; if that happens, STOP and ask the user for the right pane.
- With `restart_worker=true`, the pane must show an idle shell prompt, or an idle Claude Code or Codex prompt (LAUNCH exits that agent first). If it shows anything else (an editor, `ssh`, a running program), STOP and tell the user what you see. If the agent there is mid-task, do not restart it: tell the user to stop or finish that work first, and check the pane again after they say it is idle. LAUNCH does not stop a running task, and the restart ends the agent's conversation.
- With `restart_worker=true` and Claude Code or Codex in the pane, look at the agent's input box in the capture. If it holds any text (an unsent draft, even on several lines), tell the user to clear it and capture the pane again before 0.5; do not clear it yourself. LAUNCH sends a single C-u before `/exit` or `/quit`, which clears only the current line, so an earlier line of a draft would be submitted together with the exit command as a prompt.
- With `restart_worker=true` the pane must have been opened with a plain shell. A pane created with a command (`tmux split-window 'cd repo && claude'`) or one that runs a script or program, even one named `bash` or `sh`, is refused by LAUNCH.
- With `restart_worker=false`, the pane must already run the worker agent. Check it with `"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" --agent <worker_agent> --check <pane-id>`: it prints `OK ...` and exits `0` when the right agent runs there. On `4`, STOP and tell the user what runs in the pane (suggest `restart=true`, or starting the agent themselves). The prompt must be idle; if the agent is mid-task, warn the user and ask whether to proceed - sending a new prompt would interrupt it.
- Note the pane's working directory; mention it in the plan below so the user can catch a wrong repository.

### 0.3 Create the dump directory

Only after every check in 0.2 has passed, create a private dump directory for this run and remember its path:

```bash
mktemp -d
```

The run id is the random part of that directory name (e.g. `tmp.6PJ1k9uCrI` gives `6PJ1k9uCrI`); every phase token starts with it. Do not invent the id yourself: a made-up id repeats across runs, and a marker left in the pane's scrollback by an earlier run with the same id would end the wait at once.

### 0.4 Show the plan

Show the user the plan, then proceed without further confirmation:

> Starting review of PR 947 in pane %53 (repo: <pane path>). Worker: Claude Code, model opus, effort medium, restarted with `claude --model 'opus' --effort medium` - this ends the conversation now open in that pane. Mode: review and fix, 3 cycles, wiki only in the final cycle. After each fix: commit and push, no AI attribution. Reviewers: code-review (effort medium), feature-dev:code-reviewer, alex-loop:code-reviewer, whichever are installed. Let's go.

Adapt the message to the actual settings: show the exact launch command (see 0.5), or "using the agent already running in the pane" with `restart_worker=false`; name every setting that fell back to its built-in default and why. With `restart_worker=true`, if the flags contain no permission setting (Claude Code: `--permission-mode`; Codex: `-a` / `--ask-for-approval`, `-s` / `--sandbox`, or `--dangerously-bypass-approvals-and-sandbox`), add one line: the worker starts in the user's default permission mode, and if that mode asks before every edit or `git push`, each cycle will pause on a permission prompt.

### 0.5 Start the worker

Skip this step when `restart_worker=false`.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/launch-worker.sh" <pane-id> <worker_agent> "<model>" <effort> "<args>"
```

`<model>`, `<effort>` and `<args>` are the chosen agent's `*_model`, `*_effort` and `*_args`. Pass empty flags as `""`. Pass a model or effort of `default` as `default`: LAUNCH then leaves that choice to the agent's own configuration. An override is passed as typed: LAUNCH lowercases the effort (and the `default` keyword) itself and checks it against the chosen agent's values (Claude Code: `low`, `medium`, `high`, `xhigh`, `max`; Codex: `minimal`, `low`, `medium`, `high`, `xhigh`). Pass `<args>` in double quotes, or in single quotes when it contains a double quote; when it contains both kinds of quotes, use single quotes and write each single quote inside as `'\''`. LAUNCH clears a running Claude Code's or Codex's input box, exits the agent (`/exit` or `/quit`), waits for the shell, types the launch command, sends Enter as a separate call and waits until the new agent runs. It builds the command itself:

- Claude Code: `claude [--model '<model>'] [--effort <effort>] [args]`
- Codex: `codex --no-alt-screen [-m '<model>'] [-c 'model_reasoning_effort="<effort>"'] [args]`

LAUNCH exit codes: `0` STARTED; `3` PANE_GONE, EXIT_FAILED (the old agent did not exit, for example because a menu was open) or START_FAILED (the new agent did not come up: command not found, a bad flag; reported a few seconds after the shell is back); `4` REFUSED (your own pane; neither an agent nor the pane's shell at its prompt in the foreground, for example a running script; an agent that is the pane's root process, started with `tmux split-window claude` or `exec claude` instead of from a shell; or a pane created with a command such as `tmux split-window 'cd repo && claude'`: exiting the agent would close the pane, so tell the user to start the agent from a plain shell pane); `64` an invalid model, effort or flags value. On anything but `0`, capture the pane, tell the user what happened in one or two lines and STOP.

A freshly started agent may open a dialog before its prompt: Codex asks to trust the folder or offers an update, Claude Code may ask to log in or to trust the folder. Wait until the screen settles with a marker that can never appear (it was never sent anywhere), run in the background like every WAIT:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh" <pane-id> "<run-id>-startup" 120 8 2 <dump-dir>/startup.txt
```

It normally exits `2` (IDLE) within a few seconds; an animated screen can keep it running until the deadline (exit `1`). Whatever the exit code, capture the pane next (exit `3` with a gone pane: tell the user and STOP):

- An idle prompt of the requested agent: check the model and effort it shows (Claude Code prints them in its header, for example "Opus 5.5 with medium effort"; Codex in its status line, for example "gpt-6 medium"). If they differ from what you asked for, tell the user in one line and continue.
- A dialog or menu: follow "Never SEND into a menu or a dialog". Tell the user what it asks; after they handle it, capture again.
- An error message (unknown option, authentication error): tell the user and STOP.

Check the working directory again with `tmux display-message -p -t <pane-id> '#{pane_current_path}'`; if it differs from the one in the plan, tell the user and STOP.

---

## Phase 1..N - Review cycles

Each cycle has seven steps; in `review` mode it ends after Step E. Steps that depend on ReviewAgent finishing previous work are SEQUENTIAL; nothing else inside a cycle can be parallelized.

### Step A - /clear

For every cycle EXCEPT cycle 1, send `/clear` to wipe ReviewAgent's context (Claude Code and Codex both take `/clear`; do not use Codex's `/new`, which opens a menu). In cycle 1, skip it when 0.5 has just started the worker; otherwise send it only if the pane already has a long history.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" --agent <worker_agent> <pane-id> <<'EOF'
/clear
EOF
```

Then check with `tmux capture-pane -p -t <pane-id>` that the pane shows an idle prompt with an empty conversation; if it still shows the old one, capture again before you go on. (Claude Code blocks a bare foreground `sleep`, so do not try to pause with it.)

### Step B - Send the review request

Make a new phase token for this review phase (e.g. `<run-id>-c<N>r`).

Send one big instruction message that tells ReviewAgent EXACTLY what to do. Write the body in English, on one line (see the tmux rules). It MUST contain the steps below, with the recipes for the worker's agent and the configured reviewers filled in:

```
STEP 0. Review target: <target>. Before anything else, pin the scope down: for a PR, its
   number, base branch and head branch; for a branch, its name, its base branch and the
   commit range <base>...HEAD; for the working tree, the uncommitted changes.
   <cycle-context-line> Every reviewer below gets exactly this scope.

STEP 1. Run these reviewers IN PARALLEL - start all of them before you wait for any - and
   collect each one's complete report: <reviewer list>.
   <one recipe per reviewer, see below>
   The review prompt for every reviewer: 'Review <the scope from STEP 0>. Do not change
   any file. Report every finding with its severity (critical, important or nitpick),
   file:line and a short description. <cycle-context-line> <wiki-instruction>'
   CLI reviewers write into a new directory made with mktemp -d outside the repository;
   delete it after STEP 2. If timeout is not installed, use gtimeout, or run without it
   and stop waiting after 20 minutes. A reviewer that is not installed is skipped; one
   that fails, times out or returns nothing is reported as failed.
   If no reviewer could run, <fallback>.

STEP 2. Merge all reports into a single list. Group by critical / important / nitpick
   (+ a separate wiki block when in scope). For each finding give file:line, a short
   description and which reviewers reported it; mark overlapping findings. Then list
   the reviewers that were skipped or failed, with the reason.

STEP 3. Print the merged list DIRECTLY ON SCREEN in your message (not to a file).

STEP 4. AT THE VERY END print one line, on its own, made of the sentinel
   --- REVIEW IS READY ---
   then one space, then the phase token <phase-token>. Plain text, no formatting.

IMPORTANT:
- NO code changes at this stage! Review only.
- Do not abbreviate or shorten the findings list.
- <wiki-instruction>
- If every reviewer reports no issues - say so explicitly.
- Do not present fewer reports than actually ran, and do not count a skipped or failed
  reviewer as a review.
```

`<target>` - the target from the invocation (PR number, PR URL, `current branch`, `working tree`), or `the current branch and its uncommitted changes` when none was given. When an earlier cycle left the fixes only in the local branch or the working tree, use the target from the cycle context below instead of a PR number: a PR number makes reviewers read the remote PR head.

`<cycle-context-line>`:

- Cycle 1: "This is the first review cycle."
- Later cycles in `review,fix` mode, by what the previous fix did:
  - committed and pushed: "This is cycle N - take into account all commits up to <sha> (<subject>) inclusive. Be picky." Keep the SHA and subject from the worker's fixing report. Paraphrase a subject that contains a single quote, so it does not break the quoted review prompt.
  - committed, not pushed (`commit_policy=commit`, or the push failed): target `current branch`, and "This is cycle N - the fixes are local commits up to <sha> (<subject>), not pushed: review the local branch, not the remote PR head. Be picky."
  - not committed (`commit_policy=none`, or the commit was blocked): target `working tree` plus the branch, and "This is cycle N - the fixes of earlier cycles are uncommitted in the working tree (files: <list>): review the branch including the uncommitted changes. Be picky."
  - no change in the previous cycle: "This is cycle N - no new changes since cycle N-1. Be picky."
- Later cycles in `review` mode: "This is cycle N of a review-only run; the code has not changed since cycle 1. Earlier cycles already found: <file:line plus a few words for each finding>. Look for problems they missed; do not repeat them."

`<wiki-instruction>` - for non-final cycles when `wiki_last_only=true`: "Skip docs/wiki/ (or the wiki folder of the project, if it has one) in this review cycle." For the final cycle, or when `wiki_last_only=false`: "Include docs/wiki/ (or the wiki folder of the project, if it has one) in the review scope."

`<reviewer list>` - the `reviewers` setting, in order, without duplicates. Include only the recipes for the listed reviewers.

**Recipes for a Claude Code worker.** Put the text after each reviewer name into STEP 1, with the placeholders filled in:

- A skill or agent name (anything but `claude` and `codex`, e.g. `code-review`, `feature-dev:code-reviewer`, `alex-loop:code-reviewer`):
  ```
  For <name>: if the Agent tool offers subagent_type <name>, start such a sub-agent with
  the review prompt. Otherwise, if a skill named <name> is available, start a
  general-purpose sub-agent that invokes the <name> skill via the Skill tool with the
  arguments <skill-args>, waits for it to finish and returns its entire final report
  verbatim, every finding with file:line. Otherwise skip <name> as not installed.
  ```
  `<skill-args>` for `code-review` is `<code_review_effort> <scope-arg>`, for example `medium 947`; for other skills it is `<scope-arg>`. Since you do not know the branch name, write `<scope-arg>` as an instruction: "the PR number for a PR, the branch name from STEP 0 for a branch, nothing for uncommitted changes".
- `claude`:
  ```
  For claude: run a separate Claude Code CLI with its default model in the background:
  timeout 1200 claude -p '<review prompt>' --permission-mode dontAsk --allowedTools "Read,Grep,Glob,Bash(git diff *),Bash(git log *),Bash(git show *),Bash(git status *),Bash(gh pr diff *),Bash(gh pr view *)" </dev/null > <dir>/claude.md 2>&1
  ```
- `codex`:
  ```
  For codex: its read-only sandbox has no network, so it cannot fetch a PR itself. Before
  you start the reviewers, save the scope diff from STEP 0 into <dir>/scope.diff (for a
  PR: gh pr diff <number>, or git diff over the fetched PR head range; for a branch: git
  diff <base>...HEAD; for the working tree: git diff HEAD). Then run a separate Codex CLI
  with its default model in the background, with this sentence added to the end of its
  review prompt: The diff of this scope is in <dir>/scope.diff; read it together with the
  files of the local checkout, and fetch nothing from the network.
  timeout 1200 codex exec --sandbox read-only --ephemeral -o <dir>/codex.md '<review prompt>' </dev/null > <dir>/codex.log 2>&1
  ```
  The `claude` reviewer keeps its own `gh` tools and needs no saved diff.
- `<fallback>`:
  ```
  start TWO general-purpose sub-agents in parallel, each with the review prompt and the
  instruction to use a code review skill if one is available, and merge their two reports
  ```

`<review prompt>` is the review prompt from STEP 1 and `<dir>` the directory made with `mktemp -d`; the worker fills both in. The review prompt goes into single quotes on a shell command line, so it must not contain a single quote: paraphrase around one. The prompt stays right after `-p`: `--allowedTools` takes a list, so a prompt after it would be read as one more tool name.

**Recipes for a Codex worker.** Skills and agents of Claude Code are reached through the `claude` CLI:

- A skill or agent name:
  ```
  For <name>: if the claude CLI is installed, run in the background:
  timeout 1200 claude -p '<prompt>' --permission-mode dontAsk --allowedTools "Read,Grep,Glob,Skill,Agent,Bash(git diff *),Bash(git log *),Bash(git show *),Bash(git status *),Bash(gh pr diff *),Bash(gh pr view *)" </dev/null > <dir>/<name>.md 2>&1
  with : replaced by - in the file name, where <prompt> is: Use the <name> skill or agent
  on <the scope from STEP 0>, skill arguments: <skill-args>. Do not change any file.
  Return its entire final report verbatim, every finding with file:line. If no skill or
  agent with this name is available, reply with exactly NOT INSTALLED. Without the claude
  CLI, or on NOT INSTALLED, skip <name> as not installed.
  ```
- `claude` and `codex`: the same text as for a Claude Code worker.
- `<fallback>`:
  ```
  run two independent reviews in parallel - with two of your own sub-agents if you can
  start them, otherwise as two background runs of timeout 1200 codex exec --sandbox
  read-only --ephemeral -o <dir>/review-<1 or 2>.md '<review prompt>' </dev/null > <dir>/review-<1 or 2>.log 2>&1 - each
  with the review prompt, and merge their two reports. The read-only sandbox has no
  network, so for codex exec runs first save the scope diff from STEP 0 into
  <dir>/scope.diff (for a PR: gh pr diff <number>, or git diff over the fetched PR head
  range; for a branch: git diff <base>...HEAD; for the working tree: git diff HEAD) and
  add to their review prompt: The diff of this scope is in <dir>/scope.diff; read it
  together with the files of the local checkout, and fetch nothing from the network.
  ```

A Codex worker runs the CLI reviewers inside its own sandbox: `claude -p` and `codex exec` need network access and their own config directories. If its sandbox blocks them, Codex asks for approval (a dialog for the user, see the menu rule) or the reviewer fails; the run goes on with the reviewers that worked.

Send the body with SEND, then check that it was submitted.

### Step C - Wait for the review marker

A review phase with several parallel reviewers commonly takes 5-10 minutes, longer with CLI reviewers or high effort. Start WAIT with the Bash tool's `run_in_background` option, so you are notified when it exits instead of polling:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh" <pane-id> "--- REVIEW IS READY --- <phase-token>" 1800 300 15 <dump-dir>/cycle<N>-review.txt
```

Arguments: pane, marker, timeout seconds (30 min hard wall for a review phase), idle seconds (screen unchanged for 5 min), poll seconds, dump file. The marker is passed to the script, not sent to the pane, so assembling it here is fine. On every exit except PANE_GONE the script writes the last 3000 lines of the pane to the dump file and prints its path.

On exit:

- `0` (FOUND) -> proceed to Step D.
- `2` (IDLE) -> the worker stopped without the marker. Handle it per "Resilience", then start WAIT again with the rest of the budget: the new timeout is the old one minus the `elapsed=` value WAIT printed.
- `1` (TIMEOUT) or `3` (PANE_GONE or DUMP_FAILED) -> see "Resilience". Never triage from a dump that WAIT did not confirm.
- `64` (usage error) -> your WAIT call had bad arguments (for example a timeout with a leading zero or a negative value after subtracting `elapsed=`). Fix the call and start WAIT again. Never treat it as FOUND or IDLE, and never read a dump for it: none was written.

FOUND needs a confirmation: when WAIT first sees the marker, it polls once more after min(poll seconds, 5) and reports FOUND only if the marker is still there and the visible screen has not changed. The worker's TUI hard-wraps long lines, so a sentence that quotes the marker can put it at the start of a screen line while the worker is still printing; a changing screen means the worker is still busy, and WAIT keeps polling. The deadline still wins over a pending match.

WAIT has finished only when the harness delivers its completion notification with the status line. Until then, do nothing: no dump file exists yet, and guessing the result leads to acting on a review that has not happened.

Do NOT spam the worker with status pings - it cannot respond mid-task and you would interrupt it.

### Step D - Read the full report

Read the dump file with the `Read` tool and find the merged report between your request and the marker line. If the dump cuts off the start of the report, send: "Print the merged findings list again in full. At the end print one line made of the sentinel `--- REVIEW IS READY ---`, one space, then the phase token <new-token>." Then run WAIT for that new marker (new dump file name) before you go on - never dispatch fixes from a partial list.

When the worker runs in the alternate screen (a Codex that LAUNCH did not start, for example), the dump holds only the last screen, so even a reprint may not fit. If the dump does not contain the whole merged report, send: "Write the complete merged findings list, nothing shortened, to the file `<dump-dir>/cycle<N>-report.md`. Change no other file. Then print one line made of the sentinel `--- REVIEW IS READY ---`, one space, then the phase token <new-token>." Run WAIT for that new marker, then Read that file. Same fallback for the fixing report in Step G, with `<dump-dir>/cycle<N>-fix-report.md` and the sentinel `--- FIXING IS READY ---`.

The dump directory lies outside the worker's repository, so a sandboxed or restricted worker may be unable to write there. If the worker reports that it cannot write the file (sandbox, refusal, a blocked write), send: "Write the same report instead to a file inside your repository whose path `git check-ignore` confirms is ignored. Print its absolute path. Never commit that file. Then print one line made of the sentinel `--- REVIEW IS READY ---` (or `--- FIXING IS READY ---`), one space, then the phase token <new-token>." Run WAIT for that new marker, then Read the printed path. If WAIT ends IDLE at this step because the worker waits on a permission prompt for the write, do not answer it: follow "Never SEND into a menu or a dialog".

If the report says some reviewers were skipped as not installed or failed, note it for the Final summary. If not a single reviewer ran, not even the fallback, tell the user what the worker reported and STOP.

If every reviewer reports no issues, skip the rest of this cycle: there is nothing to fix, so further cycles add nothing. If this review already covered `docs/wiki/` (the last cycle, or `wiki_last_only=false`), go to Phase Final. Otherwise run one more cycle as the last one, with the wiki in scope, and finish after it.

### Step E - Critical analysis (this is where you actually earn your keep)

For every finding, decide one of three outcomes:

1. **FIX** - accept, dispatch to worker.
2. **VERIFY THEN DECIDE** - finding contains an unverified assumption ("possibly unused import", "maybe duplicates logic"). Ask worker to grep/inspect first; fix only if real.
3. **REJECT AS FALSE POSITIVE** - finding contradicts framework docs, project convention, or basic correctness. Tell worker to skip it AND to write the rejection (with reason) into the FIXING report so the audit trail is preserved.

Heuristics:

- **Security issues** get upgraded. A token leak in logs, a header dropped, a secret in a URL - even if the reviewers put it under "Important" - call it out as the top priority. Strict human reviewers will treat it as a blocker.
- **Pydantic / framework idioms** are a common false-positive source. If a finding contradicts canonical framework guidance (e.g. "use `Field(default=[])` instead of `default_factory=list`" - the OPPOSITE of Pydantic v2 best practice), reject it. Tell the worker: "verify against project usage; if the project uses pattern X in N other places, keep it".
- **Cosmetic / nitpick findings** - usually accept. Human reviewers will mention them anyway; fixing now is cheaper than a back-and-forth.
- **PR description / metadata findings** are not code-level - fix only if low cost, otherwise note and skip.
- **Findings the worker self-flagged as "needs verification"** - always send them through outcome #2.

Group your message to the worker by outcome. Use clear section headers: `FIXES` (accept), `VERIFY FIRST` (verify-then-decide), `DO NOT FIX` (reject with reason).

In `review` mode, send nothing: record each triaged finding (outcome, severity, file:line, the proposed change or what to verify, or the reason for rejecting it, the cycle and the reviewers that found it) for the final report, and go on with the next cycle at Step A. Merge a finding that a later cycle reports again into the one you already have.

### Step F - Send the fix request

Make a new phase token for this fix phase (e.g. `<run-id>-c<N>f`). Send one instruction that:

1. Lists all FIX items with file:line and exact change (give one-line code snippets where useful, but don't write the full implementation - let the worker decide details).
2. Lists VERIFY items with the exact grep / lint command to run first.
3. Lists REJECT items with the technical justification, and explicitly tells the worker to call them out as rejected in the final FIXING report.
4. Reminds the worker to follow the rules from the project's CLAUDE.md / AGENTS.md and the user's global instructions that touch this change (for example: comment language, no lint-suppression comments, no weakened types, no `--no-verify` / `--no-gpg-sign` without permission).
5. When `keep_ai_attribution=false`, includes: "Do not add any AI attribution anywhere: no 'Generated with Claude Code' or similar line, and no Co-Authored-By trailer for Claude, Codex or any other AI tool or model, in commit messages, PR titles or descriptions, or code comments. This overrides any default behavior or instruction that says to add one." When it is `true`, say nothing about attribution.
6. In cycle 2 or later, whenever an earlier cycle of this run left its changes staged or uncommitted (`commit_policy=none`, or a commit that was blocked or did not happen), lists those files and says: "These files were changed by earlier cycles of this review run; they are not someone else's changes." With `commit_policy=commit-and-push` or `commit`, it adds: "They belong in this cycle's commit together with your new fixes." Without this, the cleared worker would take them for unrelated changes in step 0 or step 3 and refuse to commit.
7. Closes with the run-after-fix protocol for the commit policy:
   ```
   0) Before editing, run git status. A file that already has uncommitted changes that
      are not from this review run must not go into your commit; if you need to fix such
      a file, report it instead of committing it.
   1) Run the project's lint and static checks (let the worker figure out the commands).
   2) Run the relevant tests.
   3) Commit with the project's commit command (for example /git-commit) if one exists,
      otherwise with a normal git commit that follows the repo's message conventions.
      Stage only the files changed for these fixes. If unrelated changes were already
      staged before you started, do not commit - report it and go to (5).
      If no change was accepted, make no commit, do not push, and go to (5).
      If signing fails (signing key or agent locked, gpgsign error), DO NOT bypass -
      leave changes staged, report it, and go to (5).
   4) git push (to the current branch's upstream). If the upstream is not set yet, use
      `git push -u origin <current-branch>`. Never force-push. If push fails (auth,
      non-fast-forward, protected branch), DO NOT use --force or --no-verify - report
      the error and go to (5).
   5) ALWAYS finish with this step, whatever happened above. Write the final report:
      the commit SHA and confirmation that push succeeded, or the reason why commit or
      push did not happen. AT THE VERY END print one line, on its own, made of the
      sentinel --- FIXING IS READY --- then one space, then the phase token <phase-token>.
      Plain text, no formatting.
   ```
   That is the protocol for `commit-and-push`. For `commit`, replace step 4 with "4) Do not push; the commits stay local." and in step 5 report the commit SHA instead of the push result. For `none`, replace step 3 with "3) Do not commit and do not stage anything; leave the changes in the working tree.", step 4 with "4) Do not push.", and in step 5 report the list of files you changed instead of a commit SHA. Steps 0, 1, 2 and the closing line of step 5 stay the same in every policy.

Send it with SEND (one line), then check that it was submitted.

### Step G - Wait for the fixing marker

Fixing phases can be longer than review phases (often 8-15 min for non-trivial cycles, longer if the worker hits API hiccups). Same pattern as Step C with a higher ceiling (about 1 h hard wall):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh" <pane-id> "--- FIXING IS READY --- <phase-token>" 3600 300 15 <dump-dir>/cycle<N>-fix.txt
```

Exit codes are handled as in Step C, `64` included: fix the call and start WAIT again, never treat it as FOUND or IDLE, never read a dump for it.

On FOUND: read the dump (if it does not hold the whole fixing report, use the file fallback from Step D) and keep for the next cycle's context: the new commit SHA and subject and whether the push landed (`commit-and-push`), the commit SHA (`commit`), or the changed files (`none`). If the worker reports that the commit was BLOCKED (e.g. signing failed, unrelated staged changes) or that the push failed (auth, non-fast-forward, protected branch), DO NOT pressure it to bypass - note it and proceed to the next cycle; the user will resolve it out-of-band. Flag it in your Final summary.

### Resilience - when something goes off-script

When WAIT exits with IDLE, look at the pane before acting. Long tool calls can leave the screen still for a while; if the pane shows the worker still busy, start WAIT again. If unsure, start WAIT once more with idle seconds `60`; only if it exits IDLE again, act. Every message you send here follows the tmux rules (SEND, one line, sentinel and token apart):

- **`API Error` / `socket connection was closed` / a stream or rate-limit error and the worker stopped** - send a short prompt: "Saw you hit an API error. Continue from where you left off and drive it all the way to the end, including the final sentinel line with the phase token <phase-token>." Do NOT re-send the whole instruction; the worker has it in scrollback. Do not interrupt a worker that is retrying on its own.
- **Worker asks a clarifying question in plain text** (the normal input box is empty and waiting, no option list on screen) - the user is meant to be hands-off; you make the call. Answer with SEND in one line: the most reasonable choice and a one-line reason.
- **Worker shows a menu, a question with choices, or a permission or approval prompt** (e.g. "Do you want to proceed?" with `1. Yes` / `2. No`, or Codex asking to run a command) - do NOT answer or approve it by sending keys, see "Never SEND into a menu or a dialog". Pause the run and tell the user what the worker is asking or which permission it wants (one line, no secrets). After the user handles it, resume with WAIT for the same marker.
- **Worker silently stops without the marker** - the capture shows its last action. If it claims it's done but forgot the marker, send: "Print one line made of the sentinel `--- FIXING IS READY ---` (or `--- REVIEW IS READY ---`), one space, then the phase token <phase-token>."
- **Hard timeout reached** - stop waiting and report the situation to the user: what the worker was doing, in your own words, with at most a few relevant lines quoted and any token, key, password or private URL masked. Do not loop forever.
- **Pane gone or dump failed** - stop and report; do not search for another pane on your own.
- **The agent in the pane exited** (SEND exits `4` and the pane shows a shell) - STOP and report; do not restart it in the middle of a run.
- **Commit fails** - the worker should already report this. DO NOT push it to use `--no-verify` or `--no-gpg-sign`. Note it, continue with the next cycle (the fixes stay staged), and tell the user in the Final summary to unlock the signing key / fix the hook out-of-band.
- **git push fails** - common causes: upstream not set, remote rejects (auth, branch protection, non-fast-forward), or a Codex sandbox without network access. DO NOT use `--force` or `--no-verify`. Note the error (mask any token or credential in it), continue to the next cycle without retrying push, and report it in the Final summary; the user resolves it out-of-band.

---

## Phase Final - Summary

After the last cycle (or an early end because every reviewer was clean):

1. Write `--- DONE ---` as your own message line so the user can grep it.
2. In `review,fix` mode, produce a tight summary:
   - Number of cycles run, the worker agent with its model and effort, the reviewers that ran and those skipped or failed.
   - Number of findings per cycle (Critical/Important/Nitpick) and how many were fixed vs. rejected.
   - By commit policy: the new commit SHAs in order with one-line subjects (`commit-and-push`, `commit` - say that the commits are local and not pushed), or the files changed and left uncommitted (`none`).
   - Any findings explicitly rejected as false positives, with the justification.
   - Any commits that did NOT land (signing failure, etc.) or pushes that did NOT go through (auth, branch protection).
   - What's left for the user (manual E2E, anything the worker explicitly deferred, unresolved signing/push failures, a push when the policy was `commit`, a commit when it was `none`).
3. In `review` mode, produce the report of proposed fixes instead: every triaged finding from all cycles, deduplicated, grouped `FIX`, `VERIFY FIRST` and `DO NOT FIX`, most severe first. For each: severity, file:line, the proposed change (or what to verify, or why it is rejected), the cycles and the reviewers that found it. Start with one line on the number of cycles, the worker and the reviewers that ran, skipped or failed. The report goes into your reply, not into a file, unless the user asked for a file.
4. Delete the run's dump directory (it holds pane history that may include unrelated or sensitive output), unless the user asked to keep it; if kept, give its path. Do the same whenever the run ends early after 0.3, whatever the reason: every STOP (SEND or LAUNCH exit `3` or `4`, no reviewer could run, timeout, pane gone, dump failed), a pause the user decides not to resume, or a user abort. A STOP in 0.1 or 0.2 leaves nothing to delete, because the directory does not exist yet.

Mark all cycle tasks completed. Leave the worker agent running in the pane. Do NOT post to the PR or take any GitHub-side actions - those are user actions.

---

## What this skill does NOT do

- Does not read the code under review itself. The whole point is that ReviewAgent does the heavy lifting in a separate pane / context budget.
- Does not post comments on the PR or take any GitHub-side actions - those are user-only.
- Does not bypass signing (`--no-gpg-sign`), skip hooks (`--no-verify`), or force-push.
- Does not approve permission prompts or answer dialogs in the worker pane.
- Types into a shell only through LAUNCH, and only the launch command LAUNCH builds from the settings; SEND never types into a shell.
- Does not switch the worker's model with `/model` (that would change the user's default model for new sessions); it restarts the worker with command-line flags instead.
- Does not auto-trigger from generic natural-language asks. It runs only on the slash command or on an explicit request, from the user, a skill or an agent, to run `two-agents-review` by name.
- Does not create more than 5 cycles - diminishing returns.
- Does not run the reviews in the current Claude session; the whole pipeline lives in the worker pane.

---

## Tmux cheat sheet (for this skill specifically)

```bash
# Verify the pane is alive and see what runs there
tmux display-message -p -t %53 '#{pane_id} #{pane_current_command} #{pane_current_path}'

# Check that the worker agent runs there (prints OK and exits 0)
"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" --agent codex --check %53

# Restart the worker with a model and effort
"${CLAUDE_PLUGIN_ROOT}/scripts/launch-worker.sh" %53 claude "opus" medium ""

# Send a prompt (SEND types the text, then Enter as a separate call)
"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" --agent claude %53 <<'EOF'
your prompt here
EOF

# Submit a prompt that is still sitting in the input box
"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" --agent claude --enter %53

# Read the visible screen
tmux capture-pane -p -t %53

# Wait for a marker in the background; the dump file gets the last 3000 lines
"${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh" %53 "--- REVIEW IS READY --- k3f9-c1r" 1800 300 15 <dump-dir>/cycle1-review.txt

# List all panes if user gave wrong id
tmux list-panes -a
```

---

## Tone of your messages to ReviewAgent

ReviewAgent is competent but takes instructions literally and benefits from explicit acceptance criteria. Be precise:

- Tell it exactly which file:line to touch.
- Give one-line code snippets for non-trivial changes - but don't write the full implementation, leave room for judgement.
- Always state the post-fix protocol for the commit policy (lint -> tests -> commit -> git push -> sentinel line with the phase token, or the reduced variant).
- Always remind it which CLAUDE.md / AGENTS.md rules apply, and, unless `keep_ai_attribution=true`, that no AI attribution goes anywhere.
- Always tell it to leave changes staged rather than bypass signing.

Write your instructions to ReviewAgent in English. Avoid hedging - hedging produces hedged work. Save the hedging for your reply to the user.
