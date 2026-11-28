# TPM Remediation Slices

Every product remediation slice requires a contract based on `docs/templates/tpm-slice-contract.md`, a control-board mapping, focused tests, a stop condition, and a permanent-gate result.

## Rules

- One bounded subsystem or owner-report group per slice.
- Explicit exclusions are mandatory.
- Source, package, and runtime evidence remain separate.
- Do not call an owner report fixed without behavior proof.
- No slice may silently widen scope.

## Priority queue

1. Prompt.Core / global prompt consistency: IDs 24, 25, 26, 27, part of 32.
2. Progress.Core / universal progress completion: IDs 3, 4, 5, 6, part of 32.
3. Repair.Core / affected-games repair: IDs 17-22.
4. ReShade.Core / ownership, accounting, and authorized ten-effect selection: IDs 1, 9-12.
5. SupportPackage.Core: IDs 27-29.
6. ControlsReadiness.Core: ID 30.
7. PostgreSQL recovery: ID 16.

Current slice: `PR-321-current-slice.md`.

The current pointer also carries bounded supplemental behavior contracts for Library Health transaction outcomes, owner-status gate semantics, and the authorized ReShade ten-effect selector. See `PR-321-current-slice.md` for exact owner, procedure, test, and runtime-proof mappings.

Issue #351's required-patch integration is tracked separately in
`TPM-REQUIRED-PATCHES-REVIEW-001.md`; its source/test evidence does not change
PR #321 owner-report status or imply owner-runtime acceptance. The current
Main-component, SB3 FMOD, and Infinity Blade FX additions are mapped by
`TPM-REQUIRED-PATCHES-MAIN-COMPONENTS-001`,
`TPM-REQUIRED-PATCHES-SB3-FMOD-001`, and
`TPM-REQUIRED-PATCHES-INFINITYBLADEFX-001`, with paired inventories under
`docs/remediation/inventories/`.

The isolated Cross Raid receipt-composition correctness fix is mapped by
`TPM-CROSSRAID-COMPOSITION-001` and
`TPM-CROSSRAID-COMPOSITION-INVARIANTS-001`. It changes receipt validation only;
at the composition-fix checkpoint, the separate Cross Raid base-shader recipe
was held outside the catalog; the mapped 62nd-entry slice below supersedes
that status.

The historical local 61-entry checkpoint added three exact Main components
(MaiMai GreeN `freeglut.dll` and `libcurl.dll`, and the Rabbids Hollywood
operator utility), mapped by `TPM-REQUIRED-PATCH-MAIN-EXTRAS-20261015`,
its paired inventory, and corrected boundary note. This candidate does not
change the 58-entry parent checkpoint or establish owner-runtime acceptance.

The separate Cross Raid 1.05 Ver A Main base-shader restoration is mapped by
`TPM-REQUIRED-PATCH-CROSSRAID-BASE-001` and
`TPM-REQUIRED-PATCH-CROSSRAID-BASE-INVENTORY-001`. Its single absent-only Main
entry and portable suite are in the isolated 62-entry candidate; the suite
passed 7/7 under both engines and the central identity case passed 1/1 under
both. Root review and combined gates remain pending. It does not adjudicate
Black Textures, gameplay, or setup completeness.

The separate TMNT 1.59 native Main-component candidate is mapped by
`TPM-REQUIRED-PATCH-TMNT-NATIVE-MAIN-COMPONENTS-001` and its paired inventory.
It covers two independent absent-only repairs; no compatibility or setup claim
is implied.

The user release-package cleanliness and PCSx2x6 source/runtime evidence
boundary are mapped separately in
`TPM-RELEASE-PACKAGE-CLEANLINESS-001`, with
`docs/remediation/inventories/TPM-RELEASE-PACKAGE-ALLOWLIST-001.md`.
Parent-owned Expanded61 ZIP inspection remains outside this local fixture
lane.

The RC8 user-guide and exact current-menu screenshot follow-up is mapped by
`TPM-RELEASE-DOCUMENTATION-ASSETS-001`. The required capture remains a hard
package gate until a real runtime image and its source identity are reviewed.
Note (RC9.5 doc sweep): the RC8 capture `images/release/RC8-MainMenu.png` named in later evidence notes is not stored in this repository, so this gate is still open for that path. The repository holds only `images/release/RC9-MainMenu.png`.

Slice 0 current implementation: `TPM-RELEASE-SNAPSHOT-001`.

### KOF and MKDX source follow-up

Issue #351 adds four independently applicable KOF Regulation A Main component restorations and one MKDX USA 1.06 D3D11Ref.dll restoration. All are CreateFile with BeforeState Absent and exact executable/member/size/SHA1/SHA256 bindings. Unknown present bytes are refused; receipt identity governs undo. KOF's actual ddraw.dll spelling is corroborated by the exact Main archive and matching official WineD3D 10.16 x86 bytes; the guide's dddraw.dll spelling is retained as a documented discrepancy, not used as a target. No graphics, 4 GB patch, setup, controls, launch or gameplay acceptance is implied. The source catalog has 69 entries across 25 profiles: 61 CreateFile and eight ReplaceFile operations. All prior64 entries and their order are preserved. The engine body and product Main are unchanged. Focused root verification is recorded below; no build or owner-runtime result is claimed.
### Root focused verification, 2026-10-15 UTC

The combined source has69entries/25profiles/61CreateFile/eightReplaceFile. All prior64 entries and order, the engine body and product Main are unchanged. Root's independent XML review at2026-10-15T18:14:26Z verified34 specified cases per engine: KOF5, MKDX5, TMNT5, catalog2 and existing required-patch integration17. Initial fixture failures remain preserved. KOF's corrected five cases passed within a batch whose three MKDX fixture failures were subsequently corrected; the final MKDX-only five-case and Main17 workers exited0 in both engines. The focused proof is1826663DB68DC6F63B9CBDB280F9EE5183D5751E7BF058C5D0F8EB0E15B2F03E. This does not claim a new full-suite, package, graphics compatibility or owner-runtime result. Root source commit/push and integration follow the existing authorized workflow; no lane performed publication. No build or ZIP copy is authorized by this source verification.

The PowerShell 5.1 variant-cardinality correction is mapped by
TPM-REQUIRED-PATCH-VARIANT-SELECTION-001 under Issue #351. It changes only
schema-3 variant collection normalization and adds four focused outcome cases
plus a synthetic production-plan/apply/undo regression case.

The approved PowerShell 7.6.5 direct helper matrix passed 4/4. Parser-only receipt PS7-Parse-Final.json (SHA-256 CDB595D17C0069453EBCDEC8840F97AEDAAFB37B5C015CCFB64D315730429F56)
reports zero errors for the engine, central test file, and main script.
Windows PowerShell 5.1 file-runner launch was blocked as unsigned; execution
policy was unchanged. The malformed and encoded baseline receipts are preserved
but excluded from verification. No approved PS5.1 baseline or post-change
result exists. Pester and the full suite were not rerun. The 123 historical
source-ZIP guard failures remain separate and unisolated. No owner runtime or
handoff result is claimed.

The Issue #351 schema-2 CreateFile precondition correction is mapped by TPM-REQUIRED-PATCH-SCHEMA2-CREATEFILE-001 and the focused operation inventory TPM-REQUIRED-PATCH-CATALOG-OPERATION-SPEC-001. It preserves the Absent-only operation contract and limits the before/after comparison to ReplaceFile. Five actual-planner cases were added; they were not run in this task.