# Quick Start

Get TeknoParrot Manager (TPM) running in a few minutes. This page is for v1.0 RC9.7. The latest published release is [v1.0 RC9.6](https://github.com/Jumpstile/teknoparrot-manager/releases/tag/v1.0-RC9.6). See [all releases](https://github.com/Jumpstile/teknoparrot-manager/releases).

Test one game after each run.

---

## What is it?

[TeknoParrot](https://www.teknoparrot.com/) is a free Windows program that runs arcade games on a normal PC. **TPM is not TeknoParrot.** It is a helper that sets up TeknoParrot's saved game settings (called profiles) for many games at once, so you do not have to do each game by hand in `TeknoParrotUi.exe`.

TPM does not provide game files, firmware, or BIOS (startup files some game systems need). You bring your own.

It plays safe: it makes a backup first, shows a preview first, asks before it changes things, and stops if a check fails. One exception to know about: a per-game dgVoodoo2 preset replaces that game's `dgVoodoo.conf`, and no copy of the old file is kept after a successful setup, so copy yours first if you changed it.

Registered, launched, and controls-ready are three different things. A game that is registered still needs its controls mapped and tested in TeknoParrot.

<details>
<summary>Details</summary>

| Term | Meaning |
|---|---|
| **TeknoParrotUi.exe** | TeknoParrot's own window, where you launch games and set them up by hand. TPM edits the same profile files. |
| **DAT file** | A community list of game names (Eggman/RomVault). TPM uses it to recognize games with odd or renamed files. |
| **Controller layout** | Your choice of controller type (Xbox, PlayStation, Nintendo, arcade stick, or your learned arcade controls). TPM sets up your games' controls from it. |
| **BepInEx** | A plugin framework some games use. See [[BepInEx]]. |
| **FFB** | Force feedback for wheels and sticks. See [[FFB Setup]]. |

</details>

---

## What you need

- Windows 10 or 11
- PowerShell 5.1 or later (already part of Windows)
- TeknoParrot installed, and `TeknoParrotUi.exe` opened at least once
- Your games, as ZIP files (for AutoSync) or already extracted into one folder per game

TeknoParrot has its own first-time setup (choose the DAT file, scan for games, set up controls). If it is not finished, TPM tells you at the end of a run.

---

## Run it

**1.** Open PowerShell in the folder that holds `TeknoParrot-Manager.ps1`:

```
cd "C:\path\to\TeknoParrot Manager"
```

**2.** Start it:

```
.\TeknoParrot-Manager.ps1
```

If Windows blocks the script, allow it for this window only:

```
powershell -ExecutionPolicy Bypass -File .\TeknoParrot-Manager.ps1
```

You can also double-click `TeknoParrot-Manager.bat`.

**3.** First run:

1. You see `Welcome to TeknoParrot Manager`. Press Enter.
2. TPM asks for the "TeknoParrot folder". You see `Looking for TeknoParrot on your drives...`. It searches every drive in your PC (not network drives) for `TeknoParrotUi.exe` and says which drives it searched. Each install it finds is a numbered row with the drive letter, the full path and the version. Type the number of the one you want, `R` to search again, `B` to type or browse for the folder, or `Q` to quit. Nothing is changed until you choose. If it finds none, you see `No TeknoParrot folder was found (a folder needs TeknoParrotUi.exe in it).`; type `B`, then type the path, type `B` to browse, or type `Q` to quit. TPM never offers a folder that has no `TeknoParrotUi.exe`. If you close the browse window or type a wrong folder, it asks again.
3. Next it asks for the "Staging folder for game files" (where unpacked games go). It has the same choices: type a path, or type `B` to browse. Then it asks about folder naming and the DAT list. The default answers are fine if you are not sure.

**Later runs.** You see `TeknoParrot Manager found your saved settings.` and `Use these settings? Y = Yes, use them. N = No, enter your settings again. D = Show the details`. Press `Y` to keep them, `D` to look first, or `N` to answer the first-time questions again. `N` deletes nothing.

**4.** Pick from the main menu. Type a number and press Enter. The prompt is `Enter 1-18:`.

| # | Menu item | Use it when |
|---|---|---|
| 1 | AutoSync | Your games are ZIP files |
| 2 | Register only | Your games are already extracted |
| 3 | LaunchBox integration | You want to add your registered games to LaunchBox. Works any time, without registering first. See [[LaunchBox Integration]] |
| 4 | Controls | You want to set up controls from your controller layout |
| 5 | Crosshair setup | You want custom crosshairs on lightgun games |
| 6 | ReShade setup | You want visual filters |
| 7 | dgVoodoo2 setup | An old game crashes or shows a black screen |
| 8 | GPU fix setup | You want the fix for your AMD, NVIDIA, or Intel card |
| 9 | Force feedback (FFB) setup | You have a wheel or stick with force feedback |
| 10 | BepInEx setup | A game needs BepInEx |
| 11 | Region setup | You want to pick the country your games start in. See [[Region Setup]] |
| 12 | Postgres setup | A game set to Existing PostgreSQL needs it (like Golden Tee Live). A game on Internal storage does not. See [[Postgres Setup]] |
| 13 | Required game patches | A supported game needs a fix. See [[Required Game Patches]] |
| 14 | Library health check | You want a status check that changes nothing |
| 15 | Restore backup | You want to put something back. See [[Restore Backup]] and [[Reset and Restore]] |
| 16 | Check for Updates | You want to see if a newer version is out. See [[Check for Updates]] |
| 17 | Create Support Package | You need to send diagnostics when asking for help. See [[Support Package]] |
| 18 | Exit | |

After each item you come back to this menu. The menu shows Game Requirements in its own color. In a small window the menu shows a short layout, each option shows in its section color, and one line names the colors. At the prompt you can also type `H` (help), `L` (view log), or `Q` (quit).

Many result screens say `Press D for details`. Press `D` for the full technical information. It is also saved in the log.

<details>
<summary>What the menu looks like in the console</summary>

```
--------------------------------------------
 Mode
--------------------------------------------
  LIBRARY MANAGEMENT
  ------------------
  1) AutoSync        -- Extract your game ZIPs into your games
                        folder, then register the games.
  2) Register only   -- Register games already in the games folder.
  3) LaunchBox integration -- Open the LaunchBox choices any time: add
                        games, fill in details, link art, keep LaunchBox
                        in step. Nothing is registered or extracted
                        first.
  4) Controls        -- Set up games with your controller layout, check
                        which games have all their controls, and learn
                        your buttons.

  GAME ENHANCEMENTS (OPTIONAL -- NOT EVERY GAME NEEDS THEM)
  ---------------------------------------------------------
  5) Crosshair setup -- Pick and deploy custom crosshairs to all
                        registered lightgun games.
  6) ReShade setup   -- ReShade adds post-processing filters on top of
                        the game -- sharper image, better colors,
                        CRT-style scanlines, and screen borders, for a
                        more authentic arcade-cabinet look.
  7) dgVoodoo2 setup -- Fix some old DX8, DirectDraw, and Glide game
                        crashes or black screens.
  8) GPU fix setup   -- Auto-detect your GPU (AMD / NVIDIA / Intel) and
                        apply the matching compatibility fix to every
                        registered game that has one.
  9) Force feedback (FFB) setup -- Wheel/stick rumble and force feedback.
                        Covers TeknoParrot's built-in FFB Blaster (needs a
                        paid membership) and a free third-party plugin.
  10) BepInEx setup -- BepInEx is a modding framework some games use
                        for extra features and fixes. TeknoParrot Manager can install or
                        update it after you approve; repair-reset is
                        unavailable. Unsafe folders and failed downloads
                        make no changes.
  11) Region setup -- Pick a country (like USA or Europe) and set it
                        on the games that offer it. You can pick which
                        games, and go back to Auto at any time.

  GAME REQUIREMENTS (ONLY FOR SOME GAMES)
  ---------------------------------------
  12) Postgres setup -- For games set to Existing PostgreSQL.
                        Installs/configures local PostgreSQL 8.3 for
                        every Golden Tee Live game (also 2020),
                        every PGA Tour game, Power Putt Live,
                        Silver Strike Bowling Live, Target Toss Pro
                        and Orange County Choppers.
                        Games on Internal storage (the new default)
                        need no database install and are skipped.
                        A missing game database is made from the
                        game's own backup. With no backup, a game
                        whose profile has "Automatically create
                        Database" set to 1 is left to TeknoParrot to
                        make on first start. Any other game is left
                        out and shown as not ready.
                        Administrator is required if PostgreSQL isn't
                        installed yet.
  13) Required game patches -- Find required patches for supported exact
                        game builds using your local Main or
                        Supplementary ZIP files. TeknoParrot Manager validates the
                        game, backs up, applies, and verifies files.
                        A verified patch is not gameplay proof.

  MAINTENANCE AND RECOVERY
  ------------------------
  14) Library health check -- Reports registered/broken/unregistered games
                        plus GPU fix / FFB Blaster / dgVoodoo2 and
                        ReShade/BepInEx counts, without changing
                        anything. Any repair it suggests is a separate
                        choice that you confirm first.
  15) Restore backup -- Restore selected backup files with verification.
                        LaunchBox recovery first backs up current targets;
                        keep LaunchBox and BigBox closed throughout.

  APPLICATION
  -----------
  16) Check for Updates -- Check the latest GitHub release. If a newer
                        one exists, TeknoParrot Manager asks Y, N, V or D.
                        Only Y installs it: it backs up its own files
                        first, then restarts itself when done.
  17) Create Support Package -- Gather safe TeknoParrot Manager, TeknoParrot, and game diagnostics
                        into one ZIP you can send when asking for help.
  18) Exit

Enter 1-18:
```
</details>

**5.** For **AutoSync** (item 1):

1. Choose **P** (Preview, the default) to see what would change without changing anything. Choose **R** (Run now) to back up your UserProfiles and then make the changes. See [[AutoSync]].
2. If asked, choose the folder that holds your game ZIP files. Your games folder must be a different folder, outside TeknoParrot.
3. Choose what to extract. The prompt is `Enter A, L, S, D, or B`:

| Key | Action |
|---|---|
| A | All games not extracted yet |
| L | Browse the A-Z list and pick by number |
| S | Search by word, then pick by number |
| D | Done: go on with the games you picked |
| B | Back: cancel |

If a new game offers a region choice, TPM asks once after registering which country it should start in. Type the number of a country, or `0` to leave them as they are. To see a country's games first, type `L` and its number (example: `L1`). See [[Region Setup]].

Remember: `P` (Preview) registers nothing. If you only previewed, run the same item again and choose `R` before you open TeknoParrotUI.

**6.** Open `TeknoParrotUi.exe`. Your games are there.

---

## Set up your controls (recommended)

TPM sets up your controls from your controller layout. It does not copy controls from example games. Pick your layout once, and TPM uses it for your games.

1. Run TPM and choose item 4 (Controls). It sets up your games with the controller layout you pick: Xbox, PlayStation, Nintendo, arcade stick or "My learned arcade controls" (for an arcade encoder in keyboard mode). See [[Controls]].
2. Run TPM again (item 1 or 2) any time. At the end it also offers the Controller Layout step. Pad volume uses the stick clicks (L3 and R3). Choice 5 sets any one control by hand.
3. Open TeknoParrot and set up by hand any control TPM could not set, such as steering or aim.
4. Start **one** game and test it before you trust the rest.

---

## More setup (any time)

- [[Crosshairs]] (5), [[ReShade]] (6), [[dgVoodoo2]] (7), [[GPU Fix]] (8), [[FFB Setup]] (9), [[BepInEx]] (10)
- [[Region Setup]] (11)
- [[Postgres Setup]] (12), [[Required Game Patches]] (13)
- [[Health Check]] (14)
- Games that will not start because files are missing (PS3 firmware, Chihiro files): see [[Game Startup Files]], which also covers the optional saved files for TeknoS11 arcade games. [[CPS3 First-Boot Files]] covers the optional CPS3 step.
- [[LaunchBox Integration]] (3)

---

## If something goes wrong

- Your UserProfiles are backed up before AutoSync changes anything (not in a preview). To put things back, choose **15) Restore backup**. See [[Restore Backup]] and [[Reset and Restore]].
- To ask for help, choose **17) Create Support Package**. See [[Support Package]].
- Common problems: [[Troubleshooting]].
