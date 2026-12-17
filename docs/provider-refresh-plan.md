# RFC for provider refresh recovery

Standard stakes. Provider refresh work unit. Planner Codex. No parent roadmap card.
RFC state: agreed on December 16, 2026.
Branch `fix/provider-refresh` from and back to `feat/muse-provider` in the fork.

## Context — what exists, what problem this solves

The developer requested both fixes on December 16. The first PR review caught an unresolved behavior choice after a candidate was already pushed as b3370f6. This plan governs whether to retain the candidate. The installed build has only been restarted.

### Problem Gate

- On December 16, two macOS process samples showed 47 waits in the four-day-old app. The second attributed 46 to the Claude reader, with no matching helper child in the process listing. The base reader calls `waitUntilExit()` on a dispatch worker at `Shared/Services/SecurityCLIReader.swift:103-113`. Its timeout returns without joining that worker.
- A live parent-process and file timestamp probe saw TokenEater start four Muse children over nine seconds. Each completed check coincided with a login file rewrite just before the usage cache changed. A restart cleared the waits but subsequent Muse syncs were still 2.92–3.18 seconds apart. The watcher compares modification time, inode and size and debounces for two seconds (`Shared/Services/TokenFileMonitor.swift:8-12,56,215-250` on the base). Every event forces another check (`TokenEaterApp/App/StatusBarController.swift:504-511`).
- Users risk stale readings and unnecessary subprocesses. These observations establish two faults, without establishing why every provider failed in the screenshot.
- The developer confirmed the problem and requested both repairs on December 16. The developer approved both repairs and the timing tradeoff on December 16.

## Goals / Definition of Done

- [x] A Claude worker receives the exit callback, drains both pipes, and still reports a three-second timeout for a slow helper. Verify with local child processes and the existing error mapping tests.
- [x] An in-check rewrite of an existing Muse file generates no follow-up for that rewrite on success or failure. Check temporary files and event counts.
- [x] Creation, removal and replacements outside a check still trigger Muse refresh. Earlier pending login notifications survive. Confirm using the same watcher, without reading login contents.
- [ ] Pass the Release build, full suite, docs check and independent review on the proposed merge tree.

### Non-goals

No credential source, permissions, API, retry policy, third-party CLI, install, merge or cache reset changes. No claim to resolve unrelated provider failures.

## Proposal — steps, in order

1. Review the timing decision before accepting the candidate. Keep the existing Claude command, stdin and environment. Reuse the callback and concurrent pipe handling already in `Shared/Helpers/CLIProcess.swift:43-82` on the base. Its existing callers retain their original execution path.
2. Use the same monitor for Muse checks and the dashboard. Account for late directory events by sampling before and after the run. Count overlapping runs and finish tracking on thrown errors. Limit suppression to replacements of a present Muse record while a check is active.
3. After approval, verify pending and overlapping events, check helper timeout behavior and review the actual merge tree. Stop on any regression. The developer owns merging and any later install.

### Solution Gate

Use a temporary login record and fixture executables as the smallest reversible trial. Stop if a self-rewrite triggers a new request, an outside replacement is lost, or a helper that exits leaves a waiting worker.

## Architecture decisions

The developer chose option A on December 16, 2026. Keep the Claude callback and ignore replacements of an existing Muse login record while a usage check is active. A simultaneous switch may delay new readings and leave alerts based on the prior account. The existing file monitor remains the source of change events. Its metadata does not identify the writing process. No contents or account identifier are required.

## Testability and progress

The builder runs the documented Xcode commands and `python3 scripts/check-docs.py` on macOS. Claude and Muse independently inspect the proposed diff. Compare GitHub's merge tree with the tested tree because `.github/workflows/ci.yml:3-9` targets main. Track results here and in the PR.

## Drawbacks

A simultaneous replacement may leave the previous account's numbers visible until the next eligible poll. A regular interval defaults to five minutes. Errors may impose much longer waits as the retry schedule rises from 30 minutes to six hours (`Shared/Stores/MuseUsageStore.swift:197-205,338-348,425-435`, `Shared/Helpers/RateLimitBackoff.swift:15-23`). Manual refresh after the check bypasses that delay (`TokenEaterApp/Windows/Monitoring/MonitoringView.swift:711`).

## Alternatives considered

A restart leaves the Muse loop intact. Dropping all replacement events would delay normal switches. Keeping the existing Muse behavior while taking only the Claude fix preserves every change notification but leaves the repeated polls.

## Risks and rollback

Before merge, revise the branch or leave the PR open. After merge, revert through a new reviewed PR. If later installed, the developer can restore the prior app bundle and relaunch. That restores the old polling faults and cannot undo requests already sent. No stored schema changes. A child ignoring termination could retain pipe readers. Check this separately before claiming all timeout leaks are gone.

## Open items

The timing decision is resolved. Live verification of polling cadence requires the developer to install the reviewed build.

## Build notes

- A simultaneous switch skips the backoff reset. During repeated failures the wait can reach hours.
- A manual refresh requests new data. If Muse answers with no usage yet, old numbers can remain visible. A result from the old account may also prompt alerts before a switch is recognized (MuseUsageStore.swift lines 311–326 and 352–379).
- After a developer install, check that a real Muse poll does not write again after the CLI exits. Confirm there is no three-second loop.
- A helper ignoring termination is a separate case. Keep the claim limited to the missed-exit leak.
- Exercise pending events, overlapping checks and exit codes 44 and 45. Preserve the login file content boundary.
- The app must inject the same monitor into the runner and the status bar controller.

## Reviews

Base ca3ff0e425155a7ea1ba91aa8b155842a31d7039. Round 1 reviewed 0afce0d. Claude and Codex approved with advisories. Seven build notes, zero blockers. The developer approved option A on December 16, 2026. See `docs/provider-refresh-plan-reviews.md`.

## Delegation

Bounded implementation. Codex built the candidate before the timing issue surfaced. Independent plan review by Claude and a separate Codex run. Two review launches per round, two rounds maximum. No purchase or new service. Independent diff review by Claude and Muse.

## Outcome

On December 16 the baseline passed 1,493 tests. The new tests failed on the old behavior at 90b6a8d. At b3370f6 the Release build and 1,497 tests passed with Xcode 27.3. The GitHub merge at 7f55cdb and the tested commit shared tree c89d8a9b3045b79d292c77e1bae7864e6b90e756. Xcode 16.4 was unavailable. The same checks passed on the merge tree 201ecf0. The supplemental checks passed in an isolated copy and are included with the approval record. The PR carries the final results.
