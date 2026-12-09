---
name: mig-my-turn
description: Walk the developer through steps only they can run, such as a server, a dashboard, DNS or a secret, one step at a time, naming the machine for each command. Use when a task needs access the agent lacks, for a manual deploy, a cutover or go-live, production checks, or for /mig-my-turn.
metadata:
  credits:
    - skill: wizard
      author: Matt Pocock
      url: https://github.com/mattpocock/skills/tree/main/skills/engineering/wizard
      license: MIT
---

# mig-my-turn

Some steps need the developer's hands: a server the agent can't reach, a dashboard, a DNS record, a secret. A block that leaves out where it runs gets run in the wrong place, so every step names its machine, holds the full command, and waits for the result before the next one.

## 1. Do your part first

Do everything the agent can do before handing over: local setup, config files, migrations on a test database, scripts the user will run, and checks of public URLs, DNS records and TLS certificates (`curl -sI`, `dig`). When a browser tool that uses the user's own signed-in browser is available (Claude in Chrome), fill in dashboards yourself and ask for a yes before each submit.

Then tell the user how many steps need them and, in one line each, why the agent can't do them (no remote access, a hook blocks it, a login only they have). Leave the step contents for the steps themselves.

## 2. One step at a time

Give one step per message. A step happens in one place and holds at most about 3 actions, and at most one that is hard to undo. A question for the user goes in its own message, never inside a step. Write each step as ordinary Markdown with these parts in order:

1. A bold heading line: **Step <n> of <total>: <what this step achieves>**
2. `Where:` and the place it runs: your computer, the server `<alias>`, `<dashboard> > <page>`, or `GitHub > <repo> > Settings`.
3. The exact clicks as plain text (`Menu > Submenu > Button`), or the exact commands with full paths.
4. `Expected:` and the output or what the screen shows. Read the script, route or config the step runs before writing it. When you can't check it, write "Expected (guess):".
5. The closing line: Reply with the output, or "done".

Only commands go in a code block, fenced and tagged `bash`. The heading, `Where:`, clicks, `Expected:` and the closing line stay outside any code block, because a whole step inside a fence renders as one grey box with the Markdown shown raw. A command that prompts for input (`read -rsp`, `mysql -p`, `sudo`) goes in a block of its own, since text pasted after it lands in the prompt.

- Use the alias or name the project's AGENTS.md gives the machine. A command that has to run from a directory starts with `cd <dir> &&`.
- A command that copies files (`rsync`, `scp`, `tar`, `cp`) names absolute source and target paths, never `./` or a path relative to where the user happens to be. A `./` source run from the home folder copies the whole home folder, keys included. An `rsync` to a server gets its own step first with `-n` (a dry run), and the real run waits until the user has checked the file list.
- Commands that open a pager swallow the next pasted line. Write `systemctl --no-pager`, `git --no-pager` and `journalctl --no-pager`.
- Write the binary the project's AGENTS.md names for that machine (`php8.4`, `php84`, `/usr/bin/php8.4`), never plain `php`. Shared servers often keep an older default, which fails Composer's platform check. When AGENTS.md names none, ask, then record the answer there.
- When the user logs in as root, run app commands and edit files in the app's folder as the app's user (`sudo -u <user> php artisan ...`, `sudo -u <user> nano .env`). A cache, log or config file that root creates can be unreadable to the app, and a root-owned config cache has taken a site down with a 500.
- A command that asks for a password (`mysql -p`, `sudo`) needs the user to have that password on that machine. Confirm it first, or use a login that needs none (`sudo mysql`, a `~/.my.cnf`).
- A step with more than two commands runs as a script you write in the scratchpad or project folder. It starts with `#!/usr/bin/env bash` and `set -euo pipefail`, passes `bash -n`, and the step runs it with `bash <full path>`. A failure then stops the script, the user's shell stays open, and the error stays on screen. Commands the user pastes into their shell leave out `set -e` and `set -u`, because a failure would close their terminal mid-step.
- On a machine you can't write to, the step writes the script with a heredoc (`cat > ~/step.sh <<'EOF'`) and runs it with `bash ~/step.sh`, or chains the commands with `&&`.
- An undo command goes after `Expected:`, in its own block under the line "Only if the step failed:", so a step that worked is never undone.
- Before a step that is hard to undo (a DNS change, a delete, a production restart, a data change), say what it changes and how to undo it, and wait for a yes.

## Leave working things alone

Before a step that changes something that works today (keys, bucket settings, a package upgrade, a server config), say what it fixes and what happens if it's skipped, and offer to skip it. Before replacing a credential, list every reader and writer of it (backups, restores, CI, other apps), and cover each one in the steps.

## 3. Check every reply

Compare the reply with what you expected. Anything else means you diagnose it before the next step. Partial output, a warning, or "done" after a step that prints something all get a follow-up question.

Done for a step when its result matches the expectation, or the user decides to skip it.

## Secrets

Secrets never go through chat.

- In T3 Code, call `request_secret`. For a shell command, use `delivery: "file"` and read it inside the command: `TOKEN="$(cat <file>)" <command>`.
- On a machine the agent can't reach, give the user a hidden prompt: `read -rsp 'Token: ' TOKEN; echo`, the command that uses `$TOKEN`, then `unset TOKEN`.
- For a value that belongs in a server's `.env`, name the variable and tell the user to add it with an editor on that machine. List variable names, never values.
- Commands that send a credential print only the status code and selected body fields (`-w '%{http_code}'`, `jq`), never `-v`, `-i`, or raw request or response headers, because request traces expose credentials and some APIs echo `Authorization` back.

## SQL

SQL on real data is read-only (`SELECT`, `EXPLAIN`, `SHOW`) unless the user asks for a change. A write starts with a backup step and its own confirmation.

## Finish

Report what was done, step by step. Lasting facts the steps revealed, such as server versions, paths or how deploys run, go in the project's AGENTS.md, under the section they belong to.
