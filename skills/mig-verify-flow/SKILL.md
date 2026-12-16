---
name: mig-verify-flow
description: Verify a user-visible state change after a save, reload, retry or configuration change. Use when an editor, settings screen, import, install or background job can report success while a fresh reader still sees the wrong result. Skip prose, static styling and pure logic.
metadata:
  credits:
    - skill: create-verification-skill, maintain-verification-skill
      author: poteto
      url: https://github.com/cursor/plugins/tree/main/pstack/skills
      license: MIT
    - skill: plan-implementation
      author: gtapps
      url: https://github.com/gtapps/skills
      note: Adapted the proof and stopping conditions with the author's permission.
---

# mig-verify-flow

Before calling a stateful change fixed, name the action, the state that should survive it and the next place a user would notice a mistake. Reuse an existing test if it already exercises that path. Read its assertions.

## Check the target

- Trace the route, process or command to the checkout and build that will handle it. Confirm the environment, account role, tenant and storage boundary without printing private values. A second checkout can answer the same local URL.
- Read the project's AGENTS.md. Use its test entrypoint and a disposable fixture you own. Check integrations before a write, even on a local site. If the task is read-only, use existing evidence. This skill grants no permission to log in, send, publish, spend, change real records or reset data.
- If the target or write would be unsafe, run the closest isolated test. Identify exactly which real step remains unverified.

## Follow one change

1. Read the starting value. Pick a distinct synthetic result. Include one value that should stay unchanged if the action can affect neighboring records or fields.
2. Take the normal user action once through the permitted interface. Record what the user saw. If the result is ambiguous, look for the first write before retrying.
3. Read back through a fresh request, process or reopened record. Bypass the original form state and cached object. For a queued job, wait for that job's terminal result within the project's timeout. Separate acceptance from completion.
4. Check the nearest other reader that matters. For an editor, reopen the saved draft and check the preview. If a separate publish action exists, verify that the public version stayed unchanged. For a configuration change, check the effective setting in the second client, including overrides and duplicate hooks.
5. On disagreement, report the first boundary that differs. Trace it before changing code or repeating the action. Remove only disposable state this run owns, within the original permission.

Report the observed action, fresh result and other reader in one or two sentences. Name the environment and any missing evidence. A passing request test can prove persistence while browser behavior remains untested. Keep real records, screenshots of private data and machine paths out of shared artifacts.
