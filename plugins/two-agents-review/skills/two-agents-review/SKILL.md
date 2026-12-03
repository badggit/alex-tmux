---
name: two-agents-review
description: "Orchestrate an iterative code review of a pull request, branch, or working tree through a second Claude Code instance (the ReviewAgent) already running in another tmux pane. Each cycle: tell the ReviewAgent to run /review twice in parallel through the Agent tool and merge both reports into one prioritized list, wait for its ready marker, critically triage every finding (fix, verify first, or reject as a false positive with a technical reason; upgrade missed security issues), then send the fixes and wait while it lints, tests, commits and pushes. Repeats for 1 to 5 cycles (default 3). Required argument: the worker's tmux pane id, for example %53. Optional: review target, cycles, wiki-last-only flag, review command. Run only on an explicit /two-agents-review invocation, never from a natural-language request such as 'review the PR in the other tmux window'."
argument-hint: "<pane-id> [target] [cycles=3] [wiki-last-only=true] [review-command=/review]"
disable-model-invocation: true
allowed-tools: Bash(tmux capture-pane *), Bash(tmux display-message *), Bash(tmux list-panes *), Bash(mktemp -d), Bash("${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" *), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh *), Bash("${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh" *), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh *)
---

# Two-Agents Review Orchestrator

Arguments given by the user: `$ARGUMENTS`

## Invocation

This skill runs ONLY when explicitly invoked via the slash command:

```
/two-agents-review <tmux-pane-id> [target] [cycles=3] [wiki-last-only=true] [review-command=/review]
```

The first positional argument - the tmux pane id, e.g. `%53` - is REQUIRED. If it is missing, ask once and proceed. Other arguments are optional. Quote a target that contains spaces.

Examples:

```
/two-agents-review %53
/two-agents-review %53 947
/two-agents-review %53 https://git.example.com/org/repo/pull/947 3
/two-agents-review %53 "current branch" 2 false
/two-agents-review %53 947 3 true /code-review
```

If you find yourself about to start this skill from a natural-language request like "review the PR in the other tmux window for me" - STOP and tell the user:

> To run a tmux-driven review, type `/two-agents-review <pane-id> [target]`. I do not start without an explicit invocation.

## Role

You are the **quality control supervisor**. You never read the code under review yourself - that is the worker agent's job. You orchestrate cycles, critically analyze the worker's findings list, and decide which findings to fix vs. reject. Be opinionated: lean toward fixing nitpicks because human reviewers will be strict, but call out clearly-wrong findings with technical justification and tell the worker to skip them.

## Vocabulary

- **ReviewAgent** - the Claude Code instance running in the target tmux pane. You communicate with it exclusively through SEND (below) and `tmux capture-pane`.
- **Cycle** - one round of: optional `/clear` -> review request -> analysis -> fix request -> commit -> push.
- **Sentinels** - the fixed texts `--- REVIEW IS READY ---` and `--- FIXING IS READY ---` that ReviewAgent prints at the end of each phase.
- **Phase token** - a short unique tag you make up for every message that expects a marker, e.g. `k3f9-c2r` (run id, cycle number, `r` for review or `f` for fix; add `2`, `3`, ... for follow-ups). ReviewAgent prints the sentinel, one space, and the token as one line. That full line is the **marker** you wait for.
- **SEND** - the bundled script `"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh"`.
- **WAIT** - the bundled script `"${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh"`.

## The tmux rules that are never broken

1. **Text and Enter are two separate `send-keys` calls.** Combining them in one call silently drops one of them in Claude Code's prompt buffer. SEND does this for you: it types stdin literally, waits a second, then sends `Enter` on its own. Always use SEND; do not call `tmux send-keys` yourself.
2. **The assembled marker never appears in anything you send.** Your instructions name the sentinel and the phase token separately ("print the sentinel, one space, then the phase token"). The pane echoes your prompt; if the echo contained the full marker, WAIT would fire before the work is done.
3. **One line per message.** SEND turns newlines and tabs into spaces, so multi-line code snippets lose their layout. Keep snippets to one line, or describe the change in words.
4. **Mind the first character.** Claude Code treats a message that starts with `!` as a bash command and one that starts with `#` as a memory note; SEND refuses such text with exit code `64`, so reword it. Start a message with `/` only for a real slash command (`/clear`, the review command).

Send a message with a quoted heredoc, so quotes, `$` and backticks pass through literally:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" %53 <<'EOF'
your instruction text here
EOF
```

After every SEND that exited `0`, capture the pane (`tmux capture-pane -p -t <pane-id>`) and look at its last lines. If your text, or a `[Pasted text ...]` placeholder, still sits in the input box instead of being submitted, run `"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" --enter <pane-id>` once.

SEND exit codes: `0` sent, `3` pane not found or the send failed, `4` refused (your own pane, or a pane whose foreground process is not Claude Code: it accepts `claude`, `claude-code`, a bare version number such as `2.1.3`, or `node` only when a process in the pane's foreground process group runs the Claude Code entry point, not merely a command line that contains the word `claude`), `64` usage error (empty text, or text that starts with `!` or `#`). SEND splits long text into chunks of about 4000 bytes, because tmux rejects a command over about 16 KB, turns newlines and tabs into spaces and deletes every other control character. On `3` or `4`, STOP and report to the user; do not retry with raw `tmux send-keys`. After `3` with `SEND_FAILED`, capture the pane first: a send that failed halfway leaves the first chunks typed in the worker's input box. If any part of your prompt sits there, do not run `--enter` and do not SEND anything else, since that would submit or extend a truncated instruction; STOP and tell the user to clear the worker's input box before the run resumes.

**Never SEND into a menu or a dialog.** SEND types text and then presses Enter; in a selection menu, an AskUserQuestion dialog or a permission prompt the text is dropped or read as hotkeys, and Enter picks the highlighted option, often "Yes". So before every SEND that answers the worker or nudges it after WAIT stopped (Resilience, the report fallbacks in Steps D and G), capture the pane. If its last lines show a numbered option list (`1. Yes`, `2. No`, a cursor mark in front of an option), a question with choices, or a permission prompt ("Do you want to proceed?", "Do you want to make this edit"), do not type anything: pause the run, tell the user in one line what the worker is asking (no secrets), and wait for the user. After the user handles it, resume with WAIT for the same marker. Only a free-text question asked in the normal input box may be answered with SEND.

## High-level workflow

```
Phase 0: Setup       - parse args, verify the pane, confirm intent
Phase 1..N: Cycles   - review, analyze, fix, commit, push (repeat for `cycles`)
Phase Final: Summary - write --- DONE ---, report all commits and rejections
```

Track phases with your task-tracking tool if one is available. One task per cycle plus one per `/clear` is plenty.

---

## Phase 0 - Setup

### 0.1 Parse arguments

- `pane-id` (required): e.g. `%53`. If missing, ask: "Which tmux pane is ReviewAgent running in? (e.g. %53)".
- `target` (optional): PR number, PR URL, `"current branch"`, `"working tree"`. If omitted, pass an empty target and let the review command decide.
- `cycles` (optional, default 3): integer between 1 and 5. Above 5 - refuse politely; diminishing returns and the worker has usually surfaced everything meaningful by cycle 3, with cycles 4-5 reserved for when the user explicitly wants extra hardening.
- `wiki-last-only` (optional, default `true`): if `true`, the worker is told to SKIP the project wiki (`docs/wiki/`, or the project's wiki folder if it uses another one) until the last cycle. Set `false` if the user wants the wiki reviewed every time. You do not check whether a wiki exists; the instruction says "if it exists".
- `review-command` (optional, default `/review`): the review slash command available in the worker session, e.g. `/code-review`. You cannot list the worker's commands; if a review stream reports that the command does not exist, stop and ask the user which one to use.

Run every command in this skill as its own Bash call, exactly as shown. The tmux commands, `mktemp -d` and the two bundled scripts are pre-approved; chaining them with `;` or `&&`, or adding shell variables, makes Claude Code ask for permission.

### 0.2 Verify the pane

```bash
tmux display-message -p -t <pane-id> '#{pane_id} #{pane_width} #{pane_current_command} #{pane_current_path}'
```

```bash
tmux capture-pane -p -t <pane-id>
```

- If either command errors (`can't find pane`) or the first one prints an empty line (tmux exits 0 with empty output for a missing pane), tell the user: "I cannot see tmux pane `<id>` - check `tmux list-panes -a`." STOP.
- If `#{pane_width}` is below 80, tell the user: "Pane `<id>` is only <width> columns wide. Widen it to at least 80 columns: Claude Code hard-wraps long lines, so the ready marker would be split and never detected." STOP; check again only after they widen it.
- The worker must be a different pane from your own. SEND refuses your own pane with exit code `4`; if that happens, STOP and ask the user for the right pane.
- The pane must show an idle Claude Code prompt. If it shows a shell, a different agent (Codex, Gemini, ...), or anything else, STOP and tell the user what you see; check again only after they fix it. If it is a Claude Code instance that is mid-task, warn the user and ask whether to proceed - sending a new prompt would interrupt it.
- The worker should run in a permission mode that does not stop for every edit or `git push` (for example auto mode). Otherwise each cycle pauses on a permission prompt (see Resilience).
- Note the pane's working directory; mention it in the plan below so the user can catch a wrong repository.

### 0.3 Create the dump directory

Only after every check in 0.2 has passed, create a private dump directory for this run and remember its path:

```bash
mktemp -d
```

The run id is the random part of that directory name (e.g. `tmp.6PJ1k9uCrI` gives `6PJ1k9uCrI`); every phase token starts with it. Do not invent the id yourself: a made-up id repeats across runs, and a marker left in the pane's scrollback by an earlier run with the same id would end the wait at once.

### 0.4 Confirm intent

Show the user the plan, then proceed without further confirmation:

> Starting review of PR 947 through ReviewAgent in pane %53 (repo: <pane path>). Cycles: 3. Wiki - only in the final cycle. Let's go.

Adapt the message to the actual args.

---

## Phase 1..N - Review cycles

Each cycle has seven steps. Steps that depend on ReviewAgent finishing previous work are SEQUENTIAL; nothing else inside a cycle can be parallelized.

### Step A - /clear

For every cycle EXCEPT cycle 1, send `/clear` to wipe ReviewAgent's context. In cycle 1, send it only if the pane already has a long history.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" <pane-id> <<'EOF'
/clear
EOF
```

Then check with `tmux capture-pane -p -t <pane-id>` that the pane shows an idle prompt with an empty conversation; if it still shows the old one, capture again before you go on. (Claude Code blocks a bare foreground `sleep`, so do not try to pause with it.)

### Step B - Send the review request

Make a new phase token for this review phase (e.g. `<run-id>-c<N>r`).

Send one big instruction message that tells ReviewAgent EXACTLY what to do. Tailor by cycle number:

- **Cycle 1**: introduce the target, no prior context.
- **Cycle 2+**: mention the latest commit SHA and short subject from the previous cycle's fix. This forces both sub-agents to see the freshly fixed state. Keep that SHA in your working context (the worker reports it in its fixing report). If the previous cycle made no commit, say "no new commits since cycle N-1" instead. If the previous push did not land, use `current branch` as the target (a PR number would fetch the remote PR head) and say the fixes are in the local HEAD. If the previous commit was blocked, use `working tree` as the target and say the fixes are staged.
- **Final cycle**: explicitly include the wiki in scope (if `wiki-last-only=true`). Otherwise include it from cycle 1.

The instruction body MUST include all four steps below. Write the body in English, on one line (see the tmux rules):

```
STEP 1. Launch <review-command> <target-args> in TWO PARALLEL streams via the Agent tool
   (subagent_type=general-purpose). Send both invocations in a single message.
   Prompt for each agent:
   'Invoke the <review-command without slash> skill with arguments "<target-args>" via the
   Skill tool. Wait for full completion. Return the ENTIRE final review report verbatim,
   including every finding with file:line and a short description. <cycle-context-line>
   <wiki-instruction>'

STEP 2. Compare the two reports and merge them into a single list. Group by:
   critical / important / nitpick (+ a separate wiki block when in scope).
   Mark overlapping findings between the two reviews.
   For each finding, include file:line and a short description.

STEP 3. Print the merged list DIRECTLY ON SCREEN in your message (not to a file).

STEP 4. AT THE VERY END print one line, on its own, made of the sentinel
   --- REVIEW IS READY ---
   then one space, then the phase token <phase-token>. Plain text, no formatting.

IMPORTANT:
- NO code changes at this stage! Review only.
- Do not abbreviate or shorten the findings list.
- <wiki-instruction>
- If both reviews say LGTM / no issues - say so explicitly.
- If one of the two review agents fails, say so explicitly; do not present one report as two.
```

`<cycle-context-line>` - for cycle 1: "This is the first review cycle." For later cycles: "This is cycle N - take into account all commits up to <sha> (<subject>) inclusive. Be picky." Paraphrase a subject that contains a single quote, so it does not break the quoted agent prompt.

`<wiki-instruction>` - for non-final cycles when `wiki-last-only=true`: "Skip docs/wiki/ (or the project's wiki folder, if it has one) in this review cycle." For the final cycle, or when `wiki-last-only=false`: "Include docs/wiki/ (or the project's wiki folder, if it has one) in the review scope."

Send the body with SEND, then check that it was submitted.

### Step C - Wait for the review marker

Each review phase typically takes 3-8 minutes per parallel agent, so a single review phase commonly lands at 5-10 min. Start WAIT with the Bash tool's `run_in_background` option, so you are notified when it exits instead of polling:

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

When the worker runs in the alternate screen, the dump holds only the last screen, so even a reprint may not fit. If the dump does not contain the whole merged report, send: "Write the complete merged findings list, nothing shortened, to the file `<dump-dir>/cycle<N>-report.md`. Change no other file. Then print one line made of the sentinel `--- REVIEW IS READY ---`, one space, then the phase token <new-token>." Run WAIT for that new marker, then Read that file. Same fallback for the fixing report in Step G, with `<dump-dir>/cycle<N>-fix-report.md` and the sentinel `--- FIXING IS READY ---`.

The dump directory lies outside the worker's repository, so a sandboxed or restricted worker may be unable to write there. If the worker reports that it cannot write the file (sandbox, refusal, a blocked write), send: "Write the same report instead to a file inside your repository whose path `git check-ignore` confirms is ignored. Print its absolute path. Never commit that file. Then print one line made of the sentinel `--- REVIEW IS READY ---` (or `--- FIXING IS READY ---`), one space, then the phase token <new-token>." Run WAIT for that new marker, then Read the printed path. If WAIT ends IDLE at this step because the worker waits on a permission prompt for the write, do not answer it: follow "Never SEND into a menu or a dialog".

If both reviews report no issues, skip Steps E-G for this cycle: there is nothing to fix, so further cycles add nothing. If this review already covered `docs/wiki/` (the last cycle, or `wiki-last-only=false`), go to Phase Final. Otherwise run one more cycle as the last one, with the wiki in scope, and finish after it.

### Step E - Critical analysis (this is where you actually earn your keep)

For every finding, decide one of three outcomes:

1. **FIX** - accept, dispatch to worker.
2. **VERIFY THEN DECIDE** - finding contains an unverified assumption ("possibly unused import", "maybe duplicates logic"). Ask worker to grep/inspect first; fix only if real.
3. **REJECT AS FALSE POSITIVE** - finding contradicts framework docs, project convention, or basic correctness. Tell worker to skip it AND to write the rejection (with reason) into the FIXING report so the audit trail is preserved.

Heuristics:

- **Security issues** get upgraded. A token leak in logs, a header dropped, a secret in a URL - even if both sub-agents put it under "Important" - call it out as the top priority. Strict human reviewers will treat it as a blocker.
- **Pydantic / framework idioms** are a common false-positive source. If a finding contradicts canonical framework guidance (e.g. "use `Field(default=[])` instead of `default_factory=list`" - the OPPOSITE of Pydantic v2 best practice), reject it. Tell the worker: "verify against project usage; if the project uses pattern X in N other places, keep it".
- **Cosmetic / nitpick findings** - usually accept. Human reviewers will mention them anyway; fixing now is cheaper than a back-and-forth.
- **PR description / metadata findings** are not code-level - fix only if low cost, otherwise note and skip.
- **Findings the worker self-flagged as "needs verification"** - always send them through outcome #2.

Group your message to the worker by outcome. Use clear section headers: `FIXES` (accept), `VERIFY FIRST` (verify-then-decide), `DO NOT FIX` (reject with reason).

### Step F - Send the fix request

Make a new phase token for this fix phase (e.g. `<run-id>-c<N>f`). Send one instruction that:

1. Lists all FIX items with file:line and exact change (give one-line code snippets where useful, but don't write the full implementation - let the worker decide details).
2. Lists VERIFY items with the exact grep / lint command to run first.
3. Lists REJECT items with the technical justification, and explicitly tells the worker to call them out as rejected in the final FIXING report.
4. Reminds the worker to follow the rules from the project's CLAUDE.md / AGENTS.md and the user's global instructions that touch this change (for example: comment language, no lint-suppression comments, no weakened types, no `--no-verify` / `--no-gpg-sign` without permission, no AI attribution in commits).
5. Closes with the run-after-fix protocol:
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

Send it with SEND (one line), then check that it was submitted.

### Step G - Wait for the fixing marker

Fixing phases can be longer than review phases (often 8-15 min for non-trivial cycles, longer if the worker hits API hiccups). Same pattern as Step C with a higher ceiling (about 1 h hard wall):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/wait-for-sentinel.sh" <pane-id> "--- FIXING IS READY --- <phase-token>" 3600 300 15 <dump-dir>/cycle<N>-fix.txt
```

Exit codes are handled as in Step C, `64` included: fix the call and start WAIT again, never treat it as FOUND or IDLE, never read a dump for it.

On FOUND: read the dump (if it does not hold the whole fixing report, use the file fallback from Step D), extract the new commit SHA + subject (and confirm the push landed) and remember them for the next cycle's context. If the worker reports that the commit was BLOCKED (e.g. signing failed, unrelated staged changes) or that the push failed (auth, non-fast-forward, protected branch), DO NOT pressure it to bypass - note it and proceed to the next cycle; the user will resolve it out-of-band. Flag it in your Final summary.

### Resilience - when something goes off-script

When WAIT exits with IDLE, look at the pane before acting. Long tool calls can leave the screen still for a while; if the pane shows the worker still busy, start WAIT again. If unsure, start WAIT once more with idle seconds `60`; only if it exits IDLE again, act. Every message you send here follows the tmux rules (SEND, one line, sentinel and token apart):

- **`API Error` / `socket connection was closed` and the worker stopped** - send a short prompt: "Saw you hit an API error. Continue from where you left off and drive it all the way to the end, including the final sentinel line with the phase token <phase-token>." Do NOT re-send the whole instruction; the worker has it in scrollback. Do not interrupt a worker that is retrying on its own.
- **Worker asks a clarifying question in plain text** (the normal input box is empty and waiting, no option list on screen) - the user is meant to be hands-off; you make the call. Answer with SEND in one line: the most reasonable choice and a one-line reason.
- **Worker shows a menu, a question with choices, or a permission prompt** (e.g. "Do you want to proceed?" with `1. Yes` / `2. No`) - do NOT answer or approve it by sending keys, see "Never SEND into a menu or a dialog". Pause the run and tell the user what the worker is asking or which permission it wants (one line, no secrets). After the user handles it, resume with WAIT for the same marker.
- **Worker silently stops without the marker** - the capture shows its last action. If it claims it's done but forgot the marker, send: "Print one line made of the sentinel `--- FIXING IS READY ---` (or `--- REVIEW IS READY ---`), one space, then the phase token <phase-token>."
- **Hard timeout reached** - stop waiting and report the situation to the user: what the worker was doing, in your own words, with at most a few relevant lines quoted and any token, key, password or private URL masked. Do not loop forever.
- **Pane gone or dump failed** - stop and report; do not search for another pane on your own.
- **Commit fails** - the worker should already report this. DO NOT push it to use `--no-verify` or `--no-gpg-sign`. Note it, continue with the next cycle (the fixes stay staged), and tell the user in the Final summary to unlock the signing key / fix the hook out-of-band.
- **git push fails** - common causes: upstream not set, remote rejects (auth, branch protection, non-fast-forward). DO NOT use `--force` or `--no-verify`. Note the error (mask any token or credential in it), continue to the next cycle without retrying push, and report it in the Final summary; the user resolves it out-of-band.

---

## Phase Final - Summary

After the last cycle's fixing marker (or an early end because both reviews were clean):

1. Write `--- DONE ---` as your own message line so the user can grep it.
2. Produce a tight summary:
   - Number of cycles run.
   - Number of findings per cycle (Critical/Important/Nitpick) and how many were fixed vs. rejected.
   - List of new commit SHAs in order, with one-line subjects.
   - Any findings explicitly rejected as false positives, with the justification.
   - Any commits that did NOT land (signing failure, etc.) or pushes that did NOT go through (auth, branch protection).
   - What's left for the user (manual E2E, anything the worker explicitly deferred, unresolved signing/push failures).
3. Delete the run's dump directory (it holds pane history that may include unrelated or sensitive output), unless the user asked to keep it; if kept, give its path. Do the same whenever the run ends early after 0.3, whatever the reason: every STOP (SEND exit `3` or `4`, a missing review command, timeout, pane gone, dump failed), a pause the user decides not to resume, or a user abort. A STOP in 0.1 or 0.2 leaves nothing to delete, because the directory does not exist yet.

Mark all cycle tasks completed. Do NOT post to the PR or take any GitHub-side actions - those are user actions.

---

## What this skill does NOT do

- Does not read the code under review itself. The whole point is that ReviewAgent does the heavy lifting in a separate pane / context budget.
- Does not post comments on the PR or take any GitHub-side actions - those are user-only.
- Does not bypass signing (`--no-gpg-sign`), skip hooks (`--no-verify`), or force-push.
- Does not approve permission prompts in the worker pane, and never types into a pane that runs a plain shell.
- Does not auto-trigger from natural-language asks. Explicit slash-command invocation only.
- Does not create more than 5 cycles - diminishing returns.
- Does not run the review command in the current Claude session; the whole pipeline lives in the worker pane.

---

## Tmux cheat sheet (for this skill specifically)

```bash
# Verify the pane is alive and see what runs there
tmux display-message -p -t %53 '#{pane_id} #{pane_current_command} #{pane_current_path}'

# Send a prompt (SEND types the text, then Enter as a separate call)
"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" %53 <<'EOF'
your prompt here
EOF

# Submit a prompt that is still sitting in the input box
"${CLAUDE_PLUGIN_ROOT}/scripts/send-prompt.sh" --enter %53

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
- Always state the post-fix protocol (lint -> tests -> commit -> git push -> sentinel line with the phase token).
- Always remind it which CLAUDE.md / AGENTS.md rules apply.
- Always tell it to leave changes staged rather than bypass signing.

Write your instructions to ReviewAgent in English. Avoid hedging - hedging produces hedged work. Save the hedging for your reply to the user.
