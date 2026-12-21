# Guidance for instruction files

Last checked: 2026-12-21. Open each source on every run and update this file when one changed.

| Source | Covers |
| --- | --- |
| [Claude Code memory docs](https://code.claude.com/docs/en/memory) | Which files load, size, imports, `/doctor prompt-audit` |
| [Codex AGENTS.md guide](https://developers.openai.com/codex/guides/agents-md) | Which files load in Codex, size limit |
| [Getting the most out of Opus 5.6](https://claude.dev/blog/getting-the-most-out-of-opus-5-6/) (2026-12-21) | Testing limits, scope, old writing rules |
| [Rethinking Claude Code best practices](https://claude.dev/blog/rethinking-claude-code-best-practices/) (2026-12-16) | What to remove from an instruction file |
| [Unhobbling agent harnesses](https://claude.dev/blog/unhobbling-agent-harnesses/) (2026-12-08) | Verification rituals, emphasis, mandatory delegation |

For another host the user runs, find its official page on instruction files and add it here.

## Loading

- Claude Code 2.1.277 and later reads AGENTS.md on its own when no `CLAUDE.md`, `.claude/CLAUDE.md` or `CLAUDE.local.md` exists in the working folder or above it. The user's own `~/.claude/CLAUDE.md` doesn't count.
- With one of those files present, Claude Code reads AGENTS.md only through an `@AGENTS.md` import. A sentence or a Markdown link that names it loads nothing.
- Imports load in full at the start, so they organize text without saving tokens.
- Claude Code recommends under 200 lines per file. Longer files are followed less reliably.
- Codex joins the global file and one file per folder from the repo root down to the working folder. It stops at 32 KiB by default and doesn't expand imports.

## Content

- Keep what the code can't show, and the exact command that runs the tests.
- Remove folder descriptions, stack lists, step-by-step instructions for ordinary work, fixes for old model mistakes, and anything a tool checks.
- Give each rule its reason and when it applies. The model then applies it in the right places.
- Capitals and words such as IMPORTANT make current Claude models apply a rule too widely.
- Current Claude models check their own work. "Double-check" and "be thorough" add cost. Say how much to test instead: the tests for the change once, the full suite once at the end, and more only for risky or hard-to-reproduce work.
- Say when delegating is worthwhile. Don't make it mandatory.
- Ask for extra work to be listed at the end and left alone.
- A rule such as "sacrifice grammar" makes replies hard to read. Remove it.
- An instruction is a request. What must never happen needs a deny rule, a hook or a CI check.
- Check these files again at each model release.
