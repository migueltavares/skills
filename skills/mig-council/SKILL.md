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
---

# mig-council

A second opinion from another provider catches blind spots before you build or ship. This skill runs read-only cross-provider reviews on plans, audits, optimizations, or code changes, verifies every claim against the code as results arrive, and returns one merged verdict.

## Modes

- **Quick (default).** One strong model from a provider other than this thread, picked from the `Review` row (using `mig-orchestrator` step 3's lookup order: project `## Models`, then `~/.agents/mig/models.md`, then `mig-orchestrator/references/models.md`). Use this for fast plan, audit, or performance cross-checks.
- **Full (`/mig-council full` or when the user asks for a panel).** The flagship models from the `Council` row, at high effort, in the same override order. Leave out the member from this thread's provider, since this thread already gives that provider's view: an Opus thread asks Gemini 4 Neon and GPT-6.2 Sol. The panel runs with the members left, with no stand-in.

In T3 Code, call `orchestrator_capabilities` once and resolve every target model. If a required provider or named model is unavailable, report it and ask instead of substituting another model.

## 1. Pin the snapshot

Give every delegate the exact same snapshot:

- **Code change.** Fix known issues first and run covering checks so delegates review the real candidate, not known bugs. Record the base commit (`git merge-base HEAD origin/<base>`) and changed paths. Never edit scoped files while any delegate is still reviewing the same checkout.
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
| Gemini 4 Neon | 8/10 |
| GPT-6.2 Sol | 7/10 |
```

PR descriptions and commits describe the change and the evidence for it. The scores and the panel's model names are part of the review, so they go in the thread reply.

If you fix confirmed code bugs and want a re-check, run at most 2 rounds total with fresh `delegate_task` calls. Stop when only nits remain; never add helpers or tests just to chase a higher score.

When open design decisions remain, ask the user in one batch with the host's question tool (`AskUserQuestion` in Claude Code, `request_user_input` in Codex, `ask_question` in Antigravity), listing alternatives, trade-offs, and a recommendation.
