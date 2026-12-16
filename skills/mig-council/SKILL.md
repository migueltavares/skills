---
name: mig-council
description: Get an independent cross-provider review of a plan, audit, optimization or code change. Quick mode asks one model from another provider; full mode runs a panel of the other providers' flagship models. Use for /mig-council.
disable-model-invocation: true
metadata:
  credits:
    - skill: council
      author: Theo Browne
      url: https://github.com/t3dotgg/tstack/blob/main/skills/council/SKILL.md
      license: MIT
    - skill: sol-loop
      author: Theo Browne
      url: https://github.com/t3dotgg/tstack/blob/main/skills/sol-loop/SKILL.md
      license: MIT
---

# mig-council

A second opinion from another provider catches blind spots before you build or ship. This skill runs read-only cross-provider reviews on plans, audits, optimizations, or code changes, verifies every claim against the code as results arrive, and returns one merged verdict.

## Modes

- **Quick (default).** One strong model from a provider other than this thread, picked from the `Review` row (using `mig-orchestrator` step 3's lookup order: project `## Models`, then `~/.agents/mig/models.md`, then `mig-orchestrator/references/models.md`). Use this for fast plan, audit, or performance cross-checks.
- **Full (`/mig-council full` or when the user asks for a panel).** Use the `Council` row at high effort in the same override order. Exclude the current provider, even if another provider also lists its models. The parent supplies that perspective.

Report which row and source won. In T3 Code, use the thread's one `orchestrator_capabilities` result to check each target, provider and effort option. If a required provider or named model is unavailable, report it and ask before proceeding. Never substitute silently.

## 1. Pin the snapshot

Give every delegate the exact same snapshot:

- **Code change.** Fix known issues first and run covering checks. Record the actual base commit, reviewed HEAD and changed paths. For a working tree review, include the staged and unstaged diffs and the contents of scoped new files. Never edit scoped files while any delegate is still reviewing the same checkout.
- **Plan, audit, or optimization.** State the goal, constraints, current proposal, and the exact files and symbols it rests on.

## 2. Delegate read-only in parallel

- In T3 Code, call `delegate_task` with `role: "review"`, `mode: "async"`, and a fresh `clientRequestId` per delegate. Never use `t3_thread_send`, `create_threads`, or `t3_thread_launch` for review.
- Elsewhere, use the other providers' CLIs in read-only mode (`codex exec --sandbox read-only` or `claude -p --permission-mode plan`) when installed, or report which providers cannot be reached.

Every delegate brief states:

- Work read-only: do not edit files, stage, commit, push, comment on PRs, call `watch_pull_request`, or start subagents.
- Read the actual files and surrounding code before judging.
- Report concrete bugs, missed risks, flawed assumptions, or simpler alternatives, each with `path:line` or command evidence.
- Skip style nits. Do not ask for permanent tests on narrow fixes, UI polish, or rare edge cases unless naming the realistic future regression that existing checks miss; flag redundant or low-value new tests.
- For code reviews, use `mig-orchestrator/references/review.md`. In Full mode on code, also ask each delegate for a score out of 10 (never invent a score if a delegate omits one; write `no score`).

## 3. Verify as results arrive

Do not sit idle waiting for the slowest delegate. As soon as a delegate returns, check its claims against the code and classify each finding using `mig-review-findings` step 2 (`Confirmed`, `Refuted`, `Partial`, `Needs investigation`, `Out of scope`). Wait until every delegate reviewing the checkout has finished before editing any files.

## 4. Synthesize

Present one merged table: finding, which delegate raised it, code evidence (`path:line`), verdict, and recommendation (keep or drop). Call out material disagreements between delegates explicitly.

In Full mode on code, include the scores table in the thread reply:

```markdown
| Delegate | Round 1 |
| --- | --- |
| <first model> | <score> |
| <second model> | <score> |
```

PR descriptions and commits describe the change and the evidence for it. The scores and the panel's model names are part of the review, so they go in the thread reply.

For a re-check after a behavior change or unresolved blocker, use fresh `delegate_task` calls. Give each reviewer the original goal, the diff since the reviewed snapshot and the open finding IDs with their dispositions and evidence. Ask them to verify the changes and remaining risks, including affected callers. Stop after two rounds or when only nits remain. Report outstanding objections even at the limit. A round limit gives no approval.

When open design decisions remain, ask the user in one batch with the host's question tool (`AskUserQuestion` in Claude Code, `request_user_input` in Codex, `ask_question` in Antigravity), listing alternatives, trade-offs, and a recommendation.
