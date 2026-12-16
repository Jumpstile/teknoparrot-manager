# Release 1.0 checklist (RC9.7)

This list says, for each Version 1.0 item, how it is proven. RC9.7 is published only when every row is either **Proven** (an automated test that fails if the behavior is removed, and CI is green on the latest push) or **Human check** (a step in the Tester Guide that a person must run on a real PC).

Status words:

- **Proven when CI is green**: the automated test is in `Tests/` and passes on the dev PC. It counts as proven only after CI passes on the final push.
- **Human check**: needs a real game, real hardware or a real install. The Tester Guide has the steps.
- **Open**: not finished. RC9.7 must not be published while any row is Open.

| Item | Issue | How it is proven | Status |
|---|---|---|---|
| Games with no TeknoParrot template are listed as "not in TeknoParrot"; nothing is written for them | #352 | `Tests/RC95Proof.Z.Tests.ps1` | Proven when CI is green |
| Registration of newly added games works on a real install | #352 | Tester Guide Test 70 | Human check |
| Guide profile setting fixes (Eggman guide), each row with its source, backup and undo | #351 | `Tests/RC95Proof.Y.Tests.ps1` | Proven when CI is green |
| RPCS3 firmware check and Play! arcadedef check, with undo of a firmware install | #387 | `Tests/RC95Proof.W.Tests.ps1` | Proven when CI is green |
| Undo of a firmware install on a real PC | #387 | Tester Guide Test 71 | Human check |
| DAT reader keeps the newer game fields and the schema version | #382 | `Tests/RC95Proof.V.Tests.ps1`, `Tests/Fix382.DatNewerFields.Tests.ps1` | Proven when CI is green |
| Every game registers | #389 | `Tests/Fix389.EveryGameRegisters.Tests.ps1` | Proven when CI is green |
| Details text shown to the player is also written to the log | #403 | `Tests/RC95Proof.U.Tests.ps1` | Proven when CI is green |
| Street Fighter V and beginner-section wording in the docs | RC9.5 | `Tests/RC95Proof.X.Tests.ps1` | Proven when CI is green |
| Rabbids crosshair restore keeps an unknown file (renamed aside) | RC9.5 | `Tests/TeknoParrot-Manager.Tests.ps1` | Proven when CI is green |
| A real ElfLdr2 game launches after the loader change | #407 | Tester Guide Test 69 | Human check |
| LaunchBox import and replace behavior | #426, #427 | Tester Guide Tests 43 and 58 | Human check |

## Still to finish before publishing

- Testers do the four Human check rows above (Tests 69, 70, 71, 43 and 58) and the new RC9.7 checks (Tests 93 to 98) with the Tester Guide. A row stays Human check until a tester's result is recorded for it.
- Rebuild game-data\TpmGameRules.json with scripts\New-TpmGameDataFile.ps1 -Version <a number higher than the version players already have> and sign it, after the last change to scripts\TpmGameSupportDecisions.json. Check that NitroTrucks and the 23 Bally Midway and Spy Hunter profiles are in it.
- Rebuild the pinned catalog snapshot, after the last merge (last release step).
- Rebuild both guide PDFs and their stamps as the last local commit, after every edit to the User Guide and the Tester Guide.
- Copy the staged wiki pages in docs\wiki-updates to the wiki when RC9.7 is published. They already name RC9.7 as the latest release.
- Issues #506 (search of every drive and chooser) and #272 (suffixes `.teknoparrot`, `.parrot`, `.game`) have automated tests and documentation in the tree (`Tests/Fix506_509.TpmSearchAndReShadeCounts.Tests.ps1`, `Tests/TeknoParrot-Manager.Tests.ps1`).
- The 1.0 changelog header keeps the advanced-user sentence and its link to `docs\ADVANCED-USERS.md`.
- CI must be green on the final push, and the zip must be built from the merged main branch.
