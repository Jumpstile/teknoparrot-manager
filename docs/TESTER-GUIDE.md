# TeknoParrot Manager RC9.7 - Tester Guide

Updated Dec 14, 2026

All releases: [TeknoParrot Manager releases](https://github.com/Jumpstile/teknoparrot-manager/releases).

Thank you for helping! You will try a program that sets up arcade games on a PC. We want to find out if every game starts and plays with no extra work.

Follow the steps in order. Take your time. If you get stuck, stop and send a screenshot to the person who gave you this guide. If something goes wrong, your backup lets us fix it.

**What is new in RC9.7?** This guide tests RC9.7. It keeps everything new in RC9.6, RC9.5, RC9.4 and RC9.3: RC9.3 shows progress by size while a game unpacks, keeps each ZIP in its own folder, and lists the games that still need a database or controls. Tests 1 to 51 are the same as before, except Test 17 (the database choice for games like Golden Tee) and Test 43 (LaunchBox). **If you only have a little time, ask which of Tests 52 to 92 to do first.**

Words you will see:

- **Backup:** a copy of your files, so nothing is lost.
- **Region:** the country setting of a game (like USA or Japan). It can change the language.
- **Overlay:** a small box or banner that shows up on top of a game.
- **ReShade:** a program that changes how a game looks. Its box should NOT show up.
- **Preview:** a list that shows what the program WOULD change. A preview changes nothing.
- **Undo:** puts your settings back the way they were before.

## Step 0: Get ready

Do all of these before you test. Tick each box when you are done.

- [ ] Use a PC that has TeknoParrot and at least 3 games on it. Different kinds of games are best.
- [ ] Make a backup. Find your TeknoParrot folder. Inside it is a folder named UserProfiles. Copy that folder and paste the copy on your desktop.
- [ ] Get the file TeknoParrot.Manager.v1.0.RC9.7.zip from the person who sent you this guide, or from the release page: https://github.com/Jumpstile/teknoparrot-manager/releases. The release page shows a SHA-256 check value for the file. To see yours, open PowerShell and run: `Get-FileHash -Algorithm SHA256 "C:\path\to\the\zip"`. The two values must match. If they do not, download the file again.
- [ ] Right-click the zip file and choose Extract All. Pick a NEW empty folder. Do not pick an old folder.
- [ ] Learn how to take a screenshot: press the Windows key + Shift + S.

## The tests

Do the tests in order. After each test, write down one word: Worked, Failed, or Not tried. Also write down anything that looked wrong or was hard to understand.

### Test 1: Start the program

1. Open the new folder you made in Step 0.
2. Double-click `TeknoParrot-Manager.bat` to start it. A black window opens. That is normal.
3. Read each question. Answer with the key it asks for, then press Enter. If you are not sure, pick the first choice it shows.
4. Wait until you see the main menu: a numbered list of choices (1 AutoSync, 2 Register only, and so on up to 18 Exit), with the prompt `Enter 1-18:` under it. Do not type anything yet.
5. You passed if you see that list and no red error words.

### Test 2: Add your games

1. At the main menu, type 1 and press Enter. This is called AutoSync. It finds your games and sets them up.
2. Read each screen and do what it says. If you want more information, type D and press Enter.
3. When it says it is done, open the normal TeknoParrot program.
4. You passed if all your games are in the list, each one once, with the right name.

### Test 3: Region setup

1. Go back to the program window. At the main menu, type 11 and press Enter.
2. It shows a list of countries. Type the number next to USA and press Enter.
3. It asks which games to change. Type L and pick only ONE game. (Test 5 needs your games to stay as they were.)
4. It shows a summary. Type Y and press Enter to say yes.
5. Write down which games changed.
6. Do steps 1 to 4 again, but this time type A at the country list. That means "Back to automatic". It puts the game back to its normal setting. If the game was set to a fixed region before you started, "Back to automatic" may not bring that back. In that case do Test 8 (it restores your whole games settings folder, not one game) and pick the backup made just before step 4. Write down what happened.
7. You passed if the summary made sense and no game was left in a strange state.

### Test 4: Health check

1. At the main menu, type 14 and press Enter (Library health check).
2. Wait. It checks your games.
3. You passed if it ends with a message in plain words and nothing says it failed.

### Test 5: Play your games (the most important test)

1. At the main menu, type 18 and press Enter to close the program.
2. Open the normal TeknoParrot program.
3. Start your first game the way you always do. Do not change any setting first. (Test 3 was undone in its step 6 or by Test 8.)
4. Play for 2 minutes. Move around and press the buttons. Check that sound works.
5. Close the game. Then do steps 3 to 5 again for each other game.
6. You passed a game if it started, looked right, and the controls worked. It failed if it closed by itself, showed a black screen, or showed an error box.

### Test 6: The ReShade box

1. Do this while you do Test 5. Watch the screen closely while each game is loading.
2. Look for a box or banner that mentions ReShade.
3. The ReShade welcome box, counters or messages should NOT show up. A short ReShade version banner for a moment at game start is allowed. It fails if a box or message stays on the screen or needs a click. Write down if it goes away by itself, and how fast.
4. If you see it, take a screenshot with the Windows key + Shift + S.

### Test 7: Region in a real game

1. Do Test 3 again, but pick a country that changes the game language or text. Change only one game that has this.
2. Start that game.
3. You passed if the game really uses the new country.

### Test 8: Restore the backup (only if you were told to)

1. Start TeknoParrot Manager again.
2. At the main menu, type 15 and press Enter (Restore backup).
3. Type 1 and press Enter (TeknoParrot UserProfiles backup). It lists the saved copies of your game settings, newest first.
4. Pick the copy named "Before changing the game region" that was saved just before your first region change in Test 3 (step 4). Do not just pick the top one. Every region change saves its own copy, so the newer copies already have your first change in them.
5. You passed if your games and settings are back like before.

## More tests: the other menu items

Tests 9 to 28 try the rest of the program. Do the ones that fit your games and your PC. If a test does not fit you, write "Not tried" and move on. Test each one on ONE game first. Do not change many games at once.

### Test 9: Add games you already unpacked

1. At the main menu, type 2 and press Enter (Register only).
2. Make sure those games are each in their own folder inside your games folder (not zip files). Register only checks the whole games folder. It does not ask you to pick games, so it may also add other games that are already there.
3. You passed if those games show up in TeknoParrot, each one once. Skip this test if all your games are zip files.

### Test 10: Set up games with your controller layout

1. At the main menu, type 4 and press Enter (Controls).
2. Type 1 (set up games with my controller layout) and press Enter. Pick your layout if it asks. If a pad or arcade stick is connected, that layout is already selected; press Enter to use it or pick another number. When it asks how many games, press Enter to take the default, all my games at once.
3. It first shows a PREVIEW of what it would set up. Read it. Then answer the question. Type Y to say yes.
4. Open a game that was set up in TeknoParrot and look at its controls.
5. You passed if the game now has buttons from your layout. A control whose pad button was already used by another control is skipped and listed as still needing you; the others are set. Volume Up and Volume Down get the left and right stick clicks. AutoSync sets controls only after a layout is saved. (Tests 30 and 31 try the preview and the undo.)
6. Then type 5 (change one control by hand), pick a game you just set up and one control, and press X to pick a different pad button. Say Y. Run choice 1 again. You passed if that control kept the button you picked and the screen said "Kept your own setting for 1 control." Press T on that control to put TPM's choice back.

### Test 11: Crosshairs (light gun games)

1. At the main menu, type 5 and press Enter (Crosshair setup).
2. Pick a crosshair and one light gun game. Say yes.
3. Start that game.
4. You passed if the new crosshair shows on the screen and the game still starts. Skip this test if you have no light gun games.

### Test 12: ReShade setup

1. At the main menu, type 6 and press Enter (ReShade setup).
2. Pick ONE game. Say yes.
3. Start the game and look at the picture.
4. You passed if the picture looks different (the effect is on) and the ReShade box does NOT show up. Write down what you saw.

### Test 13: dgVoodoo2 (old games that crash)

1. Use this only on an old game that crashes or shows a black screen.
2. At the main menu, type 7 and press Enter (dgVoodoo2 setup). Pick that one game. Say yes.
3. Start the game.
4. You passed if the game now starts and looks right. If it still fails, write down how. Skip this test if none of your games has this problem.

### Test 14: GPU fix

1. At the main menu, type 8 and press Enter (GPU fix setup).
2. TeknoParrot Manager shows the card it found ("Detected : ..."). If it cannot tell, it asks "Which graphics card do you have? Type AMD, NVIDIA or Intel (Enter to cancel)": type yours. There is no yes/no question.
3. Start one game that was changed.
4. You passed if the game starts and looks right.

### Test 15: Force feedback (steering wheel games)

1. Do this only if you have a wheel or joystick that pushes back.
2. At the main menu, type 9 and press Enter (Force feedback setup).
3. Read the choices. Pick the free one unless you are a member of the paid one.
4. Start a driving game and turn the wheel.
5. You passed if the wheel pushes back and the game starts. Skip this test if you have no force feedback wheel.

### Test 16: BepInEx

1. Use this only if a game needs it (the program will say so).
2. At the main menu, type 10 and press Enter (BepInEx setup).
3. It must ASK you before it downloads or installs anything. Say yes.
4. Start that game.
5. You passed if it asked first, finished with no red error words, and the game starts.

### Test 17: Game database (Internal or Existing PostgreSQL)

1. Do this only if you have games that save progress in a database, such as Golden Tee. Newer TeknoParrot profiles have a Storage box under Database in the game's settings.
2. Look at the Storage box. Internal is the new default and needs no database install. Existing PostgreSQL is for keeping an existing server and its saved progress. Do not change it for this test.
3. If a game says Internal: run Library health check (menu 14). You passed this part if the game is not called missing a database, and the screen says no database install is needed and the game must be started once. Then start the game once.
4. If a game says Existing PostgreSQL (or has no Storage box): at the main menu, type 12 and press Enter (Postgres setup). Read each screen and say yes when it asks. A game that came with a pg_backup folder says `Ready`. A Golden Tee Live 2018 or newer game or a PGA Tour game with no pg_backup folder says `Profile ready`: TeknoParrot makes its database the first time the game starts. Then start the game.
5. You passed if the program never switched the choice for you and, for Existing PostgreSQL, the setup ended with a plain done message and the game starts. Skip this test if you have none of those games.

### Test 18: Required game patches

1. Do this only if the program told you that a game needs a fix.
2. At the main menu, type 13 and press Enter (Required game patches).
3. Follow the screens. It checks your zip file, makes a backup, installs the fix, and checks it.
4. Start the game.
5. You passed if the game starts. Then try the undo choice on the same screen. You passed that part if the game is back the way it was before.

### Test 19: Check for updates

1. At the main menu, type 16 and press Enter (Check for Updates).
2. Wait for the answer.
3. You passed if it tells you in plain words that you have the newest version, or that a newer one is ready and asks Y, N, V or D. Nothing installs unless you type Y (Enter means N). If you type Y, it shows a progress bar and then starts the new version by itself in the same window. There may be no newer version yet. That is fine. (Test 29 tries a real update.)

### Test 20: Run AutoSync a second time

1. After Test 2 is done, go to the main menu again. Type 1 and press Enter.
2. Answer the screens the same way as before.
3. Open TeknoParrot.
4. You passed if no game shows up twice and your settings did not change.

### Test 21: Move up from an older version (RC7 or RC8)

1. Do this only if you used RC7 or RC8 before. Do not delete the old folder. (If you use RC8.1, RC8.2, RC8.3, RC8.4, RC9, RC9.1, RC9.2, RC9.3, RC9.4, RC9.5 or RC9.6, do Test 29 instead.)
2. Extract the RC9.7 zip into a NEW empty folder.
3. Start TeknoParrot Manager from the new folder. Answer the first questions the same way you did before.
4. At the main menu, type 14 and press Enter (Library health check).
5. You passed if your games and settings are all still there and the health check ends in plain words with no failure.

### Test 22: LaunchBox

1. Do this only if you use LaunchBox.
2. Run AutoSync (menu 1). When it asks about LaunchBox, choose [A] Add missing games.
3. Open LaunchBox.
4. You passed if each game shows once, with the right name, and one game starts from LaunchBox.

### Test 23: Restore the LaunchBox files

1. Do this only after Test 22, and only if you made a backup first.
2. At the main menu, type 15 and press Enter (Restore backup). Pick the LaunchBox library files and the newest backup.
3. Open LaunchBox.
4. You passed if your library is back the way it was before Test 22.

### Test 24: Games on another drive or folder

1. Put a few game zip files in a folder on another drive, such as D:, or in a folder with a long name. This is your Game ZIP folder.
2. Start TeknoParrot Manager. When it asks for the Game ZIP folder, type that folder. When it asks for the games folder (where games are unpacked), type a different, empty folder. Do not use the Game ZIP folder for both.
3. Run AutoSync (menu 1).
4. You passed if the games are set up and start. Write down any message that did not make sense.

### Test 25: A big library

1. Do this only if you have 100 games or more.
2. Run AutoSync (menu 1) on all of them. Write down about how long it takes.
3. Then run the Library health check (menu 14).
4. You passed if it finished with no freeze, no game is missing, and nothing looks broken. Tell us how many games you had.

### Test 26: Strange file names

1. Make a copy of one game zip. Rename the copy so the name has spaces and brackets, like Game (USA) [v2].zip. Never rename your only copy.
2. Run AutoSync (menu 1).
3. You passed if the game is set up with a clean name and starts.

### Test 27: A broken zip file

1. Make a copy of a small zip file. Cut it short, for example by copying only part of it, so it is damaged. Use a COPY only.
2. Put it with your other zip files and run AutoSync (menu 1).
3. You passed if it says in plain words which file has a problem, keeps going with your other games, and does not touch your good files.

### Test 28: Back out and TeknoParrot open

1. Start a menu item, such as 5 or 6. On the first question, say No or pick the back choice (the screen tells you which). Do this for 3 different menu items.
2. You passed if it goes back to the menu and nothing changes.
3. Now open the normal TeknoParrot program and leave it open. Run AutoSync (menu 1) again.
4. You passed if the program tells you what to do, or works with no damaged files and no red error words.

## Tests added in RC8.2: tests 29 to 35

These tests try the fixes made in RC8.2.

### Test 29: Update from RC8.1, RC8.2, RC8.3, RC8.4 or RC9 (menu 16)

1. Do this only if you use RC8.1, RC8.2, RC8.3, RC8.4, RC9, RC9.1, RC9.2, RC9.3, RC9.4, RC9.5 or RC9.6. Do not delete anything first.
2. In your old version, at the main menu, type 16 and press Enter (Check for Updates).
3. Your old version tells you a newer version is ready. RC8.1 to RC9.5 ask before they install: say yes. RC9.6 installs without asking. From RC9.7 it asks first: Y = Yes, update now; N = No, not now; V = View what's new; D = Details. Just pressing Enter means N. Type Y.
4. Wait until it says it is done. Your old version asks you to close the program and start it again yourself. (RC9.6 and newer start the new version in the same window instead.)
5. You passed if the title at the top now says v1.0 RC9.7, and your games and settings are all still there. Write down any message that did not make sense.

### Test 30: Preview before setting up controls

1. At the main menu, type 4 and press Enter (Controls), then type 1.
2. You should see a list of what it would set up. Read it.
3. When it asks if you want to set up these games, type N and press Enter.
4. Open TeknoParrot and look at your games.
5. You passed if NOTHING changed after you said N. Then run menu 4, choice 1 again and type Y. You passed that part if it saved the controls and then asked if you want to undo. The screen does not show where the backup is.

### Test 31: Undo the control setup

1. Do this right after Test 30, when you typed Y.
2. If the program asks "Undo this and put your game settings back as they were? Y = Yes, do it. N = No, leave it as it is. Just pressing Enter means N", type Y and press Enter. Otherwise choose 15 (Restore backup) in the main menu and pick the backup it made.
3. Open TeknoParrot and look at the games that were changed.
4. You passed if they are back the way they were before. If you type N (or just press Enter) nothing is undone. You can also undo later with menu 15 (Restore backup).

### Test 32: The Game ZIP folder question

1. Do this when the program asks for your "Game ZIP folder" (it can ask in menu 1).
2. Type B to open the browse window. Close the window WITHOUT picking a folder.
3. You passed if the program asks again and does not go back to the menu by itself. Type Q to go back on purpose. Also try typing a folder that does not exist. It should say the folder was not found and ask again.
4. Write down what it said.

### Test 33: Games saved at an old place

1. Use a PC where TeknoParrot already lists games, but the game files are missing because you moved your games to a new folder or drive (for example from L: to G:). Have the zip files for some of them.
2. At the main menu, type 1 and press Enter (AutoSync). Choose to extract those games into the new folder.
3. You passed if the games are unpacked into the new folder and set up. It failed if many games were skipped with the words "could not confirm the game folder". If that happens, make a support package (menu 17) right away and attach it to your issue.
4. After AutoSync, open TeknoParrot and start one of those games. You passed that part if it starts from the NEW folder. Tell us if it still points to the old place.

### Test 34: Support package that explains itself

1. At the main menu, type 17 and press Enter (Create Support Package).
2. Wait for it to finish. Type D and press Enter to see the details.
3. You passed if the ZIP file was made. If an item was left out, the details should say "Why:" and give a reason in plain words.
4. Tell us if the screen says it FAILED even though the ZIP file was made.
5. Open the ZIP and look inside its text files (use the search in Notepad). Search for your Windows user name. You passed if it does not show up anywhere. Tell us if you find it, but do NOT paste the line into your issue.

### Test 35: Your controller is found

1. Plug in a gamepad (wired or wireless) BEFORE you start the program. Then start it. The program does not ask which controls you have when it starts.
2. At the main menu, type 4 and press Enter (Controls). Type 4 (My controls), then type 1 ("Tell TeknoParrot Manager which controls I have").
3. Look for the line "Found: a gamepad that Windows sees as a standard (XInput) controller." If you ran this test before, the program first shows "You answered these before:" and asks "Keep these answers? Y = Yes, keep them. N = No, answer again. Just pressing Enter means Y". Type N so it asks again.
4. You should get ONE question: "Use this controller for all games?" Type Y. It changes no game file (it only saves your answer in its own settings folder). You only get this question when the program is sure it sees your gamepad and you have not told it you own another kind of controller (an arcade stick, for example). If you get the full list of questions instead, tell us.
5. A second screen, "Tell TeknoParrot Manager what each device is", opens next. Type B and press Enter to finish it. Type B again at "My controls", then press Enter to go back to the main menu.
6. Now close the program, unplug the controller, and start it again. Go to 4, then 4, then 1 as in step 2. The program shows "You answered these before:" and asks "Keep these answers? Y = Yes, keep them. N = No, answer again. Just pressing Enter means Y". Type N, then answer the control questions. Finish with B on the "what each device is" screen, as in step 5.
7. You passed if step 4 asked one question, and step 6 asked the full list of questions like before. Tell us what controller you have.
8. Stuck buttons, the standard arcade keys, key suggestions, light colors and "TPM noticed I changed my arcade encoder" need a real arcade encoder. They are in `docs/RC9-OWNER-TEST-PLAN.md`, Part 3 (steps 112 to 128).

## New in RC8.3: tests 36 to 40

These tests try the fixes in RC8.3. Do them first if you are short on time.

### Test 36: BepInEx tells you why

1. Use this only if a game needs BepInEx and the program says it cannot replace a file. Skip this test if that never happens to you.
2. At the main menu, type 10 and press Enter (BepInEx setup).
3. If the program says it cannot replace a file, read the message.
4. You passed if the message gives the exact reason in plain words (for example, the file is shared with another folder, it is a folder, it is a link, or it cannot be read). It failed if it only gives one general sentence with no reason. It must also ASK before it installs anything.

### Test 37: ReShade one game at a time, with Back

1. At the main menu, type 6 and press Enter (ReShade setup).
2. Choose to pick games one by one (not all at once).
3. Look at each question. It should say something like "game 1 of 4". It should NOT ask about a game that cannot be changed.
4. At the second game, type B and press Enter. You should go back to the first game. At the first game, type B and press Enter.
5. You passed if B went back one game each time. On the first game, the program should say "Back to the choices. No game files were changed." and show the choices again. (If setup downloaded a newer ReShade first, it says "Back to the choices. Your games were not changed. The newer ReShade stays saved in TeknoParrot Manager's own folder." instead.) Type B again to cancel. Write down anything that was hard to understand.

### Test 38: dgVoodoo2 result lists every game

1. Pick 3 games. Make sure at least one of them already has dgVoodoo2 set up from an earlier run.
2. At the main menu, type 7 and press Enter (dgVoodoo2 setup). Pick those 3 games. Say yes.
3. Read the result screen when it finishes.
4. You passed if all 3 games are named on the result screen, including the one that already had every file. It failed if a game you picked is missing from the result.
5. Now add one new game with Register only (menu 2). When it asks the optional dgVoodoo2 question or the graphics card question, type B and press Enter. You passed that part if it went back one step, and you could still do the step you skipped.

### Test 39: Games that share one zip file

1. Use this only if you have game folders that each hold a zip file with the same name (for example, several folders that each have naomigd.zip). Skip this test if you do not have these.
2. At the main menu, type 2 and press Enter (Register only). Make sure those folders are inside your games folder first. Register only checks the whole games folder and cannot be limited to these folders, so it may also add other games that are already there.
3. You passed if it does NOT ask a "keep or switch" question that offers only the wrong game. A folder it cannot tell is listed as not identified instead.
4. Open TeknoParrot. You passed if no game shows up twice and each game has the right name.

### Test 40: A very deep folder, or a folder that ends in [TP]

1. Use this only if you have a game folder whose name ends in [TP], or your TeknoParrot folder is inside many folders (a very long path). Skip this test if you have neither.
2. Install a game patch from the menu on a game in that folder. Then undo the patch.
3. You passed if neither step stops with a "could not be checked" error.
4. If your TeknoParrot folder is very deep, also start TeknoParrot Manager and let it tidy up its own files. You passed if it finishes with no error about a path that is too long.

## New in RC8.4: tests 41 to 51

These tests try the new parts of RC8.4. Do them first if you are short on time.

### Test 41: Two games with almost the same name

1. Use this only if you have zip files for two different games whose names start the same way (for example "Chaos Breaker" and "Chaos Breaker for NESICAxLive", or two versions of "Chaos Code"). Skip this test if you do not have these.
2. Put both zip files in your Game ZIP folder. At the main menu, type 1 and press Enter (AutoSync).
3. Read the preview, then say yes.
4. You passed if BOTH games were unpacked into their own folders and set up. It failed if one of them was skipped with a message that another zip "already created a new folder for the same game".
5. Open TeknoParrot. You passed that part if each game is listed once with its own name. If one game's zip exists in two regions (for example Japan and USA), they should still share ONE folder. That is correct.

### Test 42: The control setup result is easy to read

1. Use this only if some of your games have no controls set up in TeknoParrotUI. Skip this test if every game already has controls.
2. At the main menu, type 4 and press Enter (Controls), then type 1. Say yes when it asks.
3. Read the result screen.
4. You passed if games that were already set up and games left alone are on separate lines, and the screen tells you in plain words what to do next. Write down anything that was hard to understand.

### Test 43: LaunchBox official names and details

1. Use this only if you use LaunchBox. Skip this test if you do not.
2. Start the LaunchBox step the way you did in Test 22. Choose [L] Link games for art and details.
3. Look at the preview. Nothing should change until you say yes.
4. You passed if you see each old name, new name and ID first, and a backup is made before anything is saved. Games you named yourself must keep your name.
5. Run the LaunchBox step again. Choose [G] Fill in game details and make playlists. You passed if it shows what will change first, makes playlists such as "Light gun games" and "Driving games", and leaves your own playlists alone.
6. Undo it: choose 15 (Restore backup) in the main menu, then the LaunchBox backup. You passed if everything goes back the way it was.

### Test 44: Logos and box art from a folder

1. Use this only if you use LaunchBox and have a folder with pictures for your games. Skip this test if not.
2. Choose the optional step that adds logos or box art. Pick your folder.
3. You passed if it shows a preview with sure matches, close matches and games with no picture, and uses a close match only if you say yes. Pictures LaunchBox already has must stay unless you choose to replace them.
4. Choose Undo. You passed if only the pictures that were added are removed.

### Test 45: LEDBlinky lighting

1. Use this only if you use LEDBlinky. Skip this test if you do not.
2. Run AutoSync (menu 1). When it asks "What should I do next?", choose [A] All games. [A] also repairs your library, then sets up controls for all of it. [N] New games only sets up controls for the new games, then stops. [B] Back goes to the menu. (The lighting step is not shown after [N] New games only.) Go through the LaunchBox step. When it ends, you see "Optional: lighting for your cabinet."
3. If it finds LEDBlinky on its own, you see "LEDBlinky was found on this PC." If not, it asks "Do you use LEDBlinky? Show me where it is." Choose [F] to show the folder, or [S] to skip.
4. Choose [P] Preview first. You passed if it shows what it would add and changes nothing.
5. Choose [A] Add lighting info to LEDBlinky. You passed if a saved copy of the LEDBlinky file is made first and the result names it.
6. Run this step again and choose [U] Undo the last add. You passed if only the entries TPM added are removed.

### Test 46: Games that need firmware or a game file

1. Use this only if you have an arcade game that runs on PlayStation 3 style hardware (RPCS3) or a Play! game. Skip this test if you have neither.
2. Start the game from TPM, or run Health check (Test 4).
3. You passed if TPM tells you in plain words what is missing (the firmware, which is the console's own system file, or the game file) before the game starts. It failed if the game just closes with no explanation.

### Test 47: Pick all games with A

1. Use this on any numbered list of games that says "Type numbers like 1,3,6 or a range like 1-8, A for all, or B for none". Skip this test if you do not see one.
2. Type A and press Enter. You passed if every game in the list was picked.
3. Run it again. Type 1,3 and press Enter, then try 1-4. You passed if both still work.

### Test 48: Result screens add up

1. Run dgVoodoo2 setup (menu 7), BepInEx setup (menu 10) or GPU fix (menu 8) on 3 or more games.
2. Read the result screen. You passed if it says how many games you selected and how many were changed, already set up, skipped or failed (for example "You selected 4 games: 3 changed, 1 skipped."), and the numbers add up. If a backup was made and is still there, the screen also names its folder.
3. For dgVoodoo2, press D. You passed if the block "Every game you selected" names every game with its result, and gives a reason for each game that was skipped or failed.

### Test 49: Action Required is grouped

1. Use this after a run that leaves several follow-up items (for example AutoSync with many games). Skip this test if you have none.
2. Read the Action Required list.
3. You passed if it is grouped under short headings, one for each feature (for example Patches, BepInEx, dgVoodoo2 or ReShade). It failed if it is one long mixed list.

### Test 50: A drive that is not connected

1. Use this only if some games are on an external or network drive. Skip this test if not.
2. Disconnect that drive. Run a setup step on those games (for example dgVoodoo2 setup, menu 7).
3. You passed if the result says those games were skipped and ends with "Connect the drive, or choose 14 (Library health check) in the main menu to repair these games."

### Test 51: Health check lists games that need BepInEx

1. At the main menu, type 14 and press Enter (Library health check). Press D if you do not see the details.
2. Find the lines "ReShade installed" and "BepInEx installed".
3. You passed if a game whose profile says it needs BepInEx, and does not have it, is listed under "Games that need BepInEx and do not have it set up". ReShade is your choice for each game, so it must not be flagged.

## New in RC9: tests 52 to 71

These tests try the new parts of RC9. Do them first if you are short on time.

### Test 52: Health check names game types it cannot check

1. At the main menu, type 14 and press Enter (Library health check). Press D if you do not see the details.
2. Find the line that starts with "Game types". There may also be a line that starts with "Game files".
3. You passed if the line says OK, or if it says "Needs attention" and the details name each game and say what to do. The details can say "Not available yet" (TeknoParrot lists the game as development only), "Emulator for type ... is not in your TeknoParrot folder", or "Pick the game file by hand".
4. You failed if a game you can play is said to need a TeknoParrot update while its emulator folder is in your TeknoParrot folder, or if the screen stops with an error.

### Test 53: TeknoS11 arcade games

1. Use this only if you have arcade games that use the TeknoS11 loader (System 10, System 11, System 12, Sony ZN, Konami 573, Taito G-NET and similar boards). Skip this test if you do not.
2. Pick one of these games that needs two ZIP files (a child and a parent). Put only the child ZIP in your Game ZIP folder, then run AutoSync (menu 1). You passed if that game is not registered. Then put the parent ZIP in the same folder and run AutoSync again. You passed that part if the game is now registered.
3. If you have the saved-files set for these games, look for the screen "OPTIONAL: Saved game files for TeknoS11 arcade games". Say yes. You passed if it says it copied and checked the files, and says which games the set has no files for.
4. Run AutoSync again. You passed if no file that was already there was replaced, and the screen does not ask you again when the set has nothing new.

### Test 54: A game set with only its parent ZIP

1. Use this only if you have a game that needs a parent ZIP (a game set). Skip this test if you do not, or if the game is one of the 17 that the Eggman list (a community-made list of TeknoParrot games) registers by its parent ZIP (for example Dance Dance Revolution 2nd Mix Link).
2. Make a new folder inside your games folder that holds ONLY the parent ZIP, not the game's own ZIP. At the main menu, type 2 and press Enter (Register only). It checks the whole games folder, so it may also add other games that are already there.
3. You passed if no game is registered from that folder. Open TeknoParrot. You passed that part if the game does not show up from that folder.

### Test 55: LaunchBox names, details and Needs setup

1. Use this only if you use LaunchBox. Skip this test if you do not.
2. Run AutoSync (menu 1) with a new game and choose [A] Add missing games at the LaunchBox question. Open LaunchBox.
3. You passed if the new game has its real game name, not its file name (for example "Too Spicy", not "2Spicy"), and, where LaunchBox knows the game, its release year and developer.
4. Run the LaunchBox step again. Choose [G] Fill in game details and make playlists. Make sure one game cannot start yet (for example its game file is missing). You passed if that game has a "Needs setup" note in its Notes box and is in the "Needs setup" playlist. Fix the problem, run [G] again, and you passed that part if the note and the playlist entry go away and what you wrote in the Notes box stays.
5. Check that a firmware updater or a test board was NOT added to LaunchBox.

### Test 56: LaunchBox groups regions and versions

1. Use this only if you use LaunchBox and have a game with more than one region or version (for example a Japan copy and a USA copy). Skip this test if not.
2. Run the LaunchBox step. Choose [V] Group regions and versions of a game into one.
3. Look at the groups it shows. Nothing should change until you say yes.
4. You passed if each of those games shows up once in LaunchBox, the other copies are under "Play ... version", and the copy for the region you chose in Region setup starts by default. Games that are not certainly the same game must stay separate.
5. Undo it: choose 15 (Restore backup), then the LaunchBox backup. You passed if the separate games are back.

### Test 57: LaunchBox stays in step with TeknoParrot

1. Use this only if you use LaunchBox. Skip this test if you do not.
2. Remove one game from TeknoParrot. Rename one game in LaunchBox yourself.
3. Run the LaunchBox step. Choose [S] Keep LaunchBox in step with TeknoParrot.
4. Open Details and check that it names the game without a profile and says it was kept. If the preview offers other changes, say yes and check that both entries stay in LaunchBox and that the game you renamed keeps your name.
5. Unplug the drive that holds some of your game files and run [S] again. You passed if no game is removed.
6. If you saved changes, choose 15 (Restore backup), then the LaunchBox backup. You passed if the changes are undone.

### Test 58: LaunchBox platform name

1. Use this only if you use LaunchBox. Skip this test if you do not.
2. In LaunchBox open the platform list. You passed if the platform TPM made is called TeknoParrot and its "Scrape as" setting is Arcade.
3. Select a few of the games TPM added, right-click, and search for metadata. You passed if LaunchBox finds the game by its name and fills in artwork or details, and none of the games ends up under a different platform name.

### Test 59: Pictures from a folder match the right game

1. Use this only if you use LaunchBox and have a folder with pictures. Skip this test if not.
2. Choose the optional step that adds logos or box art. Pick your folder. Include a picture that uses another name of one of your games, and a picture of a different game that has the same name.
3. You passed if the other-name picture is listed as a sure match, the picture of the different game is NOT used, and close names are used only if you say yes.
4. Choose Undo. You passed if only the pictures that were added are removed.

### Test 60: Bezels from your own folder

1. Use this only if you have a folder with bezel pictures (.png). TeknoParrot Manager does not come with bezels. Skip this test if you have none.
2. Set up ReShade for one game first (Test 12). At the main menu, type 6 and press Enter. Type B (Use my bezel folder) and press Enter. Then choose the pick-bezels choice and give your folder.
3. Read "Bezel preview. Nothing has been changed yet." You passed if each game shows a bezel and how sure the match is (High, Medium or Low), a Low match says "needs your choice", and a picture for a different sequel number is not picked for you.
4. Apply it for one game. You passed if the bezel is copied and checked. If you placed a bezel yourself earlier, it must be kept unless you said to replace it.
5. Start that game. Write down if the bezel shows. It may not show in games that run in exclusive fullscreen (a mode where the game takes over the whole screen).
6. Type 6, then B, then the undo choice. You passed if the bezel TPM copied is removed and your own bezel is back.

### Test 61: The controls check

1. Use this on any library.
2. At the main menu, type 4 and press Enter (Controls), then type 3 (check which games have all their controls). Read the result.
3. You passed if it says nothing was changed and shows how many games have all their controls, some, or none.
4. Run AutoSync or Register only. You passed if the registration screen ends with "Registration run finished" (not "Done.").

### Test 62: PostgreSQL setup waits for you

1. Use a test PC only. Use this only if you have a game set to Existing PostgreSQL, and start TPM without administrator rights.
2. At the main menu, type 12 and press Enter (Postgres setup).
3. You passed if TPM explains what the Windows permission window will ask for and waits for you to press Enter. The Windows window must open only after you press Enter.

### Test 63: Check an outside controller list (advanced)

1. Use this only if you are comfortable with PowerShell and you have a controller list such as RetroBat's teknoparrot.yml. Skip this test if not.
2. In PowerShell, in the TPM folder, run: `.\TeknoParrot-Manager.ps1 -MappingEvidenceFile "C:\path\to\teknoparrot.yml" -ValidationRoot "C:\path\to\TeknoParrot" -ValidationJsonPath "C:\path\to\new-details.json"`.
3. You passed if it says nothing was changed, prints plain counts and a line that starts List fingerprint, and the only new file is the one you named. Check that no file in GameProfiles or UserProfiles changed.
4. Run it again with the same list and TeknoParrot folder, but name a different details file: `-ValidationJsonPath "C:\path\to\second-details.json"`. You passed if the plain counts are the same and the two details files say the same things.

### Test 64: Startup files for Chihiro or PlayStation 3 style arcade games (ask once, one Y)

1. Use this only if you have a registered Chihiro game or an arcade game that runs on PlayStation 3 style hardware (for example a Tekken 6 arcade game), and your own Supplementary game collection. Skip this test if not.
2. Run Register only (menu 2), or choose F in the Library health check (menu 14), while the startup files are missing.
3. If TPM does not find the files, it asks for your Supplementary folder. Choose your real folder. You passed if it asks only once in this run and does not ask again on the next run. (If you press Enter to skip, nothing is saved and it asks again next time.)
4. Read the list. It should say what it found, what is already in place, what is missing (by file name) and the folders it searched. Press Y once.
5. You passed if one Y installed everything it found, and the result names what was installed, already matching, missing or invalid. It failed if it asked you to approve each game or each file one by one.

### Test 65: Update at start (it asks Y, N, V or D)

1. Do this only on a PC that runs a version that asks before it updates and then restarts by itself (RC9.7 or newer), while the release page lists a version newer than yours. TPM asks only when a newer version is out, so you will not see the question on the newest release. Skip this test if not.
2. Start TPM. You passed if, before the "use saved settings?" question, it says that a new version is ready and asks `Type Y, N, V or D, then press Enter. Just pressing Enter means N.` D shows details. It failed if it showed `Updating TeknoParrot Manager to` before you typed Y.
3. Type V and press Enter. You passed if what is new opens in your web browser and the same question comes back.
4. Type Y and press Enter. You passed if it says `Updating TeknoParrot Manager to` and the new version, shows a progress bar, says `TeknoParrot Manager updated to` and the new version, and starts the new version in the same window. It failed if you had to start TPM again yourself.

### Test 66: A game with two versions, or two profiles

1. Use games from the Eggman collection (a community-made list of TeknoParrot games). Good ones: two versions of Chaos Code - New Sign of Catastrophe, and After Burner Climax (a Lindbergh game). Skip this test if you do not have them.
2. Register the games (AutoSync or Register only).
3. You passed if both versions of the first game were registered or one was reported as a duplicate with a reason. It failed if one version is missing and nothing says why.
4. Open TeknoParrot. You passed if After Burner Climax shows both its Lindbergh profile and its ElfLdr2 profile. If the ElfLdr2 one is missing, open the log and look for "was left alone because none of its game files is in folder".
5. If you have a folder for a game that TeknoParrot has no profile for (a Sega Rally 3 track mod), you passed if it is listed as "not in TeknoParrot".

### Test 67: Dragon Dance (2011, NESiCAxLive)

1. Use this only if you have Dragon Dance in TeknoParrot. Skip this test if not. Close the game and TeknoParrot first.
2. At the main menu, type 13 and press Enter (Required game patches). Pick Dragon Dance.
3. Read the preview. It should say it fixes a few spots inside the game program, only if the program is the exact original version, and that a file named ddraw.dll (if you have one) is renamed, not deleted. If it says the program is a different version, write down the exact words and stop here. That is a correct "no", not a failure.
4. Type Y. You passed this step if it says the patch was applied. If your game folder had a ddraw.dll, you should now see ddraw.dll.tpm-off in its place.
5. Read the Game Notes for Dragon Dance. If your screen has no 640 x 480 setting (most 1440p and 4K screens), do the numbered NVIDIA steps it shows. AMD and Intel are untested: write down what you tried.
6. Start the game from TeknoParrot. You passed if there is no small "malloc" window, no "Unable to initialize audio mixer" box, the game stays open for at least 2 minutes, and it runs full screen.
7. Close the game. Start TeknoParrot Manager again, or open menu 13 and pick Dragon Dance. Then open the game folder, then the `font` folder. You passed if you can move the two files F5AJCFDK.TTF and F5AJCFR7.TTF (move them back after).
8. At menu 13, pick Dragon Dance again and choose Undo. You passed if the game program and ddraw.dll are back exactly as before.

### Test 68: The three ZR107 racing games (new Eggman list of Nov 28)

1. Use this only if your Eggman collection list is dated Nov 28 2026 or newer and you have Jet Wave, Midnight Run Road Fighter 2 or Winding Heat. Skip this test if not.
2. At the main menu, run AutoSync or Register only so it picks up those games. Register only checks the whole games folder and cannot be limited to these games, so it may also add other games that are already there.
3. You passed if each game you have unpacked, was registered, and shows in the TeknoParrot game list as Jet Wave, Midnight Run: Road Fighter 2 or Winding Heat.
4. If TeknoParrot Manager says your TeknoParrot is too old for these games (it has no ZR107 emulator), update TeknoParrot and run the step again. That message is a correct "no", not a failure. Write down the exact words.
5. If you have the game files, start one game from TeknoParrot. Write down whether it started. A game that does not start is useful to report, but it is not a failure of the registration step.

### Test 69: ReShade on a Linux-style game (ElfLdr2 or BudgieLoader)

1. Use a Lindbergh game that runs through ElfLdr2 (for example House of the Dead 4 or Aliens Armageddon). Skip this test if you have none.
2. At the main menu, type 6 and press Enter (ReShade setup). Pick that game.
3. You passed if the summary says "1 Linux-style game skipped. ReShade cannot be set up for it." (with more than one game it says "2 Linux-style games skipped. ReShade cannot be set up for them.") and the details show "`<game>`: a Linux-style game file, which ReShade cannot be set up for -- skipped", and nothing is installed in the game folder.
4. It failed if the screen says the game is "unsafe", says it could not tell whether the game is 32-bit or 64-bit, or if ReShade files appear in the game folder.

### Test 70: Newly added games get registered

1. Update TeknoParrot first, with its own updater. Write down its version number.
2. Have at least 5 games from the newest Eggman list, unpacked or as ZIP files in your Game ZIP folder. Recently added games are best. Games that need a TeknoParrot subscription are fine to include.
3. At the main menu, run AutoSync (menu 1) or Register only (menu 2). Do not use the only-these-games list. Let it finish.
4. Read the registration screen. Write down how many games it says it registered and how many it skipped.
5. Open TeknoParrot. You passed if every game that TeknoParrot Manager says it registered shows in the TeknoParrot game list, and every skipped game has a plain reason next to it (for example, that your TeknoParrot does not have that game yet, and that you should update TeknoParrot).
6. It failed if a game you have is neither registered nor skipped with a reason, if a skip just says "no template" and does not say what to do, or if it blames a subscription.
7. If it failed, send the support report, your TeknoParrot version, and the list of skipped games with their reasons.

### Test 71: Undo a firmware install (PlayStation 3 style games)

1. Use this only if TeknoParrot Manager installed PlayStation 3 firmware for you in Test 64. Skip this test if it did not.
2. Open Restore from Backup from the main menu (the same place as Test 8). You should see seven choices. Choice 6 is "Undo a firmware install".
3. Type 6 and press Enter. You passed if the screen lists your firmware install and tells you how many files and about how many MB will be removed. Nothing is removed until you type YES.
4. Type B to go back without removing anything. You passed if nothing changed.
5. Only if you want to try the undo itself: do it again, type YES, then run Register only (menu 2). You passed if the screen then says the PlayStation 3 startup files are missing again and asks you once to install them. Run Test 64 again to put the firmware back.
6. It failed if the screen removes anything before you type YES, if it removes anything other than the firmware folder TeknoParrot Manager made, or if it ends in an error.

## More checks on the test PC: tests 72 to 92

Use copies in a separate test folder for these checks. Do not point TPM at your main game, database, or LaunchBox folders. If you do not have what a test needs, mark it Not tried and say what was missing.

For newly added games in your library, do **Test 70**. For real RPCS3 firmware, do **Test 64** with your own firmware package, start the game, and check undo in **Test 71**. For Play!, use the same missing-file check in Test 64 with a real Play! game: it should name the game's missing `.arcadedef` file. Put your own matching file back in the test copy, check that the warning is gone, then start the game. Test 71's undo is for the RPCS3 firmware TPM installed, not a Play! file you put back yourself. Report the two emulators separately. If either fails, use **Create a support package** (menu 17) and send the package, game name, missing-file message, and launch result. Include the undo result for RPCS3.

### Test 72: Recover from a bad folder choice and finish a first run

1. Use a fresh Windows test account, a fresh copy of TeknoParrot that has not run its own setup, a fresh TPM package, and copies of a few game ZIPs. Ask the person who reported a crash after typing R or B at the folder question for the original bad path, screen and key order. Use the same kind of bad path in your test folders. If you cannot get those details, do the next step but mark the original case Not tried.
2. At the staging folder question, first try the copied TeknoParrot folder itself. It should be refused. If you have the reported key order, repeat it. In separate attempts at that same question, type R and check that TPM says why it cannot use R and asks again; type B and check that Browse opens. Close Browse without choosing. At the first AutoSync ZIP folder question, try B and close that Browse window too. TPM should ask again after each cancellation, never crash or save either letter as a folder, and accept a valid separate folder.
3. Start over in clean test copies with someone who has never used TPM. Let them choose the TeknoParrot folder, take the staging recommendation with Enter, take the default folder names, and choose D for the Eggman list. TPM should explain that staging is where unpacked games go, and save the list without a Save window.
4. Have them choose AutoSync (menu 1), find their ZIP folder, and skip the optional second ZIP folder with Enter. Let them follow the end-of-run directions, finish TeknoParrot's own setup, and play one game. The original ZIPs should still be in place. In a separate copy with a required emulator file missing, check that the result names the affected game and points to TeknoParrot's update or repair.
5. If anything failed or the new player needed help, open **Create a support package** (menu 17). Send the package, a screenshot, the exact keys and screen messages, where the new player got stuck, and whether the original case was available. If TPM closed, reopen it first.

### Test 73: Can a new player follow the setup handoff?

1. Use a new player and a copy of TeknoParrot that has not run its own setup. Leave TeknoParrot closed. In TPM, finish a Register only run (menu 2) on a test game.
2. At Action Required, let the new player read the note without help. Ask them what they must open, which game list to pick, and when to scan for games and set up controls. The note should appear once, give the right TeknoParrot path, and not say the scan or controls are done.
3. Answer N to "Open TeknoParrot now?" Nothing should open. With TeknoParrot still closed, check that TPM did not change `ParrotData.xml` (or create it if it was missing). Run again and answer Y. Only TeknoParrot should open.
4. Let the player finish TeknoParrot's setup using the note. Run Register only again. The note should be gone. Ask which words helped, which were confusing, and whether a one-sentence note would have been enough.
5. If the note was unclear or anything failed, open **Create a support package** (menu 17). Send the package, the note and the player's answers, and the result of N, Y, and the run after setup.

### Test 74: Read every screen at different sizes

1. Use a test library that lets you open all the menus. In Windows Settings, open System > Display. Test at 100%, 125%, 150%, and 200% Scale, where available. Write down the screen resolution and original scale so you can put it back.
2. At each scale, go through first run, the main menu, and every numbered menu (1 to 18), Help and View Log. Open each screen you can reach: choices, progress, previews, results, Details, errors and undo. Use test copies for work that writes files. Write down any screen you could not reach.
3. At each screen, check a normal window, a maximized window, a narrow window and a short window. Drag it smaller and larger while it is open. Words should wrap, scroll or page without hiding a choice, prompt or button. A one-letter prompt should have its choices just above it and the cursor on the prompt line. Start typing a choice, resize, then finish it where the screen lets you type. Your text should stay.
4. In ReShade (menu 6), open the look picker and preview. Check that group headings cannot be picked, numbers still pick the right look, and each look has its description. Change a look in the window and then by number; both views should agree. Drag the slider and move it with the arrow keys. Resize and reopen the preview: the look, slider and view should stay set, text and buttons should fit, and the picture should keep its shape. Choose U: it should use the last look you picked, still ask before installing, and close the preview without blocking the terminal.
5. Open the crosshair preview (menu 5) and check its pictures, buttons and close behavior too. Put Windows scale back when done.
6. If anything failed, open **Create a support package** (menu 17). Send the package, a screenshot, the screen name, scale, resolution, and the window size or resize step that caused it.

### Test 75: Try the reviewed game settings on real games

1. Use test copies of as many of these games as you have. In TeknoParrot, write down the original setting and one nearby setting you will not change. Start the game once before the fix and note what happens.
2. Run Register only (menu 2) and check the result and Game Notes. Check the reviewed settings in TeknoParrot: D1GP Arcade, turn on the D3D wrapper; K.O. Drive (Prototype), Dongle Region changes from China to Japan; Winning Eleven 08, turn on the frame limit; Akuma, turn on Hide Cursor and the frame limit; Let's Go Jungle, Elevator Action Invasion and Primeval Hunt, turn on Hide Cursor. The exact game and old value must match for an automatic change. Follow any other Game Notes steps by hand and report them separately.
3. Start each game again. Check the setting in play where you can (for example, fullscreen for D1GP Arcade and no mouse pointer for Primeval Hunt). The nearby setting should stay as it was. Also try a different edition or a copy with your own different setting: TPM must not force the reviewed setting on it.
4. Use Restore backup (menu 15) and choose the copy from before applying the guide setting. Check that the old setting is back.
5. If anything failed, open **Create a support package** (menu 17). Send the package and the exact game edition, settings before and after, launch result, and undo result for each game you tried.

### Test 76: Start by double-clicking in Windows

1. Use Windows with Windows Terminal selected as the default terminal. Close any open terminal. In File Explorer, open the unpacked test package and double-click `TeknoParrot-Manager.bat`. Do not start it from a terminal tab.
2. Start AutoSync (menu 1) on a test ZIP so you can see the progress bar. Watch it at the starting size, then make the window narrower. It should fit on one row, clear when it finishes, and leave the next text in the right place.
3. Open ReShade setup (menu 6) and get to the look picker. There should be no stray "ReShade setup: Starting" bar under the choices.
4. If anything failed, open **Create a support package** (menu 17). Send the package, Windows and Windows Terminal versions, and a screenshot or short recording of the bad row. Say that you started by double-clicking.

### Test 77: Check the package, Windows permission, and saved database password

1. Use a disposable test PC or Windows test setup with a backed-up PostgreSQL test database, a game set to Existing PostgreSQL, and a known test password. Ask for the matching source ID, script check value, package file list, and any older package and examples the owner wants compared. Check the ZIP as in Step 0. Check the unpacked script the same way and compare with the script check value. Check that all listed files are present, including all 321 crosshair pictures. Record the results for each old package problem you can repeat. Mark missing comparisons Not tried.
2. Do **Test 62** with this package. In the Windows permission window, choose No first. TPM should give a clear stop or retry message and not change game profiles or databases. Repeat and choose Yes. The same setup should continue and tell you whether it worked. If the owner supplied an older package for comparison, use a separate copy with the same starting setup and compare the explanation, when the window opens and the result. Record differences rather than assuming every old screen should look the same.
3. With an old saved password that the test database rejects, choose F when TPM offers to let you type the database's current password. Enter the correct test password. Close TPM completely. Open the same package as the same Windows user and try setup again without retyping it. It should read the saved password, connect, and not ask again. In a separate copy with the old saved password, try F with a wrong one: TPM must not call it saved or working, or continue with database changes. Do not reset the database password or rebuild the database for this test.
4. If anything failed, open **Create a support package** (menu 17). Send the package, source ID, what the package check found, the result of No and Yes, and whether the saved password worked after restart. Never send the password, a picture of it, or password files.

### Test 78: Time one large ZIP

1. Use a copy of the original roughly 6 GB GRID 2010 ZIP (Sega Europa-R) on the same kind of drive as the slow run, with enough free space for a fresh unpack. Use the same starting state as the old run if you know it; otherwise say you used an empty staging folder. Have a stopwatch ready.
2. Run AutoSync (menu 1) for just that ZIP, once. Time from the first Checking or unpacking line to its finish. Write down when Checking starts and ends, how often it appears for that ZIP, and the total time. Checking should not keep starting over or make a separate repeated pass over the same ZIP. Compare with the old report of about 40 minutes; there is no fixed time limit for a different drive.
3. If you see repeated checking, a failure, or a time close to the old one, open **Create a support package** (menu 17). Send the package, ZIP size, kind of drive, times, and exact progress lines you saw. Send the timing even if it worked.

### Test 79: LaunchBox arcade names, metadata, rename, and undo

1. Use a backed-up test copy of LaunchBox with games from several arcade systems, such as Sega Lindbergh and Namco System 357, and a platform name you typed yourself. Close LaunchBox and Big Box before running TPM. Write down the old names and "Scrape as" settings.
2. At menu 3 (LaunchBox), preview adding missing games. Nothing should change until you say yes. After you approve it, open LaunchBox and compare the names and "Scrape as" settings against the platform choices in LaunchBox. Where no exact hardware name exists, check for a clear display name and the Arcade lookup where appropriate.
3. In LaunchBox, right-click a few games under each tested platform and look for metadata and artwork. Check that a known game matches its actual edition and does not move to another platform.
4. If TPM offers a platform rename, check that its preview gives every old and new name and why. Say no first and check that nothing changes. Repeat, say yes, and then use Restore backup (menu 15) to put the old names back. If there is no rename option, record rename and undo as Not tried; a working Arcade lookup is not a rename. Your hand-entered name must not change without approval.
5. If anything failed or rename was not offered, open **Create a support package** (menu 17). Send the package, LaunchBox version, old and new names, scrape results, and whether preview, decline, apply, and undo were available and worked.

### Test 80: See if your bezel fits in a real game

1. Use test copies of games with ReShade set up, and a copy of your own folder of bezel pictures. Use one game that starts from its own program first. If you have more, try Direct3D 9, Direct3D 11, and OpenGL, a game that starts through a loader, and a game in fullscreen mode that takes over the whole screen.
2. Open ReShade (menu 6), then B (Use my bezel folder). Pick your folder. Check the game, picture and destination in the preview. Cancel once and check that nothing was copied. Open the preview again, select the right picture and apply it to one game at a time.
3. Start the game and press Home. In the ReShade window, turn on the effect that draws the overlay, if available. Check that the right picture shows without stretching, cutting off the game or covering its controls. Check wide and 4:3 or rotated screens if you have them. Note any screen mode or game where it does not show.
4. Use the undo in the bezel menu. Any previous bezel you approved replacing should be back; a bezel you said to keep should never have changed.
5. If anything failed, open **Create a support package** (menu 17). Send the package, game, graphics type, screen shape and mode, effect name, and a picture of the fit or the missing overlay.

### Test 81: Try the 21 TeknoChi games

1. Use a test copy of current TeknoParrot with the TeknoChi games you own, your own Chihiro startup files, the right controllers, and a LaunchBox test copy. Make a row for each game: Crazy Taxi High Roller; Ghost Squad; Sega Golf Club Network Pro Tour 2005; Sega Golf Club Version 2006: Next Tours; Gundam Battle Operating Simulator; Mahjong Fight Club 2, 3, and 3 Evolution; Ollie King; OutRun 2, OutRun 2 (Revision B), and OutRun 2 Special Tours; Quest of D, Quest of D: The Battle Kingdom, and Quest of D (Ver. 3.02); The House of the Dead III; Virtua Cop 3; Wangan Midnight Maximum Tune (Export); Wangan Midnight Maximum Tune (Japan); Wangan Midnight Maximum Tune 2 (Export); and Wangan Midnight Maximum Tune 2 (Japan).
2. Run Register only (menu 2) or AutoSync (menu 1). Check that the results use full game names, check Chihiro startup files, and do not call a game ready if it cannot be used yet. Mark a missing game or a development-only game you cannot run Not tried for launch and controls; write down the reason.
3. For each game you can run, open its guide in Controls (menu 4). Start the game from TeknoParrot. Try Coin, Start, and the actual play controls listed for that game, including the second player if supported. Record launch and controls separately.
4. Use LaunchBox (menu 3) to add the games. In LaunchBox, check that each entry points to the matching TeknoChi profile, not another version or the old Chihiro entry. Launch each available game from there too.
5. If anything failed, open **Create a support package** (menu 17). Send the package and the rows for all 21 games, with launch, controls, LaunchBox path and LaunchBox launch marked separately.

### Test 82: Repair Silver Strike and check the Golden Tee database

1. Use backed-up test copies of Silver Strike Bowling Live 3.02.07 and Golden Tee Live 2020, plus a test database. Set up the old Silver Strike path from the report in the test copy, with the actual game now on a different drive. If you have the reported Tekken 7 editions, keep 7 FR and Round 2 separate.
2. Open Library health check (menu 14) and review the path repair. It should offer the correct moved Silver Strike file, not the old drive. It must not offer Round 2 as a replacement for 7 FR just because the file names match. Apply only a correct path and launch Silver Strike. Check that the game no longer tries the old path for `game.bin`.
3. With Golden Tee set to Existing PostgreSQL, check it before `GameDB20` is available in the test database setup. TPM should say it needs a database or first start, not claim it is ready. Use the proper setup for your copy (menu 12 or the first start it tells you to try). Check again, then launch Golden Tee and start a round. Record whether `GameDB20` was missing, created on first start, or restored from your backup.
4. If anything failed, open **Create a support package** (menu 17). Send the package, game and edition names, old and new paths with private parts removed, the database result, and where each launch stopped. Do not send the database or its password.

### Test 83: Try AutoSync before registering the differently named golf folder

1. Use a fresh test copy with no saved profile for Sega Golf Club Version 2006: Next Tours. Use the same game list and copies of the original ZIP `Sega Golf Club Version 2006 Next Tours (2.00 Rev A)(2005)[Sega Chihiro][TP].zip` and the unpacked folder `Sega Golf Club Next Tours 2006 (Rev A)[Sega Chihiro][TP]` containing `golf.xbe`. Put the existing folder in the test staging folder. Keep the two names different.
2. Run AutoSync (menu 1) first. Record whether it finds the right existing folder and registers the right edition without making another folder. If it cannot confirm a match, it should stop with a reason and leave files and sync state alone. Do not rename anything to make it pass.
3. If AutoSync refuses it, run Register only (menu 2) against the unchanged existing folder. Compare the results. If only Register only finds `golf.xbe`, the original difference still happens, even though AutoSync stopped safely.
4. If results differ or either step fails, open **Create a support package** (menu 17). Send the package, both names, the game-list date, TeknoParrot version, and both results.

### Test 84: Learn a real trackball and play a game

1. Use a real trackball and a test copy of a working trackball game (for example Golden Tee) with a single trackball input. Have a mouse connected too if possible, so you can check that the right device is used.
2. Choose Controls (menu 4), then 4 (My controls). Learn your arcade buttons. Open Show or print my cabinet controls and check that the saved keys are shown. In the learned-layout choice, check that you can review them before deciding whether to keep or change them.
3. Use Learn my trackball. Roll left and right, then up and down, and pick the trackball from the devices Windows found. Decline the preview once: no game setting should change. Repeat, confirm for the test game, and check that play uses the trackball, not the mouse. Try both directions on both axes and check the buttons still work.
4. If anything failed, open **Create a support package** (menu 17). Send the package, game, what the review and preview showed, and what each direction did in the game. Do not send device IDs.

### Test 85: Repeat the original game load errors safely

1. Ask the original tester for the November 27 game list they used, exact TeknoParrot version, the list of 40 duplicate games, a few exact XML errors with file and line, and the failed run's support package. Use a disposable copy with the same versions and game inputs. If exact inputs are missing, mark the original case Not tried. Do not run this against your main library.
2. Before making changes, open the copied TeknoParrot and check that it opens without XML errors. Close it. Keep a verified backup of the copy's settings and profiles. Run AutoSync (menu 1) to unpack and register as in the original run. Record every duplicate and why it was skipped. Leave uncertain games alone.
3. Open TeknoParrot again. It should load without XML errors. Open and start a few games. The duplicate rows should not have left broken entries.
4. If errors appear, record two or three exact messages with the file and line, then open **Create a support package** (menu 17) before restoring. Use Restore backup (menu 15); compare restored profiles with the saved originals and check that TeknoParrot opens cleanly. Do not repeat the run if the restore cannot be verified.
5. Send the new support package if anything failed, the earlier one if available, both versions, the game-list date, duplicate names, and the load and restore results.

### Test 86: Find TeknoParrot on more than one drive

1. Use a fresh TPM copy with no saved folder and at least two connected local drives. Have a test copy of TeknoParrot with `TeknoParrotUi.exe` on each drive, in a folder TPM searches (such as `Emulators\TeknoParrot`). Use different TeknoParrot versions if possible. Keep any deeper copy for the Browse check.
2. Double-click the TPM start file. At the TeknoParrot folder question, check that the list shows both drives, folders and versions as numbered choices. Press R if offered to search again. Choose the second copy, not the first result, and check the selected path in the startup summary.
3. Start over without saved choices and use B to browse to a valid copy that was too deep for the search. Cancel Browse once, then choose the folder. A folder without `TeknoParrotUi.exe` should not be accepted.
4. If anything failed, open **Create a support package** (menu 17). Send the package, drives searched, expected and found folders with private parts removed, versions and the option that you picked.

### Test 87: Try Appoooh and Robo Wres 2001 from ZIP files

1. Use your own game ZIPs for Appoooh and Robo Wres 2001, the current game list, and two test copies of the same TeknoParrot build with both `TeknosArcade` game profiles. Leave the `TeknoAppoooh` folder in one copy and leave it out of the other. Do not change your main TeknoParrot folder.
2. Put both ZIPs in your test Game ZIP folder and run AutoSync (menu 1) against the copy with `TeknoAppoooh`. Check the game-type details in Library health check (menu 14). Both games should be found and ready, not listed as needing a TeknoParrot update. Start both and record the launch results separately.
3. Use the copy without `TeknoAppoooh` with the same ZIPs and the same TPM version. Check both games again. You should see the "TeknoParrot needs an update" line for this type, not a ready result. TPM should not make the missing emulator folder itself.
4. If anything failed, open **Create a support package** (menu 17). Send the package, TeknoParrot version, ZIP names, the result for each folder state, and both launch results.

### Test 88: Check a signed emulator types update

1. Use a test copy of TPM with the same version for all runs and a test TeknoParrot with a new game type. Ask the owner for a ready-to-test signed update that maps the type to a folder with a different name from the type or platform. Use a fresh test account with no saved emulator types update. Do not use or ask for the signing key.
2. With the folder present and before the signed update is available, open Library health check (menu 14) and note how it reports the new game. When the owner makes the signed update available, restart TPM and check again. It should now check the right folder without a TPM program update or an emulator-types message. In a test copy without the folder, it should no longer report the game ready.
3. On that same TPM version, disconnect the test PC. Start TPM with the saved update. Check that it still reaches the menu and uses the saved mapping. Compare the time to a run that uses the same settings but has no saved update. There should be no new line or extra wait for the emulator types file itself. A separate message about not reaching the game rules is not an emulator types message.
4. Close TPM and set `GameRulesUpdate` to `false` in the test copy of `TeknoParrot-Manager.config.json`. Start TPM and check again. It should ignore the saved update and go back to the check you saw before the update was available. Put the original config setting back when done.
5. If anything failed, open **Create a support package** (menu 17). Send the package, type and folder names, update version, the on/off results, offline times, and any new line. Do not send keys or secrets.

### Test 89: Chihiro games after TeknoParrot 1.0.0.2361

1. Use TeknoParrot 1.0.0.2361 or newer and select your usual Eggman game list. Put a House of the Dead III game folder (with `hod3xb.xbe`) and a Ghost Squad game folder (with `vsg.xbe`) in your test games folder. Do not use your main game folders.
2. Run Register. The House of the Dead III game should show as registered under both its older Chihiro profile and its TeknoChi profile, with the same game file. Ghost Squad should show as registered under its TeknoChi profile.
3. If anything failed, open **Create a support package** (menu 17). Send the package, TeknoParrot version, folder and file names, and the profile names shown for each game.

### Test 90: TeknoParrot's window stays behind the game when started from LaunchBox

1. Use a backed-up test copy of LaunchBox that has no TeknoParrot emulator yet, and a TeknoParrot game set up by TPM.
2. Run LaunchBox (menu 3) and add the game. You passed this part if TPM asked nothing about TeknoParrot's window. Close TPM.
3. In LaunchBox, open Tools, Manage, Emulators, TeknoParrot. You passed if the command-line parameters read `--profile=%romfile%.xml --startMinimized`. Close LaunchBox.
4. Start the game from LaunchBox. You passed if the game plays in front and TeknoParrot's "Game Running" window is only on the taskbar, not on top of the game. Close the game and LaunchBox.
5. Now use a test copy of LaunchBox whose TeknoParrot emulator has only `--profile=%romfile%.xml`. Run LaunchBox (menu 3) and choose to add games. You passed if TPM asks "Keep TeknoParrot's window behind the game when you start it from LaunchBox? Y = Yes, do it. N = No, leave it as it is. Just pressing Enter means Y" with Yes as the default.
6. Press Enter (Yes). You passed if TPM says it made a backup, changed TeknoParrot's command line and read it back, and then asks if you want to undo it.
7. Answer Y to undo. You passed if TPM says your old LaunchBox file is back, and LaunchBox's TeknoParrot command line reads `--profile=%romfile%.xml` again.
8. Run LaunchBox (menu 3) again. You passed if TPM does not ask about TeknoParrot's window again.
9. TPM remembers your answer in its saved settings, and step 7 saved a No. So for this step use fresh TPM settings (a fresh TPM copy with no saved settings, or a copy of your saved settings from before step 5) and a fresh test copy of LaunchBox whose emulator has only `--profile=%romfile%.xml`. Run LaunchBox (menu 3) and answer N. You passed if nothing in LaunchBox's TeknoParrot entry changed, and TPM does not ask again on the next run.
10. You failed if TPM changed anything before you answered, asked again after you answered, or changed any other LaunchBox setting. If anything failed, open **Create a support package** (menu 17). Send the package and say which step failed and what the screen said.

### Test 91: Switch Minecraft Dungeons Arcade between 3.07 and 5.00, and back

1. Use a test copy of TeknoParrot with Minecraft Dungeons Arcade 3.07 already set up by TPM, and copies of both ZIPs (`Minecraft Dungeons Arcade (3.07)...` and `Minecraft Dungeons Arcade (5.00)...`) in your game ZIP folder. In TeknoParrot, write down the Minecraft game path. Open its game settings and write down the setting BypassFilesystemIntegrityTest (TeknoParrot shows it by that name; it is usually off). Start the 3.07 game once and check that it reaches the title screen.
2. Run AutoSync (menu 1). The 5.00 ZIP should not be set up as a second game. The game list should say that 5.00 is not shown because 3.07 is set up, and tell you to use Restore backup, then 5, to switch to it.
3. Open Restore backup (menu 15), then type 5 (Rebuild one game from its ZIP). In the screen that opens, type 1 (Rebuild one game from its ZIP). Choose Minecraft Dungeons Arcade, then pick the 5.00 ZIP. Read the screen before you answer. It should say that the game will use this other ZIP, that your 3.07 copy is kept, and that option 2 in this menu puts it back.
4. Type YES and wait for it to finish. You passed this part if the result says the game now uses the other ZIP, that TPM turned off the game's own file check so it starts cleanly, and that option 2 puts it back. It also says the folder keeps its old name.
5. In TeknoParrot, check the Minecraft game path. It should now end in `pm\g7\minecraft\gamedump.exec`. BypassFilesystemIntegrityTest should be on. Your controls and every other setting should be the same as before.
6. Start the game from TeknoParrot (or LaunchBox). Wait up to 3 minutes. You passed if it shows "Welcome to Minecraft v05.00" and then the title screen or the attract video, with no "FileSystem integrity test failed" screen.
7. Close the game. Open Restore backup (menu 15), type 5, then type 2 (Put an old folder back). Pick the Minecraft entry and type YES.
8. In TeknoParrot, check that the game path and BypassFilesystemIntegrityTest are exactly what you wrote down in step 1. Start the game. It should show "Welcome to Minecraft v03.07" and reach the title screen.
9. You failed if any step changed something before you typed YES, if a game path points at a folder that does not exist, if 5.00 stops on the file check screen, if any other TeknoParrot game setting or control changed, or if step 7 did not put 3.07 back. If anything failed, open **Create a support package** (menu 17). Send the package and say which step failed and what the screen said.

### Test 92: Make a support package from a question with ?, and come back to the same question

1. Start TeknoParrot Manager and wait for the main menu.
2. Type ? and press Enter. You passed if TPM starts making a support package right away, with no question first, then shows the result and offers "[B] Go back to where you were". Choose B. You passed if the main menu is back.
3. Choose 15 (Restore). At the first question, look right above it. You passed if a gray line says "Something wrong? Type ? and press Enter to make a support package."
4. Type ? and press Enter. You passed if TPM starts making a support package right away, with no question first.
5. You passed if the package is made with the same result screen as menu 17, and the next choice offers "[B] Go back to where you were".
6. Choose B. You passed if TPM says "You are back where you were. Nothing was changed." and asks the Restore question from step 3 again. Go back to the main menu the normal way.
7. Choose 1 (AutoSync) and continue to the first Yes/No question after TPM has looked at your ZIPs. Type ? and press Enter, wait for the package, then choose B. You passed if the same Yes/No question comes back and the progress bar (if one was showing) is still drawn correctly. Answer N, or go on as usual. You passed if AutoSync goes on exactly as it would have without the package.
8. Open the newest ZIP in the SupportPackages folder. In MANIFEST.txt, you passed if a line starts "Started from: the `?` shortcut, during AutoSync". In metadata\workflow-result.json, you passed if StartedFrom shows Place "Shortcut" and the AutoSync workflow.
9. Choose 6 (ReShade setup) and go on to the look chooser, the list that ends with the question "Choice". Type ? and press Enter. You passed if TPM makes a support package and then asks "Choice" again.
10. You failed if `?` was taken as an answer (including as a ReShade look), if TPM asked a question before making the package, if a second package started while the first was being made, if you came back to a different question or to the main menu, or if anything changed because of the package. If anything failed, open **Create a support package** (menu 17). Send the package and say which step failed and what the screen said.

### Owner checks

- Check the hosted Contributors list. Record who is shown and compare with the intended contributor list. If an unexpected name appears, check the published commit attribution and allow time for the display to refresh. Do not rewrite history to change the display.
- When a publish is authorized, follow **For the project owner** in `docs/GAME-RULES-UPDATE.md`. Run **Game data publish** with both signed file pairs present. Check that validation uses the public key and that both unchanged pairs reach `game-data-live`. The workflow must not have the signing key or sign anything. Record the run result and the published versions.

## How to report a problem

**Very important: the support report.** Every bug report needs a support report. Without it we often cannot find the cause. Make one every time something goes wrong. Never skip it.

**Where to send bugs:** Send every bug through the Issues section on GitHub. Open the TeknoParrot Manager page on GitHub, click the Issues tab, then click New issue. Link: https://github.com/Jumpstile/teknoparrot-manager/issues

If you do not have a GitHub account, make a free one first. Make one issue for each bug.

**Do not want to use GitHub?** Send a direct message on Discord to Jumpstile. Send the same five things and the support report there.

**Is the support report safe to share?** It does not contain game files. It is built to remove private details, such as your Windows user name in file paths and passwords it can recognize. It is not perfect, so do not add private details in your own words.

Write these five things in your issue. Reports with all five can be fixed fast.

| What to send | Example |
| --- | --- |
| Game name | Initial D Zero |
| Test number and step | Test 5, step 3 |
| What you expected | The game starts |
| What really happened | Black screen, then it closed |
| Screenshot or photo | Attach it |

Also make the support report (the help file). Right after the problem, do not close the program. At the main menu, type 17 and press Enter (Create Support Package). It shows three choices. Type 1 and press Enter (Create Support Package). It makes a ZIP file. If it says it saved more than one file (for example "Saved as 2 files"), send ALL of them. Attach every file to your GitHub issue. This is extremely important. If the program already closed or crashed, start TeknoParrot Manager again and make the support report right away, and write in your issue that it crashed.

Please do not:

- Skip the backup in Step 0.
- Change game settings before Test 5. We want to know if games work with no extra work.
- Type passwords or private details in your issue. Never put them in the text.

When you finish, send a short list. Write each test number and one word: Worked, Failed, or Not tried.
