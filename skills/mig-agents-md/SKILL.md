---
name: mig-agents-md
description: Trim and correct each project's AGENTS.md so agents load only what they can't find in the code. Run /mig-agents-md in one repo, or with all for every project, and again after a new model release.
disable-model-invocation: true
metadata:
  credits:
    - skill: Getting the most out of Opus 5.6
      author: Addy Osmani
      url: https://claude.dev/blog/getting-the-most-out-of-opus-5-6/
      note: Guidance on testing limits, scope and old writing rules, restated.
    - skill: writing-for-agents
      author: Matt Pocock
      url: https://github.com/mattpocock/skills
      license: MIT
      note: Ideas on pointers, pruning and single sources of truth, restated.
---

# mig-agents-md

An agent reads AGENTS.md in every session, so each line costs tokens on every task and competes with the lines that matter. This skill keeps the lines an agent can't work out from the repo, and gives the rest a better home or removes it.

`/mig-agents-md` covers the current repo. `/mig-agents-md all` covers every project folder the user names, in batches. Nothing in a project changes before the user approves its report.

## 1. Refresh the guidance

Read [references/sources.md](references/sources.md). Open each source it lists and compare it with the notes there. When one changed, or a newer model has its own guide, use the new guidance in this run and propose the edit to that file as a skill PR. Offline, use the notes and say how old they are.

Several hosts and models read the same file. Remove a line as "the model does this anyway" only when that holds for every host the project uses.

## 2. Survey

```bash
python3 <skill-dir>/scripts/survey.py --sessions [--owner <github-owner>] <folder>...
```

It changes nothing. It reports how each folder's files load, their size, generated blocks, links to missing files, text repeated across projects, and which files past Claude Code sessions loaded.

| State | Meaning | Action |
| --- | --- | --- |
| `agents-only` | Every host reads AGENTS.md | Keep |
| `import` | Claude Code reads both files | Remove CLAUDE.md when the import is all it holds |
| `link-only` | Claude Code sees only a sentence that names AGENTS.md | Remove CLAUDE.md |
| `split` | Hosts read different rules | Merge into AGENTS.md, then remove CLAUDE.md |
| `claude-only` | Codex reads nothing | Rename to AGENTS.md |
| `blocked-above` | A CLAUDE file in a parent folder hides this AGENTS.md | Fix the parent first |

A `CLAUDE.local.md` also hides AGENTS.md. Ask the user before touching one, because it is personal and untracked. Keep a CLAUDE.md that holds `@AGENTS.md` where someone runs a Claude Code version older than the one in the sources file.

For `all`, start with a pilot of two or three different repos. Fix this skill with what they teach before the next batch.

## 3. Judge every line

Read the whole file and every file it points to. Check each claim against the code, the config and the workflows. Then give each line one verdict:

| Verdict | Applies to |
| --- | --- |
| Keep | Hidden dependencies, exact commands with a catch, deploy facts, decisions with their reason, limits that protect data, money, legal duties or production |
| Move | Detail that only some tasks need. It goes in a tracked reference file, behind a line that says when to read it |
| Enforce | A rule that must never break. Propose a hook, deny rule or CI check, and keep one plain sentence |
| Global | A rule that holds in every project. It goes in `~/.agents/mig/rules.local.md` |
| Correct | A claim the repo contradicts. Fix it from evidence |
| Remove | Folder tours, stack lists, generic advice, generated framework text, finished history, and anything a linter or one quick lookup answers |

- Safety limits stay in AGENTS.md itself. An agent can miss a pointer.
- Rewrite capitals and "IMPORTANT" as a plain sentence with its reason.
- A dated incident becomes the rule it taught. The story belongs in git history or a reference file.
- Leave the `## Deploy` section's fields as they are, since `mig-merge` reads them.
- When two rules contradict each other, ask the user which one holds. A project rule that loosens a global safety rule goes at the top of the report.
- A "read these first" list is part of the load. Count its size, and give each document its own condition instead.
- Check that a workflow the file orders is still running. A finished plan, or one that names an old model, becomes a reference for when the user starts it again.
- A reference file must be tracked in git and must not be deployed to a public folder. Check the ignore and export rules before choosing where it goes.
- Move means moving the facts, not pasting the old text into another file.

For Laravel Boost, set `"guidelines": false` in `boost.json` and remove the generated block, including copies of it in reference files. Its MCP server and skills stay. Without the setting, the next `boost:update` writes the block back. Keep the few lines that differ from the framework's defaults.

Next.js 16 does the same. `next dev` writes the block between the `nextjs-agent-rules` markers back into AGENTS.md when it is missing or out of date. Keep it as the installed version generates it, or set `agentRules: false` in the Next.js config, which is an app change.

In Claude Code, the user can also run `/doctor prompt-audit`. Treat its findings as candidates and check them like any other claim.

## 4. Report and wait

Draft the new files outside the repo. For each project show:

- characters before and after, and which hosts loaded the file before and after
- every removed, moved, corrected or enforced item with its reason, grouped when the reason is the same
- contradictions and safety problems, first
- what merging the change does, such as a deploy. `boost.json` and ignore files often fall outside a workflow's docs filter

For a file over about 8,000 characters, test the draft. Write 8 to 12 questions that real tasks in that repo depend on, including every safety limit. A fresh agent answers them from the old files and another from the new ones, without seeing the questions' origin. Fix the draft wherever the new answers are worse. Before that, list every command, path, name and number in the old files that is missing from the new ones, and account for each.

Done when each original line has a verdict and the user has approved, changed or declined each project.

## 5. Apply

1. Add approved global rules first, so no project loses a rule before its new home is live. Back up `~/.agents/mig/rules.local.md`, edit it, and give the user `/mig-mode setup` to run, or run its `scripts/setup.sh` and then `--check`.
2. For each repo, check the branch and `git status`. With uncommitted changes to the same files, stop and ask. Branch from the updated default branch, change only the approved files, and open one PR per repo.
3. A folder without git gets a backup outside it, then a direct edit.
4. Search the repo for mentions of a file you removed, including CI, deploy scripts and ignore rules.
5. Run the survey again. The state is `agents-only`, no link is missing, and the size matches the report.

The user merges, with `mig-merge` where it is installed. After the next real session in a repo, `survey.py --sessions` shows whether AGENTS.md loaded.

## Report

End with one line per project: state, characters before and after, and PR link. Then list what waits on the user, and the projects left for the next batch.
