---
name: mig-catch-up
description: Re-enter an old or snoozed thread or PR. Checks whether the goal still holds on the default branch, summarizes where it stands in 15 seconds, or cleanly drops obsolete work with user approval. Use for /mig-catch-up.
disable-model-invocation: true
metadata:
  credits:
    - skill: catch-up
      author: Theo Browne
      url: https://github.com/t3dotgg/tstack/blob/main/skills/catch-up/SKILL.md
      license: MIT
    - skill: modernize
      author: Theo Browne
      url: https://github.com/t3dotgg/tstack/blob/main/skills/modernize/SKILL.md
      license: MIT
---

# mig-catch-up

Bring the user back into flow on an old or snoozed thread with a 15-second status check, or drop and clean up work that no longer belongs.

Running `/mig-catch-up` authorizes read-only inspection only. It does not authorize closing PRs or issues, deleting branches, discarding uncommitted edits, or pushing. Wait for explicit user approval before any write or cleanup action.

## 1. Inspect live state

1. Run `git fetch --prune origin` and `git status --short`. Treat uncommitted edits as user-owned; never discard or stash them.
2. Check the current branch, any PR for it (`pull_request_read` in T3 Code, or `gh pr view`), linked issues, live CI status, and unresolved review threads.
3. Record the base branch and `git merge-base HEAD origin/<base>` so you can inspect what changed on the base since this branch diverged.

## 2. Check if the work still holds

Run the premise check from `mig-orchestrator` step 1 against `origin/<default branch>` and the PR's actual base branch. Look beyond overlapping lines for conceptual conflicts:

- Was the PR already merged or closed, or was the same problem solved on the default branch?
- Did APIs, schemas, dependencies, or architectural boundaries change since divergence?
- Was the touched code moved, deleted, or intentionally simplified?
- Would landing this branch create two ways to do the same thing?

A clean merge does not prove the implementation still fits. Reach one verdict:

- **Already done**: merged, closed, or superseded on the default branch. Recommend dropping.
- **Rework**: the goal still holds, but base changes make the current implementation the wrong shape. Describe the smallest credible rewrite before touching the branch.
- **Still needed** or **Scope changed**: the goal and shape still hold (note any scope shift). Recommend continuing.
- **Blocked**: name the exact blocker.

## 3. Summarize in 15 seconds

Always report first, in plain language without commit logs or diff play-by-play:

- **What this is:** one sentence on the goal and why it still matters (or why it no longer does).
- **Where it's at:** PR/issue link, verdict, branch and dirty-worktree state, and live CI/review state.
- **What's left:** 1 to 3 bullets on real blockers or remaining work.
- **Next step:** one concrete recommendation (continue, rework, or drop), asked with the host's question tool (`AskUserQuestion` in Claude Code, `request_user_input` in Codex, `ask_question` in Antigravity) when an action needs approval.

## 4A. Continue (after user approval)

History stays forward-only: merge `origin/<base>` (`git merge origin/<base>`), never rebase with `--force-with-lease`.

- If the active worktree has uncommitted user edits, leave them untouched and stop before merging unless the user asks how to handle them.
- Resolve clear conflicts against the newer base invariants; stop and reconsider `Rework` if a conflict reveals a design clash.
- Run focused checks for the touched area, push with a plain `git push`, and hand off to `mig-review-findings` or `/mig-merge` as needed.

## 4B. Drop (only after explicit user confirmation)

1. **Close.** Close only this thread's own open PR(s) and obsolete issues we opened (never a teammate's PR), with a one-line reason written to a file and passed with `--body-file`. If closing in favor of another open PR, leave the shared issue open.
2. **Stop resources.** Stop task-started processes or temporary resources (dev servers, tunnels, temp databases) strictly by recorded handle (task ID, PID after checking its command line, database name), never by port or `pkill -f`.
3. **Clean up the branch and worktree.** For a closed PR, run `mig-merged`'s script with `--closed`:

   ```bash
   bash <mig-merged dir>/scripts/cleanup.sh --closed [--skip-worktree <path>]... <pr>
   ```

   Never hand-roll branch or worktree deletion. When a branch has no PR, or `cleanup.sh` keeps a dirty worktree, unique commits (`LATE`), or a stacked dependent (`OPEN`), leave it untouched and list it under loose ends.
4. **Settle.** In T3 Code, call `unwatch_pull_request` on any watched PR first, run any `LAST` worktree removal command as the final shell step, and settle the thread with `t3_thread_organize` (`settle`) once every confirmed close and cleanup succeeded. On any failure, report the blocker and leave the thread unsettled.
