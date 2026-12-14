# Game support decisions (non-ROM loaders)

`scripts\TpmGameSupportDecisions.json` is written by `scripts\New-TpmGameSupportDecisions.ps1`. Do not edit it by hand. The script reads the guide facts (`testdata\guide-support-facts.json`, built from a copy of the guide data with `-GuideDataPath`), the patch recipes, TPM's own check tables and the few human decisions in `scripts\TpmGameSupportOverrides.json` (the scope, the sentences, a hand reason for each guided game, a game the guide does not list, the notes that are not graphics card conditions). It records one decision for each game in the community guide (eggmansworld.github.io/TeknoParrot) whose loader runs a program: TeknoParrot, ElfLdr2, Lindbergh, cxbxr, pcsx2x6, RPCS3, Dolphin, Model 1/2/3, Play!, and the few single-game loaders. ROM-set loaders (Naomi, S11, MVS, CPS, STV and similar) are listed under `Scope.ExcludedLoaders` and have their own decisions.

The catalog drift tool (`scripts\Test-TpmCatalogDrift.ps1`) uses `Scope.RegisterOnlyLoaders` for types whose games need no special setup, including TeknosArcade (Appoooh and Robo Wres 2001). TeknoParrot Manager does not read this file, and it is not in the release ZIP.

## What a decision means

Each row in `Profiles` has one `Disposition`. It is the first rule that applies, in this order:

| Disposition | What TPM does |
|---|---|
| `not-supported` | The guide marks the game unsupported, broken or no longer used. The reason is listed. TPM cannot make it work. Game Notes says "Guide status: Broken" for a registered game. |
| `tpm-applies-patch` | A reviewed patch is in `scripts\TpmRequiredPatchRecipes.json`. It is applied only on an exact match, with a backup and a receipt. |
| `tpm-checks-files` | TPM checks the emulator startup files (PCSX2x6, Chihiro/CxbxR, RPCS3, Play!) and copies them only from the player's own archive. |
| `needs-own-archive` | The guide names extra archives. Game Notes lists them. The player brings their own copy. Nothing is downloaded. |
| `tpm-warns` | TPM already warns: a graphics card the game does not work on, a path length limit, or a required file version. |
| `guided` | Game Notes shows the guide text (notes, setup steps, second file, test program, linked profile, graphics card notes). |
| `register-only` | The guide lists nothing beyond registration. |

`Also` lists the other dispositions that apply. `Signals` are the facts the rules use. `Reason` is a plain sentence.

## Graphics cards

`Graphics` has one row for each guide graphics note and each "does not work" status. `Action` is:

- `upstream-automatic`: TeknoParrot applies the fix by itself.
- `generic-fix-field`: the existing GPU Fix setup sets the profile field named in `Field`. Only the exact text "Select AMD Fix in settings" is used for this.
- `guided`: Game Notes shows the text. TPM changes nothing.
- `warning`: TPM warns, or Game Notes shows the text.
- `not-applicable`: the entry is no longer used.

`NotGpuConditions` lists notes that say "Intel" but mean the processor, or do not say which. They never become a graphics card warning.

## Guided games and third-party items

The `Reason` of each `guided` row says what TPM does for that game: the shipped profile already sets it, TPM fixes a profile setting, TPM changes one line in a game file (with a backup and an undo), the player needs a step in the game or on the PC, or the player needs files from their own copy. Rows that depend on other work (profile fixes, one-line file edits) say so only after that work is in.

`scripts\TpmThirdPartyChecks.json` covers the 17 games that have a plain message about a third-party item or a guide warning (a frame limiter, a codec, an audio library, a patched exe or file, a Windows component, files in a Sega folder, the Windows firewall). Street Fighter V Type Arcade 1.01.00 is one of them and needs nothing. For each game it has the plain message shown to the player and, where the guide names a file, a `File` check in the same shape as the `Prerequisites` of the patch recipes. The path is inside the game folder, unless the entry says `CheckRoot: DriveRoot` (Pigs Might Fly: `Sega\Shell` and `Sega\PigsMightFly` at the top of the game's drive, each needing `game.ini` and `Install.ini`). Where TPM cannot see the item, `CanCheck` is false and the message stays a shown step. TPM never downloads anything and never runs an installer. A `GuideLink` is only there when the guide itself gives it, and the player opens it themselves.

Street Fighter V Type Arcade 1.01.00 needs nothing from the player: its modified `.pak` is an optional community mod that is in no game set, and TPM does not supply it. Street Fighter V Type Arcade 3.53 / 4.12 has a patch and shows the guide's firewall warning in its message, since the game turns off the Windows firewall in admin mode. Dragon Dance now has a recipe (`tpm-applies-patch`, and `guided` for the rest): it fixes three exact spots in `Game_liong.exe`, only when the file is the exact original, renames `ddraw.dll` aside if it is there, and lets go of the two locked game fonts; the NVIDIA screen size is manual and is in Game Notes. The fix comes from the MIT-licensed community fix DragonDanceTPFixed by Eggmansworld. Block King now has a recipe (`tpm-applies-patch`): it replaces `game.exe` from the JConfig patch ZIP, only when the game's `game.exe` is the exact original. Three more games need a whole folder of files copied in (The House of the Dead EX and Tatsunoko vs. Capcom into the TeknoParrot folder, Ghost Squad Evolution into the game folder). The engine can now do that. The first two now have working recipes in the catalog (`tpm-applies-patch`): The House of the Dead EX is found by its game program `hodexRI.elf`, and Tatsunoko vs. Capcom, which has no program name, by its registered profile `tatsuvscap`. The engine creates the missing Wii folders (and no others), records them, and undo removes only the folders it made and only when they are empty. Ghost Squad Evolution (old Lindbergh version) stays guided because the guide says to use the Elfloader2 version, which has TPM's shader fix.

## Startup files: owner decisions

Which emulator types have startup-file checks today is listed in the user guide, under "Which games get startup-file checks today". The list is read from the table `$EmulatorBiosRequirements` in the program. Four types have required startup files (PCSX2x6, Chihiro/CxbxR with the TeknoChi games, RPCS3 and Play!). TeknoS11 has optional saved files that are offered and never required.

Owner decision: Chihiro `backup_ram.bin` is NOT a required file. The emulator creates it when it is absent. The four Chihiro firmware files stay as listed in the program: `ic10_g24lc64.bin`, `pc20_g24lc64.bin`, `ic11_24lc024.bin` and `fpr21042_m29w160et.bin`.

## TeknoChi decisions

The 21 TeknoChi profiles (SEGA Chihiro games, marked development only up to TeknoParrot 1.0.0.2355 and released in 1.0.0.2356; the two Japan Wangan Midnight profiles came with TeknoParrot 1.0.0.2355) use the Chihiro (CxbxR) startup files, by owner decision. Each has a row in `scripts\TpmGameSupportDecisions.json` with `Loader` TeknoChi. `Profile` is the profile code and `Game` is the game's title. The guide's game names for these profiles are not in this repository. `Tests\Fix412.GameSupportDecisions.Tests.ps1` checks that this table and the JSON rows match.

| Profile | Game | Loader | Disposition | Reason |
|---|---|---|---|---|
| TeknoChiCrazyTaxi | Crazy Taxi High Roller | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiGhostSquad | Ghost Squad | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiGolf2005 | Sega Golf Club Network Pro Tour 2005 | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiGolfNextTours | Sega Golf Club Version 2006: Next Tours | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiGundam | Gundam Battle Operating Simulator | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiMJ2 | Sega Network Taisen Mahjong MJ2 | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiMJ3 | Sega Network Taisen Mahjong MJ3 | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiMJ3Evolution | Sega Network Taisen Mahjong MJ3 Evolution | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiOllieKing | Ollie King | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiOutRun2 | OutRun 2 | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiOutRun2RevB | OutRun 2 Rev. B | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiOutRun2SP | OutRun 2 Special Tours | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiQuestOfD | Quest of D | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiQuestOfDTheBattleKingdom | Quest of D The Battle Kingdom | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiQuestOfDVer302 | Quest of D Oukoku no Syugosya Ver. 3.02 | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiTheHouseOfTheDeadIII | The House of the Dead III | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiVirtuaCop3 | Virtua Cop 3 | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiWanganMidnightMaximumTune | Wangan Midnight Maximum Tune (Export) | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiWanganMidnightMaximumTune2 | Wangan Midnight Maximum Tune 2 (Export) | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiWanganMidnightMaximumTune2Japan | Wangan Midnight Maximum Tune 2 (Japan) | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |
| TeknoChiWanganMidnightMaximumTuneJapan | Wangan Midnight Maximum Tune (Japan) | TeknoChi | tpm-checks-files | TeknoChi uses the Chihiro (CxbxR) startup files, owner decision. TPM checks them and copies them only from the player's own archive. |

## Keeping it right

`Tests\Fix412.GameSupportDecisions.Tests.ps1` re-applies the rules to the signals, checks that the patch catalog and the graphics card warning table agree with this file, and checks that no CPU wording became a graphics card warning. `Tests\Rc97.GameSupportDecisionsGenerated.Tests.ps1` checks that this file is exactly what the script writes from the committed inputs, so a hand edit, a changed table or a new guide game that nobody decided about fails. Rebuild it from the current guide at the release freeze: `scripts\New-TpmGameSupportDecisions.ps1 -GuideDataPath <the guide game-data JSON>`.
