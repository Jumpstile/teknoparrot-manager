# TPM Release Gate
STATUS: v1.0 RC9.5 is the latest published release (v1.0 RC9.4 is the previous one, following v1.0 RC9.3 and v1.0 RC9.2). Every later release (Version 1.0) must pass this gate first.
- [ ] Complete source engineering: all applicable universal progress UI operations, final/cancel/stall lifecycle, PostgreSQL safety, exact-candidate reconciliation of release:rc-required issues.
- [ ] Preserve proof of source SHA, changed files, dispositions, required runtime assets and private backup ref.
- [ ] Owner approves the real final progress-UI screenshot (not a mockup).
- [ ] OWNER explicitly authorizes testing after source engineering and screenshot approval.
- [ ] Then complete PS5.1/PS7 syntax/static/security/quality gates, Pester, CI, candidate packaging checks and owner smoke against the same frozen source. Earlier/stale results are not candidate proof.
- [ ] Verify exact package filename, manifest, assets, and SHA256 only after qualified packaging is authorized.
- [ ] Owner makes final release decision. Never auto-merge, tag, publish, push public WIP, or alter live TeknoParrot.
- [ ] Publish README/use instructions and release notes with each owner-approved version; omit AI attribution/coauthor trailers.
- [ ] Build the release from a local clone on a local disk, never from a network share.
- [ ] Confirm the origin ref and the exact commit SHA being released, and that `git status` is clean.
- [ ] Confirm that commit is an ancestor of `origin/main`.
- [ ] Confirm the finished package reports that same commit SHA.
A PRE-TEST HOLD does not stop source coding. See the scoped docs/remediation contracts for implementation details.

## Guide PDFs: rebuild them last
Rebuild the guide PDFs from a Windows checkout (the stamps hash the guide files as checked out, so a Linux or WSL checkout gives other hashes).
1. [ ] Rebuild the PDFs as the LAST local commit: after every branch is merged, after the version bump, and after every README, User Guide and Tester Guide edit.
2. [ ] In the release folder run `pwsh -NoProfile -File scripts\New-UserGuidePdf.ps1 -Guide User`, and run `pwsh -NoProfile -File scripts\New-UserGuidePdf.ps1 -Guide Tester` only for RC or beta builds (a stable build has no Tester Guide).
3. [ ] Run `Tests\UserGuidePdf.Tests.ps1`. It must pass (its Tester Guide check skips itself in a stable build).
4. [ ] Commit the PDFs and their `docs\*.source-sha256` stamps as one local commit, then make the single push.
5. [ ] If any guide changes after that commit, repeat steps 2 to 4 before the push.
