# Game support

This page counts the games TeknoParrot Manager supports. The sources of truth are the TeknoParrot Collection DAT and the TeknoParrot game profiles. The Eggman guide is used only for the patches TeknoParrot Manager needs.

## Totals

- TeknoParrot Collection DAT (2026-11-28): 1631 game entries.
- TeknoParrot Supplementary DAT (2026-11-24): 91 game entries.
- Installed TeknoParrot game profiles (GameProfiles folder): 2599 profile files.

The DAT counts use the dates listed above. The profile count comes from the pinned TeknoParrot catalog snapshot. The page does not yet break them down by emulator.

## What you do

- **PC games and other emulators**: register with TeknoParrot Manager, read your Game Notes file, then set up the controls in TeknoParrot.
- **ROM games (marked ROM)**: the guide asks you to pick the exact ZIP it names, keep the BIOS ZIP in the same folder, pick the matching game revision, set the CD image folder, and for some games pick a CHD file as a second game file. TeknoParrot Manager sets the game file when a catalog profile exists. Each guide version is its own profile and already holds its game revision. After registration it sets the CD Image Folder when exactly one matching CHD is in your games folder outside the place TeknoParrot searches by itself, and it finds a second-file CHD beside the ZIP or in a folder named after the game below it. Library Health (Game support) reports a BIOS ZIP or second game file that is missing.

## Details (for testers)

The coverage script `scripts\New-TpmGameCoverage.ps1` uses the guide as its game list, so it is not used for these totals. The DAT totals count DAT game entries; the profile total counts the profile XML files in the pinned catalog snapshot.
