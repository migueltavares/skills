# mig skills

Agent skills for Claude Code, Codex and Antigravity, built for repos where a merge to `main` deploys to production. Published names start with `mig-`. Type `/mig` or `$mig` in Codex to find them together. You can also enable short names locally.

## Install

```bash
npx skills add migueltavares/skills
```

Pick the skills when prompted. Install `mig-orchestrator`, `mig-council`, `mig-optimize-ci`, `mig-catch-up`, `mig-merge`, `mig-merged`, `mig-relay`, `mig-review-findings` and `mig-my-turn` together, since they call each other.

For a manual review of updates, run `/mig-skills-evolution weekly`. It checks your current files and rehearses approved changes before applying them. The update helper needs Python 3.9 or later, Node with npx and an existing shared global installation. Other layouts can still run the inventory and get a report. Monthly reviews also use the council, orchestrator and review instructions.

Claude Code can also install them as a plugin, which turns on the database guard automatically:

```text
/plugin marketplace add migueltavares/skills
/plugin install mig-skills@mig
```

Call a skill as `/mig-merge 12` in Claude Code, or `$mig-merge 12` in Codex.

## Optional short names

Each skill except `mig-mode` can also respond to its name without `mig-`. For example, `/merge 12` and `/mig-merge 12` use the same local instructions. Codex uses `$merge 12` and `$mig-merge 12`. Existing names, automatic triggers, plugin entries and calls between skills stay the same.

Ask `/mig-skills-evolution weekly` to check for collisions and enable the short names you want. Or follow the [manual setup](skills/mig-skills-evolution/references/update.md#short-names). It needs a shared global installation with all three host paths. A shortcut checks the original files before reading them. After a skill update, refresh its shortcut once you verify the new release.

Check which skill the menu selects in each project. A project, plugin or built-in command can claim a name before the shortcut runs. The weekly report flags conflicts it can see. Keep using the verified full name if the short name is taken.

## Skills

| Skill | You type | What it does |
| --- | --- | --- |
| [mig-merge](skills/mig-merge/SKILL.md) | `/mig-merge 12 14`, or `/mig-merge` to choose | Merges PRs in a safe order with squash, waits for each deploy before the next, then cleans up and hands off. |
| [mig-merged](skills/mig-merged/SKILL.md) | `/mig-merged 12` after you merge on GitHub | Verifies the merge, retargets stacked PRs, rescues late commits, removes merged worktrees and branches. |
| [mig-relay](skills/mig-relay/SKILL.md) | `/mig-relay` | Finds the next item in the work order, checks it still needs doing, and writes the prompt for the next thread. |
| [mig-review-findings](skills/mig-review-findings/SKILL.md) | `/mig-review-findings 12` | Checks each review finding against the code (PR comments, security review notices, another model's review), fixes the confirmed ones, and answers the rest. |
| [mig-laravel-guardrails](skills/mig-laravel-guardrails/SKILL.md) | `/mig-laravel-guardrails` once | Blocks `migrate:fresh`, `db:wipe` and test runs that could reach a real database, in Claude Code and Codex. |
| [mig-orchestrator](skills/mig-orchestrator/SKILL.md) | `/mig-orchestrator #42` | Checks the issue still holds, briefs cheaper models with contracts, judges their work from git, gets a review from another provider (Claude, OpenAI or Gemini), and opens the PR. |
| [mig-council](skills/mig-council/SKILL.md) | `/mig-council`, or `/mig-council full` | Runs a read-only cross-provider review on a plan, audit, optimization or code change (one model by default, or a panel of the other providers) and verifies every finding against the code. |
| [mig-optimize-ci](skills/mig-optimize-ci/SKILL.md) | `/mig-optimize-ci`, or `/mig-optimize-ci under 3 minutes` | Compares full CI attempts, protects unique assertions and asks for review and approval before cutting work. |
| [mig-catch-up](skills/mig-catch-up/SKILL.md) | `/mig-catch-up` | Re-enters an old or snoozed thread: checks if the goal still holds on the default branch, summarizes where it stands in 15 seconds, or cleanly drops obsolete work with approval. |
| [mig-mode](skills/mig-mode/SKILL.md) | `/mig-mode setup` once | Writes the always-on working rules, and unslop, into global CLAUDE.md, Codex's AGENTS.md and Antigravity's GEMINI.md. |
| [mig-verify-flow](skills/mig-verify-flow/SKILL.md) | loads for changes that persist | Checks the target, reopens the saved result and verifies the next place a user sees it. |
| [mig-mockup](skills/mig-mockup/SKILL.md) | `/mig-mockup pricing page` | Builds 2 or 3 HTML mockups next to the current page, checks them at desktop and phone widths with a bundled script, and records the chosen design before any app code changes. |
| [mig-my-turn](skills/mig-my-turn/SKILL.md) | other skills hand over to it | Gives the steps only you can run, one at a time, with the machine named for each, and checks every result. |
| [mig-audit-codebase](skills/mig-audit-codebase/SKILL.md) | `/mig-audit-codebase`, or add `invisible` | Audits security, data safety, performance and reliability, verifies each finding, files issues, and writes the work order. |
| [mig-pt-pt](skills/mig-pt-pt/SKILL.md) | loads for any Portuguese text | Writes and reviews European Portuguese: vocabulary, grammar, formats and AI tells, with a per-project glossary and a script that flags Brazilian forms. |
| [mig-seo-audit](skills/mig-seo-audit/SKILL.md) | `/mig-seo-audit https://example.pt` | Audits a public site and sets up SEO, AI search, analytics with consent, Cloudflare, Search Console, redirects from an older site and the contact form. |
| [mig-agents-md](skills/mig-agents-md/SKILL.md) | `/mig-agents-md`, or `/mig-agents-md all` | Surveys how each project's instruction files load, then trims AGENTS.md to what the code can't show, with a report to approve before any PR. |
| [mig-memory-evolution](skills/mig-memory-evolution/SKILL.md) | `/mig-memory-evolution` | Finds rules repeated across project memories and gives each one home: a skill, the global rules, a hook or a checklist. |
| [mig-skills-evolution](skills/mig-skills-evolution/SKILL.md) | `/mig-skills-evolution weekly` or `monthly` | Checks installations and usage, then writes a private HTML report. Monthly reviews compare upstream changes and ask the full council. Both modes run by hand. |

How they chain:

```text
/mig-merge 12 14
  -> mig-review-findings   (each PR's review comments, before it merges)
  -> merge, wait for the deploy
  -> mig-merged            (cleanup after each PR)
  -> mig-relay             (once, at the end: the next thread's prompt)
```

## Project conventions

The skills read project facts from `AGENTS.md`, which Codex and Claude Code (2.1.277 or later) both load on their own. A project needs no `CLAUDE.md`. Where one must stay, it holds `@AGENTS.md`, because a plain link to the file loads nothing. Two sections matter:

- `## Deploy` says how a merge reaches production: a GitHub Actions workflow, or a manual command on a named server. `mig-merge` writes it the first time it runs in a repo.
- Work orders live in `docs/handoff/<date>-<slug>.md`. `mig-relay` reads the newest one.

Server names, paths and client names stay in each project's files. The skills hold none.

## Credits

These skills adapt ideas and text from [mattpocock/skills](https://github.com/mattpocock/skills), [t3dotgg/tstack](https://github.com/t3dotgg/tstack), [cursor/plugins pstack](https://github.com/cursor/plugins/tree/main/pstack) and [mayank-io/mstack](https://github.com/mayank-io/mstack), all MIT, and from [gtapps/skills](https://github.com/gtapps/skills) with the author's permission. Each skill names its sources under `metadata.credits`.

## License

[MIT](LICENSE)
