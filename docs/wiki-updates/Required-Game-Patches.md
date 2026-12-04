# Required Game Patches (menu 13)

Some game versions need a small fix before they run right. It can be one changed file or a plugin. Menu 13 finds the fixes for the exact versions you have and installs them.

TeknoParrot Manager never downloads these fixes. They come from your own game ZIPs: the Main or Supplementary folder you set up for AutoSync.

---

## Use it

1. Close the game first. TeknoParrot Manager stops if it is running.
2. Choose **13** in the main menu.
3. Pick one:

| Key | What it does |
|---|---|
| A | Install patches for my registered games |
| M | Install patches for one game I pick (you choose the game, then its folder) |
| U | Undo patches that TeknoParrot Manager installed |
| Q | Go back |

4. TeknoParrot Manager shows what it will install and asks you to press **Y**. Press **D** for details. Press Enter to cancel.
5. Start the game in TeknoParrotUI and test it. A checked patch is not proof that the game plays well.

---

## What to expect

- It only patches a game when the version matches exactly. A game that has no patch in the list is left alone.
- You are asked only for the ZIP folder of the version you have. TeknoParrot Manager reads just the named file inside the ZIP. It does not unpack the whole ZIP.
- TeknoParrot Manager never downloads a patch file. A few patches also accept the game's own ZIP (for example the APM3 `apm.dll` for Dead or Alive 6, Otoshu DX and Rolling Gunner). The screen names every file that would work. Other separate patch ZIPs, such as the Guilty Gear APM3 files, are a separate download that TeknoParrot Manager does not provide.
- A copy of the original files is saved first, so Undo can put them back. Undo only works for patches TeknoParrot Manager installed.
- If your PC has two real graphics cards, you are asked once which one the game uses. Press Enter if you are not sure. Fixes made for one make of card are then skipped.
- Ghost Squad Evolution (1.0 Rev A) can get the AMD or the NVIDIA shader fix. Pick the one for your graphics card. For AMD cards, also turn on EnableAmdFix for the game in TeknoParrot.
- Some games need a whole folder of patch files copied in: The House of the Dead EX, Tatsunoko vs. Capcom and Ghost Squad Evolution. TeknoParrot Manager can now do this (all files go in together, or none do, and Undo puts everything back). It reads the files from a ZIP you already own and never downloads them. The House of the Dead EX and Tatsunoko vs. Capcom are now switched on. The House of the Dead EX needs its game program `hodexRI.elf` set as the game path in TeknoParrot. Tatsunoko vs. Capcom only needs to be registered in TeknoParrot Manager. If the `Wii` folder (or a folder inside it) is missing, TeknoParrot Manager creates it, and undo removes only the folders it created, and only when they are empty. Ghost Squad Evolution has no folder recipe yet (its shader fix, above, is separate and is available).
- When a game has several patch versions and nothing on your PC tells them apart, the menu asks you to pick one (Back cancels). The Fast and the Furious: Drift (screen size) and Chase H.Q. 2 (region) work this way. Only the version you pick is installed.
- Dragon Dance has one recipe. It fixes three exact spots inside `Game_liong.exe`, but only when your file is the exact original; the fix is made from your own file, so nothing is downloaded. If `ddraw.dll` is in the game folder, it is renamed to `ddraw.dll.tpm-off` (nothing is deleted), and Undo puts the original `Game_liong.exe` and `ddraw.dll` back. TeknoParrot Manager also asks Windows to let go of the two game fonts each time it starts, after AutoSync or Register only, and when you open the patch screen; you do nothing. It does not launch the game, so the files can be locked again right after you play, until it next starts or you open the patch screen. One step is still yours, and only for NVIDIA cards (AMD and Intel are untested): a custom 640x480 screen size, explained in Game Notes. The fix comes from the MIT-licensed community fix DragonDanceTPFixed by Eggmansworld. Street Fighter V Type Arcade 3.53 has a recipe (it adds `ftd2xx.dll`). The optional 1.01.00 `.pak` mod has no recipe, because TeknoParrot Manager does not supply it.
- Block King has one recipe: it replaces `game.exe` with the JConfig `game.exe` from your `GekiToDensetsu (Block King Ball Shooter)(JConfig).zip`, only when your `game.exe` is the exact original. Undo puts the original back. TeknoParrot Manager never runs `JConfigBC.exe`.

<details>
<summary>Details</summary>

- Patch files can be up to 512 MB. They can come from a ZIP, or from a 7z or RAR file when 7-Zip is installed. Long folder paths work. Free space is checked first.
- AMD and NVIDIA fixes work even when Windows shows an extra display adapter.
- Some patches need BepInEx installed first. If so, the result tells you. See [[BepInEx]].
- A game that is installed but not registered is not found by **A**. Use **M**, or register it first with [[Register]].
- Results list each game and say why a game was skipped. The log has the full details.

</details>

Back to [[Home]].
