# Adding support for a new TeknoParrot game

This is the runbook for the project owner. Use it when TeknoParrot adds games and TeknoParrot Manager (TPM) should handle them well. Every command below is complete: copy it, replace the parts in angle brackets, and run it in Windows PowerShell from the folder that holds `TeknoParrot-Manager.ps1`.

The rule behind everything here: support is the default. A new game with no special needs gets no row anywhere. TPM adds it to LaunchBox and shows the TeknoParrot guide text for it. You only add a row when the game needs something extra, and you only ask for a TPM release when no row can say what the game needs.

## What exists in this release, and what does not yet

| Part | State |
|---|---|
| The signed game support file `TpmGameSupportV1.json` and its `.sig`: downloaded when TPM starts, strict check, saved copy, 1 MB limit, same off switch as the game rules file | Built |
| The rows TPM uses: `PathLimits`, `FileVersionPins`, `GpuWarnings`, `ThirdPartyNotes` | Built |
| `Recipes` (a patch for a game that has no built-in recipe) and `Steps` (a named action with plain values) | Built: the file format and the strict check |
| Applying a data recipe, and its Undo | Built in RC9.7: from a local ZIP only, with every hash pinned. TPM saves the patch list it applied, so Undo still works after a newer data file drops the recipe |
| The five step kinds (`CompanionZips`, `TwinProfiles`, `Developer`, `PackageMaker`, `EmulatorFlags`) | Built in RC9.7. A TPM from before RC9.7 shows "This game needs a newer TeknoParrot Manager for one setup step. Update TPM to finish setting it up." for a game with such a row, and nothing else changes |
| The owner tools `scripts\New-TpmGameDataFile.ps1`, `scripts\Sign-TpmGameData.ps1`, `scripts\Test-TpmGameDataIsNewer.ps1` and the workflow `.github\workflows\game-data-publish.yml` | Built |

## 1. A new TeknoParrot version arrived: find the new games

Run the catalog drift check against your TeknoParrot folder. It compares every game profile with the snapshot this release was checked against, and it never changes anything:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Test-TpmCatalogDrift.ps1 -ProfilesPath "<your TeknoParrot folder>" -TeknoParrotVersion "<the TeknoParrot version>" -ReportPath .\drift-report.md
```

Read the report. The command ends with exit code 1 when a person must decide something:

- "Needs a decision": a new game of an emulator type TPM has no rule for, or a profile TPM cannot read.
- "Shared game files": a new or changed game names a game file that a game of another emulator type also names.

Everything else (new games listed as "New profiles") needs nothing from you.

## 2. Decide what each flagged game needs

| The game needs | What you do | Example row from the real data |
|---|---|---|
| Nothing | No row. TPM registers it and says "Nothing extra needed". Mark it `needs nothing` in the rows file (step 3) if the drift check flagged it | `airwlkrs` (Air Walkers) has no extra setup steps in the guide |
| A short game folder name, because Windows cannot open long paths for it | A `PathLimits` row | `{ "Profile": "BBHPro", "Suggested": "BBHP" }` |
| A file that must stay at an older version | A `FileVersionPins` row | `{ "Profile": "BBCP", "FileName": "iDmacDrv32.dll", "RequiredCrc": "F1FF8CC9" }` |
| A warning that it does not work on one graphics card maker | A `GpuWarnings` row | `{ "Profile": "ActionDeka", "Vendor": "Intel" }` |
| Something the player must get from someone else, with a file TPM can look for | A `ThirdPartyNotes` row (the message is plain text of 300 characters or less, with no web address) | `{ "Profile": "PigsMightFly", "Game": "Pigs Might Fly", "Need": "Two Sega folders, each with game.ini and Install.ini", "Message": "The game needs two folders, Sega\\Shell and Sega\\PigsMightFly, each with a game.ini and an Install.ini. Get them from your own copy of the game.", "Checks": [ { "Path": "Sega/Shell/game.ini" } ] }` |
| A patch for the game's files (local ZIP only, every hash pinned) | A `Recipes` row, in the same shape as an entry of `scripts\TpmRequiredPatchRecipes.json` with `SourceUrl` and `SourceRevision` empty. It uses only the operations `CreateFile`, `ReplaceFile`, `PatchBytes`, `SetIniValue` and `MoveAsideFile`. A TPM before RC9.7 does not offer it | the entry `mars-sortie-bepinex-plugin-restore` in `scripts\TpmRequiredPatchRecipes.json` |
| A named action that a step kind can say | A `Steps` row: `{ "Target": <profile code>, "Kind": <name>, "Params": { ... } }` with a kind from section 8 | `{ "Target": "NewGameZ", "Kind": "CompanionZips", "Params": { "ZipNames": [ "midssio.zip" ] } }` |
| Something no row can say (see section 9) | A TPM release. Mark the game `new kind` | none |

A row for a game that already has a built-in row is ignored: the built-in row always wins, and the log says so. The examples above are shown for their shape only.

## 3. Write the rows and generate the two data files

1. Put your rows in `scripts\TpmGameSupportRows.json`. It holds the six lists plus `Marks`. Short folder names, file CRCs and recipe hashes are human choices or measurements from files you own, so the tool never guesses them:

```json
{
  "PathLimits": [ { "Profile": "BBHPro", "Suggested": "BBHP" } ],
  "FileVersionPins": [],
  "GpuWarnings": [],
  "ThirdPartyNotes": [],
  "Recipes": [],
  "Steps": [],
  "Marks": [ { "Profile": "<a profile code the drift check flagged>", "Mark": "needs nothing" } ]
}
```

   `Mark` is one of `needs nothing`, `data row` (some row above names the profile) or `new kind` (a TPM release is needed).

2. Generate both files. Use a version number higher than the last one published (both files get the same number; the first one is 2 because the rules that shipped are version 1):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\New-TpmGameDataFile.ps1 -Version <number> -PreviousPath .\game-data\TpmGameRules.json -PreviousSupportPath .\game-data\TpmGameSupportV1.json -TeknoParrotPath "<your TeknoParrot folder>"
```

   This writes `game-data\TpmGameRules.json` and `game-data\TpmGameSupportV1.json`. Read its output: one line per list with how many rows were added, changed and removed (`-PreviousPath` and `-PreviousSupportPath` give the comparison), and for every step and recipe row the oldest TPM release that can use it.

3. Fix every "needs owner input" line. The tool prints one for each unfinished row (for example a blank short folder name), each profile the drift check flagged that you did not mark, and anything TPM's own strict check would reject. While any such line is left, the support file is not written, so there is nothing to sign. A profile printed as "may need a new step kind: <reason> (TPM release required)" must be marked in `Marks`.

## 4. Sign and check

Sign each file with your private key. Keep the key off GitHub and off shared drives, as described in `docs\GAME-RULES-UPDATE.md` ("One-time: make the key pair"). Never put it in the repository, in a workflow or in a chat:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Sign-TpmGameData.ps1 -DataPath .\game-data\TpmGameRules.json -PrivateKeyPath "<path to your private key file>"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Sign-TpmGameData.ps1 -DataPath .\game-data\TpmGameSupportV1.json -PrivateKeyPath "<path to your private key file>"
```

The command refuses a file TPM would reject, and it keeps the old signature unless the new one verifies under the key built into TPM. Then check each pair:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Sign-TpmGameData.ps1 -DataPath .\game-data\TpmGameRules.json -Verify
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Sign-TpmGameData.ps1 -DataPath .\game-data\TpmGameSupportV1.json -Verify
```

Do not edit a file after it is signed.

## 5. Publish, and check that a player's TPM picked it up

1. Commit all four files (the line endings are protected by `.gitattributes`):

```powershell
git add game-data/TpmGameRules.json game-data/TpmGameRules.json.sig game-data/TpmGameSupportV1.json game-data/TpmGameSupportV1.json.sig
git commit -m "Game data: version <number>"
git push
```

2. On GitHub open Actions, pick "Game data publish" and choose Run workflow. Or run `gh workflow run game-data-publish.yml`. The workflow checks every pair with the public key built into the script (`.github\workflows\game-data-publish.yml`), refuses a file whose version is not higher than the published one (`scripts\Test-TpmGameDataIsNewer.ps1`), and copies the files to the `game-data-live` branch. It cannot sign and holds no key. Keep every pair committed in `game-data\`: the live branch is rebuilt from scratch on each publish.

3. Check a player's TPM. Start TPM on a PC and open `TeknoParrot-Manager.log`. A good update logs `GameRules: game support updated from version <old> to version <new>.` (or `GameRules: game support is already at version <new>.` on the next start). A file TPM refused logs `GameRules: the game support was not updated, keeping version <n> -- <reason>` and the screen shows one yellow line, "The game rules could not be updated this time." A 404 (nothing published yet) is quiet.

## 6. Take a bad row back

A version number never goes down, so you do not delete a published file. Remove the row from `scripts\TpmGameSupportRows.json`, run step 3 with a higher `-Version`, sign (step 4) and publish (step 5). Every TPM that starts afterward takes the higher version.

## 7. What TPM does with the file

- **Built-in floor.** The tables that ship in a release always stay. A data row is used only for a game the release has no row for. When both exist, the built-in row wins and the log says `the game support row ... was not used, because this release already has one.`
- **1 MB limit.** A file over 1 MB (1,048,576 bytes) is ignored. Each list has a row limit (4000 rows, 1000 for `Recipes`).
- **All or nothing.** One bad row (a web address, a `..` path, a drive path, a copy-folder operation, a recipe for a game that already has a built-in recipe, a repeated row) makes TPM ignore the whole file and keep the data it already has.
- **Off switch.** `GameRulesUpdate` set to `false` in `TeknoParrot-Manager.config.json` stops every request and ignores any saved copy.
- **Unknown kind.** A step kind or recipe operation this TPM does not know is skipped for that one game only, which shows "This game needs a newer TeknoParrot Manager for one setup step. Update TPM to finish setting it up." The game is still registered and every other row works. The log has one line per unknown kind.
- **When a release ships a recipe that was in the data.** Publish a higher data version without that recipe in the same step. TPM refuses a whole file that holds a recipe for a game the release already covers.

## 8. Step kinds and the release that added each

| Kind | `Target` is | `Params` | What the player gets | Added in |
|---|---|---|---|---|
| `CompanionZips` | a profile code | `ZipNames`: 1 to 10 ZIP names | TPM checks that the named ZIPs sit beside the game ZIP and names any that are missing. It never downloads them | RC9.7 |
| `TwinProfiles` | the newer profile code | `TwinOf`: one profile code | Two installed profiles of one game are added as one LaunchBox game with two versions. A pair TPM finds itself always wins, and a row whose twin is not installed does nothing | RC9.7 |
| `Developer` | a profile code | `Name` (up to 80 characters) or `Blank` (true), exactly one | The LaunchBox developer for a game the game list does not name, or none even when the list names one | RC9.7 |
| `PackageMaker` | the package name | `Package`: a plain folder name, `Maker`: up to 80 characters | The maker for every game of one TeknoParrot add-on package. A maker this release already knows is never replaced | RC9.7 |
| `EmulatorFlags` | an emulator type that already has a plain row | `PackageFolders` (true) or `StartupFilesOf`: another emulator type, exactly one | For a new emulator type: each game names its own add-on folder, or the type uses another type's startup files | RC9.7 |

A kind never changes meaning. A need for a new parameter becomes a new kind name, so an older TPM skips it safely.

## 9. What always needs a TPM release

- A new way to handle a game file, for example a ZIP that is itself the game file and must stay zipped.
- A new matching rule: which profile a game file belongs to.
- Starting a program (the RPCS3 firmware install), editing the registry, writing a game's own file format (the Quake key file), and downloading anything. Data never does these.
- A new kind of patch operation or file check, and a new step kind.
- The signature, download, saved-copy and checking code, and the public key.

When one game needs a release, the release adds a general step kind, never a fix for that one game. The game that started it gets its row in the first data file published after the release, and from then on every game with the same need is data only. Until then the game is still registered and shows the TeknoParrot guide text.
