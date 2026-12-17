# Game rules update

TeknoParrot Manager can learn new game notes and new "does not work on this graphics card" warnings without a new TeknoParrot Manager release. This page says what that does, what it cannot do, and how to turn it off. The last section is for the project owner.

## What it does

When TeknoParrot Manager starts, it asks the project's own GitHub address for a small data file of game rules. If the file is genuine and newer than the rules you already have, TeknoParrot Manager uses it and shows one line: `Game rules updated to version X.`

The file can only do two things:

- Add one plain line per game to your Game Notes file (for example "Not supported" or "Needs an extra archive you must own", with a short reason).
- Add games to the list of games that do not work on your graphics card maker (AMD, Intel or NVIDIA), so the existing warning covers them.

A second small file, the emulator types file, is fetched and checked the same way, but it never shows a line on screen. It can teach TeknoParrot Manager about TeknoParrot game types that came out after your version (which TeknoParrot folder a type runs from). It can only add a type or correct a plain one. It can never change a type that has startup files or firmware to check.

A third small file, the game support file, is fetched and checked the same way. It can add a short game folder name, a file version to keep, a graphics card warning or a short note about something you must get yourself, for games that came out after your version. A row can also hold a recipe (a game patch that TeknoParrot Manager copies from a ZIP file you already have, checked against fixed fingerprints, with Undo; it appears in Required game patches) or one of five small set-up steps (`CompanionZips`, `TwinProfiles`, `Developer`, `PackageMaker`, `EmulatorFlags`). A row in it is used only for a game your version has no row for. If a row needs a step kind or a patch operation that a later version might add and your version does not know, that one game shows "This game needs a newer TeknoParrot Manager for one setup step. Update TPM to finish setting it up." and everything else works as before.

## What it cannot do

- It never runs anything. The file is only text and numbers, checked against a strict list of allowed fields. One unknown or out-of-range value and the whole file is thrown away.
- It never touches your games, your TeknoParrot folder, LaunchBox or any other program on its own. A recipe changes a game's files only when you choose it in Required game patches, with a saved copy and Undo. The only files TeknoParrot Manager writes by itself are two copies of the rules, two copies of the emulator types file and two copies of the game support file in its own data folder (`%LOCALAPPDATA%\TeknoParrotManager\GameRules`), a one-time notice marker in that folder, and its own log (`TeknoParrot-Manager.log`).
- It never removes a protection that came with your release. The rules that shipped with your version always stay; the update only adds to them.
- It cannot be faked. The file carries a digital signature (RSA, SHA-256) that is checked with a public key built into TeknoParrot Manager. A file that is changed, signed by someone else, older than the one in use, too big (over 1 MB), served from another host, or not https is ignored.
- It only talks to one fixed address on this project's own GitHub raw host (https, no redirect to another host, 15-second limit).

If no game-rules update has been published yet, TeknoParrot Manager keeps using the rules it already has and logs that there is no update. It does not show a warning or a Details line.

If anything goes wrong (no internet, bad signature, bad file), TeknoParrot Manager keeps using the rules it already has, writes the reason in its log, and shows a plain line with Details.

## Turn it off

Open `TeknoParrot-Manager.config.json` and set `GameRulesUpdate` to `false`. TeknoParrot Manager then makes no request for game rules, emulator types or game support and ignores any saved copy of the three. The default is `true`. TeknoParrot Manager tells you about this once, the first time it checks.

## For the project owner

### One-time: make the key pair

Do this once on your own computer, outside this repository. In Windows PowerShell:

```powershell
$rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider(3072)
$rsa.ToXmlString($true)  | Set-Content -LiteralPath 'D:\private-keys\tpm-game-rules-private.xml' -Encoding ASCII
$rsa.ToXmlString($false) | Set-Content -LiteralPath 'D:\private-keys\tpm-game-rules-public.xml'  -Encoding ASCII
```

- Keep the private file (`...-private.xml`) off GitHub and off any shared drive: on an encrypted drive or a password manager, with an offline backup. Anyone who has it can publish rules that every TeknoParrot Manager will accept. Never put it in the repository, in a workflow or in a GitHub secret.
- Paste the contents of the public file between the quotes of `$TpmGameRulesPublicKeyXml` in `TeknoParrot-Manager.ps1`, and ship that in a release. Until a release carries the public key, TeknoParrot Manager skips the update.
- If the private key is ever lost or leaked, make a new pair, ship a new release with the new public key, and tell users to update, or to set `GameRulesUpdate` to `false` (that makes them use only the bundled rules). Until they do, older versions of TeknoParrot Manager still accept files signed with the old key, and keep the rules they already have (the saved copy or the bundled rules) when a file fails the check.

### Each update

To add support for a new game, follow `docs\ADDING-NEW-GAMES.md`. It covers the game support file and the rows file `scripts\TpmGameSupportRows.json`.

1. Build the file: `.\scripts\New-TpmGameDataFile.ps1 -Version 2` (the version must be higher than the last one published; the first one is 2 because the bundled rules are version 1). Add `-PreviousPath` to see what was added, changed or removed.
2. Sign it: `.\scripts\Sign-TpmGameData.ps1 -DataPath game-data\TpmGameRules.json -PrivateKeyPath D:\private-keys\tpm-game-rules-private.xml`
3. Commit `game-data\TpmGameRules.json` and `game-data\TpmGameRules.json.sig` (line endings are protected by `.gitattributes`; do not edit the files after signing).
4. On GitHub, open Actions, pick "Game data publish" and choose Run workflow. It checks both files with the public key built into the script and copies them to the `game-data-live` branch, which is the address TeknoParrot Manager reads. The workflow cannot sign and holds no key. It also compares each file with the one already on `game-data-live` and refuses a file with a lower version, or with the same version but other content. A file that is exactly the same as the published one is fine, so a pair you did not change does not block the other pair.

### Emulator types file

Use this when TeknoParrot adds a game type and TeknoParrot Manager should know which TeknoParrot folder it runs from. Without it, TeknoParrot Manager already checks a new type by the folder named after the game's platform or after the type, so you only need this file when that is wrong (for example a type that has no folder of its own).

1. Write `game-data\TpmEmulatorTypes.json` by hand as plain ASCII. The format name is `TpmEmulatorTypesV1`, and the version must be higher than the last one published (the first one is 2). Each row has a `Type` and then one of: `Folders` (up to 3 plain folder names, tried in order; an empty list means no folder is expected), optionally with `NewEmulator` (`true` makes a missing folder read "update TeknoParrot"), or `SameAs` (the name of a type that is already in the program):

   ```json
   {
     "Format": "TpmEmulatorTypesV1",
     "Version": 2,
     "EmulatorTypes": [
       { "Type": "TeknosArcade", "Folders": ["TeknoAppoooh"], "NewEmulator": true },
       { "Type": "TeknoDOS", "Folders": [] },
       { "Type": "TeknoChiNext", "SameAs": "cxbxr" }
     ]
   }
   ```

2. Sign it with the same command and the same key: `.\scripts\Sign-TpmGameData.ps1 -DataPath game-data\TpmEmulatorTypes.json -PrivateKeyPath D:\private-keys\tpm-game-rules-private.xml`. The command refuses a file TeknoParrot Manager would reject.
3. Commit `game-data\TpmEmulatorTypes.json` and `game-data\TpmEmulatorTypes.json.sig`, then run the same "Game data publish" workflow.
4. Keep BOTH pairs committed in `game-data\`. The `game-data-live` branch is rebuilt from scratch on every publish, so a pair that is not in `game-data\` disappears from the live address. Users keep the copy they already saved.
5. To undo a wrong row, publish the corrected file with a higher version. A version number can never go back down.
