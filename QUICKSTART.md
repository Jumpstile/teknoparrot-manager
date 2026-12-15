# TeknoParrot Manager - Quick Start

> This guide is for v1.0 RC9.7. Test one game after every run. AutoSync backs up UserProfiles before extraction; preview mode skips the backup. Latest published release: [v1.0 RC9.5](https://github.com/Jumpstile/teknoparrot-manager/releases/tag/v1.0-RC9.5). [All releases](https://github.com/Jumpstile/teknoparrot-manager/releases).

Full documentation: [User guide](docs/USER-GUIDE.md) (project home page: [README.md](README.md))

## New here? Start with one game

TeknoParrot Manager adds your own games to TeknoParrot. It also helps set up your controls and apply supported fixes.

It is not TeknoParrot. It does not install TeknoParrot or set it up for you.

**Start here:** [Start Here: complete beginner steps](docs/START-HERE.md). Read it before the reference sections below.

Allow about 10 minutes once your downloads are ready. TeknoParrot installation, large games, and special controllers take longer.

The Start Here guide covers:

- the official stable installer, including how to choose a safe install folder
- runtimes (small helper programs that Windows games need)
- opening TeknoParrotUI once yourself
- installing the complete TeknoParrot Manager ZIP
- each first-run answer
- registration (telling TeknoParrot about each game)
- testing controls
- fixes
- optional LaunchBox

TeknoParrot Manager never provides, downloads, or links to games, ROMs, or patch files. You must own the game data you use, or have the legal right to use it.

The optional community DAT is a list used to match your game names. It is not a game download. See the [plain-language glossary](docs/START-HERE.md#glossary) for any word you do not know.

**Before you use TeknoParrot Manager:**

1. Install TeknoParrot into its own folder, such as `C:\TeknoParrot`. Never use the installer's default `C:\Windows\system32`.
2. Open TeknoParrotUi.exe yourself, one time.
3. You will see a few pop-up windows. Click OK, OK, and Accept and Continue.
4. Next: you may use Skip Setup. Then add games with TeknoParrot Manager.

Make sure TeknoParrot is up to date. TeknoParrot Manager never updates it. If TeknoParrot's own first-time setup is not finished, it asks "Open TeknoParrot now?" (Enter means No). It also never checks whether TeknoParrot's game setup files (profiles) are current.

See the [verified install and first-run steps](docs/START-HERE.md#2-install-teknoparrot-by-hand-first).

**What the normal backup covers:**

The normal backup protects UserProfiles only. UserProfiles is TeknoParrot's saved game settings folder.

It does not protect game-side NVRAM (settings a game keeps itself), test-menu settings, or calibration files outside that folder ([issue 378](https://github.com/Jumpstile/teknoparrot-manager/issues/378)).

Other actions have their own saved copies. None of them is a whole-game backup. See [logs and backup locations](docs/START-HERE.md#10-read-progress-find-logs-and-keep-backups).

Stuck? [Ten beginner problems: symptoms, causes, fixes](docs/TROUBLESHOOTING.md).



**The main menu:**

The main menu stays open until you choose Exit. It has five groups:

- library management
- optional game enhancements
- game requirements (PostgreSQL setup and required game patches)
- maintenance and recovery
- application tools

Type the number of an option to begin.

Most beginners should confirm the TeknoParrot folder first. Then choose **1) AutoSync** for ZIP files, or **2) Register only** for games that are already extracted.


---

## Contents

- [Requirements](#requirements)
- [Run It](#run-it)
- [Mode List](#mode-list)
- [Create Support Package](#create-support-package)
- [Game Selection (AutoSync)](#game-selection-autosync)
- [Set Up Your Controls](#set-up-your-controls)
- [Crosshair Setup](#crosshair-setup)
- [ReShade Visual Enhancements](#reshade-visual-enhancements)
- [dgVoodoo2 Legacy Compatibility](#dgvoodoo2-legacy-compatibility)
- [GPU fix setup](#gpu-fix-setup)
- [Force Feedback (FFB) Setup](#force-feedback-ffb-setup)
- [BepInEx update and setup](#bepinex-update-and-setup)
- [Required game patches](#required-game-patches)
- [Region Setup](#region-setup)
- [PostgreSQL setup](#postgresql-setup)
- [LaunchBox Integration](#launchbox-integration)
- [RetroBat / Batocera](#retrobat--batocera)
- [Preview / Dry-Run Mode](#preview--dry-run-mode)
- [Unattended Mode](#unattended-mode)
- [Thumbnail Download](#thumbnail-download)
- [Restoring a Backup](#restoring-a-backup)
- [Library Health Check](#library-health-check)
- [Fuzzy Matching and Dat Integration](#fuzzy-matching-and-dat-integration)
- [Action Required Summary](#action-required-summary)
- [Good to Know](#good-to-know)
- [Quick Fixes](#quick-fixes)
- [Files the Script Keeps](#files-the-script-keeps)

---

## Requirements

You need:

- A Windows PC with PowerShell 5.1 available for TeknoParrot Manager. Also check the current official requirements for TeknoParrot.
- PowerShell 5.1. It is built into Windows, so you do not install it.
- TeknoParrot installed, with `TeknoParrotUi.exe` in its folder.
- Your games as ZIP files (for AutoSync), or already extracted into subfolders.

TeknoParrot Manager asks Windows for permission by itself when a safe setup step needs it. You do not need to prepare an Administrator PowerShell window.

---

## Advanced users

TeknoParrot Manager is also for people who already know TeknoParrot. They want library changes that can be repeated and checked.

These tools help you review bulk work without losing detail:

- previews
- logs
- backups
- action summaries
- exact paths
- profile identifiers
- hashes
- validation evidence

The full advanced-user guide is in docs/ADVANCED-USERS.md. It explains the evidence model and who owns what.

Expert workflows still detect first, preview supported changes, back up before writes, and verify the result.

To check a copy of TeknoParrot Manager on a test PC without answering any questions, run the read-only validation report:

```powershell
.\TeknoParrot-Manager.ps1 -ValidationReport -ValidationRoot "D:\TeknoParrot"
```

It prints the version, your TeknoParrot folder, how many games are registered and what needs attention. It changes nothing. Exit codes: 0 pass, 3 action required, 4 failed, 1 the report could not be made. The full user guide has the details.

To check an outside controller list you already have (for example RetroBat's `teknoparrot.yml`), run this read-only check:

```powershell
.\TeknoParrot-Manager.ps1 -MappingEvidenceFile "D:\teknoparrot.yml" -ValidationRoot "D:\TeknoParrot" -ValidationJsonPath "D:\list-details.json"
```

It compares the list with your installed game profiles and prints plain counts. Nothing in the list is trusted or applied, and no game profile is changed. `-ValidationRoot` is your TeknoParrot folder. `-ValidationJsonPath` is optional and names the only file it writes. A game is held back with a plain reason, such as a game named twice or a control the game does not have. The full user guide lists every reason.

---

## Run It

![The TeknoParrot Manager welcome screen](docs/images/09-tpm-welcome.png)

![The first-run questions: your TeknoParrot folder, your games folder and the folder naming choice](docs/images/12-tpm-first-run-questions.png)


1. Double-click **`TeknoParrot-Manager.bat`**.

   You will see: a text window opens. This is the normal way to start TeknoParrot Manager, and it opens the menu for you.

   Next: answer the start-up question in step 2.

2. Answer the start-up question. What you see depends on whether you have run it before.

   **First time:** you will see `Welcome to TeknoParrot Manager`. Press Enter to continue. It then looks for TeknoParrot by itself.

   - It looks on every drive in your PC (not network drives) and shows each TeknoParrot it finds as a numbered row with the drive letter, the full path and the version. Type the number of the one you want, R to search again, B to type or browse for the folder, or Q to quit. Nothing is changed until you choose.
   - If it finds none, it shows `TeknoParrot folder`, `The folder where TeknoParrot is installed. It has TeknoParrotUi.exe in it.` and the choices `Type the folder path`, `Type B to browse for the folder` and `Type Q to quit`. Then it asks `TeknoParrot folder (or type B to browse)`. Type the folder, type B to browse, or type Q to quit. Nothing is changed if you quit.
   - If you close the browse window without choosing, the question comes back. If the folder is wrong, you see `That folder does not exist. Check the spelling, or type B to browse.` or `TeknoParrotUi.exe is not in that folder. Pick the folder that has TeknoParrotUi.exe in it.` and it asks again.

   **Later runs:** you will see `TeknoParrot Manager found your saved settings.` Then it asks:

   ```
   Use these settings? Y = Yes, use them. N = No, enter your settings again. D = Show the details:
   ```

   Type one letter and press Enter:

   - **Y** -- you will see `Using your saved settings.` Your saved folders are used, and you are not asked for them again.
   - **N** -- it asks the first-time questions again. Your new answers are saved over the old settings later.
   - **D** -- it shows your saved settings (see More detail), then asks the question again.

   Any other key shows `Please choose Y or N.` and asks again.

3. Pick a mode. Type its number at `Enter 1-18:` and press Enter.

   Next: when a mode finishes, you return to the menu.

   After new games are registered, you are asked once which country they should start in (see [Region Setup](#region-setup)). Type **0** to leave them as they are.

4. For AutoSync, check the suggested folder. TeknoParrot Manager suggests a safe staging folder (the games folder).

   Press **Enter** to use it, or type **B** to browse for another folder.

   Next: it creates the folder on a real run if it does not exist. Preview / Dry Run leaves it untouched.

5. After registration, open `TeknoParrotUi.exe` yourself to see the games.

   TeknoParrot Manager opens it only if you answer Y to `Open TeknoParrot now? Y = Yes, do it. N = No, leave it as it is. Just pressing Enter means N`, which it asks only while TeknoParrot's own first-time setup is not finished.

### More detail

**The staging folder rules.** TeknoParrot Manager recommends a staging folder based on your configured TeknoParrot location. The folder you accept must have enough free space. It must also be outside all of these, and must not contain them:

- TeknoParrot
- TeknoParrot Manager's program folder
- both ZIP source folders

**What D shows at the saved-settings question.** It lists one row for each saved setting, such as the TeknoParrot root and the ZIP source folder. Then it asks the question again. Without D, the settings list is not printed; it is only written to the log.

**When the question is not asked.** On the very first run there are no saved settings, so there is no question. An unattended run uses the saved settings without asking. If the saved settings file cannot be read, you get a warning and the normal questions.

**Running the script directly (advanced).** Run it from PowerShell, in the folder that contains `TeknoParrot-Manager.ps1`:

```powershell
cd "C:\path\to\TeknoParrot Manager"
.\TeknoParrot-Manager.ps1
```

If Windows blocks the script on this route, allow it for this session only:

```powershell
powershell -ExecutionPolicy Bypass -File .\TeknoParrot-Manager.ps1
```

## Workflow status

During longer jobs, a bar shows how much work is finished. The bar does not prove a game works.

`3/40` means three items are finished. If the total is unknown, the bar moves without a percentage.

The status area says what is happening now. It also says whether you need to answer something.

Always read the final result, even when the bar is full.

**The Details option.** Many result screens offer a Details choice, such as `[D] Details` or `Press D for details, or Enter to continue`.

Type D and press Enter to see the full technical information. The same information is always kept in the log.

### More detail

During multi-step work, TeknoParrot Manager shows a `TeknoParrot Manager status` line. It shows the current action, what just finished, the next step, and anything it needs from you.

It uses real step counts. It keeps important failures visible until you acknowledge them. It adapts safely when the PowerShell window is resized.

Redirected, unattended, and certification runs use structured status events without cursor-control output.

---

## Mode List

![The Help screen that explains each menu number](docs/images/14-tpm-help.png)


This is the full menu. Type a number at `Enter 1-18:`.

| # | Mode | What it does |
| --- | --- | --- |
| 1 | **AutoSync** | Extract your game ZIPs, then register the games |
| 2 | **Register only** | Register games you already extracted |
| 3 | **LaunchBox integration** | Add your registered games to LaunchBox, fill in details and playlists, link art, keep LaunchBox in step. Opens the LaunchBox choices (P, A, G, V, S, L, C, F, B) any time, without registering or extracting anything first. If you have no LaunchBox yet, it tells you so and how to continue |
| 4 | **Controls** | Set up your controller layout and controls: set up games with your controller layout (Xbox, PlayStation, Nintendo or arcade stick), choose or change the layout, check which games have all their controls, or learn your arcade buttons. It is not universal device or shooter mapping |
| 5 | **Crosshair setup** | Pick and deploy custom crosshairs to lightgun games |
| 6 | **ReShade setup** | Add visual post-processing to game folders |
| 7 | **dgVoodoo2 setup** | Fix some old DX8, DirectDraw, and Glide game crashes or black screens |
| 8 | **GPU fix setup** | Apply AMD / NVIDIA / Intel vendor fix to registered games |
| 9 | **Force feedback (FFB) setup** | Native FFB Blaster (membership) + free third-party plugin |
| 10 | **BepInEx setup** | Install or update after you approve, using stable x64/x86 releases. It never removes an existing install |
| 11 | **Region setup** | Pick the country your games start in (like USA or Europe), choose all or some of the games that offer it, confirm, and TeknoParrot Manager saves a backup and changes them. You can also put games back to Auto |
| 12 | **Postgres setup** | Installs/configures the local PostgreSQL database for games set to Existing PostgreSQL. Games set to Internal storage (the new default) need no install and are skipped |
| 13 | **Required game patches** | Find, validate, back up, install, verify, or undo a required fix for a supported exact game build, using your local ZIP |
| 14 | **Library health check** | Reports registered/broken/unregistered games, plus GPU fix / FFB Blaster / dgVoodoo2 / Postgres coverage, ReShade and BepInEx counts, and the games that need BepInEx but do not have it. It also names games TeknoParrot has not released yet, emulators missing from the TeknoParrot folder, and games where you must pick the game file by hand. It changes nothing. Any repair it suggests is a separate choice that you confirm first |
| 15 | **Restore backup** | Put TeknoParrot game setup files (profiles), LaunchBox's library files, or Postgres databases back from an earlier saved copy. Saved copies are listed newest first |
| 16 | **Check for Updates** | Check GitHub for a newer TeknoParrot Manager release and ask before installing it (RC8.1 and later) |
| 17 | **Create Support Package** | Gather safe logs and reports into one ZIP to send when asking for help |
| 18 | **Exit** | Quit |

---

## Create Support Package


If you need help, make a support package. It is one ZIP file with safe logs and reports.

1. At the main menu, type **17** and press Enter.

   You will see: `Create Support Package` with three choices. They are `1) Create Support Package`, `2) Open TeknoParrot Manager Logs and Reports`, and `3) Return to the main menu`.

2. Type **1** and press Enter.

   Next: TeknoParrot Manager collects safe logs and reports, hides passwords and Windows user folder paths, and makes one ZIP. Look through the ZIP before you share it in public.

3. Find the ZIP in `<TPRoot>\TeknoParrotManager\SupportPackages\`.

4. Send that ZIP when you ask for help.

To look at the logs yourself, type **2** at the same menu. Choose **Open TeknoParrot Manager Logs and Reports**. This browses the folder with the current logs and reports.

The package does not include games, ROMs, passwords, or personal files.

### More detail

The package includes per-file ReShade ownership/removal scan and transaction details.

It may include allowlisted TeknoParrot Manager and TeknoParrot text logs, safe game-local logs, and metadata about plugin files.

It never includes ROMs, game executables, arbitrary DLL payloads, firmware, your original profile files, credentials, PostgreSQL passwords, `.pgpass`, recovery state, tokens, API keys, cookies, or unrelated personal files. It does include redacted copies of the profiles of games that need help.

If an optional diagnostic is missing or cannot be read, TeknoParrot Manager says so. It marks the package partial when appropriate.

A failed collection or ZIP creation is never reported as success.

---


## Game Selection (AutoSync)

After you enter your folders, TeknoParrot Manager hides games that are already extracted. Then it shows this menu:

```
A) All unextracted games
L) Browse and select from list (A-Z)
S) Search by keyword
D) Done -- continue with selected queue
B) Back / cancel AutoSync selection
```

What each choice does:

- **A** extracts everything that is not yet on disk.
- **L** shows a paginated A-Z list. Pick games by number.
- **S** filters games by name. Pick by number.
- **D** carries on with the games you picked.
- **B** goes back and cancels the AutoSync selection.

In Browse or Search, type numbers or ranges to add games to your queue. For example, type `1,3,5-7`.

**If a game folder already exists:** the game list does not show that game, even if its ZIP changed, so your saves and settings stay. To replace one game from its ZIP, open Restore backup and choose 5 (Rebuild one game from its ZIP); the old folder is kept. Health Check repair can also replace a folder from a changed ZIP. When it does, files in it that are extra or different (saves, settings, ReShade files) are first copied to `Backups\AutoSyncReplaced`. If they cannot be saved, or no Backups folder is set up, that game is not updated, nothing is changed for it, and the screen says so.

Games already in your queue are marked with `*`.

You can mix Browse and Search sessions. Press D when you are ready to confirm.

**Game sets and TeknoS11 arcade games.** A game made of two ZIPs (a child game and the parent ZIP it needs) is registered only when both ZIPs are in the same folder. A folder with only the parent ZIP does not register the child game, unless the Eggman list names that parent ZIP for the game. The disc image (`*.chd`) of an arcade game that uses the TeknoS11 loader (System 10, System 11, System 12, Sony ZN, Konami 573, Taito G-NET and similar boards) is picked for you when there is exactly one, and never guessed when there are several. If you already have the saved-files set for these games, TeknoParrot Manager can copy the saved files for your games after registration. It only adds files and never replaces one. It asks first, and skips this in Preview and Unattended mode.

When AutoSync or Register only is done, the screen ends with `Registration run finished.` That means the run is over, not that every game's controls are set up.

---

## Set Up Your Controls


Choose **4) Controls** at the main menu. This sets up your games with your controller layout and checks which games have all their controls. This screen never registers or unpacks games.

**Choices (B, Q or just Enter goes back and changes nothing):**

1. Set up games with my controller layout (Xbox, PlayStation, Nintendo or arcade stick).
2. Choose or change my controller layout.
3. Check which games have all their controls (changes nothing).
4. My controls: learn my buttons, print a control guide, tell TeknoParrot Manager a game worked.
5. Change one control by hand (any game, any button).

**Steps:**

1. Choose **4) Controls**, then choice 2 to pick your controller layout. If a pad or arcade stick is connected and you have not saved a layout, TPM selects that layout for you. Press Enter to use it, or pick another number.
2. Choose choice 1 to set up your games with that layout. AutoSync and Register only use the same layout in their last step, **Controller Layout**. In a Preview run it only shows what would change. An unattended run never reaches this step, because it only runs the Library Health Check.
3. Launch ONE updated game and test it before you trust the rest.

You can undo a save later with **15) Restore backup**.

### More detail

This is a bounded layout aid. It is not universal controller or gun detection, and it is not complete shooter mapping. A finished run does not prove that a game's controls work.

---

## Crosshair Setup

![The crosshair picker: click a design for Player 1, then one for Player 2](docs/images/20-tpm-crosshair-picker.png)

![Crosshair Setup asks you to confirm your two choices before it changes anything](docs/images/21-tpm-crosshair-apply.png)


Mode 5 puts custom crosshair cursor images into all your registered lightgun games.

**Steps:**

1. Type **5** at the main menu and press Enter.

   You will see: a preview window. It shows the 321 included designs, and any valid PNGs you added to `Crosshairs\`.

2. Choose a design for Player 1 (P1).

   Click a design. Or use Tab and Shift+Tab, then press Enter or Space.

3. Choose a design for Player 2 (P2) the same way. Both players can use the same design.

   You will see: the preview closes after P2 is chosen.

4. Check your choices in the console.

5. Confirm.

   Next: the script copies the images to every registered lightgun game.

6. Optionally, choose to hide the Windows cursor in all gun game profiles. A backup is taken automatically first.

If you press Esc, click **Close preview**, or the 45-second timer ends, your choices so far are kept. TeknoParrot Manager asks for the missing numbers in the console.

If the preview cannot open, enter both numbers in the console.

Nothing is deployed until you confirm.

Run mode 5 again any time to change designs. Add your own PNG files to the `Crosshairs\` folder and the script picks them up automatically.

### More detail

**Where the images go:**

- Standard games: `P1.png` + `P2.png` in the game's exe folder
- ElfLdr2 games: shared pair in the ElfLdr2 emulator folder
- Pcsx2x6 games: shared pair in `pcsx2x6\TeknoParrot\crosshairs\` (the official upstream location)

For Pcsx2x6 games, `cursor_path` stays emulator-owned under the current contract. TeknoParrot Manager leaves it unchanged and reports existing values read-only when available.

---

## ReShade Visual Enhancements

![ReShade setup: choose Set up, Remove, Undo, or use your own bezel folder](docs/images/22-tpm-reshade-setup.png)


ReShade adds picture effects on top of a game: a sharper image, CRT-style scanlines, borders. It does not change game data.

ReShade works with both 32-bit and 64-bit games. Games that run through BudgieLoader (a Linux-style game format) are skipped for now, and nothing in their folder changes.

**Popular effects:**

| Effect | What it does |
| --- | --- |
| LumaSharpen / CAS | Removes blurry upscaling |
| CRT_Royale / CRT_Lottes | Classic scanlines and curvature |
| Levels / Vibrance | Vivid colors on modern monitors |
| Border | Arcade cabinet artwork in black bars |

### Set up a ReShade look

1. At the main menu, type **6** and press Enter.

   You will see: `ReShade Visual Enhancements Setup` with four choices.

   ```
   S) Set up ReShade visual enhancements
   R) Remove verified TeknoParrot Manager-managed ReShade files
   U) Undo ReShade changes
   B) Use my bezel folder (bezels you already have)
   Action (S/R/U/B, default S):
   ```

2. Press Enter (or type **S**) to set up ReShade.

   You will see: a notice about the ReShade file. If ReShade is not found yet, you will see `ReShade 64-bit DLL not found.` (the DLL is the program file ReShade needs). Here **D** means download, not Details. Type **D** to download it from reshade.me, **B** to browse for a file you already have, or **N** to skip.

3. Choose how your game should look.

   You will see: `Choose how your game should look. Nothing will be changed until you confirm.` Under it is a numbered list in two groups, `CRT Choices` and `Main Catalog`. A preview window opens too. The preview is only an approximation.

4. Type a number to select a look.

   You will see: `Selected: ` and the look's name, then a short `Choose:` line. The long list is not printed again (type **L** to see it). The preview window moves too.

5. Type **U** to use the selected look and go straight on to choosing games.

   You will see: `Choose a numbered profile before using it.` if you have not picked one yet. Type **S** instead of **U** only if you already have your own ReShade .ini preset.

6. Choose which games get ReShade.

   You will see: `Which games should get ReShade?` with `A) All ... registered game(s)` and `L) Browse and select specific games`. Type **A** for all games. Type **L** for specific games.

   Next: with **L**, you see a paged list. Type game numbers (for example `1,3,5-7`), then type **D** (here D means done).

7. If you picked more than one game, answer the apply question.

   You will see: `You selected 12 games. 9 can be changed now.` (the numbers will be yours) and `Apply ... to 9 games?` The choices are `[Y] Yes, apply it`, `[S] Select games one by one`, `[B] Back`, and `[D] Details`. Press Enter or type **Y** to apply to every game that can be changed. If some games will be left alone, you also see `Press D to see why.`

8. Read the result. See "The result screen" below.

Other keys at the look list: **L** shows the full list again, **S** uses your own preset, **N** skips ReShade with no changes, **R** reopens the preview window, **B** cancels, and **D** shows details about every look.

### Use ReShade in a game

Start a game and press the **Home** key. This opens the ReShade overlay. Turn effects on or off and adjust the sliders there.

Your settings are saved to `ReShade.ini` in the game folder.

No welcome window, counters or messages show when a game starts. Every `ReShade.ini` that TeknoParrot Manager writes turns them off, and the key that opens ReShade still works. A short ReShade version banner may still show for a moment at game start. ReShade has no setting to hide it.

### The result screen

When ReShade finishes, you will see a line like `Done: <look name> applied to <number> games.` Under it: `To open the ReShade effects menu, start a game and press the Home key.` If nothing changed, you see `Nothing was changed.`

TeknoParrot Manager leaves a game alone when it already has ReShade files that TeknoParrot Manager did not install. These games are listed under `Not changed:`. This protects your own setup.

When some games were left alone, missing, or unsafe, you will see a choice. It only shows the keys that apply:

```
[A] Replace that game with TeknoParrot Manager's ReShade (you choose the look again; a copy of the old files is saved, so you can undo it)
[S] Choose games one by one
[M] Open the Library Health Check to see which games could not be found
[B] Leave them as they are
[D] Details
Press A, S, M, B or D:
```

Type one key and press Enter. Press Enter alone to pick B.

- **A** goes straight into ReShade setup to replace the old ReShade files, with no separate "Replace the old files?" question. You still choose the look and confirm it in setup. A copy of the old files is saved first, so you can undo it.
- **S** goes back into ReShade setup so you can choose games one by one.
- **M** opens the Library health check (mode 14) so you can repair missing game paths. It shows only when some games could not be found.
- **B** leaves the games as they are. When there are no protected games, B means back to the main menu.
- **D** shows the full details, then asks again. Details also tell you that **A** replaces protected ReShade files, and that TeknoParrot Manager saves a copy of the old files first, so you can undo it.

When nothing needs a choice, the screen ends with `Press D for details, or Enter to return to the menu`. Type D for details, or press Enter to go back to the main menu.

### TeknoParrot's own CRT look

Some games already use TeknoParrot's own CRT look (the "native" CRT effect). Together with a ReShade CRT look, it can look doubled.

This question only appears when a game you picked already has that setting. It is asked after you choose the look and the games. You will see:

```
This game already uses TeknoParrot's own CRT look.
That look stays on. This ReShade look adds another effect on top, so the picture can look doubled.
Game: <game name>

[K] Keep TeknoParrot's CRT look (default)
[T] Turn it off for this game
[D] Details
Choice, default K
```

With several games, the choice reads `[T] Turn it off for` and the number of games. If some cannot be turned off here, you also see `Press D to see why.`

- **K** (or Enter) keeps TeknoParrot's CRT look.
- **T** turns it off, only in games that get ReShade now. You will see `OK. It will be turned off only in games that get ReShade now.` and `A saved copy of your game profiles is made first.`
- **D** shows details, then asks again.

Next: after T, you will see `Next: You can undo this in ReShade > Undo ReShade changes.` Removing ReShade later does not turn the CRT look back on. To put it back, use Undo (see below) or Restore backup.

If your look is not a CRT look, or nothing can be turned off, you only see a notice: `TeknoParrot Manager keeps them as they are, so they stay on. A ReShade look can add another effect on top.` and the game name. Then it says `Press D for details, or Enter to continue` (one game) or `Press D at the next menu for details.` (several games).

TeknoParrot Manager keeps the game's own settings unless you turn the CRT look off. It does this in interactive runs only. Unattended mode never sets up ReShade, so it never changes TeknoParrot's setting.

### Change your ReShade look

**For all games:**

1. Type **6** at the main menu. Type **S** (or press Enter).
2. Select the new look from the list. Type **U** to use it.
3. Type **A** for all registered games. Press Enter or type **Y** to apply it.

Next: games last set up by TeknoParrot Manager with a different look are listed. You can press **A** to change them, **K** to keep their current look, **S** to choose games, **D** for details, or **B** to go back.

**For one game:**

1. Type **6** at the main menu. Type **S** (or press Enter).
2. Select the look from the list. Type **U** to use it.
3. Type **L** to browse and select specific games.
4. Type the number of that game. Type **D** (done).

Next: if the game already has an earlier look, you may be asked whether to reapply or reuse it. Default is N. Otherwise the look you picked is applied to that game.

### Undo your ReShade look

TeknoParrot Manager saves a copy each time it changes the ReShade of a game. This is what lets you undo.

1. Type **6** at the main menu. Type **U**.

   You will see: `Undo ReShade changes` and `TeknoParrot Manager changed the ReShade of these games. Newest first.` Each row shows the game, the look before and after, and the date and time.

2. To undo one game, type its number. You will see a plain-words preview of what goes back. It asks `Type YES to undo it`. Any answer other than YES cancels, and nothing is changed.

3. To undo all games, type **A**. You will see `Type ALL to undo all of them`. Any answer other than ALL cancels, and nothing is changed. A game that changed since then is left as it is.

Other keys on the undo list are **M** (more games), **D** (details), and **B** (back). The default is B.

If nothing can be undone, you see `There is nothing to undo right now.`

When the undo finishes, you will see a result and `[D] Details, or press Enter to continue`.

### Remove the ReShade files

Choose `R` from mode 6 to take away the ReShade files that TeknoParrot Manager added.

1. Type **6** at the main menu. Type **R**.

   You will see: how many verified files were found. The next list has only games with removable or protected ReShade findings.

2. Pick the games.

   You will see: `ReShade removal preview -- no changes have been made:` with `REMOVE` and `KEEP` rows. `REMOVE` rows will be removed. `KEEP` rows stay.

3. Type `REMOVE` to go on. Press Enter to cancel.

   Next: a verified backup is made first. Cancel or back removes nothing.

TeknoParrot Manager does not remove ReShade files that it did not install, or that were changed since. Review those yourself in the game's folder, or choose **A** where ReShade setup offers it to replace them (a saved copy is made first).

### Use your own bezels

A bezel is a picture that frames the game on a wide screen, like the edge of an arcade cabinet. TeknoParrot Manager does not come with bezels and never downloads them. This step only uses `.png` pictures you already have in a folder. ReShade must be set up for the game first. A game without ReShade is listed and left alone.

![The bezel preview: each game shows the bezel it would use and how sure the match is, and nothing is changed yet](docs/images/24-tpm-bezel-preview.png)

1. Type **6** at the main menu, then type **B**.

   You will see: `F) Pick bezels from my folder`, `U) Undo bezels I applied` and `X) Back`. Press Enter to pick bezels.

2. Type or browse to your bezel folder.

   You will see: `Bezel preview. Nothing has been changed yet.` Each game shows the bezel it would use and how sure the match is: High, Medium or Low. A Low match, or a bezel for a different sequel number, says `needs your choice` and is not applied unless you pick it. Games with no matching bezel are counted, not guessed.

3. Type **A** to apply.

   Each bezel is copied to the game's `reshade-shaders\Textures` folder as `bezel.png` and checked. A bezel you placed there yourself is kept unless you say yes to replacing it. A game that shares its folder with other games is skipped.

To undo, type **6**, **B**, then **U**. Not every game is confirmed to show the bezel. Games that run in exclusive fullscreen, or start through a loader program, may not show it.

### More detail

**How removal stays safe.** Only unchanged files that TeknoParrot Manager owns, inside the resolved ReShade target, are eligible.

Immediately before backup and deletion, TeknoParrot Manager re-reads the profile and re-resolves the target. It rechecks canonical non-reparse leaf containment and the exact hash.

A verified backup is created before deletion. Bundled, preinstalled, unowned, ambiguous, changed, malformed, and out-of-target files remain protected.

The final report separates removed, already-clean, missing-path, protected, changed, malformed, rolled-back, and failed outcomes.

**The look preview.** The optional non-modal preview offers 17 profiles chosen for arcade play. They are Original (the untouched reference) plus 16 arcade looks. They are built from 12 of the 25 approved pinned shader effects.

- They are listed best first in two groups: CRT Choices, then Main Catalog.
- Each has a one-line description and a rough cost (light, medium or heavy). The cost is an estimate, not a measurement.
- No current profile needs HDR, so no HDR group is shown.
- Retired profiles named in a saved choice are reported as retired, never remapped. Their installed files are left untouched.
- Every profile except Original shows a visible difference in the preview. Edge smoothing is not visible on the still picture, as the Crisp 3D notes say.

**How the preview and the list work together.** Choose a profile from the preview drop-down or the terminal numbered chooser. Both stay synchronized in real time, even while the terminal prompt is waiting.

An effect is offered only while its recorded license evidence is complete and current. Any effect without it is withheld.

The 0-100 comparison slider and view mode remain independent of profile choice. The bundled-image preview does not run the game or execute ReShade shaders.

A preview choice is transient. Terminal `U` and the existing explicit confirmation are still required before deployment. The preview closes when the chooser returns.

**The signature check.** Before deploying, the script checks your ReShade DLLs Authenticode signature (the ReShade installer is code-signed). For a DLL you supply yourself, an invalid signature only gives a warning and does not block the install. The official installer that mode 6 downloads is different: a signature or archive failure on it stays blocked.

When mode 6 downloads the installer, the log also records the authoritative source, filename/version, SHA-256, transfer metrics, signer/status/thumbprint, and final trust result. The SHA-256 is an audit hash, not a published-digest comparison.

### Advanced emergency fallback (normal users should use mode 6)

ReShade DLLs are not bundled in the release ZIP, because ReShade is not redistributed by TeknoParrot Manager.

Mode 6 can download and verify the official installer from `reshade.me`. It extracts the required DLLs and deploys them transactionally.

If the automatic source is unavailable, an advanced user may obtain the official installer separately. They place validated DLLs in `<TPRoot>\TeknoParrotManager\Assets\ReShade\`.

The installer signature is checked before any deployment. A signature or archive failure stays blocked. TeknoParrot Manager never substitutes an unverified DLL.

---

## dgVoodoo2 Legacy Compatibility

Some older arcade games use old graphics systems: DirectX 8, DirectDraw, or 3dfx Glide. On modern PCs these can cause crashes or black screens.

dgVoodoo2 is a free helper that lets those games run on modern graphics. This adds compatibility DLLs to the game folder and may add or replace dgVoodoo.conf. It does not modify the game executable.

**Only use this for games that crash or show a black screen on first launch.**

**Setup:**

1. Type **7** at the main menu and press Enter.

   Next: TeknoParrot Manager downloads and checks the official dgVoodoo2 release. It deploys only after the complete set passes validation.

2. Read the result screen.

   You will see: a result with `[D] Details` and `[O] Open support/log guidance`. Type the letter and press Enter.

**To remove:** use the dgVoodoo2 setup flow to review deployed files. TeknoParrot Manager does not delete an unowned file that could belong to another compatibility tool.

### More detail

dgVoodoo2 translates old API calls into DirectX 11/12.

TeknoParrot Manager extracts the required files in staging first.

An advanced emergency fallback may use a folder already obtained from the official source. TeknoParrot Manager still validates its layout before deployment.

---

## GPU fix setup

Many TeknoParrot games have optional fix settings for AMD, NVIDIA, or Intel graphics cards (GPUs).

Mode 8 finds your GPU and applies the right fix to every registered game that supports one.

It is safe to run again any time you change GPU or update drivers.

The result screen offers `[D] Details`, `[O] Open support/log guidance`, `[R] Run GPU Fix again`, and `[B] Back to main menu`.

### More detail

Mode 8 auto-detects your GPU via WMI.

`GameProfiles` is scanned at runtime. Newly added games are always covered without a script update.

---

## Force Feedback (FFB) Setup

Force feedback (FFB) makes a wheel or controller push back or rumble. Mode 9 covers two independent ways to get it working. They are not mutually exclusive.

- **Native FFB Blaster** -- TeknoParrot's own built-in feature. It needs an active paid TeknoParrot membership. The script asks if you have one. Answer N and this part is skipped entirely, because the setting has no effect without a subscription.
- **Third-party plugin** ([mightymikem/FFBArcadePlugin](https://github.com/mightymikem/FFBArcadePlugin)) -- free, no subscription needed. It always uses the **newest release** (the screen says which, for example `Using FFB Arcade Plugin v.2.0.0.51`). Each game gets the plugin, its own `FFBPlugin.ini` settings file, and `SDL2.dll` if it has none. You pick your wheel by name first, and you are asked before anything changes.

If a game is covered by both, the script asks **one** question for all of them. You keep native FFB Blaster for all of them, or switch to the plugin for all of them. It does not ask per game.

If a file name is already in use (ReShade may already use `d3d9.dll`), or the game already has an `FFBPlugin.ini` that TeknoParrot Manager did not put there, the game is skipped with a message and the file is never overwritten.

### More detail

**Native FFB Blaster.** If you answer Y, the field is discovered dynamically by scanning your `GameProfiles` folder. It is never hardcoded.

**Third-party plugin.** The newest release ZIP (about 93 MB) is downloaded once and saved in the cache folder, and downloaded again only when a newer release comes out. It is compared with the SHA-256 checksum GitHub publishes for it, when GitHub publishes one. A ZIP is refused, with no files changed, if a path in it points outside its folder, if a needed game folder lacks `dinput8.dll` or `FFBPlugin.ini`, or if it unpacks to more than 1 GiB. Only the needed files are unpacked and nothing from it is run. The shared audit records its source, file name, release version, and computed SHA-256. There is no publisher signature check. With no network, a saved copy that passed its check can be used if you agree; you are told it may not be the newest.

**Removal.** TeknoParrot Manager records every plugin file it put in place (the plugin, the settings file, and `SDL2.dll`). When you choose native FFB for an overlap, it backs up and removes only matching unchanged files. Running mode 9 again after a newer release replaces only unchanged files it installed, with a backup. A `FFBPlugin.ini` you changed is kept unless you say to replace it.

Unowned or changed files remain untouched. They are reported as an advanced troubleshooting boundary.

---

## BepInEx update and setup

[BepInEx](https://docs.bepinex.dev) is a free plugin/modding add-on system for Unity games. Some games need it for controls or fixes.

Mode 10 installs or updates BepInEx for games, but only after you give your explicit approval to install or update.

Nothing is installed silently into every game.

If a game folder is unsafe or the network cannot be reached, TeknoParrot Manager explains that no change was made. It then offers the automatic retry path.

You first see your list: games with no BepInEx are new installs, games that already have it are updates, each with the reason it is on the list. Picking a game only puts it on the list, and the numbers do not change. The prompt is `Install or update 3 games? Y = Yes, install or update them. E = Edit the list (remove games). B = Go back. N = No, cancel. Just pressing Enter means B` (the number is your game count). Nothing is installed until you choose `Y`. There is no repair-reset choice. After a successful or no-change run, the screen waits for one Enter.

The failure screen offers `[D] Show details`, `[O] Open support/log guidance`, `[B] Back to main menu`, and `[R] Try BepInEx setup again`.

### More detail

TeknoParrot Manager chooses the stable x64 or x86 package from the game's executable. It downloads it with digest validation. It backs up the existing fixed BepInEx tree, and rolls back on a failed promotion.

Manual deletion of BepInEx files is not the normal workflow. TeknoParrot Manager only removes the fixed files it can verify as part of its own approved transaction.

## Required game patches

![The Required game patches menu: install for all, install for one game, undo, or go back](docs/images/17-tpm-required-patches.png)


Menu 13 fixes a missing file in certain game builds.

It only uses ZIP files that are already on your computer. It never downloads patch files.

It makes a backup before it changes anything. It also keeps what it needs to undo the change.

**To use it:**

1. At the main menu, choose **option 13**.
   You will see: `Required game patches` and four choices: **A**, **M**, **U** and **Q**.
   Next: type **A** to check the games you registered.

2. Automatic mode (**A**) checks your registered games. Games with the same result share one line, for example `Already installed, nothing to do: Hummer Extreme Edition.`
   You will see: `Ready to install 14 patches for 1 game`, then `Press Y to install, D for details, or Enter to cancel`.
   Next: press **Y** to install. Press Enter to change nothing.

3. Manual mode (**M**) fixes one game that is installed but not registered. Each game is listed once, with its patch count, for example `Hummer Extreme Edition (14 patches)`.
   You will see: `Pick your game:` and `Type the number of your game, or D for details`.
   Next: type the number of your game, then choose the folder where it is installed. You are asked for the folder once, not once per patch.

4. Choosing a game folder does not register or change the game.
   Next: nothing is changed until you press **Y** to install.

**Messages you may see:**

- `None of your registered games has a patch in this list. Nothing was changed.`
  This means none of the games you registered has a patch here. If a game is installed but not registered, choose **M** and pick its folder.
- `Nothing was installed. Fix the problem above, then try again.`
  This means a check stopped the fix. The reason is above this line in plain words, for example that the ZIP file was not found. Fix that and try again. This line is not shown when everything was already installed.
- `Already installed, nothing to do`
  This means the game already has the patch. You do not need to do anything.

At the last question, press **D** to see the technical details: patch names, the exact reason, result codes, and the folder with your undo copy. They are also kept in the log.

"No match" does not mean the game needs no fix. Your build may simply not be covered.

A successful patch does not prove the game is ready. Register the game, set up its controls, start it through TeknoParrotUI, and check that it plays.

[Beginner explanation](docs/START-HERE.md#8-required-game-patches-menu-13).

### More detail

**Infinity Blade FX 1.02**

- It has two independent missing-file repairs, for Binaries/Win32/matrix32.dll and Binaries/Win32/dinput8.dll.
- Both need matrix32.TEKNOPARROT.dll and TPFIX.ini to be present in that directory.
- Presence does not validate their bytes or configuration.
- TeknoParrot Manager does not rename the original library, edit TPFIX.ini, or choose the first-launch TeknoParrot.dll path.
- Compatibility and gameplay remain separate checks.

**What this release contains**

- This build has 143 exact recipes across 88 exact ProfileId/build/executable identities (71 game profiles).

- The list started as the historical 13-entry baseline and the 58-entry PR #355 checkpoint, and has grown since.

- Later additions include MaiMai GreeN `freeglut.dll` and `libcurl.dll`, Rabbids Hollywood `RabbidsHollywood_Operator.exe`, Cross Raid 1.05 Ver A `rom/shader.farc`, and the Ghost Squad Evolution AMD and NVIDIA shader fixes.

- The existing 58-entry checkpoint includes three Taisen Hot Gimmick 5 (2.04) restores.

- It also has three user-selected plugin restores (Mars Sortie 1.46.9, the separate Rabbids Hollywood operator plugin, and SB3 1.91 x64).

- It also has five native recipes (Cross Raid 1.05, VF5R 1.001, and Sonic Dash Extreme), 30 Hummer/Hummer Extreme/Primeval Hunt components, two SB3 FMOD components, and two Infinity Blade FX 1.02 components.

- The MaiMai DLLs are separate transactions.

- The Rabbids utility is separate from the existing Assembly-CSharp and BepInEx operator-plugin recipes. TeknoParrot Manager does not execute it or edit registry or `.conf` state.

- 108 `CreateFile` operations create only absent targets. 152 `ReplaceFile` operations require the exact known before-state.

- Exact-after files are skipped. Other states are refused.

- This exact-component scope is not full semantic guide coverage.

**More recipes**

- Two further TMNT 1.59 Main recipes independently restore only absent OrenVid.dll and PK-UnityPlugin.dll under TMNT_Data/Plugins/x86_64/.

- They do not install BepInEx or change configuration.

- Setup, controls, launch and gameplay still require separate verification.

- The source follow-up also adds four independent KOF Maximum Impact Regulation A Main restorations (d3d8.dll, d3d9.dll, ddraw.dll and wined3d.dll).

- It also adds the exact MKDX USA 1.06 Main D3D11Ref.dll restoration.

- Each creates only an absent target and preserves unknown existing bytes.

- These repairs do not prove graphics compatibility, setup or gameplay.

**Hummer, Primeval Hunt and SB3**

- The 30 Main restorations do not establish Hummer Extreme frame-count behavior, Primeval Hunt `ElfLdr2` copy identity, or its modern NVIDIA fog behavior.
- SB3's two FMOD files are separately restored only when absent.
- Their DLL version, pair compatibility, audio, and full setup readiness remain unverified.
- The two FMOD operations are not an atomic pair.

**Taisen**

- The Taisen files are restored only when absent.
- Configure and save keyboard keys with `TTX-Config.exe`, then use `TTX-Loader.exe` as directed by the guide.
- TeknoParrot Manager does not configure keys or run either utility. Setup and game launch remain separate.

**Automatic and manual mode checks**

- Automatic mode lists eligible registered games for one confirmation.

- Manual mode can patch an already-installed game folder without registering it.

- TeknoParrot Manager checks the exact build, executable, local ZIP member, prerequisites and target bytes.

- The three added plugin recipes require exact-named local patch ZIPs. The prompt identifies them as patch ZIPs, not Main game ZIPs.

- All seven BepInEx plugin targets require core-file presence, not a BepInEx version check.

- Family Guy additionally requires the documented `[Preloader.Entrypoint] Type=MonoBehaviour` setting.

- SB3's Main ZIP already contains the plugin bytes. Its recipe restores only an absent installed target.

- The two FMOD component recipes separately restore missing `fmod64.dll` and `fmodstudio64.dll` from the exact Main ZIP.

- Their DLL version and pair compatibility remain unverified. This does not establish complete SB3 setup or audio readiness.

**Graphics-vendor and special recipes**

- Elysion, Cross Raid 1.05, and VF5R 1.001 each require exact build/executable, unambiguous AMD/NVIDIA evidence, and the selected recipe's exact before-hash.

- Cross Raid's AMD/NVIDIA variants share a common known before-state.

- VF5R's variants also share a common known before-state, not an opposite-vendor state.

- Cross Raid vendor source documentation says 1.05, not the `Ver A` suffix. The matching profile/build is not runtime compatibility proof.

- Separately, the exact 1.05 Ver A Main `rom/shader.farc` restoration creates only when absent.

- Vendor undo restores base bytes into a new file object. The earlier base-create receipt refuses undo on changed identity and preserves those bytes.

- No other Cross Raid build is enabled.

- Sonic is explicit opt-in, exact-before/after self-executable replacement with guarded transaction identity and receipt-bound undo. It does not prove a 60-fps outcome.

- Silent Hill's codec BAT is not run or installed.

- Register, configure controls, launch through TeknoParrotUI, and verify gameplay separately. A successful patch does not prove readiness.

---

## Region Setup

Some games can start in a country you pick, like USA or Europe. It changes things like the language. Games left on `Auto` or `Default` usually start as Japan.

Region setup sets that country for you. You do not have to open each game in TeknoParrotUI.

- **After you register new games**, TeknoParrot Manager asks once: `Which country do you want your games to start in?` Type the number of a country, or **0** to leave every game as it is. To see which games are in a country first, type `L` and its number (example: `L1`). It does not ask in a preview or an unattended run.
- **Any time**, choose **11** at the main menu.

**Using Region setup (menu 11):**

1. At the main menu, type **11** and press Enter. You will see a numbered list of countries. Each one shows how many of your games offer it, for example `1) USA (12 games)`.
2. Type the number of a country. Or type **A** for `Back to automatic` (the games go back to their normal setting). Or type **0** to go back and change nothing.
3. You will see `These games can be set to ...` and a list of games. Each shows its current region, for example `(now: Auto)`. Type **A** to take all of them, or **L** to pick some of them.
4. You will see how many games will change. Next: type **Y** to change them, or **N** to stop. The default is **N**.
5. TeknoParrot Manager saves a copy of your game settings first, then makes the change and reads each game back to check it.
6. Read the result, for example `Region set to USA for 3 games.` Type **D** for the game-by-game details.

**What it will and will not do:**

- Only countries your games really offer are listed. A game never gets a region it does not have. A game that does not offer your choice stays as it is.
- A region you chose earlier is kept after a registration. It is only replaced when you change it yourself in Region setup.
- Some games have only countries in their list (JAPAN, USA, EXPORT) and no automatic choice. The question after registration does not change them. `Back to automatic` names them as having no automatic choice and leaves them as they are.
- It changes the game's `Region` setting. For games with `PcbRegion` and `DongleRegion`, it changes both together.
- It does not change a true/false export setting, or a region typed in as free text (about 6 games).
- Online play still uses the automatic region. Region setup does not touch it.

---

## PostgreSQL setup

Some Incredible Technologies games need a local PostgreSQL 8.3 database. A database is a small store of game data that runs on your PC.

These games include Golden Tee Live and PGA Tour, Power Putt Live (2012/2013), Silver Strike Bowling Live, Target Toss Pro (Bags / Lawn Darts), and Orange County Choppers Pinball.

Newer profiles have a Storage box. **Internal** is the new default: no database install is needed, and you start the game once so it makes its own database. Mode 12 and the Library health check skip these games and never say their database is missing. **Existing PostgreSQL** is for keeping an existing server and its saved progress. TeknoParrot Manager never switches a game from one to the other.

Mode 12 finds which of your registered games need it. If none do, mode 12 says so and exits at once without installing anything.

**What mode 12 does for you:**

- PostgreSQL not installed yet: TeknoParrot Manager installs it when a registered game needs it.
  You choose the service-account and database passwords at masked confirmation prompts.
  If Windows permission is needed, TeknoParrot Manager first explains what it will ask for and waits. You will see `Press Enter to open the Windows permission window`. Read the text, then press Enter. TeknoParrot Manager then asks Windows itself and continues the same setup after you approve. (An unattended run, or a PC with no keyboard, does not wait.)

- PostgreSQL already installed: TeknoParrot Manager keeps your existing data.
  If the saved password no longer works, it explains the problem.
  Next: choose `F` and type the password PostgreSQL already has. TeknoParrot Manager checks it and saves it. Nothing in PostgreSQL is changed.

- Nobody knows the password: choose `X` ("I do not know the password"). `X` is offered only after PostgreSQL has really refused the password.
  `X` explains why TeknoParrot Manager cannot reset the password for you. It shows manual steps under `D`. Nothing is changed by choosing `X`.

- Windows permission declined, or a repair step cannot finish: TeknoParrot Manager keeps any protected retry information it already saved and offers a retry.
  Your password is never shown in commands, logs, or messages. No database data is deleted.

**What you will see when it finishes:**

1. A short result screen starts with `PostgreSQL setup finished.`
2. Next is a count line, for example `Games set up: 3. Databases created: 1. Already set up: 2.`
3. Below it are short lines about your games. Games with the same result share one line, with names joined as `A, B and C`.
4. Then you see `Next: open TeknoParrot and start any game. Every game database was checked and is ready.` You see this line only when every game is ready. For a `Profile ready` game or a game that could not be made ready, a different `Next:` line tells you what to do instead.
5. Last, you see `[D] Show details` and the prompt `Press Enter to return to menu, or D for details`.

Next: press Enter to go back to the main menu. Or type D and press Enter to see the details.

If you type D, the details appear and then `Press Enter to return to menu.` asks you to press Enter.

**What the game lines mean:**

| Result for a game | What you see (one game) |
| ----------------- | ----------------------- |
| The database was already there | `Ready: {name}. The database was already there and was checked.` |
| Created from the game's own backup | `Ready: {name}. The database was created from the game's own backup and checked.` |

"Checked" means TeknoParrot Manager connected to the database with the settings saved in the game's own profile and found its tables. If a game has no starting database file (`pg_backup`) but its profile says TeknoParrot creates the database itself (Golden Tee Live 2018 and newer, Golden Tee PGA Tour), setup saves the settings and names it `Profile ready`: start the game once and TeknoParrot makes the database. Any other game with no starting database file is left out and named on the result screen as `Could NOT be made ready` with the reason `No starting database file came with this game, so its database cannot be built.` The run is then shown as needing attention.

If several games share a result, the line uses plural words, for example `Ready: {list}. The databases were already there and were checked.`

Some games may keep their own PostgreSQL password or settings. Then you see a yellow line: `1 game kept its own PostgreSQL password or settings, so TeknoParrot Manager did not change it.` (or `{N} games kept their own PostgreSQL password or settings, so TeknoParrot Manager did not change them.`).

That line ends with `Press D to see which.` Press D at the prompt to see which games.

**If setup does not finish:**

- You see `PostgreSQL setup did not complete successfully:` and a plain sentence about your data, for example `Setup stopped. Everything was put back the way it was, and checked.` or `PostgreSQL setup stopped before changing any databases or profiles.` Then you see `Press D to see why, or Enter to continue`.
- If the PostgreSQL install itself fails after the Windows installer ran, you see `PostgreSQL did not finish installing. Parts of it may now be on this PC. Your games and game settings were not changed.` Then: `Next: open View Log, then choose 12) Postgres setup again. If setup then lists PostgreSQL items it found, read the warning on that screen before you delete anything.` If it stopped before the installer ran, you see `PostgreSQL was not installed. Nothing was changed.`
- If setup lists PostgreSQL items that were already on this PC, you see `These PostgreSQL items are already on this PC. TeknoParrot Manager has no record that it made them, so it did not remove or change any of them:` Then you see the list and `Do not delete anything on this list unless you are sure what it is.` A PostgreSQL folder can hold game databases and saved scores, and deleting it erases them for good. Copy the folder to a safe place first, and ask someone who knows computers if you are not sure.
- If a rebuild (`[I]`) does not finish, you see `The rebuild did not finish.` and one plain sentence about your data. Then you see `Press D for details, or Enter to continue`.

### More detail

**The details screen (D)**

- It starts with `Details` and a gray note: `TeknoParrot Manager checked each database by connecting to it with the game's own settings. It did not start any game.`

- A `Summary` block gives the result, for example `PostgreSQL setup finished. Every game database was checked and is ready.`

- When nothing needed doing, it says `No PostgreSQL setup changes were needed. Every game database was checked and is ready.`

- A `What setup checked` block says setup connected to each game's database with the settings saved in that game's profile and counted its tables.

- One block per game gives `Database:`, `Profile:`, `What happened:` and `What it means:`.

- An `Other notes` block lists anything that belongs to no single game, such as the profile names that kept their existing password.

- A `What to do next` block appears only when something went wrong. It says to fix the problem the details name, then run setup again.

- A `Totals` block ends the screen with `Games set up` (the same number as on the first screen), `Fields updated`, `Databases created` and `Profiles unchanged`, plus `Errors: {n} (see TeknoParrot-Manager.log)` if there were errors. `Fields updated` is the same number as `Games set up`, and `Profiles unchanged` is the same number as `Already set up` on the first screen.

**Details are kept in the log**

- Everything the screen shows is also written to the log, one line per item.
- The automatic repair that runs in a protected helper window shows the same screen with no `[D] Show details` line and no prompt. Its yellow line then ends with `The log says which.`

**Recovery rules**

- TeknoParrot Manager does not change the postgres password or edit pg_hba.conf. The password choices never delete, recreate, or restore over a database, and it does not wipe PostgreSQL data on its own. Two choices that you confirm yourself do replace database content: restoring a saved PostgreSQL backup (mode 15) and the Reinitialize choice `[I]` on the backup-failure screen. Each asks you to type YES first. One more case needs no choice from you: if its own note says an earlier setup stopped while still building a database, setup removes that unfinished copy and builds it again.

- Before it changes game database data, it creates and verifies a protected recovery backup.

- It asks Windows for permission when needed.

- After you type the password, TeknoParrot Manager updates only affected game setup files (profiles) whose connection values are not already correct.

- The TeknoParrotUI Pass field remains plaintext because TeknoParrotUI reads it directly. Already-correct profiles are skipped.

- Recovery evidence and database backups are created before profile population.

- Any backup, database, or profile-write failure stops setup.

- The PostgreSQL guide download is logged with source, filename/version, SHA-256, and transfer metrics. This path does not claim Authenticode or published-digest verification.

---

## Check for Updates

Mode 16 checks GitHub for the latest release and compares it with the version you are running.

If a newer one exists, TeknoParrot Manager asks Y, N, V or D first: Y = Yes, update now. N = No, not now. V = View what's new. D = Details. Nothing is installed unless you type Y.

**To update:**

1. Choose mode 16 to check for updates.
   You will see: the result of the check. If a newer version exists, you see the question `Type Y, N, V or D, then press Enter. Just pressing Enter means N.` D shows details. After Y you see `Updating TeknoParrot Manager to` and the new version.

2. TPM does five things:
   1) Downloads the update and checks that it is the real file.
   2) Checks what is inside it.
   3) Backs up every file it replaces, in the `UpdateBackups` folder.
   4) Installs it and checks it.
   5) Starts the new version in the same window.

3. You see `TeknoParrot Manager updated to` and the new version, and `Restarting.` You do not start TPM again yourself.

If the update does not work, you see `TeknoParrot Manager could not update this time. Your current version is unchanged.` If TPM's folder is read-only, you see `TeknoParrot Manager cannot update itself here because its folder is read-only. Move it to a folder you can write to.`

Your own files, `UserProfiles` and backups are never touched or deleted. If any file cannot be replaced, every file is put back and nothing changes. If the drive is too full, it says `There is not enough free space for the update` and installs nothing. If the new version installs but will not start, your old files are in the `UpdateBackups` folder: copy them back over the program folder.

**Using a build before RC8.1 (for example RC8 or RC7)?** Those builds cannot update in place. Install the newest release by hand once: download the complete ZIP from [GitHub Releases](https://github.com/Jumpstile/teknoparrot-manager/releases) and extract all of its files over your TeknoParrot Manager folder. Do the same if the check is unavailable.

The separate tool `tools\Invoke-TpmAutoUpdate.ps1 -Apply` still refuses a release with many files and changes nothing.

### More detail

**Checking the download**

- Both mode 16 (including an approved startup update) and `tools\Invoke-TpmAutoUpdate.ps1 -Apply` require GitHub's `sha256:<64 hex>` asset digest.
- They verify the downloaded ZIP before opening it or changing your installed copy.
- Missing, invalid, or mismatched digests stop installation and remove the rejected download.
- This detects mismatch with GitHub's stored asset, not a compromised publisher.

**Single-file release ZIP**

- Only for a single-file release ZIP does the updater back up the current script, validate the candidate, and replace the script.
- The backup goes to a new `UpdateBackups\TeknoParrotManager_<timestamp>\` folder, never reused. A second backup in the same second gets `_2`, `_3`, ... added.
- An approved update may temporarily clear only the target file protection after digest verification. It restores it after the attempt. (The standalone `tools\Invoke-TpmAutoUpdate.ps1` instead names its backup folder `<yyyyMMdd-HHmmss>_<id>` and refuses a read-only target.)
- Any failure says what went wrong and whether a backup was made.
- The download log records source, filename/version, SHA-256, and transfer metrics.

---

## LaunchBox Integration

At the end of most normal interactive runs, you see this menu:

```
Optional: add games to LaunchBox.
[P] Preview first. No changes.
[A] Add missing games (backed up).
[G] Fill in game details and make playlists (backed up).
[V] Group regions and versions of a game into one (backed up).
[S] Keep LaunchBox in step with TeknoParrot: moved and renamed games (backed up).
[L] Link games for art and details (backed up).
[C] Fill in players and controllers for Big Box (backed up).
[F] Import file only. No changes.
[B] Skip this step.
  Choice, default P
```

What each key does:

- `P` previews without changing LaunchBox. It reads your LaunchBox files, asks which platform, shows the plan, then returns to this offer.
- `A` adds missing games to LaunchBox. Choose a platform. If LaunchBox's game list is on your PC, you can use official names for new games only, for new and existing games, or for neither. New games only is the default.
- `G` fills in game details and makes playlists (backed up). G first links games already in LaunchBox to their official name and ID (the same step as L), then adds the details. It fills in the release year and developer where LaunchBox has nothing yet. It makes playlists for each arcade hardware family, plus "Light gun games" and "Driving games". A game that cannot start yet (game file missing, firmware missing, or BepInEx needed) gets a "Needs setup" note and goes into a "Needs setup" playlist; both go away by themselves once the problem is fixed. Your own playlists, details and notes are never touched. Restore puts the saved files back and checks them. If it leaves a file in place, or cannot put one back or check it, it says so.
- `V` groups versions of the same game into one entry with a version picker. The default follows your Region setup choice when the game is grouped; a game already grouped keeps its default. Restore puts the separate entries back.
- `S` fixes moved profile paths and cleans up old TPM names. It keeps entries without a TeknoParrot profile; open Details to see them. For games it looks after, S can offer to remove them (default No). TPM keeps names you typed and games with a Games Database ID. If most entries in a platform file have no profile, TPM leaves that file alone.
- `L` links games to LaunchBox's own game list for art and details. Names you typed yourself are never replaced. Nothing is downloaded.
- `C` fills in empty player and controller boxes for Big Box using each game's TeknoParrot controls. You can undo at once or later from Restore.
- `F` creates the reference file without a LaunchBox write.
- `B` skips the optional LaunchBox step.

At the LaunchBox folder question, type the path or type `B` to browse. Pick the folder with `LaunchBox.exe`. Press Enter to use a saved folder, or `X` to go back. Without a saved folder, Enter goes back.

For `A`, `G`, `V`, `S`, `L`, and `C`, press Enter to preview or `S` to skip the preview. The final question shows how much would change. Press `D` for details. TeknoParrot Manager only saves after you answer `Y`, LaunchBox and BigBox are closed, and the backup has been checked.

Every LaunchBox choice uses the same game matching. Games you add get their real game name (for example "Too Spicy", not "2Spicy"). A game is linked by itself only when TeknoParrot Manager is sure: the Eggman list, TeknoParrot and LaunchBox's own game list must agree. A different year or number is a different game, and region, version and board tags are ignored. When it is not sure, you choose from the possible games.

Firmware updaters, drive checkers and test boards are never added. New games get their release year and developer when they are added, if LaunchBox's own game list or the Eggman list knows them. The separate platform it makes is called `TeknoParrot`, and LaunchBox scrapes it as Arcade.

Each time you use direct integration, choose how games should appear:

1. **Arcade** (existing platform)
2. **TeknoParrot** (separate platform; default)
3. **Both** Arcade and TeknoParrot
4. **Custom** platform name (offered for apply, not preview)

You are asked each time you run it; your choice is not remembered.

New games have no box art or other details yet. Choose `L` (Link games for art and details) and `G` (Fill in game details and make playlists) in the LaunchBox step, or in LaunchBox right-click a game and use **Edit... -> Search**.

**Logos and box art (optional).** After the LaunchBox choices you can add clear logos or box art from a folder you pick. You see `Optional: add logos or box art to LaunchBox from a folder you pick.` Choose `I` to add pictures (you see a preview first), `U` to undo the last picture import, or `S` to skip. Then you pick the folder with your pictures, then the picture type (`1 Clear logos, 2 Box front, B back`). TeknoParrot Manager picks the platforms itself. When LaunchBox's own game list is on your PC, pictures are matched by the game itself: another name of the same game is a sure match, and a picture of a different game with the same name is never used. A close match is used only if you say yes. Nothing is downloaded.

**Lighting for your cabinet (LEDBlinky, optional).** If you use LEDBlinky, a full run (not **New games only**) ends with `Optional: lighting for your cabinet.` TPM looks for LEDBlinky on your drives and in Program Files, or asks where it is and remembers the folder. A game gets only the controls it uses that your cabinet has, and only the ones your own LEDBlinky setup gives a light; TPM never guesses which controls light up. Choose `P` to preview first, `A` to add lighting info (a saved copy is made first), or `U` to undo the last add. Only entries TPM added are ever removed.

Prefer not to let the script touch LaunchBox directly? Choose `F` for the manual `TeknoParrot-LaunchBox-Import.xml` file and wizard instructions.

---

## RetroBat / Batocera

On first run the script asks:

```
Use RetroBat folder naming? Y = Yes, use the RetroBat style. N = No, use the standard style. Just pressing Enter means N
```

Answer **Y** and game folders are extracted as `GameName.teknoparrot` instead of `GameName`.

Registration and fuzzy matching work the same way, because the suffix is stripped before any comparison. The script also recognizes `.parrot` and `.game` suffixes from other tools.

The answer is saved with your other settings. You see the question again only if you answer **N** to `Use these settings?` (see below).

**To switch an existing library:**

1. Start TeknoParrot Manager.
   You will see: `Use these settings? Y = Yes, use them. N = No, enter your settings again. D = Show the details`.
2. Answer **N** to decline the saved settings.
   Next: the first-time questions appear again.
3. Choose the intended mode.

### More detail

- Preserve configuration, extraction state and game backups before advanced changes.
- Existing-folder detection may retain old names.
- Do not delete state to force a populated-library conversion.

### Already have games set up? Who does what

- **Can TeknoParrot Manager still help if my games are already unzipped and partly set up?** Yes. You do not have to delete, move or reset anything first. Pick your TeknoParrot folder and the folder that holds your games, then choose **Register only** (2). It adds the games TeknoParrot does not know yet, and it asks before it fixes a broken game path. It does not delete your game folders.
- **What does RetroBat mode change?** Only the names of the folders TeknoParrot Manager unpacks (`GameName.teknoparrot`). It does not change RetroBat, its settings or its game list.
- **Who does what:** TeknoParrot Manager adds games to TeknoParrot, sets up your games with your controller layout (after you say yes, with a backup first) and names the folders. TeknoParrot runs the games and keeps each game's controls and input type. RetroBat keeps its own game list and starts games its own way.
- **Before you change controls, check:** the game shows up in TeknoParrotUI and it starts from TeknoParrotUI.
- **Only a mouse and keyboard for now?** TeknoParrot Manager does not set up a mouse and does not aim for you. After you teach it your buttons, it can put your keyboard keys into a game, but only after you say yes and with a backup first. Set your game's controls in TeknoParrotUI (RawInput is the mouse and keyboard type), start it from TeknoParrot first, and test one game. Starting from TeknoParrot and from RetroBat are two different ways to start a game. TeknoParrot Manager does not change how RetroBat starts a game and cannot tell you why one way works and the other does not.
- **Later, with Sinden lightguns:** TeknoParrot Manager can notice that something that looks like a lightgun is plugged in, but it does not set one up. That happens in TeknoParrot and in the gun's own software.

---

## Preview / Dry-Run Mode

Before AutoSync or Register actually writes anything, the script offers this menu:

```
[P] Preview (default) -- show what would change; no game or profile changes
[R] Run now -- back up UserProfiles first, then make the changes
[B] Back
Choice, default P
```

UserProfiles is TeknoParrot's saved game settings folder.

**To preview first:**

1. Press Enter for P (or pass `-DryRun` on the command line).
   You will see: the planned extraction, registration, repair, and control copying. No game or profile changes are applied.

2. At the end you see the question `Do you want to make these changes for real now?` with `[D] Details` next to Y and N.
   Next: choose Y or N, or D to read the details first.

3. Choose Y to scan again and then apply the changes.
   Applying performs a fresh scan and uses the same game selection the preview used.

4. Choose N to return to the main menu. Nothing is changed.

Preview mode skips the LaunchBox export offer, the thumbnail download offer, and the GPU fix offer too.

Those are writes themselves, so they make no sense after a run that changed nothing.

### More detail

- Scans, configuration handling, and logging still occur in preview mode.

---

## Unattended Mode

Unattended mode (the `-Unattended` flag) runs without asking you any questions. By itself it does one job only: the read-only Library Health Check. It does not extract games, register them, set up controls or download thumbnails, so it cannot run AutoSync or Register only on a schedule. (The `-Unattended` flag does not start AutoSync.)

To use it:

1. Run TeknoParrot Manager once yourself so your settings are saved.

2. Add `"UnattendedMode": "HealthCheck"` to the saved settings file, `TeknoParrot-Manager.config.json` in `<TeknoParrotRoot>\TeknoParrotManager\State\`. An ordinary save from the menus keeps this value.

3. Start it with `-Unattended`:

```powershell
.\TeknoParrot-Manager.ps1 -Unattended
```

Without saved settings you see `ERROR: Unattended mode requires saved settings.` Without `UnattendedMode` (or with any other value) you see `[Unattended] Mode must be set before starting.` and the run ends with exit code 1. Restore mode and Postgres setup are not available unattended.

Exit code 0 means the check finished, even if it found problems in your library. Exit code 2 means some checks could not finish.

**Scheduling the Health Check with Windows Task Scheduler:**

1. Run interactively once to save your settings, then add `UnattendedMode` as described above.

2. Open Task Scheduler (`taskschd.msc`) and create a new Task.

3. General tab: set a name, check "Run whether user is logged on or not" and "Run with highest privileges".

4. Triggers tab: set your preferred schedule.

5. Actions tab: set Action to "Start a program".

6. Set Program to `powershell.exe`.

7. Set Arguments to `-ExecutionPolicy Bypass -NonInteractive -File "C:\path\to\Scripts\TeknoParrot-Manager.ps1" -Unattended`

8. (Optional) Conditions tab: if your games are on a network drive, "Start only if the following network connection is available".

Next: check `TeknoParrot-Manager.log` after each scheduled run. To extract or register games, run TeknoParrot Manager yourself from the menu.

---

## Thumbnail Download

After registration the script asks:

```
Download the missing game pictures? Y = Yes, do it. N = No, leave it as it is. D = Show how to use your own pictures instead
```

Answer Y to fetch ProfileCode.png for every registered game not already in <TeknoParrotRoot> Icons. Press D to see how to use your own pictures instead.

After the download, TeknoParrot Manager names the games that still have no picture and asks if you want to pick your own PNG for some of them (Y = Yes, N = No, D = Show the details). A game you skip stays without a picture.

The pictures come from TeknoParrotUIThumbnails on GitHub. Missing games are skipped without error.

**Custom thumbnails:**

1. Create `<TPRoot>\TeknoParrotManager\Assets\CustomThumbnails\`
2. Name each image `ProfileCode.png` -- e.g. `Daytona3.png`, `HOTD4.png`
3. Run the script and answer Y to the thumbnail prompt. Your images are copied to TeknoParrot's Icons folder.

Files already present are never overwritten.

**Finding a game's profile code:** after every real run (not a preview), open `TeknoParrot-Manager-controls.txt` in `<TeknoParrotRoot>\TeknoParrotManager\Reports\`. Every registered game is listed with its exact profile code.

### More detail

- The shared audit records source, filename, SHA-256, and transfer metrics.
- No published digest or signer trust gate is claimed for icons.

---

## Restoring a Backup

**To put back an older saved copy:**

1. At the main menu, choose **mode 15 -- Restore backup**.
   You will see: the "Restore from Backup" screen with seven choices, numbered 1 to 7, plus B to go back. Pressing only Enter also goes back to the main menu.

2. Pick which kind to restore:
   - **1) TeknoParrot UserProfiles backup**
   - **2) Postgres database backup** -- only relevant if you've used Postgres setup (mode 12); this replaces the _current_ content of each database restored
   - **3) LaunchBox library backup** -- only relevant if you've used direct LaunchBox integration
   - **4) Reset and Restore** -- put back one game or all games from a restore point saved when TeknoParrot Manager started
   - **5) Rebuild one game from its ZIP** -- put one game folder back to exactly what its ZIP holds. It needs the game's ZIP in your ZIP folder, shows a preview, and asks for `YES`. Your old folder is not deleted: it is kept in `TPM-old-game-folders` beside your games folder. The same menu can put it back or delete it.
     In that same menu, **4) Rebuild several games from their ZIPs** does the same for the games you pick. Each game is checked first and skipped with a reason if it is running or has no ZIP or more than one ZIP. You type `YES` and then `REBUILD`. One failure does not stop the others, and every old folder is kept.
   - **6) Undo a firmware install** -- remove the firmware folder that TeknoParrot Manager installed for an emulator. You see how many files and about how many MB will be removed, and type `YES`. Nothing else is touched.
   - **7) Undo TeknoParrot Manager's last Quake key change** -- put back the copy of Quake's settings file that TeknoParrot Manager saved before it set your Quake Arcade keys. If Quake has saved the file since, you must type `YES`, and the file as it is now is kept first.

3. Pick the backup you want by its number.
   You will see: the list of backups, **newest first**.
   Next: check its date and time, and think about the later settings you would lose.

4. Confirm the restore.
   UserProfiles and database restores ask you to type `YES` (a UserProfiles copy marked `older copy, cannot be fully checked` asks for `UNVERIFIED` instead). Reset and Restore also asks you to type `YES` ("Type YES to put everything back").
   LaunchBox asks Y/N (default N) and first verifies a backup of the current library.

5. If TeknoParrot Manager says TeknoParrot or LaunchBox/BigBox must be closed, close that application.
   Next: press Enter when TeknoParrot Manager asks it to check again.
   It resumes the same restore choice. You do not restart the whole workflow.

6. When the restore ends, press Enter to return to the menu.

7. Re-open TeknoParrot (or LaunchBox) to use the restored data.

Keep any current settings you still need somewhere outside the folders being restored. A restore replaces them.

### More detail

**What the newest-first lists look like**

- UserProfiles backups: the heading is `Saved copies of your game settings, newest first:`. Each row looks like `<kind and time> - 12 files`. Press D for details such as the folder name.
- A row ends with `- older copy, cannot be fully checked` when the folder has no completion record. You then see `This copy cannot be checked. TeknoParrot Manager cannot be sure it is complete.` and `Games that are missing from it will be removed.` You must type `UNVERIFIED` to use it anyway.
- Postgres backups: the heading is `Available Postgres database backups (most recent first):`. A row ends with `[INCOMPLETE - cannot be restored]` when it cannot be used.
- LaunchBox backups: the list is sorted newest first. Each row has a label such as `[taken before a write] library: {path}` or `[safety snapshot taken before a restore] library: {path}`.
- Reset and Restore: the choices that let you pick a restore point open a list headed `Restore points, newest first:`.

**Prompts and results**

- For UserProfiles you pick with `Enter number to restore, or Enter to cancel`. Enter or B cancels with `Restore canceled.`

- UserProfiles restore warns `Warning: this replaces ALL your current game settings with this saved copy.` and asks `Type YES to confirm`. A saved copy that cannot be checked is approved once: it shows the same warning and asks only `Type UNVERIFIED to use this copy anyway`, with no `Type YES to confirm` after it.

- If TeknoParrot is still running, the restore stops safely and your selected backup is unchanged.

- The Postgres restore warns that it will `REPLACE the current content of each database listed above with this backup snapshot`. It asks for your PostgreSQL password if the saved one does not work.

- If the Postgres restore did not simply succeed, you see a plain line that starts with `The restore did not finish.` or `Restore stopped before changing any databases.` Then you see `Press D for details, or Enter to continue`.

- When a restore finishes, a banner shows the outcome. Then `Press Enter to return to menu`.

---

## Library Health Check

![The Library Health Check result: a read-only report that changed nothing](docs/images/15-tpm-health-check.png)


Mode 14 begins with a **read-only** assessment. It looks at your setup and does not change anything.

It explicitly says that it checked your setup and did not change anything. Confirmed follow-up actions may write changes.

It reports how many game paths are valid, broken or empty, and counts of games that use extra tools.

**Fixing broken saved paths:**

1. Read the result screen. It offers **R** automatic repair (a search of known folders, plus your confirmation).
2. Choose **M** to repair manually. You select the exact executable; the program never guesses.
3. Choose **S** to search another game folder. The search checks only known game folders and never changes a valid path.
4. Before a confirmed path repair, it creates a complete backup of your game setup files first.

No repair or setup starts until you choose an action.

It also checks every game database. A database that is missing, cannot be opened with the game's own settings or has no tables shows as `Problem - <game>` under **D**. A game that has no database yet but makes its own the first time it starts (`Profile ready`) is not a problem. Next: run Postgres setup (menu 12).

It also names things about game types. Under **D** you see: games TeknoParrot lists as development only (`not available yet`), games whose emulator is not in your TeknoParrot folder (a game type that TeknoParrot Manager has no entry for is checked by its emulator folder in the same way), and games that need you to pick the game file by hand in TeknoParrotUI. A `Saved files` note says how many TeknoS11 arcade games have no saved setup files yet. The full user guide has the details.

The screen can also offer **P** PostgreSQL setup when needed. It offers direct **6** ReShade, **7** dgVoodoo2, **8** GPU Fix, **9** Force Feedback, and **10** BepInEx actions.

**D** shows details. **B** returns to the menu.

### More detail

- The report lists valid/broken/empty `GamePath` counts with affected profile codes.
- It also reports GPU fix / FFB Blaster / dgVoodoo2 / Postgres coverage, and informational ReShade / BepInEx counts.
- ReShade is your choice for each game, so it is not flagged. BepInEx is flagged only for games whose profile says they need it: you see `Games that need BepInEx and do not have it set up: <names>`.
- Third-party FFB plugin coverage isn't included here because checking it needs a live lookup. Choose **9** for that instead.

---

## Fuzzy Matching and Dat Integration

### Fuzzy Matching (NESiCAxLive and shared-exe platforms)

Some games share one program file. For example, all NESiCAxLive titles use `game.exe`.

For these games, the script compares the game folder name to every candidate game setup file and gives each a similarity score.

| Score   | Action                                                                         |
| ------- | ------------------------------------------------------------------------------ |
| >= 0.72 | Auto-registered and shown in cyan -- spot-check                                 |
| >= 0.40 | Presented in TeknoParrot Manager for an explicit candidate choice; unresolved cases remain in ACTION REQUIRED |
| < 0.40  | Listed in ACTION REQUIRED with full candidate list                             |

Before comparing, folder names are cleaned up. Years like `(2012)`, region codes like `(JPN)` and bracket notes like `[NESiCAxLive]` are removed.

Meaningful names like `(Special Edition)` are kept because they may distinguish two titles.

**Wrong match?**

1. Make a verified backup of the affected UserProfile outside UserProfiles, including bindings and settings you need.
2. Confirm the correct official profile and executable.
3. Use a validated TeknoParrot Manager candidate when offered, or configure the correct profile and GamePath in TeknoParrotUI.

Do not delete XML merely to retry.

### More detail

- All of these are stripped before comparison: years like `(2012)`, ISO dates like `(2015-12-28)`, decimal versions like `(2.10.00)`, region codes like `(JPN)`, version strings like `(ver 1.1)`, and bracket metadata like `[NESiCAxLive]`.

### Dat File Integration

A dat file is a list of known game names. It helps the script recognize your game folders.

During initial setup the script asks:

```
Optional: download the DAT index (a list of game names, no games)?
D = download it (default), or B = browse for a DAT file I already have
N = skip for now (it asks again next time)
Choice (D/B/N, default D)
```

Both the collection dat and supplementary dat are read directly from inside the ZIP -- no extraction needed.

The supplementary dat takes priority for any game in both (it represents the version you should install).

On repeat runs, the script reuses your last dat choice automatically but offers to check for a newer dat release first.

The dat resolves three registration scenarios that would otherwise require manual action:

- **Shared-executable games** (NESiCAxLive, etc.) -- disambiguated instantly by folder name
- **Games with no profile match** (pcsx2x6, ELF-based Lindbergh titles) -- found by normalized folder name in a second pass
- **Slightly misnamed folders** -- fuzzy scan of all dat entries

Games registered via dat are shown as `Registered (dat)`. The log also says whether the match was exact (`dat/exact`) or by similarity (`dat/fuzzy`).

If you use the Eggman DAT ZIP, TeknoParrot Manager asks `Check for a newer Eggman dat release? Y = Yes, do it. N = No, leave it as it is` each time you start it by hand. Answer `N` to keep the ZIP you already have.

### More detail

**Where the dat data lives**

- Eggman recognition data is separate from TeknoParrotUI's `ParrotData.xml` and DAT/XML setting.

- It is also separate from the main/supplementary game ZIP sources and the staging/install folder.

- The normal first-run download goes to `%LOCALAPPDATA%\TeknoParrotManager\Eggman` without a save-location prompt. The browse/import choice remains available for an existing local file.

- A later explicit update reuses a valid configured ZIP at its existing location without an alternate-location save dialog.

- Every supplied, previously configured, or user-selected destination is canonicalized and revalidated before reuse, download, or write.

- Unsafe destinations are rejected before network/download work begins.

---

## Action Required Summary

At the end of every run, the script prints a list of everything that still needs your attention.

It also saves the list to a text file. The default is `TeknoParrot-Manager-ActionItems.txt` in `<TeknoParrotRoot>\TeknoParrotManager\Reports\`. The list is always saved there. There is no Save dialog.

Each section below has a name and a plain meaning:

| Section                          | Meaning                                                                                                                                                                                                                                                                                                          |
| -------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **GAME FOLDERS NOT MATCHED TO A TEKNOPARROT PROFILE** | Folders whose executables matched no profile in the TeknoParrot GameProfiles folder, so they were not registered -- make sure TeknoParrot is up to date and TeknoParrotUI has been opened once (TeknoParrot Manager does not update it, and offers to open it only when TeknoParrot's first-time setup is not finished), then run Register only again; if still unmatched, they may be unsupported games, utilities/launchers, or games whose main file is named differently from what TeknoParrot expects (if you are sure TeknoParrot supports the game, add it in TeknoParrotUI yourself) |
| **REGISTER THESE GAMES IN TEKNOPARROTUI** | Shared-exe games below confidence threshold -- choose a validated candidate in TeknoParrot Manager, or leave it unresolved for TeknoParrotUI |
| **FIX THESE GAME PATHS IN TEKNOPARROTUI** | Profiles with broken paths that couldn't be auto-repaired -- open TeknoParrotUI and point each to the correct folder |
| **EXTRACT THESE GAMES FIRST, THEN RE-RUN REPAIR** | Game files were not found in the folder TPM searched. Check that folder. Copy or extract the games if needed, then run repair again. |
| **WRONG GAME VERSION FOUND** | A file was found in the wrong version's folder. Find the right version shown in Game Path Repair, then run repair again. |
| **CONTROLS NOT READY : (game code)** | Registered games whose catalog-backed controls are **Missing**, **Not verified**, **Unsupported**, or **Unknown**. Registration, a successful launch, and TeknoParrot wizard completion do not verify controls. Open TeknoParrot controls configuration and map/test controls before treating the game as ready. |
| **Additional informational game notes** | Special setup notes from the community compatibility database are written to a separate notes file. For registered games it also lists the guide's setup steps, graphics card notes, extra files, the extra archives a game needs (bring your own copy; none is downloaded), a linked profile, and a game the guide lists as broken or only partly working. Nothing in it is applied for you. The report names its path |
| **FILE VERSION MISMATCH -- THESE GAMES NEED A SPECIFIC OLDER FILE** | A game needs a specific older version of a file; the screen says which file |
| **PATH TOO LONG -- THESE GAMES MAY FAIL TO LAUNCH** | The game folder path is too long; shorten it yourself |
| **(EMULATOR NAME) FIRMWARE NOT INSTALLED** | Registered games whose emulator (PCSX2x6, Chihiro/CxbxR, RPCS3 for arcade games on PlayStation 3 style hardware) needs startup files TeknoParrot itself doesn't provide -- says which games will not start and gives one next step. If the files are in your own collection (the "[EMU]" archive, for example the "[EMU] Sony PlayStation 3 Firmware" ZIP), it offers to copy or install them after checking them against the Eggman DAT list; it never downloads or redistributes them and never replaces a different file without asking. If it cannot find them, it asks once for your Supplementary folder and remembers it; then one Y installs everything it found and checked, and the result names what was installed, already matching, missing or invalid. Play! games are also checked for their own settings file |
| **(EMULATOR NAME) EMULATOR COMPONENT NOT FOUND** | A contract-backed required emulator component is missing at its expected path. Shows the contract/detector evidence and affected profiles. Use the normal TeknoParrot installation/update process; TeknoParrot Manager does not diagnose why it is missing or repair, download, reinstall, or modify TeknoParrot |

---

## Good to Know

- AutoSync backs up the current UserProfiles contents before extraction. Preview mode skips this backup. Nothing is ever deleted automatically.

- If the backup cannot be created or completed, AutoSync does not proceed with extraction.

- You must own or otherwise have lawful rights to the original arcade PCB and any ROM/game data you use. TeknoParrot Manager does not provide, distribute, or endorse unauthorized game files.

- If an unpack is stopped partway (a crash, a power loss or a closed window), run AutoSync again. TeknoParrot Manager puts the old game folder back itself when it can. When it cannot, it shows numbered steps, including which `.extracting` file to delete. Delete that file only when the steps tell you to. If it keeps an old game folder, copy your saves and settings out of it before you delete it.

- Fuzzy name matching auto-registers most NESiCAxLive and other shared-exe games. The similarity score is shown for spot-checking.

- Existing button bindings are preserved. Game-specific controls that your controller layout does not cover are left for manual setup and reported in ACTION REQUIRED.

- After every real run, `TeknoParrot-Manager-controls.txt` is written to `<TeknoParrotRoot>\TeknoParrotManager\Reports\`. It lists every game, how many buttons are bound (for example 3/10 bound), its status (bound, partial or no controls), and any buttons still set manually.

- This file is not proof that controls work. Check the ACTION REQUIRED controls status, and map/test the required controls before treating a game as ready.

- After registering, the script offers to repair any broken game paths automatically.

- When you start TeknoParrot Manager with saved settings, you see the question `Use these settings? Y = Yes, use them. N = No, enter your settings again. D = Show the details`.
  Y prints `Using your saved settings.` and carries on.
  N asks the first-time questions again.
  D shows the saved settings list, then asks again.

### More detail

- TeknoParrot Manager may correct the InputAPI setting without rebinding buttons.

- The controls file is an inventory of bound buttons per game, not proof that controls have been verified.

- A Postgres Pass is filled in only for affected profiles whose Pass is blank, after a verified backup. Values that already match the approved password are skipped. A profile with its own password or other settings is changed only if you choose to replace it when asked; the default is to keep it.

- The log also records a download audit trail.

- For ReShade, it records the installer source/filename/version/SHA-256 plus Authenticode signer/status/thumbprint/trust result.

- For BepInEx, it records the GitHub source/filename/version/SHA-256 plus digest validation when available.

- dgVoodoo2, FFBArcadePlugin, Eggman/RomVault dat, the PostgreSQL guide, the TeknoParrot Manager update package, and TeknoParrotUI thumbnails are logged with source/hash/transfer audit fields.

- Transfer method, size, elapsed time, and average MB/s are included.

- Sources without a published digest or signing anchor are not described as cryptographically authenticated.

---

## Quick Fixes

For nothing found, unmatched games, missing/old profiles, long paths, open LaunchBox, antivirus, blocked PowerShell, spaces in paths, network drives, and restore: use [the beginner troubleshooting guide](docs/TROUBLESHOOTING.md).

When a game is not recognized, make sure TeknoParrot is up to date and TeknoParrotUI has been opened once. Then run Register only again.

| Problem                                    | Fix                                                                                                                                                                                 |
| ------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Game won't launch                          | Open TeknoParrotUI, point the profile to the correct `.exe`. Re-run the script and answer Y when it asks to repair game paths.                                                                                   |
| Game not in TeknoParrot                    | For an ambiguous shared executable, choose one of TeknoParrot Manager's validated candidates or leave it for TeknoParrotUI. If no candidate is safe, extract the game first.                                                                                                |
| Extraction keeps failing                   | Check the log for the specific error. Verify free space and that the ZIP is not corrupted.                                                                                          |
| Controls wrong after setting up | Review the Restore backup (15) rows from that run and the later settings they would replace. Preserve needed current settings; do not delete XML merely to retry. |
| Wrong fuzzy match | Preserve the UserProfile, confirm the correct official profile/GamePath, and use validated candidate/manual setup. |
| Game appears twice in TeknoParrotUI | Confirm both profiles refer to the same game and preserve backups of both before removing a verified duplicate. Keep needed paths, bindings and settings. |
| `[UNLOGGED]` on console                    | Log file is inaccessible -- check the shown log path and its folder permissions; the normal log is under TeknoParrotManager\Logs.                                                                        |
| ReShade text or a window shows at game start | Run **6** (ReShade setup) for that game and pick a look again. TeknoParrot Manager writes `ReShade.ini` with the welcome window, counters and messages off. If it says the game was left alone, press **D** to read why. A short version banner at game start is normal. |
| Postgres setup needs Windows permission | TeknoParrot Manager asks Windows automatically and resumes the same setup. Approve the Windows prompt; if you decline it, choose the automatic repair retry when TeknoParrot Manager offers it. |

---

## Files the Script Keeps

`<ProgramFolder>` means the folder containing TeknoParrot-Manager.ps1.

TeknoParrot Manager places its normal configuration and log under `<TeknoParrotRoot>\TeknoParrotManager\State\` and `Logs\`.

The table below lists each file, where it lives, and what it is for:

| File                                  | Location                                                 | Purpose                                                                                                                                        |
| ------------------------------------- | -------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| `TeknoParrot-Manager.config.json` | `<TeknoParrotRoot>\TeknoParrotManager\State\` | Saved folders and settings (Postgres password stored DPAPI-encrypted)                                                                          |
| `TeknoParrot-Manager.overrides.json`  | Scripts folder                                           | Per-game tweaks (noSync, onlySync, subFolderMap, datFile)                                                                                      |
| TeknoParrot-Manager.log | `<TeknoParrotRoot>\TeknoParrotManager\Logs\` | Log of every run, including ReShade/BepInEx/dgVoodoo2 and other download audit fields: source, filename/version, SHA-256, and transfer metrics |
| `TeknoParrot-Manager.syncstate.json`  | Staging folder                                           | Tracks extraction identity/state; preserve it before advanced recovery                                                                                               |
| `TeknoParrot-Manager-controls.txt`    | `<TeknoParrotRoot>\TeknoParrotManager\Reports\`          | Controls state after every real run (a preview run leaves it alone)                                                                            |
| `TeknoParrot-Manager-ActionItems.txt` | `<TeknoParrotRoot>\TeknoParrotManager\Reports\`          | Action items from last run                                                                                                                     |
| `TeknoParrot-LaunchBox-Import.xml`    | `<TeknoParrotRoot>\TeknoParrotManager\Reports\`          | LaunchBox manual-import reference XML (only if you skip direct integration)                                                                    |
| `LaunchBoxBackups\`                   | `<TeknoParrotRoot>\TeknoParrotManager\Backups\` (or the Scripts folder for an older legacy-only history); `%LOCALAPPDATA%\TeknoParrotManager\LaunchBoxBackups\<key>\` when TeknoParrot is inside the LaunchBox folder | Timestamped backups of LaunchBox's own files, made before each direct write; never kept inside the LaunchBox folder |
| `PostgresBackups\`                    | `<TeknoParrotRoot>\TeknoParrotManager\Backups\` (or the Scripts folder if an older folder is already there) | Timestamped `pg_dump` backups of Postgres databases, made before each Postgres setup run |
| `ReShade\ReShade64.dll`, `ReShade\ReShade32.dll` | `<TPRoot>\TeknoParrotManager\Assets\ReShade\` or the Scripts folder | User-provided or downloaded ReShade DLLs (64-bit and 32-bit; not included in the release ZIP) |
| `dgVoodoo2\*.dll` + `dgVoodoo.conf`   | `<TPRoot>\TeknoParrotManager\Assets\` or the Scripts folder | dgVoodoo2 DLLs (you provide)                                                                                                                   |
| `Crosshairs\*.png`                    | Scripts folder                                           | Crosshair images (321 included)                                                                                                                |
| `CustomThumbnails\*.png`              | `<TPRoot>\TeknoParrotManager\Assets\CustomThumbnails\`                                           | Your own game icons (optional, you create)                                                                                                     |

### More detail

- Startup previews only the known items it can safely migrate.
- Active `TeknoParrot-Manager.overrides.json` and `BepInExCache\` remain in ProgramFolder. `LaunchBoxBackups\` and `PostgresBackups\` are used from the Backups folder unless an older folder already exists in ProgramFolder.
- That is because current settings, restore and cache consumers still use those locations.
- `PostgresRecoveryBackups\` (private recovery evidence) is the one backup folder that is moved. It goes to `<TeknoParrotRoot>\TeknoParrotManager\Backups\PostgresRecoveryBackups\` through a protected copy.
- Each backup folder is handled on its own. If a managed copy and an older copy beside the script both exist, TeknoParrot Manager stops, merges nothing, deletes nothing, and asks you to keep both.
- This rule does not automatically adopt copies already moved by an earlier candidate.
- Preserve all copies and the migration report for a reviewed recovery. Do not merge or delete them merely to clear a warning.

---

> Full documentation: [User guide](docs/USER-GUIDE.md) (project home page: [README.md](README.md))
