# HARNESS-REPORT: per-file Pester stage (RC9.7 harness fix)

Branch `rc97-sweepfix`, base head `0a6a76c`. One local commit, not pushed. Nothing under `W:\` was touched. No real TeknoParrot folder, no registry, no network, no GitHub.
Labels: VERIFIED = I ran it or read it in this lane and saw the result. UNVERIFIED = not run.

## What changed (one line per file)

- `scripts/Invoke-TPM-PesterChild.ps1`: same entry point and parameters (`-RepositoryPath -ResultPath -NUnitPath -VerbosityLevel`). It no longer runs Pester over `Tests\` in one process. It starts one `pwsh` per `*.Tests.ps1` (4 at a time, never more than half the logical CPUs, largest file first), keeps one result/NUnit/log file per test file in `Pester-files\`, rewrites `Pester-progress.txt`, and at the end sums the per-file results into the same `Pester-result-v1.json` contract and one combined NUnit XML. The same script, started with `-TestFile`, is the per-file child (so no new file in the production inventory).
- `scripts/Invoke-TPM-RealInstanceSmoke.ps1`: passes `-OperatorStatusPath` to the Pester child when there is one (so the status text can show "N of M test files done").
- `scripts/TPMCertification.Execution.psm1`: the status relay also passes on lines starting `Pester progress:`.
- `scripts/Run-TPM-Tests.ps1`: the "already shown while running" filter also skips `Pester progress:` lines.
- `docs/TPM-CERTIFICATION-SUITE.md`: says one test file per process, the limits, and where `Pester-progress.txt` and `Pester-files\` are.
- `Tests/TPMCertification.PerFilePester.Tests.ps1` (new, 9 tests): runs the script on a 4-file dummy folder.
- `HARNESS-REPORT.md`: this file.
- No changelog line: `TeknoParrot-Manager-CHANGELOG.txt` lists only product changes (grep for certification/harness/test run found nothing), so I added none.

Pre-edit SHA-256 (VERIFIED, read before editing): PesterChild `37d6c4de...cef`, RealInstanceSmoke `f374af96...982`, Run-TPM-Tests `7705f9b9...849`, Execution.psm1 `293f1f3c...0ee`, TPM-CERTIFICATION-SUITE.md `4d812926...37d`.
Post-edit: PesterChild `a51baf46...d2d`, Smoke `ae7976b4...3fb`, Run-TPM-Tests `ebc616df...eff`, Execution.psm1 `6dc45a3d...1d5`, doc `6ee4c2e0...eb2`, new test `b71f68e2...526`.

## How each requirement is met

| # | Requirement | Where | Proof |
|---|---|---|---|
| 1 | one file per `pwsh`, N at a time (default 4, max half the CPUs), largest first | `$workers=[Math]::Min($MaxParallel,[Math]::Max(1,floor(ProcessorCount/2)))`, queue sorted by size desc | VERIFIED: fixture run starts 4 at once; every per-file result has `Containers=1` (test) |
| 2 | per-file result the moment a file finishes; crash/timeout recorded, not dropped | child writes `Pester-files\NNN-name.json`; pool turns crash, timeout, missing/invalid result, exit-vs-result mismatch into one failed item with the reason | VERIFIED: fixture (exit 9 crash, 10 s timeout) |
| 3 | one-line progress file, plus operator status | `Pester-progress.txt` (rewritten every 0.5 s), `Pester progress: N of M test files done, K with problems` appended to the operator status at most every 30 s and once at the end; relayed to the console | VERIFIED: seen mid-run in a test, final line, and relayed through `Invoke-TPMIsolatedProcessV1 -RelayOperatorStatus` |
| 4 | memory guard 1.5 GB, 40 min / 180 min (TeknoParrot-Manager.Tests.ps1), kill the tree | `-MinFreeMemoryMB 1500`, `-FileTimeoutSeconds 2400`, `-ManagerFileTimeoutSeconds 10800`; kill with the existing `Stop-TPMProcessTreeV1` | VERIFIED with a small limit (10 s) and a grandchild process that is gone afterwards; the real 40/180 minute values were NOT exercised (UNVERIFIED) |
| 5 | same ResultPath contract, combined NUnit, exit codes 0/1/70 | sum of per-file contracts (exact schema, validated with `Read-TPMPesterResultV1`); NUnit written as a stream, one file at a time | VERIFIED: contract validates; exit 1 on failures, 70 on refusal/harness error; 0 is seen in the all-passing test (2 passing files) |
| 6 | Pester 5.7.1 pin, private TEMP/LOCALAPPDATA/APPDATA, fixture-only env, `TPM_TEST_CONFIG_LOCATOR_PATH` | per-file child, text of the pin line unchanged (the quality gate regex still reads it) | VERIFIED only in my first throwaway fixture run (a dummy file asserted that LOCALAPPDATA and TEMP end in Local and Temp and that TPM_REAL_DATA_TESTS is empty); that dummy file is not in the committed test. The Pester pin text and the locator variable code are copied unchanged; only the existing tests cover them (Fix110B reads the pin) |
| 7 | `PesterRegressionTimeoutSeconds` still applies | unchanged call in the harness; killing the stage kills the pool and every file process | VERIFIED: stage timeout of 6 s: `TimedOut=True`, no stray process left, partial files and progress line present |

## Proof (exact commands and results)

1. Fixture pool run, 5 dummy files (pass+skip, fail, crash, sleep, broken BeforeAll), `-FileTimeoutSeconds 10`, pwsh 7.7.1: console showed `ok` / `FAIL` / `PROBLEM` per file, finished `5 test files, 4 with problems, passed=3 failed=4 skipped=1`, exit code 1, wall 16.5 s. VERIFIED.
   Final `Pester-progress.txt`: `Pester test files: 5 of 5 done; with problems 4; running 0 (); free memory 12336 MB; elapsed 00:00:15; finished`. Status text: `Pester progress: 0 of 5 test files done, 0 with problems` then `... 5 of 5 ...`.
   Result contract: `Discovered 8, Passed 3, Failed 4, Skipped 1, Containers 5, FailedContainers 4`, Failures include `Ccc-Crash.Tests.ps1: Test file ended with exit code 9 and no usable result (result file is missing).` and `Ddd-Sleep.Tests.ps1: Test file timed out after 10 seconds and was stopped with everything it started.` `Read-TPMPesterResultV1` accepted it; combined NUnit parsed as XML (`total=8 failures=4`, 5 suites). VERIFIED.
2. Same fixture under Windows PowerShell 5.1 as engine: same outcome, exit 1. VERIFIED (extra; production runs it under pwsh).
3. End to end through the harness helper (`Invoke-TPMIsolatedProcessV1` with `New-TPMPesterChildEnvironment`, `-RelayOperatorStatus`): relayed `Pester progress: 0 of 5 ...` and `5 of 5 ...` to the console, exit code agreed with the contract, technical stdout log 900 bytes (it was 0 bytes before the change, per the task). VERIFIED.
4. Stage timeout (6 s) through the same helper: `TimedOut=True`; `Pester-progress.txt` read `4 of 5 done; ... running 1 (Ddd-Sleep.Tests.ps1)`; three per-file result files were already on disk; no `Invoke-TPM-PesterChild` or helper process left. VERIFIED.
5. Existing and new certification tests, each file in its own process via the new per-file child, on the final script: 20 files, all exit 0 (Harness 292 passed, 1 skipped; OperatorExperience 156; ProductionFacts 88; WrapperExit 7; Fix110A 28; Fix110B 23; Fix112 16; ProductionHarnessComposition 10; PerFilePester 8; Authority 39; Contracts 46; Reports 58; Publication 27; Production 14; ProductionCycle 17; ProductionEvidence 22; ContractRegistry 13; Identity 6; WorkerBootstrap 1; Fix107.TestCleanupOwnership 3). Run twice (before and after my last script edit); both runs all green. VERIFIED.
5b. After the advisor note below (memory floor on every launch) I changed one line in the script, the matching doc sentence and the guard test, and added an all-passing test. Re-run, each file in its own process via the per-file child: PerFilePester (9 passed, 0 failed), WrapperExit, ProductionHarnessComposition, OperatorExperience, Fix110B, Fix112, TPMCertificationHarness: all exit 0. ProductionFacts and the other 12 files were not re-run after that one-line change (they passed on the version before it). VERIFIED for the ones named.
6. Parse: all 4 changed scripts and the new test parse with 0 errors on Windows PowerShell 5.1.26100 and pwsh 7.7.1. PSScriptAnalyzer (repo settings, Error+Warning): 0 findings on each. InjectionHunter on `Invoke-TPM-PesterChild.ps1`: 0 findings (the first draft had 3; removed by code change). The 4 `AddType` findings in `Invoke-TPM-RealInstanceSmoke.ps1` are old. CRLF, ASCII only, `git diff --check` clean. VERIFIED.

## Things I did not do / could not prove

- I did not run the whole suite (414 files) with the new script: it takes hours, and the lane rules say the coordinator runs the long tests on ARCADE. UNVERIFIED: that the other ~390 test files pass under a private LOCALAPPDATA/APPDATA, 4 at a time, and the real wall time and peak memory.
- I did not run `TeknoParrot-Manager.Tests.ps1` (largest file, 180 min limit).
- The real 40 / 180 minute limits and the real 1.5 GB guard threshold were only exercised with small values (10 s; and a threshold that can never be met, which showed that no file starts and the progress line says "waiting for free memory").
- I did not run a real certification (`Run-TPM-Tests.ps1`), since it needs a TeknoParrot folder.
- I did not add the proposed `.diff` file (the task names only this report).

## Owner decisions I made (with recommendation)

1. **Private LOCALAPPDATA/APPDATA as well as TEMP.** The old child only redirected TEMP/TMP (next to LOCALAPPDATA); the task and the ARCADE reference say private TEMP/LOCALAPPDATA/APPDATA. I redirect all three per test file, which is also what keeps files running side by side from meeting in one folder. Recommend: keep. If a test fails only in the full run, check this first.
2. **Crashed/timed-out file = 1 failed item in 1 failed container.** The result schema requires `Discovered = Passed+Failed+Skipped+NotRun` and `len(Failures) = Failed`, so a file with no result counts as one failed test. The totals therefore include one phantom item per such file; the name and reason are in `Failures`. Recommend: keep (the contract stays valid and exit code is 1).
3. **No file starts while free memory is below 1.5 GB, even with nothing running** (changed after advisor review; I first let a file start when nothing was running, which the task text does not allow). Risk: a PC that never frees 1.5 GB waits until the stage timeout; the progress line says "waiting for free memory". Recommend: keep.
4. **Default `-PesterRegressionTimeoutSeconds` stays 1800 s.** The task says it still applies, so I did not change it, but a real full run needs a much bigger value (the old run took about 6 h). Recommend: pass e.g. 36000 from the ARCADE launcher, or raise the default in a separate change.
5. **Container failures with no failed test** show as before: `Pester reported failure without an exception message` (Pester puts that error on the container, which the old child also did not read). The real reason is in the per-file log. Not changed (old behaviour).
6. **No new script file.** One script with two modes avoids touching the 21-entry production inventory and the four tests that hard-code it. Recommend: keep.
7. **Size:** the script grew from 114 to 425 lines (the diff is about 440 lines including tests and docs, over the 300-line guide). Reason: the pool, the memory/time guards, and a streaming NUnit merge are all needed; the ARCADE reference was about 190 lines for the pool and per-file child without the contract, schema checks and NUnit merge.
8. A hard kill of the stage (timeout) can leave a small empty-ish `tpt*` work folder next to AppData (the old child left one in the same way). I removed my own leftover from testing; the product does not clean it after a hard kill.

## Advisor concerns

FINAL REVIEW PENDING (final review round not yet done; the note below is the only one received so far)

- BLOCKER: "Enforce the memory floor on every queued launch." (advisor, on `scripts/Invoke-TPM-PesterChild.ps1:265` and `Tests/TPMCertification.PerFilePester.Tests.ps1:133-140`). Checked: the task says "do not start another child while free memory is below 1.5 GB"; I had read "another" as "while one is running" and let a file start when nothing was running. The ARCADE reference script also tests free memory before every start, the first one included, so the advisor's reading is the safer one. Result: FIXED. The guard now applies to every launch; the old test (which expected the run to finish with an impossible floor) is replaced by one that waits 12 s with an impossible floor and checks that the run is still going, the progress line says "waiting for free memory" and no per-file result or log exists (then stops the run). Cost, in decision 3 above: a PC that never frees 1.5 GB waits until the stage timeout.
