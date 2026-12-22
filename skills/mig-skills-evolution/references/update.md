# Update and verify

Use this procedure before analytics in either mode and immediately after an authorized skills release. A release applies only the named changes and their approved dependencies. It runs no history review. An ordinary project merge does nothing here.

## Choose the changes

Use the frozen baseline. For each public GitHub source, resolve the default branch and full release commit. In a trusted source checkout inspect the locked folder, the proposed diff and the complete released folder. Compute its Git tree ID with `git rev-parse "$release:$folder"`, where the folder contains the skill's SKILL.md. Compare that to `locked` and `disk` in the inventory. Check the actual file list, executable bits, references, invocation policy and scripts at the proposed revision.

- If disk matches the lock, propose an update only when the reviewed upstream tree changed. For a missing host link propose the named add even if the tree is current. For an approved new skill confirm that no existing installation occupies its name.
- If disk differs, compare with the current and intervening public trees. A known upstream copy ahead of the lock deserves its own explanation. Preserve it. Check prior verified digests too. A changed source, tracking ref or previous digest requires reconciliation before proceeding.
- **Hold any locally modified, untracked, flagged or unverifiable candidate, including link repairs.** Hold private sources, copied installations, pins, renames, unexpected or broken links, project or plugin ownership conflicts and custom layouts the helper cannot prove. Never pass private source names to a network service.
- List the scope once. Reuse an existing approval for the exact names, releases, hosts and writes. If approval is missing, collect it together for the proposed changes. An audit-only request ends at the plan.

## Check the chain

Start at the changed entrypoints. Add one `--chain <name>` per caller and `--need <condition>` per active path to the inventory command. For example, `--chain mig-merge --need fallback --need relay` checks the cleanup, non-T3 review and handoff files. Inspect `chain.missing` on each intended host. The default checks this skill and adds the council in monthly mode.

Compare [chains.json](chains.json) with the actual references at the release commit. Follow changed scripts and conditional paths recursively. Visit each dependency once and report cycles. Record the caller, condition, dependency and host. Check that the README and plugin list include every new entrypoint. These cases are easy to miss.

| Caller | Check |
| --- | --- |
| `mig-merge` | Always check `mig-merged/scripts/cleanup.sh`. Include `mig-review-findings` for findings, its thread helper outside T3 Code, `mig-my-turn` for a manual handoff and `mig-relay` for unfinished work. Run the read-only merge preflight where available. |
| `mig-relay`, `mig-catch-up` | Check the selected orchestrator instructions and the cleanup helper for a confirmed drop. |
| `mig-orchestrator` | Check its brief, review, models and `mig-review-findings`. Check `mig-verify-flow` for stateful changes when available. |
| Monthly review and `mig-optimize-ci` | Check the full council instructions, the orchestrator's model table and review template, and finding verification. |
| `mig-mode` | Check the published `unslop` and local rule imports. Keep personal rules separate. |

Never infer approval for an extra dependency. Install required helpers before callers. Leave callers that require a held helper on the previous version. Use this same order for release reconciliation. Recheck the chain on every configured host before calling it available.

## Rehearse and apply

The helper supports the v3 global lock, shared Codex directory and host links for Claude Code and Antigravity. Use the configured target list, including every reader of the shared copy. With other layouts stop after inventory and report the gap. Verify the source is public and the pinned npm package is trusted before allowing network access. The CLI sends public skill names for audit.

```bash
python3 -B "$run/scripts/update.py" "$run/snapshot.json" \
  "$source" "$name" "$release" "$tree" --hosts codex claude-code antigravity
```

The helper checks the pinned CLI and rehearses a named global update in a fresh home with separate lock, configuration and cache directories. A targeted add tests links and returns structured audit results. Agents and noninteractive shells can install flagged content after a warning, so neither command runs against the live home. The advisory covers a source and name. Review the exact release tree independently.

After a clean rehearsal and explicit approval append `--apply` to the same command. It repeats the checks and promotes only that exact staged tree and lock entry. It preserves default branch tracking and creates only missing approved links. It keeps a private recovery directory beside the shared skills directory. Run one name at a time with no concurrent installers. Refresh the snapshot between successful writes since each changes the lock. Preserve the original and retain all unresolved holds. Never use blanket update, discovery, pruning or audit bypass.

On failure or interruption stop writing. Compare the lock, links and skill tree with the pre-write snapshot and the saved `lock`, `previous` and `ready` files if present. A completed lock replacement may already have committed the update. Preserve unrelated changes. Restore only a verified affected entry and its files with approval. Recheck before retrying.

## Verify availability

1. Re-inventory. Check the source, commit, default tracking, expected tree and pointers. Inspect the active plugin list, project overrides, host directories and any copied rules separately. Compare the explicit-only flags in SKILL.md and agents/openai.yaml. Confirm each referenced helper is readable on the host that needs it.
2. Run `bash <mig-mode dir>/scripts/setup.sh --check` and `bash <mig-laravel-guardrails dir>/scripts/install-global.sh --check` on trusted configured installations. Read warnings, skipped hosts and duplicate hooks even on exit 0. Check the effective config paths. Offer a specific setup repair for approval and repeat the check after it runs.
3. Check discovery in a fresh, authorized host session or its read-only inventory. Verify the intended name, source and invocation policy. Do not start new threads without permission, grant trust, enable plugins or invoke workflows to prove discovery. Report filesystem checks separately from runtime proof.
4. Keep verified entries in `$state/verified.json` in inventory format. Merge only the entries that passed every applicable check, preserving earlier evidence for holds. Write a private temporary file and rename it into place. Store no raw CLI output or conversation data.

## Short names

Weekly and monthly inventories check the 18 public pairs. `mig-mode` has no shortcut. The check covers the shared directory, personal skill and command folders, plugin caches and project overrides up to the repository root. A cached plugin may be inactive. Check the effective owner before recommending a change.

Compare both names with the host's built-in commands and other active entries. Put only competing names in a private `$run/commands.json`. For example, if a built-in owns `/merge`, use `{"claude-code":["/merge"]}`. The other keys are `codex` and `antigravity`. Omit a host when its catalog is unavailable. Never include arguments, paths or our own verified entries. Repeat the check in other projects in scope.

The following command only inspects the installation. Set `run` and `commands` as in the baseline step.

```bash
python3 -B "$run/scripts/shortcuts.py" "${commands[@]}"
```

- `ready` means the tracked target, generated files and host paths agree. Confirm runtime selection separately.
- `conflict` means either name is occupied or ambiguous. Keep the files. A host may select the other command before this shortcut runs.
- `unverified` means the original needs attention. Check its release, lock, invocation policy and host links first.
- `missing` needs no action unless requested. A broken link to the exact shared shortcut path can stay in place.
- `stale` means a verified target changed. Use the full name until the shortcut has been refreshed.

With approval, append `--apply merge seo-audit` for those two names, or list the other approved short names. Add `--refresh` only to rebind an unchanged generated shortcut after verifying a new target. Review the target and its dependencies first. The helper needs Python 3.9 or later, Bash, GNU `sha256sum`, the v3 global lock and all three host paths. It writes one explicit-only entry per short name and links it into Claude Code and Antigravity. It never registers another upstream skill or changes the global lock. Each name commits separately. Recheck earlier names after a failure.

Inspect the generated instructions. Run only the fixed read command and compare its output with the original SKILL.md. Never run the workflow as a test. Check `--chain merge` with the needed conditions. Reload the host's skill list and check the selected path. Keep a refresh backup under `.shortcut-backup-*` beside the shared skills folder. To undo setup with approval, preserve the current files, remove only links this run created and move the verified shortcut out of discovery. Restore a saved binding only when the target still matches it.
