# PR 67 — final combined validation checkpoint

- Timestamp: 2026-12-06 19:20 UTC.
- Task `task_d3a2c09b0be3`; dispatch `ctx_5cc5b377c66d`.
- Coordinator `orca_session_id:09c6750e-b215-418d-9ec0-d90a2d17f4d0`; worker `orca_session_id:3cf7ee76-a88d-410a-9fb2-d3b186a9f975`.
- Worktree `/home/frankbiz/orca/workspaces/hardset/ax3-keypad`; delivery branch `FrankieBiz/ax3-keypad`; validation branch `FrankieBiz/ax3-keypad-final-lane`.
- Existing remote PR head is `d91694d`; local source includes the approved viewport/check-target work through `4501bb1` plus the final request-consumer and menu-harness changes described below.

## Current authorization and acceptance

Coordinator message `msg_61f35e4c3dd2` supersedes the earlier stop/narrow fallback. Ship the four-line Undo-log harness fix and perform one additional non-blind B5 attempt using the proven viewport exclusion and stable 56 pt check target. Strict AX3 assertions must remain unchanged. If the full lane is not green, hand back the bounded failure with the harness patch and evidence rather than add another structural approach. No claim without a completed run ID, no PR delivery push before a completed lane, no merge, no push to main, and no worker-armed CI waits. 1.0 remains on hold until B5 is verified.

## Final candidate

- AX sizes reserve measured pad height plus existing 12 pt spacing outside the scroll viewport, eagerly construct the workout, and use anchor nil to target the 56 pt check's unique stable string ID. Ordinary sizes keep their lazy stack, row UUID target and content-inset formula.
- The generic native lookup controls consistently pass using onChange. All live-session task-based attempts failed, including the eager/check-ID attempt. The one additional attempt changes the consumer from an asynchronous task to a read-only onChange action using the current ScrollViewReader proxy. The consumer does not rewrite its observed request. This is a hypothesis under native validation, not a verified root-cause claim yet.
- The initial self-mutating card-hop observer is gone. No new layout, anchor tuning, fourth structural approach, or weakened AX3 assertion is introduced by this final attempt.
- In testCorrectionsAndDiscardDark, the menu is asserted present before capture and accessibility audit, but the old test tapped afterward without revalidation. The four-line patch reopens only if absent after audit, asserts presence again immediately before tap, and preserves the initial assertion and single Undo action.
- No app-side late-scroll race is claimed proven. No log-volume work is included; PR #64/item 54 owns that.

## Evidence before this final attempt

- Completed full run `47665998911` on remote `d91694d` failed only the real-app dark-pass Undo log tap at AppScreensUITests.swift:256. The same test passed alone in reverse order in that run; render and light passes passed. Log `/tmp/hardset-ax3-dark-failure.log`.
- Completed viewport runs `47669489623` and `47670814147` proved viewport y62-225 above keypad top y237.33, but failed strict check visibility. The AX row is 390 pt tall in the 163 pt viewport.
- Completed eager/check-ID probe `47672632778` on `5711df2` failed strict early/staged check visibility: check ends y1173.67 and y1235.67, below pad top y237.33. Its viewport assertion passed. Artifact `/tmp/hardset-ax3-check-target-artifacts.zip`; log `/tmp/hardset-ax3-check-target-probe.log`.
- All four native controls passed: reach modifier ID inside/outside, explicit parent ID, and nested ForEach. Their 56 pt row landed at y784-840 in the 874 pt window. These identity wrappers alone are ruled out.
- The viewport-only fallback was never committed/pushed and is archived at `/tmp/hardset-ax3-viewport-bounded-handback.patch` and `/tmp/hardset-ax3-viewport-bounded-handback.md`. Strict assertions are restored and active.

## Local verification

Fresh `make check` exited 0 on the final request-consumer plus harness patch: 63 orchestration tests, 308 Swift syntax checks, 613 Core tests in 61 suites, 579 Store tests in 49 suites, all query-plan gates, 234 contrast pairs, figure scale and interaction rules. Log `/tmp/hardset-ax3-final-attempt-check.log`. Project regeneration produced no changes; git diff check passed. No Core, Store, schema, workflow, threshold or token changes accompany the final two-file patch.

## Validation and delivery protocol

Run the unchanged full iOS workflow on the validation branch. Do not substitute a focused lane or cancelled run for full validation. The coordinator observes completion and resumes this worker; the worker does not arm its own wait. If green, advance the PR branch to exactly that tested commit, update the PR description around the verified final behavior and real run ID, and report one worker_done. If red, retain strict assertions, stop further approaches and report the bounded failure with full evidence. Completion is recorded in the PR verification section and worker_done, not inferred from this pre-run checkpoint.
