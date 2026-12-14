# Human-Use Simulation Testing Plan

The TPM tester must catch bugs that a normal human tester would catch during everyday use, not only adversarial or edge-case bugs.

## Goal

Simulate common user workflows and verify that TPM feels safe, clear, predictable, and usable.

This lane complements regression, fuzz, mutation, and chaos testing.

## What this catches

Human-use simulation should catch issues like:

- confusing prompts
- missing back/cancel options
- unsafe defaults
- unclear warnings
- menus that do not match documentation
- unexpected scary output during normal use
- repeated prompts that should be remembered
- workflows that complete but leave the user unsure what happened
- reports that do not explain next steps
- first-run setup mistakes
- bad option handling
- output that is too noisy for normal users
- failure messages that do not tell the user how to recover

## Core user journeys

### First run

- Launch TPM with no existing config.
- Confirm startup guidance is understandable.
- Confirm required paths are requested clearly.
- Confirm default answers are safe.
- Confirm user can cancel without changes.
- Confirm created config is valid.

### Main menu

- Menu options are present and numbered correctly.
- Invalid option gives a clear retry message.
- Exit works.
- Back/cancel works from nested flows.
- Update option is visible and understandable.

### Support package

- User can choose the clearly labeled Create Support Package action without
  knowing where logs or reports live.
- TPM explains each collection step in plain language through the persistent
  status area.
- Completion shows the exact ZIP path and says to send that ZIP when asking
  for help.
- Missing optional diagnostics are described as missing; a partial or failed
  collection is never presented as complete.
- The package excludes game payloads and credentials and includes a readable
  manifest of collected and excluded sources.

### AutoSync normal path

- User selects AutoSync.
- User confirms source and target paths.
- TPM summarizes planned work before state-changing actions.
- Backup is created before modifications.
- Final report tells the user what changed and what needs attention.

### Register-only normal path

- User selects register-only mode.
- Existing extracted games are detected.
- Already-registered games are not scary.
- Missing matches are listed clearly.

### Update check

- Already-current state is calm and clear.
- Update-available state asks Y, N, V or D in plain words; only a typed Y updates, then TPM restarts by itself.
- A failed update says plainly that the current version is unchanged.
- Read-only failure explains exact recovery steps.

### Crosshair setup

- Preview generation is clear.
- User understands P1/P2 selection.
- Bad choices are handled safely.
- Final summary shows installed files and rollback/undo guidance where applicable.

### Restore backup

- Backup list is understandable.
- User can cancel safely.
- Restore warns before overwriting.
- Restore confirms final state.

### PostgreSQL guided recovery

- TPM explains that the saved password no longer works in plain language.
- The user can type the existing password through a masked prompt (`F`/`P`).
- Choosing `X` ("I do not know the password") changes nothing. TPM explains
  why it cannot reset the password and shows manual steps under Details.
- TPM asks Windows for permission itself when an install needs it.
- The same setup resumes after approval; the user does not close TPM or choose
  the menu option again.
- Backup, verification, and configuration-save failures remain visible
  until acknowledged and offer a retry or a safe stop.
- No password appears in the visible transcript, arguments, logs, or reports.


### Persistent workflow status

- Multi-step flows expose structured `TPM.WorkflowStatusEvent.v1` transitions.
- Interactive consoles show current work, recent completion, next step, and
  any action needed from the user without clearing scrollback.
- Window shrink/grow tests cover re-anchoring, stale-cell clearing, narrow
  fallback, and safe degradation when the viewport cannot reserve the footer.
- Redirected, unattended, and certification runs retain structured events but
  emit no cursor or footer writes.

## Certification gate

The certification gate named `Human-Use Simulation` exists (see `docs\TPM-CERTIFICATION-SUITE.md`).

This gate should pass only when:

- scripted everyday journeys complete successfully,
- output contains required friendly guidance,
- output does not contain known confusing or scary wording outside expected failure cases,
- cancel paths make no changes,
- final reports give clear next steps.

## Test data

Human-use cases should be stored in machine-readable datasets where possible.

The shipped dataset is the single file `testdata/human-use-scenarios.json`. Its tests are in `Tests/HumanUseSimulation.Tests.ps1`.

## Implementation targets

1. Metadata tests proving the human-use dataset exists and is parseable (done, in `Tests/HumanUseSimulation.Tests.ps1`).
2. Add transcript-based tests for main menu wording.
3. Add transcript-based tests for update check wording.
4. Add cancel-path no-change checks.
5. Add a `Human-Use Simulation` line to the certification scorecard.
6. Add transcript and source guards for PostgreSQL guided recovery, including
   password choice, UAC resume, retry visibility, and credential redaction.
